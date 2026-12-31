import InsteonDeviceCatalog
import InsteonLinking
import InsteonModem
import InsteonProtocol

// Checking that a device is healthy and set up as the catalog expects.
extension Device {

  /// Checks that the device answers, that the Insteon device catalog describes it, that it
  /// reports the product key the catalog gives, that its ALL-Link database reads intact, that
  /// it and the modem hold both records of each link between them, that its records name only
  /// the modem and devices the modem knows, and that no operating flag locks it or cuts it off.
  ///
  /// The test only reads: it sends Get Insteon Engine Version, ID Request, Product Data
  /// Request when the catalog gives the product a key, the catalog's status request, the
  /// requests that read the device's ALL-Link database and its operating flags, and reads the
  /// modem's own database. It writes no record and no setting. The device's database is read
  /// from the device every time, never from a copy the network holds. With
  /// ``SelfTestOptions/actuates``, it also sends Beep when the catalog lists a Beep that's sent
  /// to the device, and nothing to a device the catalog doesn't describe.
  ///
  /// What the catalog says comes from the identity the device reports to ID Request during
  /// the test; a device that reports none is tested without the catalog. A device that doesn't
  /// answer, or rejects the modem, fails the first check, and the checks that need it to
  /// answer are skipped. A check the device doesn't answer fails or warns with what may put it
  /// right; it doesn't stop the test. Checksums are checked only for an i2CS device, since
  /// older devices may send none. A link the catalog says covers every group the device
  /// controls while an operating flag is in a state is checked group by group, with the flag
  /// as the device reported it.
  ///
  /// ```swift
  /// let report = try await network.device(lamp).selfTest()
  ///
  /// for check in report.checks where check.outcome != .passed {
  ///   print(check.title, check.detail)
  /// }
  /// ```
  ///
  /// - Parameter options: What the test does beyond reading. Defaults to reading only.
  /// - Returns: Each check's outcome, and what only a person can check.
  /// - Throws: `CancellationError` if the task is canceled, and the errors of the modem and
  ///   the connection to it, such as `ModemError.connectionClosed`; never the device's own
  ///   timeouts or rejections, which the checks report.
  public func selfTest(_ options: SelfTestOptions = SelfTestOptions()) async throws -> SelfTestReport {

    var report = SelfTestReport(device: address, checks: [])
    let identification: DeviceIdentification

    // MARK: Answers

    do {

      identification = try await network.identify(address)

    } catch {

      let answers: SelfTestCheck = try await unansweredIdentification(error)

      report.checks.append(answers)
      report.checks += Self.skipped(after: .answers, options: options, because: "The device didn't answer, so this wasn't checked.")
      report.checklist = [.powerCycle]

      return report

    }

    report.engine = identification.engine
    report.identity = identification.identity.map { (pressed: SetButtonPressed) -> ReportedIdentity in ReportedIdentity(pressed) }

    guard identification.acceptsModem else {

      report.checks.append(SelfTestCheck(
        kind: .answers,
        outcome: .failed,
        detail: "The device answered, but rejects the modem: it runs i2CS and isn't linked to it.",
        fixes: [.link(modemRole: nil, group: nil)]
      ))
      report.checks += Self.skipped(after: .answers, options: options, because: "The device rejects the modem until it's linked, so this wasn't checked.")
      report.checklist = [.powerCycle]

      return report

    }

    report.checks.append(SelfTestCheck(kind: .answers, outcome: .passed, detail: "The device answered and accepts the modem."))

    // MARK: Catalog

    // Only the identity the device reported in this test counts, so a device isn't judged by
    // what an earlier identity said, and isn't asked for its identity again.
    var description: DeviceDescription?

    if report.identity != nil {

      description = await network.registry.device(address)?.deviceDescription

    }

    let info: DeviceInfo? = description.map { (description: DeviceDescription) -> DeviceInfo in DeviceInfo(description) }

    report.productName = info?.displayName
    report.checks.append(Self.catalogCheck(identity: report.identity, info: info))

    // MARK: Product key

    report.expectedProductKey = info?.expectedProductKey

    let productKey: (check: SelfTestCheck, reported: ProductKey?) = try await productKeyCheck(
      isDescribed: description != nil,
      expected: report.expectedProductKey,
      isObserved: info?.isExpectedProductKeyObserved == true
    )

    report.productKey = productKey.reported
    report.checks.append(productKey.check)

    // MARK: Status

    if description == nil {

      report.checks.append(SelfTestCheck(kind: .status, outcome: .skipped, detail: Self.withoutIdentity))

    } else {

      do {

        report.status = try await status()
        report.checks.append(SelfTestCheck(kind: .status, outcome: .passed, detail: "The device reported its state."))

      } catch is DeviceControlError {

        report.checks.append(SelfTestCheck(kind: .status, outcome: .skipped, detail: "The Insteon device catalog gives no way to read the device's state."))

      } catch {

        try report.checks.append(Self.unanswered(.status, error, outcome: .warning, what: "the status request"))

      }

    }

    // MARK: ALL-Link database

    // The copy the network holds may be old, or kept from a reading that's since changed, so
    // the database is read from the device.
    await network.cache.invalidate(address)

    var database: LinkDatabase?

    do {

      database = try await network.allLinkDatabase(of: address)

    } catch {

      try report.checks.append(Self.unanswered(.linkDatabase, error, outcome: .failed, what: "the requests that read its ALL-Link database"))

    }

    // Only an i2CS device sends checksums, so only its records can be damaged on the way.
    let checksChecksums: Bool = identification.engine?.has(.requiresChecksum) == true

    if let database {

      report.checks.append(Self.databaseCheck(database, checksChecksums: checksChecksums))

    }

    // MARK: Links with the modem

    let modemAddress: InsteonAddress = try await network.modemInfo().address
    let modemRecords: [LinkRecord] = try await network.modemDatabase().map(\.record).filter(\.isInUse)
    let deviceRecords: [LinkRecord]? = database?.records.filter(\.isInUse)
    let isDamaged: Bool = checksChecksums && deviceRecords?.contains { (record: LinkRecord) -> Bool in !record.hasIntactChecksum } == true
    let legs: [HubLinkingLeg]? = HubLinkingLeg.legs(of: description, device: address)

    // The flags are read before the links are checked, since the catalog may say a link
    // covers more groups while one of them is in a state; their check is reported last.
    let flags: (check: SelfTestCheck, reading: DeviceSettingsReading?) = try await flagsCheck(description: description)

    if let deviceRecords, !isDamaged {

      report.checks += Self.linksChecks(
        device: address,
        modem: modemAddress,
        deviceRecords: deviceRecords,
        modemRecords: modemRecords,
        legs: legs,
        groups: description?.profile?.groups ?? [],
        flags: FlagStates(flags.reading, commandSet: description?.commandSet)
      )
      report.checks.append(Self.leftoversCheck(modem: modemAddress, deviceRecords: deviceRecords, modemRecords: modemRecords))

    } else if isDamaged {

      // A damaged record isn't a missing link, so nothing is said about the links until the
      // database reads whole.
      for kind in [SelfTestCheckKind.modemLinks, .leftoverRecords] {

        report.checks.append(SelfTestCheck(
          kind: kind,
          outcome: .warning,
          detail: "Some of the device's records failed their checksum, so this wasn't checked.",
          fixes: [.readAgain]
        ))

      }

    } else {

      for kind in [SelfTestCheckKind.modemLinks, .leftoverRecords] {

        report.checks.append(SelfTestCheck(kind: kind, outcome: .skipped, detail: "The device's ALL-Link database couldn't be read, so this wasn't checked."))

      }

    }

    // MARK: Operating flags

    report.checks.append(flags.check)

    // MARK: Beep

    if options.actuates {

      let beeped: SelfTestCheck = try await beepCheck(description: description)

      report.checks.append(beeped)

    }

    report.checklist = Self.checklist(modem: modemAddress, deviceRecords: isDamaged ? [] : deviceRecords ?? [], legs: legs)

    return report

  }

  // MARK: - Checks

  /// What a check that needs the catalog says of a device that reported no identity.
  static let withoutIdentity: String = "The device didn't report its identity in this test, so the Insteon device catalog can't say how to check this."

  /// The answers check for an identification that failed: which request the device didn't
  /// answer or rejected, found by asking for its engine once more.
  func unansweredIdentification(_ error: any Error) async throws -> SelfTestCheck {

    let problem: SelfTestProblem = try SelfTestProblem(error)
    let request: String
    let engineProblem: SelfTestProblem?

    // The engine is asked for first, so a device that answers it on a second try failed at ID
    // Request.
    do {

      _ = try await self.request(StandardMessage(to: address, command: StandardDirectCommand.getEngineVersion), timeout: network.requestTimeout, declaring: .readOnly, for: .control(.status))
      engineProblem = nil

    } catch {

      engineProblem = try SelfTestProblem(error)

    }

    let failure: SelfTestProblem

    if let engineProblem {

      request = "Get Insteon Engine Version"
      failure = engineProblem

    } else {

      request = "ID Request"
      failure = problem

    }

    return SelfTestCheck(
      kind: .answers,
      outcome: .failed,
      detail: failure.isTimeout ? "The device didn't answer \(request)." : "The device rejected \(request).",
      fixes: failure.isTimeout
        ? [.checkSignal, .link(modemRole: nil, group: nil), .factoryReset]
        : [.link(modemRole: nil, group: nil), .factoryReset]
    )

  }

  /// The checks after `kind`, skipped for a reason.
  static func skipped(after kind: SelfTestCheckKind, options: SelfTestOptions, because detail: String) -> [SelfTestCheck] {

    let all: [SelfTestCheckKind] = SelfTestCheckKind.allCases.filter { (kind: SelfTestCheckKind) -> Bool in options.actuates || kind != .beep }
    let later: ArraySlice<SelfTestCheckKind> = all.drop { (each: SelfTestCheckKind) -> Bool in each != kind }.dropFirst()

    return later.map { (each: SelfTestCheckKind) -> SelfTestCheck in SelfTestCheck(kind: each, outcome: .skipped, detail: detail) }

  }

  /// A check the device didn't answer or rejected, or the error rethrown when it's the modem's
  /// or the connection's.
  static func unanswered(_ kind: SelfTestCheckKind, _ error: any Error, outcome: SelfTestOutcome, what: String) throws -> SelfTestCheck {

    let problem: SelfTestProblem = try SelfTestProblem(error)

    if problem.isTimeout {

      return SelfTestCheck(kind: kind, outcome: outcome, detail: "The device didn't answer \(what).", fixes: [.readAgain, .checkSignal])

    }

    return SelfTestCheck(kind: kind, outcome: outcome, detail: "The device rejected \(what).", fixes: [.link(modemRole: nil, group: nil)])

  }

  /// Whether the catalog describes the identity the device reported.
  static func catalogCheck(identity: ReportedIdentity?, info: DeviceInfo?) -> SelfTestCheck {

    guard identity != nil else {

      return SelfTestCheck(
        kind: .catalog,
        outcome: .warning,
        detail: "The device didn't report its identity to ID Request, so the checks that need the Insteon device catalog are skipped.",
        fixes: [.readAgain, .checkSignal]
      )

    }

    if let info, info.isInCatalog {

      return SelfTestCheck(kind: .catalog, outcome: .passed, detail: "The Insteon device catalog describes the device as \(info.displayName ?? "a product it lists").")

    }

    return SelfTestCheck(
      kind: .catalog,
      outcome: .warning,
      detail: "The Insteon device catalog doesn't describe the identity the device reported, so the checks that need it are skipped.",
      fixes: [.updateCatalog]
    )

  }

  /// Whether the device reports the product key the catalog gives, asked with Product Data
  /// Request only when the catalog gives one, and whether a device was seen reporting that key.
  func productKeyCheck(isDescribed: Bool, expected: ExpectedProductKey?, isObserved: Bool) async throws -> (check: SelfTestCheck, reported: ProductKey?) {

    guard isDescribed else {

      return (SelfTestCheck(kind: .productKey, outcome: .skipped, detail: Self.withoutIdentity), nil)

    }

    switch expected {
    case nil:
      return (SelfTestCheck(kind: .productKey, outcome: .skipped, detail: "The Insteon device catalog gives no product key for the device, so none was asked for."), nil)
    case .notReported?:
      // A product that reports no key doesn't answer Product Data Request, so it isn't asked.
      return (SelfTestCheck(kind: .productKey, outcome: .skipped, detail: "The Insteon device catalog says the device reports no product key, so none was asked for."), nil)
    case let .key(key)?:
      let data: DeviceProductData? = try await network.productData(of: address)

      return (Self.productKeyCheck(expected: key, isObserved: isObserved, data: data), data?.productKey)
    }

  }

  /// Whether a device's Product Data Response gives the key the catalog does. No response is
  /// a warning only when a device was seen reporting the key: a key known from documents only
  /// may be one the device never sends.
  static func productKeyCheck(expected: ProductKey, isObserved: Bool, data: DeviceProductData?) -> SelfTestCheck {

    if data == nil, !isObserved {

      return SelfTestCheck(
        kind: .productKey,
        outcome: .skipped,
        detail: "The device didn't answer Product Data Request, and the Insteon device catalog's key for this product, \(expected), "
          + "is known from documents only, not from a device seen reporting it, so the missing answer isn't taken for a fault."
      )

    }

    guard let data else {

      return SelfTestCheck(
        kind: .productKey,
        outcome: .warning,
        detail: "The device didn't answer Product Data Request, so its product key wasn't compared with the \(expected) the Insteon device catalog gives.",
        fixes: [.readAgain, .checkSignal]
      )

    }

    guard let reported = data.productKey else {

      return SelfTestCheck(
        kind: .productKey,
        outcome: .warning,
        detail: "The device reported no product key, but the Insteon device catalog gives \(expected) for this product.",
        fixes: [.updateCatalog]
      )

    }

    guard reported == expected else {

      return SelfTestCheck(
        kind: .productKey,
        outcome: .warning,
        detail: "The device reported product key \(reported), but the Insteon device catalog gives \(expected) for this product.",
        fixes: [.updateCatalog]
      )

    }

    return SelfTestCheck(kind: .productKey, outcome: .passed, detail: "The device reported product key \(reported), as the Insteon device catalog gives.")

  }

  /// Whether a database read intact, counting failed checksums only when the device sends
  /// them.
  static func databaseCheck(_ database: LinkDatabase, checksChecksums: Bool) -> SelfTestCheck {

    let damaged: Int = checksChecksums ? database.records.filter { (record: LinkRecord) -> Bool in !record.hasIntactChecksum }.count : 0

    if damaged > 0 {

      return SelfTestCheck(
        kind: .linkDatabase,
        outcome: .failed,
        detail: "\(damaged) of the database's records failed their checksum, so what they hold can't be trusted.",
        fixes: [.readAgain, .checkSignal]
      )

    }

    guard database.records.contains(where: \.isEndOfDatabase) else {

      return SelfTestCheck(
        kind: .linkDatabase,
        outcome: .warning,
        detail: "The database ended without the record that marks its end.",
        fixes: [.readAgain]
      )

    }

    let inUse: Int = database.records.filter(\.isInUse).count
    let records: String = "\(inUse) \(inUse == 1 ? "record" : "records") in use"

    return SelfTestCheck(
      kind: .linkDatabase,
      outcome: .passed,
      detail: checksChecksums ? "\(records), each with its checksum intact." : "\(records). The device's engine sends no checksums to check."
    )

  }

  /// One record a link needs.
  struct ExpectedRecord: Hashable {

    /// Whether the modem holds it, rather than the device.
    var isModems: Bool

    /// Whether it's a controller record.
    var isController: Bool

    /// The group it holds.
    var group: AllLinkGroupNumber

    /// The modem's role in the link the record is part of.
    var modemRole: ModemRole

    /// The group the modem's linking names for the link.
    var modemGroup: AllLinkGroupNumber

    /// Whether `records` holds it, naming `other`.
    func isIn(_ records: [LinkRecord], naming other: InsteonAddress) -> Bool {

      records.contains { (record: LinkRecord) -> Bool in

        record.isController == isController && record.group == group && record.address == other

      }

    }

    /// The record, in words.
    var text: String {

      "the \(isModems ? "modem's" : "device's") \(isController ? "controller" : "responder") record for group \(group.rawValue)"

    }

  }

  /// The two records of a link between the modem and the device. A responder's record holds
  /// its controller's group.
  static func records(modemRole: ModemRole, modemGroup: AllLinkGroupNumber, deviceGroup: AllLinkGroupNumber) -> [ExpectedRecord] {

    switch modemRole {
    case .controller:
      [
        ExpectedRecord(isModems: true, isController: true, group: modemGroup, modemRole: modemRole, modemGroup: modemGroup),
        ExpectedRecord(isModems: false, isController: false, group: modemGroup, modemRole: modemRole, modemGroup: modemGroup)
      ]
    case .responder:
      [
        ExpectedRecord(isModems: false, isController: true, group: deviceGroup, modemRole: modemRole, modemGroup: modemGroup),
        ExpectedRecord(isModems: true, isController: false, group: deviceGroup, modemRole: modemRole, modemGroup: modemGroup)
      ]
    }

  }

  /// Whether the device and the modem hold both records of each link between them: each of
  /// the catalog's legs, or, without them, each link either side's records show.
  static func linksCheck(
    device: InsteonAddress,
    modem: InsteonAddress,
    deviceRecords: [LinkRecord],
    modemRecords: [LinkRecord],
    legs: [HubLinkingLeg]?
  ) -> SelfTestCheck {

    var links: [[ExpectedRecord]] = []

    if let legs {

      links = legs.map { (leg: HubLinkingLeg) -> [ExpectedRecord] in

        records(modemRole: leg.modemRole, modemGroup: leg.modemGroup, deviceGroup: leg.deviceGroup)

      }

    } else {

      // Without the catalog's legs, each group either side has a record for is a link.
      var modemControls: Set<AllLinkGroupNumber> = []
      var deviceControls: Set<AllLinkGroupNumber> = []

      for record in modemRecords where record.address == device {

        if record.isController {

          modemControls.insert(record.group)

        } else {

          deviceControls.insert(record.group)

        }

      }

      for record in deviceRecords where record.address == modem {

        if record.isController {

          deviceControls.insert(record.group)

        } else {

          modemControls.insert(record.group)

        }

      }

      let ascending = { (first: AllLinkGroupNumber, second: AllLinkGroupNumber) -> Bool in first.rawValue < second.rawValue }

      links = modemControls.sorted(by: ascending).map { (group: AllLinkGroupNumber) -> [ExpectedRecord] in

        records(modemRole: .controller, modemGroup: group, deviceGroup: group)

      }
      links += deviceControls.sorted(by: ascending).map { (group: AllLinkGroupNumber) -> [ExpectedRecord] in

        records(modemRole: .responder, modemGroup: group, deviceGroup: group)

      }

    }

    guard !links.isEmpty else {

      return SelfTestCheck(
        kind: .modemLinks,
        outcome: .failed,
        detail: "Neither the device nor the modem holds a record of a link with the other.",
        fixes: [.link(modemRole: nil, group: nil)]
      )

    }

    let missing: [ExpectedRecord] = links.joined().filter { (expected: ExpectedRecord) -> Bool in

      expected.isModems
        ? !expected.isIn(modemRecords, naming: device)
        : !expected.isIn(deviceRecords, naming: modem)

    }

    guard let first = missing.first else {

      let count: Int = links.count
      let source: String = legs == nil ? "" : " the Insteon device catalog gives"

      return SelfTestCheck(
        kind: .modemLinks,
        outcome: .passed,
        detail: "The device and the modem hold both records of the \(count == 1 ? "link" : "\(count) links")\(source)."
      )

    }

    let list: String = missing.map(\.text).joined(separator: ", ")
    let isUnlinked: Bool = missing.count == links.count * 2

    // Linking as the catalog says makes every leg again; without legs, the first broken link
    // is made with its role and group.
    let link: SelfTestFix = legs == nil
      ? .link(modemRole: first.modemRole, group: Int(first.modemGroup.rawValue))
      : .link(modemRole: nil, group: nil)

    return SelfTestCheck(
      kind: .modemLinks,
      outcome: .failed,
      detail: isUnlinked
        ? "The device isn't linked to the modem: neither holds a record the link needs (\(list))."
        : "A link is missing a record, so it works one way only, or not at all: \(list).",
      fixes: [link, .checkSignal]
    )

  }

  /// The operating flags a reading shows, by name, and the labels the catalog gives them.
  struct FlagStates {

    /// Whether each flag the device reported is set.
    var states: [SettingName: Bool] = [:]

    /// Each flag's label, by name.
    var labels: [SettingName: String] = [:]

    /// The flags a reading shows, labeled from a command set; none without a reading.
    init(_ reading: DeviceSettingsReading?, commandSet: CommandSet?) {

      for flag in commandSet?.operatingFlags ?? [] {

        labels[flag.name] = flag.label

      }

      guard let reading else {

        return

      }

      for item in reading.items {

        guard case let .flag(flag) = item.source, let raw = reading.raw(for: item) else {

          continue

        }

        states[flag.name] = raw & flag.bit != 0

      }

    }

    /// Flags in the states given, with their labels.
    init(states: [SettingName: Bool], labels: [SettingName: String]) {

      self.states = states
      self.labels = labels

    }

    /// Whether a condition holds, or `nil` if its flag wasn't read.
    func holds(_ condition: DeviceProfile.Group.Condition) -> Bool? {

      states[condition.flag].map { (isSet: Bool) -> Bool in isSet == condition.isSet }

    }

    /// A flag's label, or its name when the catalog gives none.
    func label(_ flag: SettingName) -> String {

      labels[flag] ?? flag.rawValue

    }

  }

  /// The link checks: one for the links the catalog gives a group each, or for every link
  /// without the catalog's legs, then one for each group a responder leg covers while an
  /// operating flag is in a state.
  static func linksChecks(
    device: InsteonAddress,
    modem: InsteonAddress,
    deviceRecords: [LinkRecord],
    modemRecords: [LinkRecord],
    legs: [HubLinkingLeg]?,
    groups: [DeviceProfile.Group],
    flags: FlagStates
  ) -> [SelfTestCheck] {

    guard let legs else {

      return [linksCheck(device: device, modem: modem, deviceRecords: deviceRecords, modemRecords: modemRecords, legs: nil)]

    }

    let covering: [HubLinkingLeg] = legs.filter { (leg: HubLinkingLeg) -> Bool in leg.allGroupsWhen != nil && leg.modemRole == .responder }
    let single: [HubLinkingLeg] = legs.filter { (leg: HubLinkingLeg) -> Bool in !covering.contains(leg) }
    var checks: [SelfTestCheck] = []

    if !single.isEmpty {

      checks.append(linksCheck(device: device, modem: modem, deviceRecords: deviceRecords, modemRecords: modemRecords, legs: single))

    }

    for leg in covering {

      for group in coveredGroups(by: leg, groups: groups, flags: flags) {

        checks.append(groupLinkCheck(
          group,
          leg: leg,
          device: device,
          modem: modem,
          deviceRecords: deviceRecords,
          modemRecords: modemRecords,
          flags: flags
        ))

      }

    }

    return checks

  }

  /// The groups a leg's one link may cover, in order: the leg's own group, and each group the
  /// catalog gives the device as a controller that's in use, by the flags the device reported.
  static func coveredGroups(by leg: HubLinkingLeg, groups: [DeviceProfile.Group], flags: FlagStates) -> [SelfTestGroup] {

    var covered: [SelfTestGroup] = []

    for group in groups where group.role != .responder {

      if let condition = group.activeWhen, flags.holds(condition) != true {

        continue

      }

      covered.append(SelfTestGroup(number: Int(group.number.rawValue), name: group.name))

    }

    let own: Int = Int(leg.deviceGroup.rawValue)

    if !covered.contains(where: { (group: SelfTestGroup) -> Bool in group.number == own }) {

      covered.append(SelfTestGroup(number: own, name: nil))

    }

    return covered.sorted { (first: SelfTestGroup, second: SelfTestGroup) -> Bool in first.number < second.number }

  }

  /// Whether the device and the modem hold both records of one group a leg covers: the
  /// device's controller record and the modem's responder record. A record missing from the
  /// leg's own group, or from another while the leg's flag is in its state, fails; one missing
  /// from another group while the flag isn't, or wasn't read, warns.
  static func groupLinkCheck(
    _ group: SelfTestGroup,
    leg: HubLinkingLeg,
    device: InsteonAddress,
    modem: InsteonAddress,
    deviceRecords: [LinkRecord],
    modemRecords: [LinkRecord],
    flags: FlagStates
  ) -> SelfTestCheck {

    let number = AllLinkGroupNumber(rawValue: UInt8(group.number))
    let missing: [ExpectedRecord] = records(modemRole: .responder, modemGroup: leg.modemGroup, deviceGroup: number).filter { (expected: ExpectedRecord) -> Bool in

      expected.isModems
        ? !expected.isIn(modemRecords, naming: device)
        : !expected.isIn(deviceRecords, naming: modem)

    }

    guard !missing.isEmpty else {

      return SelfTestCheck(kind: .modemLinks, outcome: .passed, detail: "The device and the modem hold both records of group \(group.number).", group: group)

    }

    let list: String = missing.map(\.text).joined(separator: ", ")
    let relink: [SelfTestFix] = [.link(modemRole: nil, group: nil), .checkSignal]

    guard let condition = leg.allGroupsWhen, number != leg.deviceGroup else {

      return SelfTestCheck(
        kind: .modemLinks,
        outcome: .failed,
        detail: "A link is missing a record, so it works one way only, or not at all: \(list).",
        fixes: relink,
        group: group
      )

    }

    let label: String = flags.label(condition.flag)
    let state: String = SettingPresentation.flagText(condition.isSet)

    switch flags.holds(condition) {
    case true?:
      return SelfTestCheck(
        kind: .modemLinks,
        outcome: .failed,
        detail: "The Insteon device catalog's link covers this group while \(label) is \(state), and it is, but a record is missing: \(list).",
        fixes: relink,
        group: group
      )
    case false?:
      return SelfTestCheck(
        kind: .modemLinks,
        outcome: .warning,
        detail: "\(label) is \(SettingPresentation.flagText(!condition.isSet)), so the Insteon device catalog's link covers group \(leg.deviceGroup.rawValue) alone, "
          + "and this group is missing \(list).",
        group: group
      )
    case nil:
      return SelfTestCheck(
        kind: .modemLinks,
        outcome: .warning,
        detail: "A record is missing, and whether the Insteon device catalog's link covers this group depends on \(label), which wasn't read: \(list).",
        fixes: [.readAgain],
        group: group
      )
    }

  }

  /// Whether every record of the device names the modem or a device the modem holds a
  /// record for.
  static func leftoversCheck(modem: InsteonAddress, deviceRecords: [LinkRecord], modemRecords: [LinkRecord]) -> SelfTestCheck {

    let known: Set<InsteonAddress> = Set(modemRecords.map(\.address)).union([modem])
    var others: [InsteonAddress] = []

    for record in deviceRecords where !known.contains(record.address) && !others.contains(record.address) {

      others.append(record.address)

    }

    guard !others.isEmpty else {

      return SelfTestCheck(kind: .leftoverRecords, outcome: .passed, detail: "Every record names the modem or a device the modem is linked to.")

    }

    let list: String = others.map { (other: InsteonAddress) -> String in "\(other)" }.joined(separator: ", ")

    return SelfTestCheck(
      kind: .leftoverRecords,
      outcome: .warning,
      detail: "Some records name devices the modem isn't linked to, which may be gone: \(list).",
      fixes: [.reviewRecords(others)]
    )

  }

  /// Whether an operating flag locks the device or cuts it off, from its flags the catalog
  /// describes, and the reading the check made, if the device answered.
  func flagsCheck(description: DeviceDescription?) async throws -> (check: SelfTestCheck, reading: DeviceSettingsReading?) {

    guard let description else {

      return (SelfTestCheck(kind: .operatingFlags, outcome: .skipped, detail: Self.withoutIdentity), nil)

    }

    guard description.commandSet?.operatingFlags.isEmpty == false else {

      return (SelfTestCheck(kind: .operatingFlags, outcome: .skipped, detail: "The Insteon device catalog describes no operating flags for the device."), nil)

    }

    let reading: DeviceSettingsReading

    do {

      reading = try await readSettings(includingAdvanced: true)

    } catch is DeviceSettingError {

      return (SelfTestCheck(kind: .operatingFlags, outcome: .skipped, detail: "The Insteon device catalog describes no settings for the device."), nil)

    } catch {

      return (try Self.unanswered(.operatingFlags, error, outcome: .warning, what: "Get Operating Flags"), nil)

    }

    return (Self.flagsCheck(reading), reading)

  }

  /// Whether a reading shows a flag the catalog guards in a state that locks the device or can
  /// cut it off: a never-set flag that's on, which can be turned off, and a kept flag that
  /// isn't in the default the catalog gives, which only a factory reset puts back. A kept flag
  /// with no default isn't reported, since either state may be the device's own.
  static func flagsCheck(_ reading: DeviceSettingsReading) -> SelfTestCheck {

    var reported: Int = 0
    var problems: [String] = []
    var fixes: [SelfTestFix] = []

    func add(_ fix: SelfTestFix) {

      if !fixes.contains(fix) {

        fixes.append(fix)

      }

    }

    for item in reading.items {

      guard case let .flag(flag) = item.source, let raw = reading.raw(for: item) else {

        continue

      }

      reported += 1

      let isOn: Bool = raw & flag.bit != 0
      let label: String = flag.label ?? flag.name.rawValue

      switch DeviceSettingSafety.rule(for: flag) {
      case .neverSet? where isOn:
        problems.append("\(label) is on, which the Insteon device catalog says is never turned on, since it locks the device")
        add(.turnOff(setting: flag.name, label: label))
      case .keep? where flag.defaultValue.map({ (value: Bool) -> Bool in value != isOn }) == true:
        problems.append("\(label) is \(isOn ? "on" : "off"), unlike the device as it leaves the factory, and isn't written")
        add(.factoryReset)
      default:
        break
      }

    }

    guard reported > 0 else {

      return SelfTestCheck(kind: .operatingFlags, outcome: .warning, detail: "The device reported none of its operating flags.", fixes: [.readAgain])

    }

    guard problems.isEmpty else {

      // A factory reset is the last resort, after a flag that can be turned off.
      let ordered: [SelfTestFix] = fixes.filter { (fix: SelfTestFix) -> Bool in fix != .factoryReset } + fixes.filter { (fix: SelfTestFix) -> Bool in fix == .factoryReset }

      return SelfTestCheck(kind: .operatingFlags, outcome: .warning, detail: problems.joined(separator: "; ") + ".", fixes: ordered)

    }

    return SelfTestCheck(
      kind: .operatingFlags,
      outcome: .passed,
      detail: "\(reported) operating \(reported == 1 ? "flag" : "flags") read; none locks the device or cuts it off."
    )

  }

  /// Beep, sent only when the catalog lists a Beep that's sent to the device.
  func beepCheck(description: DeviceDescription?) async throws -> SelfTestCheck {

    guard let commands = description?.commandSet, Self.sendableBeep(in: commands) != nil else {

      return SelfTestCheck(
        kind: .beep,
        outcome: .skipped,
        detail: "The Insteon device catalog doesn't list a Beep that's sent to the device, so nothing was sent."
      )

    }

    do {

      try await beep()

    } catch {

      return try Self.unanswered(.beep, error, outcome: .failed, what: "Beep")

    }

    return SelfTestCheck(kind: .beep, outcome: .passed, detail: "The device acknowledged Beep.")

  }

  /// What only a person can check: pressing a button for each group the device controls the
  /// modem with, and cutting its power.
  static func checklist(modem: InsteonAddress, deviceRecords: [LinkRecord], legs: [HubLinkingLeg]?) -> [SelfTestChecklistItem] {

    var groups: [Int] = []

    if let legs {

      for leg in legs where leg.modemRole == .responder {

        groups.append(Int(leg.deviceGroup.rawValue))

      }

    } else {

      for record in deviceRecords where record.isController && record.address == modem {

        groups.append(Int(record.group.rawValue))

      }

    }

    var items: [SelfTestChecklistItem] = []

    for group in groups where !items.contains(.pressButton(group: group)) {

      items.append(.pressButton(group: group))

    }

    items.append(.powerCycle)

    return items

  }

}

/// What the device did when a check didn't go through.
struct SelfTestProblem {

  /// Whether the device didn't answer, rather than rejecting the request.
  var isTimeout: Bool

  /// The problem, or the error rethrown when it's the modem's or the connection's, or the
  /// task was canceled.
  init(_ error: any Error) throws {

    guard let modemError = error as? ModemError else {

      throw error

    }

    switch modemError {
    case .deviceTimedOut:
      isTimeout = true
    case .deviceRejected:
      isTimeout = false
    default:
      throw error
    }

  }

}
