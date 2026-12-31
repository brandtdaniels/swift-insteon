import InsteonDeviceCatalog
import InsteonLinking
import InsteonModem
import InsteonProtocol

// Linking and unlinking a device by writing ALL-Link database records directly.
extension DeviceLinkingCoordinator {

  // MARK: - Planning

  /// Plans the writes that link a device to the modem by writing both ALL-Link databases
  /// directly, as the Insteon device catalog's links between the device and a Hub say, and
  /// writes nothing.
  ///
  /// The device is asked for its engine and identity, then its database and the modem's are
  /// read from the devices, never from a copy the network holds. For each of the catalog's
  /// links, the plan adds whichever of its two records is missing: the responder's first, then
  /// the controller's, as `Linker` writes them. A record already there stays as it is, data
  /// and all. The device's records go into its first slots not in use, then into the slot of
  /// the record that marks the end of its database, with a new end written into the slot below
  /// first, so the database always has an end. No record in use is overwritten.
  ///
  /// A record the device keeps as a responder holds the data bytes the catalog gives for its
  /// group: a fixed value, the device's own group for a byte that holds it, full on (`0xFF`)
  /// for an on-level, and `0x1C` (0.5 s) for a ramp rate. A controller record holds the
  /// catalog's fixed values and `0x00` otherwise, as do the modem's records.
  ///
  /// With a `relayState`, a device whose main group is a relay gets the state as Data 1 of its
  /// responder records for a relay group: `0xFF` for on and `0x00` for off. The relay's type
  /// must say how it holds a state; the flags the catalog names for that are read with Get
  /// Operating Flags, and the plan's ``DatabaseLinkPlan/relayHolding`` says which are on,
  /// since a relay keeps the state only while none that keeps it from holding one is, and
  /// ignores it while a set that makes every On and Off pulse it is. The relay isn't sent a
  /// command and no flag is written. A responder record already in place with the other state
  /// is refused, since the plan leaves records in place as they are.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - relayState: The state a relay records, or `nil` for the catalog's data bytes alone.
  ///     Defaults to `nil`.
  /// - Returns: The plan, which ``DeviceLinkingCoordinator/apply(_:)`` carries out.
  /// - Throws: ``DatabaseLinkRefusal`` when the device can't be linked this way, or
  ///   ``DatabaseLinkRefusals`` when there's more than one reason,
  ///   ``RelayStateLinkingError`` when it can't record the relay state, the catalog doesn't
  ///   say how the relay holds one, or its flags can't be read, the modem's errors, such
  ///   as `ModemError.deviceTimedOut` when the device doesn't answer, and `CancellationError`
  ///   if the task is canceled.
  public func planDatabaseLink(_ device: InsteonAddress, relayState: RelayState? = nil) async throws -> DatabaseLinkPlan {

    try await inTurn(changing: nil) { () async throws -> DatabaseLinkPlan in

      let read: PlanRead = try await readForPlan(device)
      // A description without a profile is the catalog not knowing the identity.
      let description: DeviceDescription? = read.description?.profile == nil ? nil : read.description
      var refusals: [DatabaseLinkRefusal] = []

      // A device that rejects the modem isn't asked for its identity, so none isn't a reason of its own.
      if description == nil, !read.refusals.contains(.rejectsModem(device)) {

        refusals.append(read.identification.identity == nil ? .notIdentified(device) : .notInCatalog(device))

      }

      // Only the catalog could confirm an i2 engine, so one it doesn't know isn't also refused for it.
      refusals += read.refusals.filter { (refusal: DatabaseLinkRefusal) -> Bool in description != nil || refusal != .unsupportedEngine(device, .i2) }

      var legs: [HubLinkingLeg]?

      if let description {

        if refusals.isEmpty, relayState != nil, description.mainGroupType?.recordsSwitchedState != true {

          throw RelayStateLinkingError.notARelay(device, product: DeviceControlModel.product(of: description))

        }

        // A relay the catalog doesn't say how it holds a state is refused before its flags are
        // read.
        if refusals.isEmpty, relayState != nil, description.mainGroupType?.stateHolding == nil {

          throw RelayStateLinkingError.stateHoldingNotDescribed(device, product: DeviceControlModel.product(of: description))

        }

        legs = HubLinkingLeg.legs(of: description, device: device)

        if legs == nil {

          refusals.append(.noCatalogLinks(device))

        }

      }

      if let reading = read.reading, let legs {

        refusals += Self.deviceRecordRefusals(reading: reading, legs: legs)

      }

      if let first = refusals.first {

        throw DatabaseLinkRefusals.error(first, Array(refusals.dropFirst()))

      }

      // With nothing refused, the databases were read and the catalog gives the legs.
      guard let description, let reading = read.reading, let legs else {

        preconditionFailure("A link plan without a reading or legs has a refusal.")

      }

      var plan: DatabaseLinkPlan = try Self.linkPlan(reading: reading, legs: legs, relayState: relayState)

      if relayState != nil {

        plan.relayHolding = try await readStateHolding(description, of: network.device(device)).holding

      }

      return plan

    }

  }

  /// Plans the writes that remove every link between a device and the modem by writing both
  /// ALL-Link databases directly, and writes nothing.
  ///
  /// The device is asked for its engine and identity, then its database and the modem's are
  /// read from the devices. The plan clears the in-use bit of each of the device's records
  /// that names the modem, in its slot, and deletes each of the modem's records that names the
  /// device. With `removingOrphans`, it first also clears each of the device's records that
  /// names a device the modem has no record of; the plan lists them either way. No other
  /// record is written, and no database is compacted.
  ///
  /// The modem's records go first, then the device's controller records of the modem, then its
  /// responder records, so the device keeps a responder record of the modem, which an i2CS
  /// device needs to accept a write, until its last one. An i2CS device rejects the modem once
  /// its last responder record of the modem is removed, so that write can't be read back.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - removingOrphans: Whether to also remove the device's records that name a device the
  ///     modem doesn't know. Defaults to `false`.
  /// - Returns: The plan, which ``DeviceLinkingCoordinator/apply(_:)`` carries out.
  /// - Throws: ``DatabaseLinkRefusal`` when the device can't be unlinked this way, or
  ///   ``DatabaseLinkRefusals`` when there's more than one reason, the modem's
  ///   errors, and `CancellationError` if the task is canceled.
  public func planDatabaseUnlink(_ device: InsteonAddress, removingOrphans: Bool = false) async throws -> DatabaseLinkPlan {

    try await inTurn(changing: nil) { () async throws -> DatabaseLinkPlan in

      let read: PlanRead = try await readForPlan(device)

      if let first = read.refusals.first {

        throw DatabaseLinkRefusals.error(first, Array(read.refusals.dropFirst()))

      }

      guard let reading = read.reading else {

        preconditionFailure("The databases are read unless something refused the plan.")

      }

      return Self.unlinkPlan(reading: reading, removingOrphans: removingOrphans)

    }

  }

  /// What a plan is made from: the device's identification, what the catalog says about it,
  /// and both databases, read fresh.
  struct DatabaseReading {

    var device: InsteonAddress

    var modem: InsteonAddress

    var identification: DeviceIdentification

    /// The identity the device reported, which a record the modem keeps for it can hold bytes of.
    var identity: ReportedIdentity?

    var engine: InsteonEngine

    var description: DeviceDescription?

    var deviceRecords: [AllLinkRecordResponse]

    /// Every record in use in the modem's database.
    var allModemRecords: [AllLinkRecord]

    /// What the modem's own records hold, from the catalog's profile of the modem, if any.
    var modemLinkData: ModemLinkData?

    /// The modem's records in use that name the device.
    var modemRecords: [AllLinkRecord] {

      allModemRecords.filter { (record: AllLinkRecord) -> Bool in record.address == device }

    }

  }

  /// What reading a device for a plan gave.
  struct PlanRead {

    var identification: DeviceIdentification

    /// What the catalog says about the identity the device reported to this request.
    var description: DeviceDescription?

    /// Why the device's engine or database refuses a plan.
    var refusals: [DatabaseLinkRefusal] = []

    /// Both databases, when nothing above refused.
    var reading: DatabaseReading?

  }

  /// Identifies a device, checks that its engine takes database writes, and reads both
  /// databases. A device whose engine is refused isn't asked for its database.
  func readForPlan(_ device: InsteonAddress) async throws -> PlanRead {

    let identification: DeviceIdentification = try await network.identify(device)
    var read = PlanRead(identification: identification)

    // Only the identity the device reported to this request counts.
    if identification.identity != nil {

      read.description = await network.registry.device(device)?.deviceDescription

    }

    let engine: InsteonEngine

    do {

      engine = try Self.checkedEngine(identification, description: read.description)

    } catch let refusal as DatabaseLinkRefusal {

      read.refusals = [refusal]

      return read

    }

    // The copy the network holds may be old, so both databases are read from the devices.
    await network.cache.invalidate(device)

    let records: [AllLinkRecordResponse] = try await network.modem.readAllLinkDatabase(of: device, timeout: Modem.defaultExtendedRequestTimeout)

    read.refusals = Self.unreadableRefusals(records, of: device, engine: engine)

    guard read.refusals.isEmpty else {

      return read

    }

    let modemInfo: ModemInfo = try await network.modemInfo()
    let modemRecords: [AllLinkRecord] = try await network.modem.allLinkRecords().filter { (record: AllLinkRecord) -> Bool in record.flags.contains(.inUse) }
    let modemProfile: DeviceProfile? = await network.registry.catalog?.profile(
      category: modemInfo.category,
      subcategory: modemInfo.subcategory,
      firmwareVersion: modemInfo.firmwareVersion
    )

    read.reading = DatabaseReading(
      device: device,
      modem: modemInfo.address,
      identification: identification,
      identity: identification.identity.map(ReportedIdentity.init),
      engine: engine,
      description: read.description,
      deviceRecords: records,
      allModemRecords: modemRecords,
      modemLinkData: modemProfile?.modemLinkData
    )

    return read

  }

  /// The device's engine, when it takes database writes: i2CS from a modem it accepts, or i2
  /// when the catalog says the device runs i2.
  static func checkedEngine(_ identification: DeviceIdentification, description: DeviceDescription?) throws -> InsteonEngine {

    switch identification.engine {
    case .i2cs:
      guard identification.acceptsModem else {

        throw DatabaseLinkRefusal.rejectsModem(identification.device)

      }

      return .i2cs
    case .i2:
      guard description?.engine == .i2 else {

        throw DatabaseLinkRefusal.unsupportedEngine(identification.device, .i2)

      }

      return .i2
    case .i1, nil:
      throw DatabaseLinkRefusal.unsupportedEngine(identification.device, identification.engine)
    }

  }

  /// Checks that a device's database read whole: ending with its end record, which isn't in
  /// use, and, for an i2CS device, every record's checksum intact.
  static func checkReadable(_ records: [AllLinkRecordResponse], of device: InsteonAddress, engine: InsteonEngine) throws {

    if let refusal = unreadableRefusals(records, of: device, engine: engine).first {

      throw refusal

    }

  }

  /// Each way a device's database didn't read whole.
  static func unreadableRefusals(_ records: [AllLinkRecordResponse], of device: InsteonAddress, engine: InsteonEngine) -> [DatabaseLinkRefusal] {

    var refusals: [DatabaseLinkRefusal] = []

    if engine.has(.requiresChecksum) {

      let damaged: Int = records.filter { (record: AllLinkRecordResponse) -> Bool in !record.hasIntactChecksum }.count

      if damaged > 0 {

        refusals.append(.damagedRecords(device, count: damaged))

      }

    }

    // A last record that's marked in use isn't an end to write over.
    if records.last.map({ (last: AllLinkRecordResponse) -> Bool in last.isEndOfDatabase && !last.record.flags.contains(.inUse) }) != true {

      refusals.append(.noEndOfDatabase(device))

    }

    return refusals

  }

  /// One record a link needs, and who holds it.
  struct NeededRecord: Hashable {

    var isModems: Bool

    var isController: Bool

    var group: AllLinkGroupNumber

    /// The device's group, whose type gives a device's responder record its data.
    var deviceGroup: AllLinkGroupNumber

  }

  /// The records the legs need, each once, in the order `Linker` writes them.
  static func neededRecords(_ legs: [HubLinkingLeg]) -> [NeededRecord] {

    var needed: [NeededRecord] = []

    for leg in legs {

      // The responder's record goes first, as `Linker` writes them.
      switch leg.modemRole {
      case .controller:
        needed.append(NeededRecord(isModems: false, isController: false, group: leg.modemGroup, deviceGroup: leg.deviceGroup))
        needed.append(NeededRecord(isModems: true, isController: true, group: leg.modemGroup, deviceGroup: leg.deviceGroup))
      case .responder:
        needed.append(NeededRecord(isModems: true, isController: false, group: leg.deviceGroup, deviceGroup: leg.deviceGroup))
        needed.append(NeededRecord(isModems: false, isController: true, group: leg.deviceGroup, deviceGroup: leg.deviceGroup))
      }

    }

    // Two legs may need the same record; it's written once.
    var seen: Set<NeededRecord> = []

    return needed.filter { (record: NeededRecord) -> Bool in seen.insert(record).inserted }

  }

  /// The device's record in use that is the one needed, if it holds it.
  static func deviceRecord(matching record: NeededRecord, in reading: DatabaseReading) -> AllLinkRecordResponse? {

    reading.deviceRecords.first(where: { (stored: AllLinkRecordResponse) -> Bool in

      stored.record.flags.contains(.inUse) && stored.record.address == reading.modem && stored.record.flags.contains(.controller) == record.isController && stored.record.group == record.group

    })

  }

  /// Why the device's database can't take `adding` more records, if it can't: its slots not in
  /// use, then one more for each slot the end can move down.
  static func roomRefusal(_ reading: DatabaseReading, adding: Int) -> DatabaseLinkRefusal? {

    let end: UInt16 = reading.deviceRecords.last?.address ?? DeviceDatabaseLayout.firstRecordAddress
    let available: Int = reading.deviceRecords.filter(\.isReusable).count + DeviceDatabaseLayout.recordCount(below: end)

    return adding <= available ? nil : .databaseFull(reading.device, needed: adding, available: available)

  }

  /// Every reason the records a link adds to the device can't be written: no room for them, and
  /// responder data the catalog can't fill.
  static func deviceRecordRefusals(reading: DatabaseReading, legs: [HubLinkingLeg]) -> [DatabaseLinkRefusal] {

    let missing: [NeededRecord] = neededRecords(legs).filter { (record: NeededRecord) -> Bool in !record.isModems && deviceRecord(matching: record, in: reading) == nil }
    var refusals: [DatabaseLinkRefusal] = []

    if let refusal = roomRefusal(reading, adding: missing.count) {

      refusals.append(refusal)

    }

    for record in missing where !record.isController {

      for refusal in responderDataRefusals(reading.description, device: reading.device, deviceGroup: record.deviceGroup) where !refusals.contains(refusal) {

        refusals.append(refusal)

      }

    }

    return refusals

  }

  /// The plan that adds the records the catalog's legs need and the databases lack, with a
  /// relay state, if one is given, as Data 1 of the device's responder records for a relay
  /// group.
  static func linkPlan(reading: DatabaseReading, legs: [HubLinkingLeg], relayState: RelayState? = nil) throws -> DatabaseLinkPlan {

    let device: InsteonAddress = reading.device
    let modem: InsteonAddress = reading.modem
    var missing: [NeededRecord] = []
    var inPlace: [LinkRecord] = []

    for record in neededRecords(legs) {

      if record.isModems {

        if let existing = reading.modemRecords.first(where: { (stored: AllLinkRecord) -> Bool in stored.flags.contains(.controller) == record.isController && stored.group == record.group }) {

          inPlace.append(LinkRecord(existing))

        } else {

          missing.append(record)

        }

      } else if let existing = deviceRecord(matching: record, in: reading) {

        // A record in place stays as it is, so one with the other state can't be planned past.
        if let relayState, !record.isController, recordsRelayState(reading.description, deviceGroup: record.deviceGroup), existing.record.data1 != relayState.data1 {

          throw RelayStateLinkingError.recordInPlace(device, group: record.group, data1: existing.record.data1)

        }

        inPlace.append(LinkRecord(existing))

      } else {

        missing.append(record)

      }

    }

    let deviceAdds: Int = missing.filter { (record: NeededRecord) -> Bool in !record.isModems }.count
    var free: [UInt16] = reading.deviceRecords.filter(\.isReusable).map(\.address)
    var end: UInt16 = reading.deviceRecords.last?.address ?? DeviceDatabaseLayout.firstRecordAddress

    if let refusal = roomRefusal(reading, adding: deviceAdds) {

      throw refusal

    }

    var steps: [DatabaseLinkStep] = []

    for record in missing {

      if record.isModems {

        let data: [UInt8] = modemData(reading.modemLinkData, isController: record.isController, identity: reading.identity)
        let written = AllLinkRecord(
          flags: .linked(isController: record.isController),
          group: record.group,
          address: device,
          data1: data[0],
          data2: data[1],
          data3: data[2]
        )

        steps.append(DatabaseLinkStep(kind: .addModemRecord, written: written, memoryAddress: nil))

        continue

      }

      var data: [UInt8] = record.isController
        ? controllerData(reading.description, group: record.deviceGroup)
        : try responderData(reading.description, device: device, deviceGroup: record.deviceGroup)

      if let relayState, !record.isController, recordsRelayState(reading.description, deviceGroup: record.deviceGroup) {

        data[0] = relayState.data1

      }
      let written = AllLinkRecord(
        flags: .linked(isController: record.isController),
        group: record.group,
        address: modem,
        data1: data[0],
        data2: data[1],
        data3: data[2]
      )

      if !free.isEmpty {

        steps.append(DatabaseLinkStep(kind: .addDeviceRecord, written: written, memoryAddress: free.removeFirst()))

      } else {

        // The slot below the end becomes the new end before the end's slot is written, so the
        // database always has an end, even if the second write fails.
        guard let newEnd: UInt16 = DeviceDatabaseLayout.address(below: end) else {

          preconditionFailure("The room below the end is counted before any step is planned.")

        }

        steps.append(DatabaseLinkStep(kind: .markEndOfDatabase, written: .endOfDatabase, memoryAddress: newEnd))
        steps.append(DatabaseLinkStep(kind: .addDeviceRecord, written: written, memoryAddress: end))
        end = newEnd

      }

    }

    return DatabaseLinkPlan(
      device: device,
      modem: modem,
      direction: .link,
      info: reading.description.map { (description: DeviceDescription) -> DeviceInfo in DeviceInfo(description) },
      engine: reading.engine,
      steps: steps,
      linksInPlace: inPlace,
      orphans: [],
      deviceRecords: reading.deviceRecords,
      modemRecords: reading.modemRecords,
      allModemRecords: reading.allModemRecords,
      relayState: relayState
    )

  }

  /// Whether a device's responder record for a link in which `deviceGroup` is its group holds
  /// a relay's state as Data 1: when the catalog gives the group a type that records its
  /// switched state, as `GroupType.recordsSwitchedState` says. A group without a type isn't
  /// taken for the main group, so its Data 1 is left as the catalog says.
  static func recordsRelayState(_ description: DeviceDescription?, deviceGroup: AllLinkGroupNumber) -> Bool {

    description?.groupType(forGroup: deviceGroup)?.recordsSwitchedState == true

  }

  /// The data bytes of a record the modem keeps for the device, from the catalog's profile of
  /// the modem: a fixed value, or a byte of the identity the device reported. A byte the
  /// catalog doesn't give, or one of an identity the device didn't report, is `0x00`.
  static func modemData(_ linkData: ModemLinkData?, isController: Bool, identity: ReportedIdentity?) -> [UInt8] {

    var data: [UInt8] = [0x00, 0x00, 0x00]
    let bytes: [ModemLinkDataByte] = (isController ? linkData?.controller : linkData?.responder) ?? []

    for byte in bytes where (1...3).contains(byte.position) {

      if let value = byte.value {

        data[byte.position - 1] = value

      } else if let identity, byte.identity == .category {

        data[byte.position - 1] = identity.category.rawValue

      } else if let identity, byte.identity == .subcategory {

        data[byte.position - 1] = identity.subcategory.rawValue

      } else if let identity, byte.identity == .firmware, let firmware = identity.firmwareVersion {

        data[byte.position - 1] = firmware.rawValue

      }

    }

    return data

  }

  /// The groups the modem controls with the device in them, other than the group of its own
  /// link. A group the catalog links a Hub through is that link while no other device is in it.
  private static func scenesLeft(by reading: DatabaseReading) -> [UInt8] {

    let legs: [HubLinkingLeg] = HubLinkingLeg.legs(of: reading.description, device: reading.device) ?? []
    let linkGroups = Set(legs.filter { $0.modemRole == .controller }.map(\.modemGroup.rawValue))
    let controlled: [AllLinkRecord] = reading.allModemRecords.filter { $0.flags.contains(.controller) }
    // The device's half of a scene counts too, where the modem lost its record of the device.
    let held: [AllLinkRecord] = reading.deviceRecords.map(\.record).filter { $0.flags.contains(.inUse) && !$0.flags.contains(.controller) }
    let followed: [UInt8] = held.filter { $0.address == reading.modem }.map(\.group.rawValue)
    let controlledGroups = Set(controlled.map(\.group.rawValue))
    let named: [UInt8] = controlled.filter { $0.address == reading.device }.map(\.group.rawValue)
    let groups = Set(named).union(followed.filter(controlledGroups.contains))

    return groups.filter { (group: UInt8) -> Bool in

      guard (1...254).contains(group) else { return false }

      return !linkGroups.contains(group) || controlled.contains { $0.group.rawValue == group && $0.address != reading.device }

    }.sorted()

  }

  /// The plan that removes every record of a link between the device and the modem, and the
  /// orphans when asked.
  static func unlinkPlan(reading: DatabaseReading, removingOrphans: Bool) -> DatabaseLinkPlan {

    let device: InsteonAddress = reading.device
    let modem: InsteonAddress = reading.modem
    let known: Set<InsteonAddress> = Set(reading.allModemRecords.map(\.address)).union([modem])
    var orphans: [DatabaseLinkStep] = []
    var modemLinks: [DatabaseLinkStep] = []
    var deviceControllerLinks: [DatabaseLinkStep] = []
    var deviceResponderLinks: [DatabaseLinkStep] = []

    for response in reading.deviceRecords where response.record.flags.contains(.inUse) {

      var cleared: AllLinkRecord = response.record
      cleared.flags.remove(.inUse)

      if response.record.address == modem {

        let step = DatabaseLinkStep(kind: .removeDeviceRecord, written: cleared, memoryAddress: response.address)

        if response.record.flags.contains(.controller) {

          deviceControllerLinks.append(step)

        } else {

          deviceResponderLinks.append(step)

        }

      } else if !known.contains(response.record.address) {

        orphans.append(DatabaseLinkStep(kind: .removeOrphanRecord, written: cleared, memoryAddress: response.address))

      }

    }

    for record in reading.modemRecords {

      var deleted: AllLinkRecord = record
      deleted.flags.remove(.inUse)

      modemLinks.append(DatabaseLinkStep(kind: .removeModemRecord, written: deleted, memoryAddress: nil))

    }

    // An i2CS device rejects a modem it holds no responder record of, even one it controls, so
    // its responder records go last and it accepts each write before the final one.
    let steps: [DatabaseLinkStep] = (removingOrphans ? orphans : []) + modemLinks + deviceControllerLinks + deviceResponderLinks

    var plan = DatabaseLinkPlan(
      device: device,
      modem: modem,
      direction: .unlink,
      info: reading.description.map { (description: DeviceDescription) -> DeviceInfo in DeviceInfo(description) },
      engine: reading.engine,
      steps: steps,
      linksInPlace: [],
      orphans: orphans.map(\.record).map { (record: LinkRecord) -> LinkRecord in

        // The orphan as it is, in use.
        var inUse: LinkRecord = record
        inUse.isInUse = true

        return inUse

      },
      deviceRecords: reading.deviceRecords,
      modemRecords: reading.modemRecords,
      allModemRecords: reading.allModemRecords
    )
    plan.scenes = scenesLeft(by: reading)

    return plan

  }

  /// The data bytes of a responder record the device keeps for a link in which `deviceGroup`
  /// is its group.
  static func responderData(_ description: DeviceDescription?, device: InsteonAddress, deviceGroup: AllLinkGroupNumber) throws -> [UInt8] {

    if let refusal = responderDataRefusals(description, device: device, deviceGroup: deviceGroup).first {

      throw refusal

    }

    var data: [UInt8] = [0x00, 0x00, 0x00]

    for byte in responderBytes(description, deviceGroup: deviceGroup) {

      data[byte.position - 1] = responderValue(byte, deviceGroup: deviceGroup) ?? 0x00

    }

    return data

  }

  /// Why the data of a responder record for `deviceGroup` can't be filled: the catalog doesn't
  /// describe it, or gives no value for some of its bytes.
  static func responderDataRefusals(_ description: DeviceDescription?, device: InsteonAddress, deviceGroup: AllLinkGroupNumber) -> [DatabaseLinkRefusal] {

    let type: GroupType? = description?.groupType(forGroup: deviceGroup) ?? description?.mainGroupType

    guard type?.linkData.responder.isEmpty == false else {

      return [.undescribedLinkData(device, group: deviceGroup)]

    }

    return responderBytes(description, deviceGroup: deviceGroup)
      .filter { (byte: LinkDataByte) -> Bool in responderValue(byte, deviceGroup: deviceGroup) == nil }
      .map { (byte: LinkDataByte) -> DatabaseLinkRefusal in .unknownLinkDataByte(device, name: byte.name.rawValue) }

  }

  private static func responderBytes(_ description: DeviceDescription?, deviceGroup: AllLinkGroupNumber) -> [LinkDataByte] {

    let type: GroupType? = description?.groupType(forGroup: deviceGroup) ?? description?.mainGroupType

    return (type?.linkData.responder ?? []).filter { (byte: LinkDataByte) -> Bool in (1...3).contains(byte.position) }

  }

  private static func responderValue(_ byte: LinkDataByte, deviceGroup: AllLinkGroupNumber) -> UInt8? {

    if let value = byte.value {

      value

    } else if byte.isPerGroup {

      deviceGroup.rawValue

    } else {

      byte.defaultValue

    }

  }

  /// The data bytes of a controller record the device keeps for one of its groups: the
  /// catalog's fixed values, the group for a byte that holds it, and `0x00` otherwise.
  static func controllerData(_ description: DeviceDescription?, group: AllLinkGroupNumber) -> [UInt8] {

    var data: [UInt8] = [0x00, 0x00, 0x00]

    guard let type = description?.groupType(forGroup: group) ?? description?.mainGroupType else {

      return data

    }

    for byte in type.linkData.controller where (1...3).contains(byte.position) {

      if let value = byte.value {

        data[byte.position - 1] = value

      } else if byte.isPerGroup {

        data[byte.position - 1] = group.rawValue

      }

    }

    return data

  }

  // MARK: - Applying

  /// Carries out a plan from ``DeviceLinkingCoordinator/planDatabaseLink(_:relayState:)`` or
  /// ``DeviceLinkingCoordinator/planDatabaseUnlink(_:removingOrphans:)``, or a plan made from the
  /// databases a service holds (``DatabaseLinkPlanner``).
  ///
  /// A step on the device's database must have a slot of it, and a step on the modem's none, as the
  /// planners make them; a plan that doesn't fit is refused before anything is sent.
  ///
  /// Both databases are then read again from the devices, never from a copy the network holds, and
  /// nothing is written unless both are as the plan read them. Records are compared by the link they
  /// hold, its role, group, other device and data bytes, and not by the flag bits a copy of a database
  /// can't know, such as the hop counts. Each step is then made in order and read back. Before every write
  /// to the device the slot is read again, whether or not it was in the database read before the steps (a
  /// slot below the end of the database, where a new end is written, is one that wasn't), and the record
  /// is written only if the slot holds what the plan assumed; otherwise the steps stop. A device's record
  /// is written with Read/Write ALL-Link Database (`0x2F`) and read back from its slot; a modem's record is
  /// added or deleted with Manage ALL-Link Record (`0x6F`) and the modem's records for the device in the
  /// group are read back. A step that reads back differently is made once more, and only then; when it
  /// still reads back differently, or the device or modem doesn't answer or rejects it, the steps after it
  /// aren't made. Nothing is rolled back. Last, both databases are read again and compared with what the
  /// steps that were made should have left; that reading runs to its end even when the request is
  /// canceled, and what it gathered is kept when a read fails.
  ///
  /// Nothing else is sent: no operating flag is read or written, and no device is put into linking mode.
  /// Afterward, when any step was tried, the network forgets its copies of the device's and the modem's
  /// databases, so they're read again when next needed. ``apply(_:consent:)->DatabaseLinkResult`` also reads them again at once, and says
  /// whether it could (``DatabaseLinkResult/cacheReload``).
  ///
  /// - Parameter plan: The plan.
  /// - Returns: Each step's outcome and what reading both databases again found.
  /// - Throws: ``DatabaseLinkRefusal`` when the plan doesn't fit the databases it names
  ///   (``DatabaseLinkRefusal/unexpectedDatabaseLayout(_:)``) or a database changed, doesn't read whole, or a slot
  ///   the first step writes changed, each before anything is written. The modem's error, a device's timeout or
  ///   rejection, or `CancellationError` when a read fails or the request is canceled before the first step is
  ///   tried: nothing was written. ``DatabaseLinkInterrupted`` when steps were tried and then stop for anything
  ///   but a step's own failure: the modem's error, a slot that changed (``DatabaseLinkSlotChanged``), a device
  ///   that didn't answer the read of the slot of a later step, or `CancellationError`. It carries the outcome of
  ///   each step, and what reading the databases again found; `CancellationError` also when the request is canceled during
  ///   that reading after every step was made. Any other read that fails then doesn't throw: the result is unverified. A step's own timeouts and rejections of a write
  ///   or its read back don't throw; the step's outcome says so.
  public func apply(_ plan: DatabaseLinkPlan) async throws -> DatabaseLinkResult {

    try await apply(plan, reloadingCache: false)

  }

  /// Carries out a plan as ``apply(_:)`` does and, when asked, reads the databases it changed into the network's cache.
  ///
  /// - Parameters:
  ///   - plan: The plan.
  ///   - reloadingCache: Whether the databases the steps changed are read again into the network's cache, as a service
  ///     that holds the cache for its clients needs. A command that ends with the plan has no use for the copy.
  func apply(_ plan: DatabaseLinkPlan, reloadingCache: Bool) async throws -> DatabaseLinkResult {

    try Self.checkLayout(of: plan)

    // The network's copies are forgotten and read again inside the turn, so no other link or unlink runs beside
    // the reading. Reading takes no turn of its own, so it can't wait on this one.
    return try await inTurn(changing: nil) { () async throws -> DatabaseLinkResult in

      do {

        return await self.finish(try await self.applyAfterChecks(plan), reloadingCache: reloadingCache)

      } catch let interrupted as DatabaseLinkInterrupted {

        throw DatabaseLinkInterrupted(result: await self.finish(interrupted.result, reloadingCache: reloadingCache), cause: interrupted.cause)

      }

    }

  }

  /// Refuses a plan whose steps don't fit the databases they name: a step on the device's database has a slot of
  /// it, and a step on the modem's has none. Anything else was changed after the plan was made, and is never sent
  /// as the other kind of write.
  static func checkLayout(of plan: DatabaseLinkPlan) throws {

    guard plan.steps.allSatisfy({ (step: DatabaseLinkStep) -> Bool in step.isDeviceStep == (step.record.memoryAddress != nil) }) else {

      throw DatabaseLinkRefusal.unexpectedDatabaseLayout(plan.device)

    }

  }

  /// What the databases held before the first step, as the plan compares them.
  private enum Preflight {

    /// The step may be made. A modem's step carries the records it read for the device in the group.
    case ready(modemBefore: [AllLinkRecord]?)

    /// The slot holds something other than the plan assumed.
    case changed

    /// The read failed.
    case failed(any Error)

  }

  /// Reads what a step is about to write over: a device's slot, or the modem's records for the device in the group.
  private func preflight(_ step: DatabaseLinkStep, plan: DatabaseLinkPlan, slots: [UInt16: AllLinkRecord]) async -> Preflight {

    do {

      guard step.isDeviceStep, let address = step.record.memoryAddress else {

        return .ready(modemBefore: try await network.modem.allLinkRecords(group: step.written.group, device: plan.device))

      }

      let read: AllLinkRecordResponse = try await readRecord(at: address, of: plan.device, engine: plan.engine)

      // A slot the plan read must hold what it was read or written as. One it didn't read, below the end of the
      // database, must hold no record in use.
      if let expected = slots[address] {

        return Self.holds(read, expected, at: address) ? .ready(modemBefore: nil) : .changed

      }

      return read.record.flags.contains(.inUse) ? .changed : .ready(modemBefore: nil)

    } catch {

      return .failed(error)

    }

  }

  private func applyAfterChecks(_ plan: DatabaseLinkPlan) async throws -> DatabaseLinkResult {

    let device: InsteonAddress = plan.device
    let modem: any LinkingModem = network.modem

    // A plan with no device records and no device step has nothing of the device to compare or write: it was made for a
    // device that rejects the modem, so only the modem's records are removed. The device isn't asked, since it would
    // reject the read and that is no reason to leave the modem's records in place.
    let hasDeviceBasis: Bool = !plan.deviceRecords.isEmpty || !plan.deviceSteps.isEmpty
    var isDevicePlanned: Bool = true

    // Nothing is written unless both databases are as the plan read them.
    if hasDeviceBasis {

      let records: [AllLinkRecordResponse] = try await modem.readAllLinkDatabase(of: device, timeout: Modem.defaultExtendedRequestTimeout)

      do {

        try Self.checkReadable(records, of: device, engine: plan.engine)

      } catch {

        await network.forgetStaleCopies(ofDevice: device, isModemStale: true)

        throw error

      }

      isDevicePlanned = Self.isPlanned(records, plan.deviceRecords)

    }

    let modemAddress: InsteonAddress = try await network.modemInfo().address
    let modemRecords: [AllLinkRecord] = try await modem.allLinkRecords().filter { (record: AllLinkRecord) -> Bool in record.flags.contains(.inUse) }

    let isModemPlanned: Bool = modemAddress == plan.modem && Self.isPlanned(modemRecords, plan.allModemRecords)

    guard isDevicePlanned, isModemPlanned else {

      // Only what differs is forgotten, so a plan made again from the copies isn't this plan.
      await network.forgetStaleCopies(ofDevice: isDevicePlanned ? nil : device, isModemStale: !isModemPlanned)

      throw DatabaseLinkRefusal.changedSincePlanned(device)

    }

    var results: [DatabaseLinkResult.StepResult] = []
    var isStopped: Bool = false
    var interruption: (any Error)?
    // A stop before any step was tried: nothing was written, so it is thrown as it is.
    var beforeWriting: (any Error)?
    // What each slot of the device's database holds, as read and as written since.
    var slots: [UInt16: AllLinkRecord] = Self.slots(of: plan.deviceRecords)
    let lastDeviceLinkIndex: Int? = plan.steps.lastIndex { (step: DatabaseLinkStep) -> Bool in step.kind == .removeDeviceRecord }

    for (index, step) in plan.steps.enumerated() {

      // A request canceled between two steps makes no step after it.
      if !isStopped, Task.isCancelled {

        interruption = CancellationError()
        isStopped = true

      }

      guard !isStopped else {

        results.append(DatabaseLinkResult.StepResult(step: step, outcome: .notReached))

        continue

      }

      // Every write is preceded by a read of what it writes over.
      let modemBefore: [AllLinkRecord]?

      switch await preflight(step, plan: plan, slots: slots) {
      case let .ready(before):

        modemBefore = before

      case .changed:

        // Something else wrote the slot since it was read, so it isn't written over. Before the first step that is a
        // plan gone stale with nothing written; after one, steps stay written and the cause says how many.
        if results.isEmpty {

          beforeWriting = DatabaseLinkRefusal.changedSincePlanned(device)

        } else {

          results.append(DatabaseLinkResult.StepResult(step: step, outcome: .notReached))
          interruption = DatabaseLinkSlotChanged(device: device, made: results.filter { (result: DatabaseLinkResult.StepResult) -> Bool in result.outcome.isDone }.count, total: plan.steps.count)

        }

        isStopped = true

        continue

      case let .failed(error):

        // Only a read was sent, so the step was not reached.
        if results.isEmpty {

          beforeWriting = error

        } else {

          results.append(DatabaseLinkResult.StepResult(step: step, outcome: .notReached))
          interruption = error

        }

        isStopped = true

        continue

      }

      do {

        let outcome: DatabaseLinkStepOutcome

        if step.isDeviceStep, let address = step.record.memoryAddress {

          // An i2CS device rejects the modem once its last responder record of the modem is gone.
          let mayBecomeUnreadable: Bool = plan.engine.has(.rejectsUnlinkedModem) && index == lastDeviceLinkIndex

          outcome = try await writeDeviceRecord(step, of: device, engine: plan.engine, mayBecomeUnreadable: mayBecomeUnreadable)

          if outcome.isDone {

            slots[address] = step.written

          }

        } else {

          outcome = try await writeModemRecord(step, of: device, before: modemBefore)

        }

        results.append(DatabaseLinkResult.StepResult(step: step, outcome: outcome))
        isStopped = !outcome.isDone

      } catch {

        // It isn't known whether the step took; the steps after it aren't made.
        results.append(DatabaseLinkResult.StepResult(step: step, outcome: .unanswered))
        interruption = error
        isStopped = true

      }

    }

    // No step was tried, so nothing was written: whatever stopped the steps is thrown as it is.
    if !results.contains(where: { (result: DatabaseLinkResult.StepResult) -> Bool in result.outcome != .notReached }), let stop = beforeWriting ?? interruption {

      if let refusal = stop as? DatabaseLinkRefusal, case .changedSincePlanned = refusal {

        await network.forgetStaleCopies(ofDevice: device, isModemStale: false)

      }

      throw stop

    }

    // A plan with no steps wrote nothing, and the databases were just read as the plan has them.
    guard !plan.steps.isEmpty else {

      return DatabaseLinkResult(plan: plan, steps: [], mismatches: [], deviceCheck: .checked, isModemChecked: true)

    }

    // The databases are read again, and the reading runs to its end even if the request is canceled meanwhile: the
    // writes were made, and a result without the comparison would say nothing about them.
    let coordinator: DeviceLinkingCoordinator = self
    let steps: [DatabaseLinkResult.StepResult] = results

    let verification: Verification = await Self.runToEnd { () async -> Verification in await coordinator.verify(plan, results: steps) }

    // A cancellation that reached the reading is still a cancellation, and nothing else is: a read that fails for another
    // reason after the writes is not what stopped them, whether or not the request was canceled afterward. The result says
    // what was gathered and why, and whether every step was made says whether the writes are unverified
    // (``DatabaseLinkResult/isUnverified``) or incomplete.
    if let cancellation = verification.failure as? CancellationError {

      interruption = interruption ?? cancellation

    }

    var result = DatabaseLinkResult(plan: plan, steps: results, mismatches: verification.mismatches, deviceCheck: verification.deviceCheck, isModemChecked: verification.isModemChecked)

    result.readingFailure = verification.failure.map(InsteonErrorDescription.scrubbedReason)

    if let interruption {

      throw DatabaseLinkInterrupted(result: result, cause: interruption)

    }

    return result

  }

  // MARK: - After the writes

  /// Forgets the network's copies of the device's and the modem's databases, and reads them again. A step was tried,
  /// so a copy may be old; the device is marked as having answered only when a step or the reading afterward heard
  /// from it. A plan no step of which was tried changed nothing, so nothing is forgotten.
  private func finish(_ result: DatabaseLinkResult, reloadingCache: Bool) async -> DatabaseLinkResult {

    let changed: [InsteonAddress] = result.changedDevices

    guard !changed.isEmpty else {

      return result

    }

    let answered: Bool = result.deviceCheck == .checked || result.steps.contains { (step: DatabaseLinkResult.StepResult) -> Bool in

      switch step.outcome {
      case .written, .writtenOnRetry, .notWritten, .unverifiable:
        step.step.isDeviceStep
      case .unanswered, .rejected, .notReached:
        false
      }

    }

    for device in changed {

      await network.recordLinkChange(of: device, answered: answered)

    }

    guard reloadingCache else {

      return result

    }

    // A device that rejects the modem once its last responder record of it is gone is expected not to be read again.
    let expected: [InsteonAddress] = result.deviceCheck == .rejectsModemAfterUnlinking || result.steps.contains { (step: DatabaseLinkResult.StepResult) -> Bool in
      step.step.isDeviceStep && step.outcome == .unverifiable
    } ? changed : []
    let coordinator: DeviceLinkingCoordinator = self
    var finished: DatabaseLinkResult = result

    // Runs to its end whatever the request does: the copies were forgotten, and a client reads what is left.
    let reload: SceneMembershipCacheReload = await Self.runToEnd { () async -> SceneMembershipCacheReload in await coordinator.reload(changed, expected: expected) }

    finished.cacheReload = DatabaseLinkCacheReload(isModemReloaded: reload.isModemReloaded, unreadDevices: reload.unreadDevices, expectedUnreadable: reload.expectedUnreadable)

    return finished

  }

  /// What reading the databases again found. A read that fails ends the reading and is kept in `failure`, with
  /// everything found before it.
  private struct Verification: Sendable {

    var mismatches: [DatabaseMismatch] = []

    var deviceCheck: DatabaseLinkResult.DeviceCheck = .notRead

    var isModemChecked: Bool = false

    var failure: (any Error)?

  }

  /// Whether a record read from a slot is the one a plan assumed there. A record a plan was made from a copy of can't
  /// be told apart from the device's by the flag bits a copy doesn't keep, so the two are the same when they hold the
  /// same link: the state, role, group, other device and data bytes.
  static func holds(_ read: AllLinkRecordResponse, _ expected: AllLinkRecord, at address: UInt16) -> Bool {

    read.record.equalsIgnoringDeviceMaintained(expected) || BackupRecord(LinkRecord(read)) == BackupRecord(Self.deviceRecord(expected, at: address))

  }

  /// Whether a device's records read as a plan's did, record for record, by the link each holds.
  static func isPlanned(_ responses: [AllLinkRecordResponse], _ planned: [AllLinkRecordResponse]) -> Bool {

    responses.count == planned.count && zip(responses, planned).allSatisfy { (pair: (AllLinkRecordResponse, AllLinkRecordResponse)) -> Bool in

      BackupRecord(LinkRecord(pair.0)) == BackupRecord(LinkRecord(pair.1))

    }

  }

  /// Whether the modem's records in use are those a plan read, in any order, by the link each holds.
  static func isPlanned(_ records: [AllLinkRecord], _ planned: [AllLinkRecord]) -> Bool {

    var counts: [BackupRecord: Int] = [:]

    for record in records {

      counts[BackupRecord(LinkRecord(record)), default: 0] += 1

    }

    for record in planned {

      counts[BackupRecord(LinkRecord(record)), default: 0] -= 1

    }

    return counts.values.allSatisfy { (count: Int) -> Bool in count == 0 }

  }


  /// Each slot of a device's database and the record it holds.
  static func slots(of records: [AllLinkRecordResponse]) -> [UInt16: AllLinkRecord] {

    var slots: [UInt16: AllLinkRecord] = [:]

    for response in records {

      slots[response.address] = response.record

    }

    return slots

  }

  /// Whether a slot of a device's database holds a record, read again just before it's
  /// written.
  ///
  /// - Throws: The device's timeout or rejection, and the modem's errors.
  func slotHolds(_ expected: AllLinkRecord, at address: UInt16, of device: InsteonAddress, engine: InsteonEngine) async throws -> Bool {

    try await network.modem.slotHolds(expected, at: address, of: device, timeout: Modem.defaultExtendedRequestTimeout, checkingIntegrity: engine.has(.requiresChecksum))

  }

  /// Whether a device's records read as a plan's did, but for the flags a device may change
  /// on its own.
  static func equalsIgnoringDeviceMaintained(_ records: [AllLinkRecordResponse], _ planned: [AllLinkRecordResponse]) -> Bool {

    records.count == planned.count && zip(records, planned).allSatisfy { (pair: (AllLinkRecordResponse, AllLinkRecordResponse)) -> Bool in

      pair.0.address == pair.1.address && pair.0.record.equalsIgnoringDeviceMaintained(pair.1.record)

    }

  }

  /// Whether the modem's records are those a plan read, in any order.
  static func isSameModemRecords(_ records: [AllLinkRecord], _ planned: [AllLinkRecord]) -> Bool {

    records.count == planned.count && records.allSatisfy { (record: AllLinkRecord) -> Bool in

      records.filter { (other: AllLinkRecord) -> Bool in other == record }.count == planned.filter { (other: AllLinkRecord) -> Bool in other == record }.count

    }

  }

  /// Whether an error is the device's own: a timeout or a rejection, rather than the modem's
  /// or the connection's.
  static func isDeviceProblem(_ error: any Error) -> Bool {

    guard let error = error as? ModemError else {

      return false

    }

    switch error {
    case .deviceTimedOut, .deviceRejected:
      return true
    default:
      return false
    }

  }

  /// Writes a device's record into its slot and reads it back, writing it once more when it
  /// reads back differently.
  func writeDeviceRecord(_ step: DatabaseLinkStep, of device: InsteonAddress, engine: InsteonEngine, mayBecomeUnreadable: Bool) async throws -> DatabaseLinkStepOutcome {

    guard let address = step.record.memoryAddress else {

      preconditionFailure("A device's step has a memory address.")

    }

    let modem: any LinkingModem = network.modem
    var rejections: Int = 0

    for attempt in 1...2 {

      var isAcknowledged: Bool = false

      do {

        try await modem.writeAllLinkRecord(step.written, at: address, of: device, timeout: Modem.defaultExtendedRequestTimeout)
        isAcknowledged = true

      } catch ModemError.deviceRejected {

        rejections += 1

      } catch ModemError.deviceTimedOut {

        // Whether it took is read back below.

      }

      let readBack: AllLinkRecordResponse

      do {

        readBack = try await readRecord(at: address, of: device, engine: engine)

      } catch ModemError.deviceRejected(_, .notLinked) where mayBecomeUnreadable && isAcknowledged {

        // The device acknowledged removing its last responder record of the modem, and rejects the modem
        // from then on.
        return .unverifiable

      } catch where Self.isDeviceProblem(error) {

        return rejections > 0 ? .rejected : .unanswered

      }

      if readBack.record.equalsIgnoringDeviceMaintained(step.written) {

        return attempt == 1 ? .written : .writtenOnRetry

      }

    }

    return rejections == 2 ? .rejected : .notWritten

  }

  /// Reads one record of a device's database, reading it once more when an i2CS device's
  /// checksum fails.
  func readRecord(at address: UInt16, of device: InsteonAddress, engine: InsteonEngine) async throws -> AllLinkRecordResponse {

    let modem: any LinkingModem = network.modem

    return engine.has(.requiresChecksum)
      ? try await modem.readAllLinkRecordCheckingIntegrity(of: device, at: address, timeout: Modem.defaultExtendedRequestTimeout)
      : try await modem.readAllLinkRecord(of: device, at: address, timeout: Modem.defaultExtendedRequestTimeout)

  }

  /// Adds or deletes a modem's record and reads the modem's records for the device in the
  /// group back, making the change once more when it didn't take.
  ///
  /// - Parameters:
  ///   - step: The step.
  ///   - device: The device.
  ///   - before: The modem's records for the device in the group, if the caller read them already, or `nil` to read them.
  func writeModemRecord(_ step: DatabaseLinkStep, of device: InsteonAddress, before known: [AllLinkRecord]? = nil) async throws -> DatabaseLinkStepOutcome {

    let modem: any LinkingModem = network.modem
    let record: AllLinkRecord = step.written
    let isController: Bool = record.flags.contains(.controller)
    let before: [AllLinkRecord]

    if let known {

      before = known

    } else {

      before = try await modem.allLinkRecords(group: record.group, device: device)

    }

    var rejections: Int = 0

    for attempt in 1...2 {

      // The modem deletes the first record of the group that names the device, whatever its
      // role; the plan deletes each of them.
      let command: SerialCommand = step.kind == .addModemRecord
        ? .addAllLinkRecord(record)
        : .deleteFirstAllLinkRecord(group: record.group, address: device)

      do {

        try await modem.send(command)

      } catch ModemError.rejected(.manageAllLinkRecord) {

        // A modem whose database is full rejects an add; whether anything changed is read
        // back below.
        rejections += 1

      }

      let after: [AllLinkRecord] = try await modem.allLinkRecords(group: record.group, device: device)
      let isDone: Bool

      if step.kind == .addModemRecord {

        isDone = after.contains { (stored: AllLinkRecord) -> Bool in

          stored.flags.contains(.inUse) && stored.flags.contains(.controller) == isController

        }

      } else {

        isDone = after.count < before.count

      }

      if isDone {

        return attempt == 1 ? .written : .writtenOnRetry

      }

    }

    return rejections == 2 ? .rejected : .notWritten

  }

  /// Reads both databases again and compares them with what the steps that were made should
  /// have left.
  private func verify(_ plan: DatabaseLinkPlan, results: [DatabaseLinkResult.StepResult]) async -> Verification {

    var found: Verification = Verification()

    do {

      try await verify(plan, results: results, into: &found)

    } catch {

      found.failure = error

    }

    return found

  }

  private func verify(_ plan: DatabaseLinkPlan, results: [DatabaseLinkResult.StepResult], into found: inout Verification) async throws {

    let device: InsteonAddress = plan.device
    let modem: any LinkingModem = network.modem

    // The device: each slot as read, with the writes made.
    var expected: [UInt16: AllLinkRecord] = Self.slots(of: plan.deviceRecords)

    for result in results where result.step.isDeviceStep && result.outcome.isDone {

      if let address = result.step.record.memoryAddress {

        expected[address] = result.step.written

      }

    }

    do {

      let records: [AllLinkRecordResponse] = try await modem.readAllLinkDatabase(of: device, timeout: Modem.defaultExtendedRequestTimeout)
      let onDevice: [UInt16: AllLinkRecordResponse] = Dictionary(records.map { (response: AllLinkRecordResponse) -> (UInt16, AllLinkRecordResponse) in (response.address, response) }) { (first: AllLinkRecordResponse, _: AllLinkRecordResponse) -> AllLinkRecordResponse in first }
      let end: UInt16 = records.last?.address ?? DeviceDatabaseLayout.firstRecordAddress

      found.deviceCheck = .checked

      for address in Set(expected.keys).union(onDevice.keys).sorted(by: >) {

        let want: AllLinkRecord? = expected[address]
        let got: AllLinkRecordResponse? = onDevice[address]

        if let want, let got, Self.holds(got, want, at: address) {

          continue

        }

        // The device sends no records past its end, so a slot there holding an end marker, or
        // one never expected, reads as nothing; any other record expected there is cut off.
        if got == nil, address < end, want.map({ (record: AllLinkRecord) -> Bool in !record.flags.contains(.usedBefore) }) ?? true {

          continue

        }

        found.mismatches.append(DatabaseMismatch(
          isDevice: true,
          memoryAddress: address,
          expected: want.map { (record: AllLinkRecord) -> LinkRecord in Self.deviceRecord(record, at: address) },
          found: got.map { (response: AllLinkRecordResponse) -> LinkRecord in LinkRecord(response) }
        ))

      }

    } catch ModemError.deviceRejected(_, .notLinked) where plan.engine.has(.rejectsUnlinkedModem) && plan.direction == .unlink {

      found.deviceCheck = .rejectsModemAfterUnlinking

    } catch where Self.isDeviceProblem(error) {

      found.deviceCheck = .unanswered

    }

    // The modem: its records for the device as read, with the changes made.
    let made: [(adds: Bool, written: AllLinkRecord)] = results.filter { result in !result.step.isDeviceStep && result.outcome.isDone }
      .map { result in (adds: result.step.kind == .addModemRecord, written: result.step.written) }

    let foundModem: [AllLinkRecord] = try await modem.allLinkRecords().filter { (record: AllLinkRecord) -> Bool in

      record.flags.contains(.inUse) && record.address == device

    }

    found.mismatches += Self.modemMismatches(before: plan.modemRecords, made: made, found: foundModem)

    found.isModemChecked = true

  }

  /// How the modem's records in use differ from the ones it should hold after a link or scene apply.
  ///
  /// - Parameters:
  ///   - before: The records the modem held when the plan was made.
  ///   - made: The modem's steps that were made: whether each added its record or deleted it.
  ///   - found: The records the modem holds after the writes.
  static func modemMismatches(before: [AllLinkRecord], made: [(adds: Bool, written: AllLinkRecord)], found: [AllLinkRecord]) -> [DatabaseMismatch] {

    var expected: [AllLinkRecord] = before

    for step in made {

      if step.adds {

        expected.append(step.written)

        continue

      }

      var deleted: AllLinkRecord = step.written
      deleted.flags.insert(.inUse)

      if let index = expected.firstIndex(where: { (record: AllLinkRecord) -> Bool in isSameModemLink(record, deleted) }) {

        expected.remove(at: index)

      }

    }

    var unmatched: [AllLinkRecord] = found
    var mismatches: [DatabaseMismatch] = []

    for want in expected {

      if let index = unmatched.firstIndex(where: { (record: AllLinkRecord) -> Bool in isSameModemLink(record, want) }) {

        unmatched.remove(at: index)

      } else {

        mismatches.append(DatabaseMismatch(isDevice: false, memoryAddress: nil, expected: LinkRecord(want), found: nil))

      }

    }

    for extra in unmatched {

      mismatches.append(DatabaseMismatch(isDevice: false, memoryAddress: nil, expected: nil, found: LinkRecord(extra)))

    }

    return mismatches

  }

  /// Whether two of the modem's records are of the same link: the same role and group.
  static func isSameModemLink(_ record: AllLinkRecord, _ other: AllLinkRecord) -> Bool {

    record.flags.contains(.controller) == other.flags.contains(.controller) && record.group == other.group && record.address == other.address

  }

  /// A device's record at a memory address.
  static func deviceRecord(_ record: AllLinkRecord, at address: UInt16) -> LinkRecord {

    var linkRecord: LinkRecord = LinkRecord(record)
    linkRecord.memoryAddress = address
    linkRecord.isEndOfDatabase = !record.flags.contains(.usedBefore)

    return linkRecord

  }

}
