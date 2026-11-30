import Foundation
import InsteonDeviceCatalog
import InsteonLinking
import InsteonProtocol

/// Plans linking a device to the modem, or unlinking it, from the ALL-Link databases a service has
/// cached and the Insteon device catalog, and sends nothing.
///
/// It makes the plan ``DeviceLinkingCoordinator/planDatabaseLink(_:relayState:)`` and
/// ``DeviceLinkingCoordinator/planDatabaseUnlink(_:removingOrphans:)`` make, from copies instead of
/// from the devices, so the steps, the records in place and the fingerprint are what a plan read
/// from the devices would hold if the copies were current. The planner takes values and reads no
/// database from hardware: the plan is only as current as the copies it is given. Applying it
/// reads both databases again and writes nothing if either changed.
public enum DatabaseLinkPlanner {

  /// Plans the writes that link a device to the modem or unlink it.
  ///
  /// A link plan needs the device's identity and a catalog entry that gives its links to a Hub.
  /// An unlink plan removes every record of a link between the device and the modem, whether or
  /// not the catalog describes the device, except that an i2 device's engine must be confirmed by
  /// the catalog, as for a link, and it lists the device's records that name a device the
  /// modem doesn't know without removing them.
  ///
  /// - Parameters:
  ///   - direction: Whether to link or unlink.
  ///   - device: The device.
  ///   - backup: What the service has cached: the modem's address and database, and each device's
  ///     database and engine.
  ///   - registered: The device, if the service recorded an identity for it, with what the catalog
  ///     says about it.
  ///   - modemLinkData: What the records the modem writes hold, from the catalog's profile of the
  ///     modem, or `nil` for zeros.
  /// - Returns: The plan, which ``DeviceLinkingCoordinator/apply(_:consent:)->DatabaseLinkResult``
  ///   carries out.
  /// - Throws: ``DatabaseLinkRefusal`` when the device can't be linked or unlinked this way, or a
  ///   copy it needs is missing.
  public static func plan(
    _ direction: DatabaseLinkDirection,
    device: InsteonAddress,
    from backup: NetworkBackup,
    registered: RegisteredDevice?,
    modemLinkData: ModemLinkData?
  ) throws -> DatabaseLinkPlan {

    guard let modem = backup.modem, let modemRecords = modem.allLinkDatabase else {

      throw DatabaseLinkRefusal.databaseNotCached(nil)

    }

    if direction == .link {

      guard let registered else {

        throw DatabaseLinkRefusal.notIdentified(device)

      }

      guard registered.info.isInCatalog else {

        throw DatabaseLinkRefusal.notInCatalog(device)

      }

    }

    guard let held = backup.devices.first(where: { (candidate: BackupDevice) -> Bool in candidate.address == device }) else {

      throw DatabaseLinkRefusal.databaseNotCached(device)

    }

    let records: [BackupRecord]
    let engine: InsteonEngine

    if let database = held.allLinkDatabase {

      guard database.isComplete else {

        throw DatabaseLinkRefusal.noEndOfDatabase(device)

      }

      engine = try Self.checkedEngine(held.engine, of: device, registered: registered, records: database.records, modem: modem.address, needsRecordOfModem: direction == .link)

      guard database.records.hasExpectedDatabaseLayout else {

        throw DatabaseLinkRefusal.unexpectedDatabaseLayout(device)

      }

      records = database.records

    } else if direction == .unlink, held.unreadable?.reason == .rejectedModem {

      // An i2CS device that dropped the modem holds no record of it to remove, and its database can't be read.
      // The plan removes the modem's records of the device, which is all there is to remove.
      engine = .i2cs
      records = []

    } else {

      switch held.unreadable?.reason {
      case .rejectedModem?:
        throw DatabaseLinkRefusal.rejectsModem(device)
      case .damagedRecords?:
        // The reading that found them says how many, in words the cache keeps; a copy that doesn't has no count.
        if let count = held.unreadable?.detail.flatMap({ (detail: String) -> Int? in Int(detail.prefix(while: \.isNumber)) }) {

          throw DatabaseLinkRefusal.damagedRecords(device, count: count)

        }

        throw DatabaseLinkRefusal.damagedCopy(device)
      case .incomplete?:
        throw DatabaseLinkRefusal.noEndOfDatabase(device)
      default:
        throw DatabaseLinkRefusal.databaseNotCached(device)
      }

    }

    let reading = DeviceLinkingCoordinator.DatabaseReading(
      device: device,
      modem: modem.address,
      identification: DeviceIdentification(device: device, engine: engine, acceptsModem: true, identity: nil),
      identity: registered?.identity,
      engine: engine,
      description: registered?.deviceDescription,
      deviceRecords: records.map { (record: BackupRecord) -> AllLinkRecordResponse in Self.response(record, of: device) },
      allModemRecords: modemRecords.filter(\.isInUse).map(Self.record),
      modemLinkData: modemLinkData
    )

    switch direction {
    case .link:
      guard let legs = HubLinkingLeg.legs(of: reading.description, device: device) else {

        throw DatabaseLinkRefusal.noCatalogLinks(device)

      }

      let plan: DatabaseLinkPlan = try DeviceLinkingCoordinator.linkPlan(reading: reading, legs: legs)

      if let slot = overwrittenSlot(of: plan.deviceSteps, in: records) {

        throw DatabaseLinkRefusal.wouldOverwriteRecord(device, memoryAddress: slot)

      }

      return plan
    case .unlink:
      return DeviceLinkingCoordinator.unlinkPlan(reading: reading, removingOrphans: false)
    }

  }

  /// The memory address of the first step's slot that holds a record in use in the cached
  /// database, or `nil` when every step writes into a slot that isn't in use.
  ///
  /// A step that marks the end, or adds a record, writes only into a slot the database doesn't use.
  /// A plan made from a layout this planner checked never fails this; it stands behind that check.
  ///
  /// - Parameters:
  ///   - steps: The steps that write to the device.
  ///   - records: The device's cached records.
  /// - Returns: The slot, or `nil`.
  static func overwrittenSlot(of steps: [DatabaseLinkStep], in records: [BackupRecord]) -> UInt16? {

    for step in steps where step.kind == .addDeviceRecord || step.kind == .markEndOfDatabase {

      guard let slot = step.record.memoryAddress else {

        continue

      }

      if records.contains(where: { (record: BackupRecord) -> Bool in record.memoryAddress == slot && record.isInUse }) {

        return slot

      }

    }

    return nil

  }

  /// The engine the device runs when it takes remote database writes: i2CS, if the cached
  /// database holds a record of the modem, so the device doesn't reject it, or i2 when the
  /// catalog says so.
  private static func checkedEngine(
    _ engine: BackupEngine?,
    of device: InsteonAddress,
    registered: RegisteredDevice?,
    records: [BackupRecord],
    modem: InsteonAddress,
    needsRecordOfModem: Bool
  ) throws -> InsteonEngine {

    switch engine {
    case .i2cs?:
      // A device linked to the modem has a record of it; an i2CS device with none rejects the modem, so
      // nothing can be written to it. Removing it needs no write to the device when it holds none.
      guard !needsRecordOfModem || records.contains(where: { (record: BackupRecord) -> Bool in record.isInUse && record.address == modem }) else {

        throw DatabaseLinkRefusal.rejectsModem(device)

      }

      return .i2cs
    case .i2?:
      guard registered?.info.engine == .i2 else {

        throw DatabaseLinkRefusal.unsupportedEngine(device, .i2)

      }

      return .i2
    case .i1?:
      throw DatabaseLinkRefusal.unsupportedEngine(device, .i1)
    case nil:
      throw DatabaseLinkRefusal.unsupportedEngine(device, nil)
    }

  }

  /// A cached record of the device's as the device reports it: in use with its role's flags, free
  /// with the bit that says it was used, or the end with none.
  ///
  /// The cache keeps a record's state and role, not its flag byte, so what a device holds beyond them
  /// (the hop bits, or the role bit of a deleted record) is rebuilt as `0xE2`, `0xA2`, `0x62` or `0x22`, and a
  /// free slot's data is what the cache holds. A step never writes a free slot's old bytes, and a comparison
  /// with a record read from the device can't rely on those bytes.
  private static func response(_ record: BackupRecord, of device: InsteonAddress) -> AllLinkRecordResponse {

    let flags: AllLinkRecordFlags

    switch record.state {
    case .inUse:
      flags = .linked(isController: record.role == .controller)
    case .free:
      flags = record.role == .controller ? AllLinkRecordFlags(rawValue: 0x62) : AllLinkRecordFlags(rawValue: 0x22)
    case .end:
      flags = []
    }

    let data: [UInt8] = Array((record.data + [0x00, 0x00, 0x00]).prefix(3))
    let held = AllLinkRecord(flags: flags, group: AllLinkGroupNumber(rawValue: record.group), address: record.address, data1: data[0], data2: data[1], data3: data[2])

    return AllLinkRecordResponse(sender: device, address: record.memoryAddress ?? 0, record: held, hasIntactChecksum: true)

  }

  /// A cached record of the modem's, in use, with the flags of a record the modem made.
  private static func record(_ record: BackupRecord) -> AllLinkRecord {

    let data: [UInt8] = Array((record.data + [0x00, 0x00, 0x00]).prefix(3))

    return AllLinkRecord(
      flags: .linked(isController: record.role == .controller),
      group: AllLinkGroupNumber(rawValue: record.group),
      address: record.address,
      data1: data[0],
      data2: data[1],
      data3: data[2]
    )

  }

}

extension Array where Element == BackupRecord {

  /// Whether the records each have a slot, run strictly downward in address, and end with the one
  /// record that marks the end.
  var hasExpectedDatabaseLayout: Bool {

    let addresses: [UInt16] = compactMap(\.memoryAddress)

    guard addresses.count == count, zip(addresses, addresses.dropFirst()).allSatisfy({ (pair: (UInt16, UInt16)) -> Bool in pair.0 > pair.1 }) else {

      return false

    }

    return last?.state == .end && filter { (record: BackupRecord) -> Bool in record.state == .end }.count == 1

  }

}
