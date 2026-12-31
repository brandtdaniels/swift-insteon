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
  ///   copy it needs is missing: the first of ``refusals(_:device:from:registered:modemLinkData:)``.
  public static func plan(
    _ direction: DatabaseLinkDirection,
    device: InsteonAddress,
    from backup: NetworkBackup,
    registered: RegisteredDevice?,
    modemLinkData: ModemLinkData?
  ) throws -> DatabaseLinkPlan {

    switch review(direction, device: device, from: backup, registered: registered, modemLinkData: modemLinkData) {
    case let .planned(plan):
      return plan
    case let .refused(first, _):
      throw first
    }

  }

  /// Every reason a plan is refused that the copies and the catalog show at once, so that a person
  /// can fix them together. It takes the parameters of
  /// ``plan(_:device:from:registered:modemLinkData:)``.
  ///
  /// A reason that depends on something missing isn't guessed: room for the records, and responder
  /// data the catalog can't fill for the records the device lacks, are judged only with the modem's
  /// address and a whole copy laid out as a write assumes. A device the catalog doesn't know isn't
  /// also refused for an engine only the catalog could confirm.
  ///
  /// - Returns: The reasons, or none when the plan can be made. The first is the one
  ///   ``plan(_:device:from:registered:modemLinkData:)`` throws.
  public static func refusals(
    _ direction: DatabaseLinkDirection,
    device: InsteonAddress,
    from backup: NetworkBackup,
    registered: RegisteredDevice?,
    modemLinkData: ModemLinkData?
  ) -> [DatabaseLinkRefusal] {

    switch review(direction, device: device, from: backup, registered: registered, modemLinkData: modemLinkData) {
    case .planned:
      []
    case let .refused(first, others):
      [first] + others
    }

  }

  /// A plan, or why there's none.
  private enum Review {

    case planned(DatabaseLinkPlan)

    case refused(DatabaseLinkRefusal, others: [DatabaseLinkRefusal])

  }

  private static func review(
    _ direction: DatabaseLinkDirection,
    device: InsteonAddress,
    from backup: NetworkBackup,
    registered: RegisteredDevice?,
    modemLinkData: ModemLinkData?
  ) -> Review {

    var refusals: [DatabaseLinkRefusal] = []
    let modem: BackupModem? = backup.modem
    let modemRecords: [BackupRecord]? = modem?.allLinkDatabase

    if modemRecords == nil {

      refusals.append(.databaseNotCached(nil))

    }

    if direction == .link {

      if let registered {

        if !registered.info.isInCatalog {

          refusals.append(.notInCatalog(device))

        }

      } else {

        refusals.append(.notIdentified(device))

      }

    }

    let held: BackupDevice? = backup.devices.first(where: { (candidate: BackupDevice) -> Bool in candidate.address == device })
    // The records a plan can be made from, when the copy of the device's database gives them, and the engine it takes writes with.
    var records: [BackupRecord]?
    var engine: InsteonEngine?

    if let database = held?.allLinkDatabase {

      // A copy that stopped short may have left out the modem's record.
      if !database.isComplete {

        refusals.append(.noEndOfDatabase(device))

      }

      do throws(DatabaseLinkRefusal) {

        engine = try Self.checkedEngine(held?.engine, of: device, registered: registered, records: database.records, modem: modem?.address, needsRecordOfModem: direction == .link && database.isComplete)

      } catch {

        if !Self.followsFromIdentity(error, refusals) {

          refusals.append(error)

        }

      }

      if database.isComplete {

        if database.records.hasExpectedDatabaseLayout {

          records = database.records

        } else {

          refusals.append(.unexpectedDatabaseLayout(device))

        }

      }

    } else {

      if direction == .unlink, held?.unreadable?.reason == .rejectedModem {

        // An i2CS device that dropped the modem holds no record of it to remove, and its database can't be read.
        // The plan removes the modem's records of the device, which is all there is to remove.
        records = []
        engine = .i2cs

      } else {

        // The engine is known to be wrong without the database. One that isn't known isn't.
        if held?.engine != nil {

          do throws(DatabaseLinkRefusal) {

            _ = try Self.checkedEngine(held?.engine, of: device, registered: registered, records: [], modem: modem?.address, needsRecordOfModem: false)

          } catch {

            if !Self.followsFromIdentity(error, refusals) {

              refusals.append(error)

            }

          }

        }

        refusals.append(Self.unreadCopy(held, of: device))

      }

    }

    var legs: [HubLinkingLeg]?

    if direction == .link, let registered, registered.info.isInCatalog {

      legs = HubLinkingLeg.legs(of: registered.deviceDescription, device: device)

      if legs == nil {

        refusals.append(.noCatalogLinks(device))

      }

    }

    guard let modem, let records else {

      return Self.refused(refusals)

    }

    let reading = DeviceLinkingCoordinator.DatabaseReading(
      device: device,
      modem: modem.address,
      // A refused engine leaves what the records and the catalog lack to be judged, which no engine changes.
      identification: DeviceIdentification(device: device, engine: engine ?? .i2cs, acceptsModem: true, identity: nil),
      identity: registered?.identity,
      engine: engine ?? .i2cs,
      description: registered?.deviceDescription,
      deviceRecords: records.map { (record: BackupRecord) -> AllLinkRecordResponse in Self.response(record, of: device) },
      allModemRecords: (modemRecords ?? []).filter(\.isInUse).map(Self.record),
      modemLinkData: modemLinkData
    )

    if let legs {

      refusals += DeviceLinkingCoordinator.deviceRecordRefusals(reading: reading, legs: legs)

    }

    guard refusals.isEmpty else {

      return Self.refused(refusals)

    }

    switch direction {
    case .link:
      // With nothing refused, the device is in the catalog and has legs.
      guard let legs else {

        return .refused(.noCatalogLinks(device), others: [])

      }

      do {

        let plan: DatabaseLinkPlan = try DeviceLinkingCoordinator.linkPlan(reading: reading, legs: legs)

        if let slot = overwrittenSlot(of: plan.deviceSteps, in: records) {

          return .refused(.wouldOverwriteRecord(device, memoryAddress: slot), others: [])

        }

        return .planned(plan)

      } catch let refusal as DatabaseLinkRefusal {

        return .refused(refusal, others: [])

      } catch {

        // Only a relay state gives another error, and a plan from copies records none.
        preconditionFailure("A link plan without a relay state is refused only with a DatabaseLinkRefusal: \(error)")

      }

    case .unlink:
      return .planned(DeviceLinkingCoordinator.unlinkPlan(reading: reading, removingOrphans: false))
    }

  }

  /// Whether an engine refusal only says again that the catalog doesn't know the device: an
  /// engine that wasn't recorded, or an i2 one only the catalog could confirm.
  private static func followsFromIdentity(_ refusal: DatabaseLinkRefusal, _ refusals: [DatabaseLinkRefusal]) -> Bool {

    let unidentified: Bool = refusals.contains { (earlier: DatabaseLinkRefusal) -> Bool in

      switch earlier {
      case .notIdentified, .notInCatalog:
        true
      default:
        false
      }

    }

    guard unidentified, case let .unsupportedEngine(_, engine) = refusal else {

      return false

    }

    return engine == nil || engine == .i2

  }

  private static func refused(_ refusals: [DatabaseLinkRefusal]) -> Review {

    // Every path here has a reason: a plan without the modem's address or a usable copy was refused for it.
    .refused(refusals[0], others: Array(refusals.dropFirst()))

  }

  /// Why the copy of a device's database that holds no records can't be planned from.
  private static func unreadCopy(_ held: BackupDevice?, of device: InsteonAddress) -> DatabaseLinkRefusal {

    switch held?.unreadable?.reason {
    case .rejectedModem?:
      return .rejectsModem(device)
    case .damagedRecords?:
      // The reading that found them says how many, in words the cache keeps; a copy that doesn't has no count.
      if let count = held?.unreadable?.detail.flatMap({ (detail: String) -> Int? in Int(detail.prefix(while: \.isNumber)) }) {

        return .damagedRecords(device, count: count)

      }

      return .damagedCopy(device)
    case .incomplete?:
      return .noEndOfDatabase(device)
    default:
      return .databaseNotCached(device)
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
  /// database holds a responder record of the modem, so the device doesn't reject it, or i2 when the
  /// catalog says so.
  private static func checkedEngine(
    _ engine: BackupEngine?,
    of device: InsteonAddress,
    registered: RegisteredDevice?,
    records: [BackupRecord],
    modem: InsteonAddress?,
    needsRecordOfModem: Bool
  ) throws(DatabaseLinkRefusal) -> InsteonEngine {

    switch engine {
    case .i2cs?:
      // An i2CS device takes a modem's commands only through its responder record of it, so without one
      // nothing can be written to it.
      guard !needsRecordOfModem || modem.map(records.holdsResponderRecord(of:)) != false else {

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

extension [BackupRecord] {

  /// Whether a device's records hold a responder record naming the modem, without which an i2CS
  /// device rejects it.
  func holdsResponderRecord(of modem: InsteonAddress) -> Bool {

    contains { (record: BackupRecord) -> Bool in record.isInUse && record.role == .responder && record.address == modem }

  }

}
