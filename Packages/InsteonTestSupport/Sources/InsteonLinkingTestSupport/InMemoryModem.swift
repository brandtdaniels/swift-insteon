import InsteonLinking
import InsteonModem
import InsteonProtocol

/// A modem that keeps its own and its devices' ALL-Link databases in memory.
///
/// Each device's database is linear: its records count down by 8 from `0x0FFF`, and an
/// address that was never written holds a record that marks the end of the database.
///
/// Each stream ``replies()`` returns stops being fed once its reader stops reading, and
/// finishes when the modem is released.
///
/// Like a real modem, it throws `CancellationError` from a canceled task rather than carrying
/// out what it's asked, unless ``setHonorsCancellation(_:)`` turns that off. A test can pause
/// or fail what it's asked to do with ``setBeforeOperation(_:)``.
public actor InMemoryModem: LinkingModem {

  /// Something the modem is asked to do, which ``setBeforeOperation(_:)`` can pause or fail.
  public enum Operation: Sendable {

    /// A serial command, such as Cancel ALL-Linking.
    case send(SerialCommand)

    /// A standard message to a device.
    case standardRequest(StandardMessage)

    /// An extended message to a device.
    case extendedRequest(ExtendedMessage)

    /// A read of the modem's whole ALL-Link database, which runs after the records are read
    /// and before they're returned.
    case readModemDatabase

    /// A command to one of the modem's ALL-Link groups.
    case sendAllLinkCommand(group: AllLinkGroupNumber, command: Command)

  }

  /// A command sent to one of the modem's ALL-Link groups.
  public struct GroupCommand: Hashable, Sendable {

    /// The group.
    public let group: AllLinkGroupNumber

    /// The command broadcast.
    public let command: Command

    /// How long the sender allowed for the echo and the cleanups.
    public let wait: AllLinkCleanupWait

    /// Creates a group command.
    public init(group: AllLinkGroupNumber, command: Command, wait: AllLinkCleanupWait) {

      self.group = group
      self.command = command
      self.wait = wait

    }

  }

  /// What runs before the modem carries out each operation, if anything.
  private var beforeOperation: (@Sendable (Operation) async throws -> Void)?

  /// Whether a canceled task's operations throw `CancellationError` rather than being carried
  /// out. Defaults to `true`, as for a real modem.
  public private(set) var honorsCancellation: Bool = true

  /// A write to a device's database.
  public struct Write: Hashable, Sendable {

    /// The device written to.
    public let device: InsteonAddress

    /// The record's address in the device's database.
    public let address: UInt16

    /// Creates a write.
    public init(device: InsteonAddress, address: UInt16) {

      self.device = device
      self.address = address

    }

  }

  /// The modem's own address.
  public let address = InsteonAddress(0x11, 0x22, 0x33)

  /// Each device's records, by address.
  public var databases: [InsteonAddress: [UInt16: AllLinkRecord]] = [:]

  /// The modem's own records, in the order it found or added them.
  public var modemRecords: [AllLinkRecord] = []

  /// Every command the modem broadcast to a group, in order.
  public private(set) var groupCommands: [GroupCommand] = []

  /// The cleanup report every group command answers with, or `nil` for one that lists each
  /// responder of the group as acknowledged.
  public private(set) var groupReport: AllLinkCleanupReport?

  /// Whether the modem refuses every group command, as it does for a group it has no records for.
  public private(set) var rejectsGroupCommands: Bool = false

  /// Whether the modem accepts a group command and then stops answering, so the command went out
  /// and its cleanups are never reported.
  public private(set) var stopsAnsweringAfterGroupCommand: Bool = false

  /// Every write to a device's database, in order.
  public private(set) var writes: [Write] = []

  /// Devices that reject every request, as an i2CS device does before it's linked to the modem.
  public var unlinkedDevices: Set<InsteonAddress> = []

  /// The devices that stop rejecting the modem once it links to them as controller.
  private var devicesThatJoinAgain: Set<InsteonAddress> = []

  /// Devices that acknowledge writes without storing them.
  public var forgetfulDevices: Set<InsteonAddress> = []

  /// How many more writes each device acknowledges without storing, before it stores them
  /// again.
  public var forgottenWrites: [InsteonAddress: Int] = [:]

  /// How many more writes each device stores before it rejects every request, as an i2CS
  /// device does once its last responder record of the modem is gone.
  public var writesBeforeUnlinking: [InsteonAddress: Int] = [:]

  /// Devices that reject every request once a write leaves them no responder record in use of the
  /// modem, whatever controller records of it they hold, as an i2CS device does.
  public var devicesNeedingAResponderRecord: Set<InsteonAddress> = []

  /// How many more writes each device stores without acknowledging them.
  public var unacknowledgedWrites: [InsteonAddress: Int] = [:]

  /// The addresses of records in each device's database that arrive with a checksum that
  /// fails, as a record damaged on the way does.
  public var damagedRecords: [InsteonAddress: Set<UInt16>] = [:]

  /// Flags each device sets on its own in every record in use written to it.
  public var maintainedFlags: [InsteonAddress: AllLinkRecordFlags] = [:]

  /// Something the modem was asked to do in linking, in order.
  public enum LinkingStep: Hashable, Sendable {

    /// The modem entered linking or unlinking mode.
    case modem(AllLinkMode, AllLinkGroupNumber)

    /// The modem left linking mode.
    case cancel

    /// A device was sent a command, in a standard or extended message.
    case device(InsteonAddress, Command, isExtended: Bool)

  }

  /// The linking steps taken, in order.
  public private(set) var linkingSteps: [LinkingStep] = []

  /// An extended message sent to a device: its command and its user data, integrity bytes
  /// included.
  public struct ExtendedRequest: Hashable, Sendable {

    /// The device it was sent to.
    public let device: InsteonAddress

    /// Its cmd1 and cmd2.
    public let command: Command

    /// Its user data, D1 through D14.
    public let userData: UserData

    /// Creates a request.
    public init(device: InsteonAddress, command: Command, userData: UserData) {

      self.device = device
      self.command = command
      self.userData = userData

    }

  }

  /// Every extended message sent to a device, in order, whatever it does.
  public private(set) var extendedRequests: [ExtendedRequest] = []

  /// The engine each device reports. Devices not listed report i2.
  public var engines: [InsteonAddress: InsteonEngine] = [:]

  /// Engine versions devices report that ``InsteonEngine`` doesn't name, by device.
  public var unknownEngines: [InsteonAddress: UInt8] = [:]

  /// The SET Button Pressed broadcast each device sends in reply to an ID request. Devices not
  /// listed don't reply.
  public var identities: [InsteonAddress: SetButtonPressed] = [:]

  /// The Product Data Response each device sends after it acknowledges Product Data Request.
  /// Devices not listed acknowledge the request and send none.
  public private(set) var productData: [InsteonAddress: ProductData] = [:]

  /// Devices that never complete a link.
  public var silentDevices: Set<InsteonAddress> = []

  /// Devices that acknowledge no standard message, so each one sent to them throws
  /// `ModemError.deviceTimedOut`.
  public var unansweringDevices: Set<InsteonAddress> = []

  /// The command each device acknowledges a standard message with, by the message's cmd1, in
  /// place of the one it was sent.
  public var answers: [InsteonAddress: [UInt8: Command]] = [:]

  /// Devices whose unlinks the modem carries out without reporting them.
  public var unreportedUnlinks: Set<InsteonAddress> = []

  /// The group the modem reports for each device's links, when it isn't the modem's group.
  public var reportedGroups: [InsteonAddress: AllLinkGroupNumber] = [:]

  /// The identity the modem reports for each device it becomes the controller of, as a modem
  /// does in ALL-Linking Completed. A device without one is reported with no identity.
  public var reportedIdentities: [InsteonAddress: ReportedIdentity] = [:]

  /// Whether the modem keeps its own records in step with the links it reports: a controller
  /// or responder record for a link it makes, and none for a link it removes. Defaults to `false`, so
  /// the modem's records change only as a test sets them.
  public var recordsLinks: Bool = false

  /// Each device's level, from the Light On or Light Off it was last sent. Devices not listed
  /// are off.
  public private(set) var levels: [InsteonAddress: UInt8] = [:]

  /// The mode the modem is in, if it's linking.
  private var linkingMode: (mode: AllLinkMode, group: AllLinkGroupNumber)?

  /// The device waiting in linking or unlinking mode, if any.
  private var waitingDevice: (address: InsteonAddress, isUnlinking: Bool)?

  /// How many records were deleted from the modem.
  public private(set) var modemDeletions = 0

  /// The byte each device reports to Get Operating Flags, for devices given one.
  public private(set) var operatingFlags: [InsteonAddress: UInt8] = [:]

  /// A Set Operating Flags cmd2 a device carries out: the bit of its operating flags byte it
  /// sets or clears.
  private struct FlagCommand {

    let bit: UInt8

    let isSet: Bool

  }

  /// The Set Operating Flags commands each device carries out, by cmd2.
  private var flagCommands: [InsteonAddress: [UInt8: FlagCommand]] = [:]

  /// The other bits each device's Set Operating Flags commands change as well, by cmd2, in
  /// the order they were given.
  private var flagSideEffects: [InsteonAddress: [UInt8: [FlagCommand]]] = [:]

  /// The bit of each device's operating flags byte that makes its relay pulse, and the level
  /// the relay returns to.
  private var pulsingBits: [InsteonAddress: (bit: UInt8, restLevel: UInt8)] = [:]

  /// The bits of each device's operating flags byte that each Get Operating Flags request
  /// reports, by the request's cmd2. A request not listed reports the whole byte.
  private var flagQueryMasks: [InsteonAddress: [UInt8: UInt8]] = [:]

  /// Each device's ALL-Link database delta, which changes with every write to its database.
  private var deltas: [InsteonAddress: UInt8] = [:]

  /// How many times each device's whole database was read.
  public private(set) var databaseReads: [InsteonAddress: Int] = [:]

  /// How many times the modem's whole database was read.
  public private(set) var modemDatabaseReads = 0

  /// Whether the modem was asked for its own address.
  public private(set) var wasAskedForItsAddress = false

  /// The streams ``replies()`` returned that are still read, by the order they were made.
  private var subscribers: [Int: AsyncStream<ModemReply>.Continuation] = [:]

  private var nextSubscriber: Int = 0

  /// Creates a modem with no records, whose devices have empty databases.
  public init() {}

  deinit {

    for continuation in subscribers.values {

      continuation.finish()

    }

  }

  /// Sets the byte a device reports to Get Operating Flags.
  public func setOperatingFlags(_ flags: UInt8, of device: InsteonAddress) {

    operatingFlags[device] = flags

  }

  /// Makes a device's reply to one Get Operating Flags request carry only some bits of its
  /// operating flags byte, as a device whose flags are in several bytes reports each byte to
  /// its own request.
  ///
  /// - Parameters:
  ///   - mask: The bits the request reports.
  ///   - query: The request's cmd2.
  ///   - device: The device.
  public func setOperatingFlagsMask(_ mask: UInt8, forQuery query: UInt8, of device: InsteonAddress) {

    flagQueryMasks[device, default: [:]][query] = mask

  }

  /// Makes a device carry out a Set Operating Flags cmd2, standard or extended, by setting or
  /// clearing a bit of the byte it reports to Get Operating Flags.
  ///
  /// A device given one is one whose flags a test follows, so its status requests and its Get
  /// and Set Operating Flags appear in ``linkingSteps`` too, in order with the linking. An
  /// unlinked device rejects Get and Set Operating Flags, as an i2CS device rejects the
  /// modem's direct commands until it holds a link to it.
  ///
  /// - Parameters:
  ///   - command2: The cmd2.
  ///   - bit: The bit it changes.
  ///   - isSet: Whether it sets the bit, rather than clears it.
  ///   - device: The device.
  public func setOperatingFlagCommand(_ command2: UInt8, bit: UInt8, isSet: Bool, of device: InsteonAddress) {

    flagCommands[device, default: [:]][command2] = FlagCommand(bit: bit, isSet: isSet)

  }

  /// Makes a Set Operating Flags cmd2 a device carries out set or clear another bit of its
  /// operating flags byte as well, as a device whose settings depend on each other does.
  ///
  /// The cmd2 needs ``setOperatingFlagCommand(_:bit:isSet:of:)`` too. A cmd2 can be given
  /// several bits, which it changes in the order they were given.
  ///
  /// - Parameters:
  ///   - command2: The cmd2.
  ///   - bit: The other bit it changes.
  ///   - isSet: Whether it sets the other bit, rather than clears it.
  ///   - device: The device.
  public func setOperatingFlagSideEffect(of command2: UInt8, bit: UInt8, isSet: Bool, of device: InsteonAddress) {

    flagSideEffects[device, default: [:]][command2, default: []].append(FlagCommand(bit: bit, isSet: isSet))

  }

  /// Makes a device's relay pulse while a bit of its operating flags is set: Light On or Light
  /// Off switches it only for a moment, so its status reads its rest level again by the time
  /// it's asked, as a relay that doesn't hold a state returns to its rest state by itself.
  ///
  /// - Parameters:
  ///   - bit: The bit.
  ///   - restLevel: The level the relay returns to. Defaults to `0x00`, off.
  ///   - device: The device.
  public func setPulsingBit(_ bit: UInt8, restLevel: UInt8 = 0x00, of device: InsteonAddress) {

    pulsingBits[device] = (bit, restLevel)

  }

  /// Whether a test follows a device's flags, so its status and flag requests are linking
  /// steps.
  private func followsFlags(of device: InsteonAddress) -> Bool {

    flagCommands[device] != nil

  }

  /// Carries out Set Operating Flags for a device given the cmd2, and records it as a linking
  /// step.
  ///
  /// - Parameter recording: Whether to record it as a linking step, rather than leave that to
  ///   the caller. Defaults to `true`.
  /// - Returns: Whether the device has the command.
  private func setOperatingFlags(_ command: Command, of device: InsteonAddress, isExtended: Bool, recording: Bool = true) -> Bool {

    guard command.command1 == 0x20, let flag = flagCommands[device]?[command.command2] else {

      return false

    }

    if recording {

      linkingSteps.append(.device(device, command, isExtended: isExtended))

    }

    for change in [flag] + flagSideEffects[device, default: [:]][command.command2, default: []] {

      let flags: UInt8 = operatingFlags[device, default: 0x00]

      operatingFlags[device] = change.isSet ? flags | change.bit : flags & ~change.bit

    }

    return true

  }

  /// Sets the level a device reports in its acknowledgment of a status request, as if it had
  /// been turned on or off at the device.
  public func setLevel(_ level: UInt8, of device: InsteonAddress) {

    levels[device] = level

  }

  private static let end = AllLinkRecord(flags: [], group: 0x00, address: InsteonAddress(0x00, 0x00, 0x00))

  /// Replaces the modem's own records.
  public func setModemRecords(_ records: [AllLinkRecord]) {

    modemRecords = records

  }

  /// Sets the engine a device reports.
  public func setEngine(_ engine: InsteonEngine, of device: InsteonAddress) {

    engines[device] = engine

  }

  /// Makes a device never complete a link.
  public func setSilent(_ device: InsteonAddress) {

    silentDevices.insert(device)

  }

  /// Makes a device acknowledge a standard message with another command, such as a reply
  /// that doesn't carry what was asked for.
  ///
  /// - Parameters:
  ///   - command: The command the acknowledgment carries.
  ///   - command1: The cmd1 of the messages it answers.
  ///   - device: The device.
  public func setAnswer(_ command: Command, to command1: UInt8, of device: InsteonAddress) {

    answers[device, default: [:]][command1] = command

  }

  /// Makes a device acknowledge no standard message, or acknowledge them again.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - isUnanswering: Whether the device stops acknowledging. Defaults to `true`.
  public func setUnanswering(_ device: InsteonAddress, _ isUnanswering: Bool = true) {

    if isUnanswering {

      unansweringDevices.insert(device)

    } else {

      unansweringDevices.remove(device)

    }

  }

  /// Makes the modem carry out a device's unlinks without reporting them.
  public func setUnlinkUnreported(_ device: InsteonAddress) {

    unreportedUnlinks.insert(device)

  }

  /// Sets the group the modem reports for a device's links.
  public func setReportedGroup(_ group: AllLinkGroupNumber, of device: InsteonAddress) {

    reportedGroups[device] = group

  }

  /// Sets the identity the modem reports for a device it becomes the controller of.
  public func setReportedIdentity(_ identity: ReportedIdentity, of device: InsteonAddress) {

    reportedIdentities[device] = identity

  }

  /// Makes the modem keep its own records in step with the links it reports, or stop.
  ///
  /// - Parameter isRecording: Whether the modem adds and removes its records as it reports
  ///   links. Defaults to `true`.
  public func setRecordsLinks(_ isRecording: Bool = true) {

    recordsLinks = isRecording

  }

  /// Sets an engine version a device reports that `InsteonEngine` doesn't name.
  public func setUnknownEngine(_ version: UInt8, of device: InsteonAddress) {

    unknownEngines[device] = version

  }

  /// Sets the SET Button Pressed broadcast a device sends in reply to an ID request.
  public func setIdentity(_ identity: SetButtonPressed) {

    identities[identity.sender] = identity

  }

  /// Sets the Product Data Response a device sends after it acknowledges Product Data Request.
  public func setProductData(_ data: ProductData) {

    productData[data.sender] = data

  }

  /// A device sends its Product Data Response, if it has one: an extended direct message
  /// with cmd1 `0x03` and cmd2 `0x00`, its key in D2 through D4 and its category and
  /// subcategory in D5 and D6.
  private func sendProductData(of device: InsteonAddress) {

    guard let data = productData[device] else {

      return

    }

    let bytes: [UInt8] = [0x00] + data.productKey.bytes + [data.category.rawValue, data.subcategory.rawValue, 0xFF, 0xFF]
      + (data.userDefined + Array(repeating: 0x00, count: 6)).prefix(6)

    guard let userData = try? UserData(bytes) else {

      return

    }

    let response = ReceivedMessage(
      sender: device,
      destination: address,
      flags: MessageFlags(messageType: .direct),
      command: Command(command1: 0x03, command2: 0x00),
      userData: userData
    )

    for subscriber in subscribers.values {

      subscriber.yield(.messageReceived(response))

    }

  }

  /// A device broadcasts a command to one of its ALL-Link groups, as a sensor does when it reports.
  public func broadcastGroupCommand(from device: InsteonAddress, group: UInt8, command1: UInt8) {

    let broadcast = ReceivedMessage(
      sender: device,
      destination: InsteonAddress(0x00, 0x00, group),
      flags: MessageFlags(messageType: .allLinkBroadcast),
      command: Command(command1: command1, command2: 0x00)
    )

    for subscriber in subscribers.values {

      subscriber.yield(.messageReceived(broadcast))

    }

  }

  /// A device broadcasts its identity, if it has one.
  public func broadcastIdentity(of device: InsteonAddress) {

    guard let identity = identities[device] else {

      return

    }

    let broadcast = ReceivedMessage(
      sender: device,
      destination: InsteonAddress(identity.category.rawValue, identity.subcategory.rawValue, identity.firmwareVersion?.rawValue ?? 0xFF),
      flags: MessageFlags(messageType: .broadcast),
      command: Command(command1: identity.role.rawValue, command2: 0x00)
    )

    for subscriber in subscribers.values {

      subscriber.yield(.messageReceived(broadcast))

    }

  }

  /// Someone presses a device's SET button: it enters linking mode, or unlinking mode.
  public func pressSetButton(of device: InsteonAddress, unlinking: Bool = false) {

    waitingDevice = (device, unlinking)
    completeLink()

  }

  /// Times out the modem's linking mode, as a real modem has been seen to: it leaves the mode
  /// and reports a completion with link code `0xFE`, group 0 and the address of the device linked
  /// last.
  ///
  /// - Parameter lastLinked: The address the report names.
  public func timeOutLinking(lastLinked: InsteonAddress) {

    linkingMode = nil

    let report = AllLinkingCompleted(linkCode: 0xFE, group: 0, address: lastLinked, category: nil, subcategory: nil, firmwareVersion: nil)

    for subscriber in subscribers.values {

      subscriber.yield(.allLinkingCompleted(report))

    }

  }

  /// Replaces a device's records, by address.
  public func setDatabase(_ records: [UInt16: AllLinkRecord], of device: InsteonAddress) {

    databases[device] = records

  }

  /// Makes a device reject every request, as an i2CS device does before it's linked to the modem.
  public func setUnlinked(_ device: InsteonAddress) {

    unlinkedDevices.insert(device)

  }

  /// Makes a device reject every request until it's linked to the modem as controller, as an i2CS
  /// device that lost its record of the modem does. Linking commands are taken all along.
  public func setUnlinkedUntilLinked(_ device: InsteonAddress) {

    unlinkedDevices.insert(device)
    devicesThatJoinAgain.insert(device)

  }

  /// Makes the record at an address in a device's database arrive with a checksum that fails,
  /// or arrive whole again.
  ///
  /// - Parameters:
  ///   - isDamaged: Whether the record arrives damaged.
  ///   - address: The record's address in the device's database.
  ///   - device: The device.
  public func setDamaged(_ isDamaged: Bool, record address: UInt16, of device: InsteonAddress) {

    if isDamaged {

      damagedRecords[device, default: []].insert(address)

    } else {

      _ = damagedRecords[device]?.remove(address)

    }

  }

  /// The record at an address in a device's database as it arrives, with its checksum.
  private func arrivingRecord(of device: InsteonAddress, at address: UInt16) -> AllLinkRecordResponse {

    AllLinkRecordResponse(
      sender: device,
      address: address,
      record: record(of: device, at: address),
      hasIntactChecksum: !(damagedRecords[device]?.contains(address) ?? false)
    )

  }

  /// Makes a device acknowledge writes without storing them.
  public func setForgetful(_ device: InsteonAddress) {

    forgetfulDevices.insert(device)

  }

  /// Makes a device acknowledge its next `count` writes without storing them, then store
  /// writes again.
  public func setForgetful(_ device: InsteonAddress, writes count: Int) {

    forgottenWrites[device] = count

  }

  /// Makes a device reject every request once it has stored `count` more writes, as an i2CS
  /// device does once its last responder record of the modem is gone.
  public func setUnlinked(_ device: InsteonAddress, afterWrites count: Int) {

    writesBeforeUnlinking[device] = count

  }

  /// Makes a device reject every request once a write leaves it no responder record in use of the
  /// modem, even while it holds a controller record of it, as an i2CS device does.
  public func setNeedsResponderRecord(_ device: InsteonAddress) {

    devicesNeedingAResponderRecord.insert(device)

  }

  /// Whether a device's database holds a responder record in use that names the modem.
  private func holdsResponderRecordOfModem(_ device: InsteonAddress) -> Bool {

    databases[device, default: [:]].values.contains { (record: AllLinkRecord) -> Bool in

      record.address == address && record.flags.contains(.inUse) && !record.flags.contains(.controller)

    }

  }

  /// Makes a device store its next `count` writes without acknowledging them, so the modem
  /// reports that it didn't answer.
  public func setUnacknowledged(_ device: InsteonAddress, writes count: Int) {

    unacknowledgedWrites[device] = count

  }

  /// The device sets `flags` in every record in use written to it, as an i3 device may set its
  /// fast fail and smart hop bits.
  public func setMaintainedFlags(_ flags: AllLinkRecordFlags, of device: InsteonAddress) {

    maintainedFlags[device] = flags

  }

  /// Someone changes a device's database without the linker, such as by pressing its SET
  /// button, so its delta changes.
  public func changeDatabase(of device: InsteonAddress) {

    deltas[device, default: 0] &+= 1

  }

  /// The record at an address in a device's database, or the record that marks the end of the database.
  public func record(of device: InsteonAddress, at address: UInt16) -> AllLinkRecord {

    databases[device]?[address] ?? Self.end

  }

  /// Runs `hook` before each operation the modem carries out, or stops running one.
  ///
  /// The hook can wait, to hold the operation while a test does something else, such as
  /// canceling the task that asked for it, or throw, to fail the operation with its error.
  /// Cancellation is checked after the hook returns.
  ///
  /// - Parameter hook: What to run, or `nil` for nothing.
  public func setBeforeOperation(_ hook: (@Sendable (Operation) async throws -> Void)?) {

    beforeOperation = hook

  }

  /// Makes a canceled task's operations throw `CancellationError`, or be carried out anyway.
  public func setHonorsCancellation(_ honors: Bool) {

    honorsCancellation = honors

  }

  /// Runs the hook for an operation, then checks for cancellation.
  private func begin(_ operation: Operation) async throws {

    if let beforeOperation {

      try await beforeOperation(operation)

    }

    try checkCancellation()

  }

  /// Throws `CancellationError` if the task is canceled and the modem honors cancellation.
  private func checkCancellation() throws {

    if honorsCancellation {

      try Task.checkCancellation()

    }

  }

  /// Sets the cleanup report group commands answer with.
  ///
  /// - Parameter report: The report, or `nil` for one that lists each responder as acknowledged.
  public func setGroupReport(_ report: AllLinkCleanupReport?) {

    groupReport = report

  }

  /// Makes the modem accept each group command and then stop answering, or answer again.
  public func setStopsAnsweringAfterGroupCommand(_ stops: Bool) {

    stopsAnsweringAfterGroupCommand = stops

  }

  /// Makes the modem refuse every group command, or accept them again.
  public func setRejectsGroupCommands(_ rejects: Bool) {

    rejectsGroupCommands = rejects

  }

  // MARK: - LinkingModem

  /// Records a command broadcast to a group and answers with its cleanup report.
  ///
  /// - Throws: `ModemError.rejected` for a group the modem has no controller records for, or
  ///   while ``setRejectsGroupCommands(_:)`` is on, the error of the hook
  ///   ``setBeforeOperation(_:)`` set, or `CancellationError` if the task is canceled.
  public func sendAllLinkCommand(group: AllLinkGroupNumber, command: Command, wait: AllLinkCleanupWait) async throws -> AllLinkCleanupReport {

    try await begin(.sendAllLinkCommand(group: group, command: command))

    var responders: [InsteonAddress] = []

    for record in modemRecords where record.flags.contains(.controller) && record.flags.contains(.inUse) && record.group == group && !responders.contains(record.address) {

      responders.append(record.address)

    }

    guard !rejectsGroupCommands, !responders.isEmpty else {

      throw ModemError.rejected(.sendAllLinkCommand)

    }

    groupCommands.append(GroupCommand(group: group, command: command, wait: wait))

    if stopsAnsweringAfterGroupCommand {

      throw ModemError.timedOut(.sendAllLinkCommand)

    }

    return groupReport ?? AllLinkCleanupReport(acknowledged: responders, unacknowledged: [], isComplete: true)

  }

  /// Returns the modem's address, category, subcategory and firmware version, and records
  /// that it was asked.
  public func modemInfo() async throws -> ModemInfo {

    try checkCancellation()

    wasAskedForItsAddress = true

    return ModemInfo(address: address, category: .networkBridges, subcategory: 0x7E, firmwareVersion: 0x9E)

  }

  /// Carries out a serial command: changes the modem's own records, or enters or leaves
  /// linking mode. Other commands are accepted and do nothing.
  ///
  /// - Throws: The error of the hook ``setBeforeOperation(_:)`` set, `CancellationError` if
  ///   the task is canceled, or `ModemError.rejected` for a record the modem can't delete.
  public func send(_ command: SerialCommand) async throws {

    try await begin(.send(command))

    switch command {
    case let .manageAllLinkRecord(action, record):
      try manage(record, action: action)
    case let .startAllLinking(mode, group):
      linkingSteps.append(.modem(mode, group))
      linkingMode = (mode, group)
      completeLink()
    case .cancelAllLinking:
      linkingSteps.append(.cancel)
      linkingMode = nil
    default:
      break
    }

  }

  /// Answers a standard message as the device it's sent to would: a status request with the
  /// device's delta and level, Get Insteon Engine Version with its engine, ID Request with an
  /// acknowledgment and then its SET Button Pressed broadcast, Light On and Light Off by
  /// setting its level, Set Operating Flags with a cmd2 ``setOperatingFlagCommand(_:bit:isSet:of:)``
  /// gave it by changing its flags, and a linking command by entering linking mode.
  ///
  /// - Throws: `ModemError.deviceTimedOut` for a device that acknowledges nothing, and
  ///   `ModemError.deviceRejected` for a request an unlinked device rejects.
  public func request(_ message: StandardMessage, timeout: Duration) async throws -> ReceivedMessage {

    try await begin(.standardRequest(message))

    let device = message.destination
    var command2 = message.command.command2

    guard !unansweringDevices.contains(device) else {

      throw ModemError.deviceTimedOut(device)

    }

    if message.command.command1 == 0x19 {

      if followsFlags(of: device) {

        linkingSteps.append(.device(device, message.command, isExtended: false))

      }

      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      // A status request's acknowledgment carries the database delta in cmd1 and the level
      // in cmd2.
      return ReceivedMessage(
        sender: device,
        destination: address,
        flags: MessageFlags(messageType: .directAcknowledgment),
        command: Command(command1: deltas[device, default: 0], command2: levels[device, default: 0x00])
      )

    }

    if message.command.command1 == 0x0D {

      linkingSteps.append(.device(device, message.command, isExtended: false))

      // An i2CS device rejects a modem it isn't linked to.
      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      command2 = unknownEngines[device] ?? (engines[device] ?? .i2).rawValue

    } else if message.command.command1 == 0x10 {

      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      // The device acknowledges, then broadcasts its identity.
      broadcastIdentity(of: device)

    } else if message.command == Command(command1: 0x03, command2: 0x00) {

      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      // The device acknowledges, then sends its product data.
      sendProductData(of: device)

    } else if message.command.command1 == 0x1F, let flags = operatingFlags[device] {

      if followsFlags(of: device) {

        linkingSteps.append(.device(device, message.command, isExtended: false))

      }

      // An i2CS device rejects a modem it isn't linked to.
      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      // A device given operating flags reports them, whatever the query, but for the bits a
      // request is limited to.
      command2 = flags & (flagQueryMasks[device]?[message.command.command2] ?? 0xFF)

    } else if [0x11, 0x13].contains(message.command.command1) {

      linkingSteps.append(.device(device, message.command, isExtended: false))

      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      levels[device] = message.command.command1 == 0x11 ? message.command.command2 : 0x00

      // A pulsing relay returns to its rest level before it's asked for its status.
      if let pulsing = pulsingBits[device], operatingFlags[device, default: 0x00] & pulsing.bit != 0 {

        levels[device] = pulsing.restLevel

      }

    } else if message.command.command1 == 0x20, flagCommands[device]?[message.command.command2] != nil {

      linkingSteps.append(.device(device, message.command, isExtended: false))

      guard !unlinkedDevices.contains(device) else {

        throw ModemError.deviceRejected(device, .notLinked)

      }

      _ = setOperatingFlags(message.command, of: device, isExtended: false, recording: false)

    } else {

      enterLinking(device, message.command, isExtended: false)

    }

    return ReceivedMessage(
      sender: device,
      destination: address,
      flags: MessageFlags(messageType: .directAcknowledgment),
      command: answers[device]?[message.command.command1] ?? Command(command1: message.command.command1, command2: command2)
    )

  }

  /// Answers an extended message as the device it's sent to would: a linking command enters
  /// linking mode, Set Operating Flags with a cmd2 ``setOperatingFlagCommand(_:bit:isSet:of:)``
  /// gave it changes its flags, and a write to its ALL-Link database stores the record, unless
  /// the device forgets writes.
  ///
  /// - Throws: `ModemError.deviceRejected` for a message an unlinked device rejects.
  public func request(_ message: ExtendedMessage, timeout: Duration) async throws -> ReceivedMessage {

    try await begin(.extendedRequest(message))

    let device = message.destination

    extendedRequests.append(ExtendedRequest(device: device, command: message.command, userData: message.userData))

    if [0x09, 0x0A].contains(message.command.command1) {

      enterLinking(device, message.command, isExtended: true)

      return ReceivedMessage(
        sender: device,
        destination: address,
        flags: MessageFlags(messageType: .directAcknowledgment),
        command: message.command
      )

    }

    guard !unlinkedDevices.contains(device) else {

      throw ModemError.deviceRejected(device, .notLinked)

    }

    _ = setOperatingFlags(message.command, of: device, isExtended: true)

    let data = message.userData

    if message.command == ExtendedDirectCommand.readWriteAllLinkDatabase.command, data[2] == 0x02 {

      let recordAddress = UInt16(data[3]) << 8 | UInt16(data[4])

      writes.append(Write(device: device, address: recordAddress))

      let forgets: Bool = forgetfulDevices.contains(device) || forgottenWrites[device, default: 0] > 0

      if forgottenWrites[device, default: 0] > 0 {

        forgottenWrites[device, default: 0] -= 1

      }

      if !forgets {

        changeDatabase(of: device)
        databases[device, default: [:]][recordAddress] = AllLinkRecord(
          flags: AllLinkRecordFlags(rawValue: data[6]).union(data[6] & 0x80 != 0 ? maintainedFlags[device, default: []] : []),
          group: AllLinkGroupNumber(rawValue: data[7]),
          address: InsteonAddress(data[8], data[9], data[10]),
          data1: data[11],
          data2: data[12],
          data3: data[13]
        )

        if let left = writesBeforeUnlinking[device] {

          writesBeforeUnlinking[device] = left > 1 ? left - 1 : nil

          if left <= 1 {

            unlinkedDevices.insert(device)

          }

        }

        if devicesNeedingAResponderRecord.contains(device), !holdsResponderRecordOfModem(device) {

          unlinkedDevices.insert(device)

        }

        if unacknowledgedWrites[device, default: 0] > 0 {

          unacknowledgedWrites[device, default: 0] -= 1

          throw ModemError.deviceTimedOut(device)

        }

      }

    }

    return ReceivedMessage(
      sender: device,
      destination: address,
      flags: MessageFlags(messageType: .directAcknowledgment),
      command: message.command
    )

  }

  /// Returns the record at an address in a device's database, where `0x0000` asks for the
  /// first record, at `0x0FFF`.
  ///
  /// - Throws: `ModemError.deviceRejected` for an unlinked device.
  public func readAllLinkRecord(of device: InsteonAddress, at address: UInt16, timeout: Duration) async throws -> AllLinkRecordResponse {

    try checkCancellation()

    guard !unlinkedDevices.contains(device) else {

      throw ModemError.deviceRejected(device, .notLinked)

    }

    let recordAddress: UInt16 = address == 0x0000 ? 0x0FFF : address

    return arrivingRecord(of: device, at: recordAddress)

  }

  /// Returns the modem's own records for a group and device.
  public func allLinkRecords(group: AllLinkGroupNumber, device: InsteonAddress) async throws -> [AllLinkRecord] {

    try checkCancellation()

    return modemRecords.filter { $0.group == group && $0.address == device }

  }

  /// Returns the modem's own records as they were when the read began, and counts the read.
  public func allLinkRecords() async throws -> [AllLinkRecord] {

    try checkCancellation()

    // The records are read before the hook runs, so a test can change them while the read
    // is in progress.
    let records: [AllLinkRecord] = modemRecords
    modemDatabaseReads += 1

    try await begin(.readModemDatabase)

    return records

  }

  /// Returns a device's records from `0x0FFF` down, ending with the record that marks the
  /// end of its database, and counts the read.
  ///
  /// - Throws: `ModemError.deviceRejected` for an unlinked device.
  public func readAllLinkDatabase(of device: InsteonAddress, timeout: Duration) async throws -> [AllLinkRecordResponse] {

    try checkCancellation()

    guard !unlinkedDevices.contains(device) else {

      throw ModemError.deviceRejected(device, .notLinked)

    }

    databaseReads[device, default: 0] += 1

    var responses: [AllLinkRecordResponse] = []
    var recordAddress: UInt16 = 0x0FFF

    while true {

      let response: AllLinkRecordResponse = arrivingRecord(of: device, at: recordAddress)

      responses.append(response)

      guard !response.isEndOfDatabase, recordAddress > 8 else {

        return responses

      }

      recordAddress -= 8

    }

  }

  /// Returns a stream of the broadcasts and link reports the modem sends after this call.
  ///
  /// The stream finishes when the modem is released, and stops being fed once its reader
  /// stops reading.
  public func replies() -> AsyncStream<ModemReply> {

    let (stream, continuation) = AsyncStream<ModemReply>.makeStream()
    let id: Int = nextSubscriber

    nextSubscriber += 1
    subscribers[id] = continuation

    continuation.onTermination = { [weak self] (_: AsyncStream<ModemReply>.Continuation.Termination) -> Void in

      guard let self else {

        return

      }

      Task {

        await self.removeSubscriber(id)

      }

    }

    return stream

  }

  /// Stops feeding a stream whose reader stopped reading.
  private func removeSubscriber(_ id: Int) {

    subscribers[id] = nil

  }

  // MARK: - Linking

  private func enterLinking(_ device: InsteonAddress, _ command: Command, isExtended: Bool) {

    linkingSteps.append(.device(device, command, isExtended: isExtended))

    switch command.command1 {
    case 0x09, 0x0A:
      waitingDevice = (device, command.command1 == 0x0A)
      completeLink()
    case 0x08:
      waitingDevice = nil
    default:
      break
    }

  }

  /// Reports a link once the modem and a device are both in linking mode.
  private func completeLink() {

    guard let linking = linkingMode, let waiting = waitingDevice else {

      return

    }

    if waiting.isUnlinking, unreportedUnlinks.contains(waiting.address) {

      modemRecords.removeAll { $0.address == waiting.address && $0.group == linking.group && !$0.flags.contains(.controller) }
      linkingMode = nil
      waitingDevice = nil

      return

    }

    guard !silentDevices.contains(waiting.address) else {

      return

    }

    let linkCode = linking.mode == .delete || waiting.isUnlinking ? 0xFF : linking.mode.rawValue
    // A modem reports the device's identity only when it became the controller.
    let identity: ReportedIdentity? = linkCode == AllLinkMode.controller.rawValue ? reportedIdentities[waiting.address] : nil
    let link = AllLinkingCompleted(
      linkCode: linkCode,
      group: reportedGroups[waiting.address] ?? linking.group,
      address: waiting.address,
      category: identity?.category,
      subcategory: identity?.subcategory,
      firmwareVersion: identity?.firmwareVersion
    )

    linkingMode = nil
    waitingDevice = nil

    // A device that joins the modem's group memorizes its level as the link's data.
    if linkCode == AllLinkMode.controller.rawValue {

      memorizeResponderLink(of: waiting.address, group: link.group)

      if devicesThatJoinAgain.remove(waiting.address) != nil {

        unlinkedDevices.remove(waiting.address)

      }

    }

    if recordsLinks {

      recordLink(link, modemMode: linking.mode)

    }

    for subscriber in subscribers.values {

      subscriber.yield(.allLinkingCompleted(link))

    }

  }

  /// Adds the modem's record for a link it reports, or removes the record of a link it removed:
  /// its controller record when it was in unlinking mode, and its responder record when it
  /// joined a device that was.
  private func recordLink(_ link: AllLinkingCompleted, modemMode: AllLinkMode) {

    switch link.mode {
    case .controller?:
      addModemRecord(AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xE2), group: link.group, address: link.address))
    case .responder?:
      addModemRecord(AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xA2), group: link.group, address: link.address))
    case .delete?:
      let removesController: Bool = modemMode == .delete

      modemRecords.removeAll { (record: AllLinkRecord) -> Bool in

        record.address == link.address && record.group == link.group && record.flags.contains(.controller) == removesController

      }
    default:
      break
    }

  }

  /// Adds a record to the modem's own database, unless one for the same device, group and role
  /// is there.
  private func addModemRecord(_ record: AllLinkRecord) {

    let isController: Bool = record.flags.contains(.controller)
    let isThere: Bool = modemRecords.contains { (stored: AllLinkRecord) -> Bool in

      stored.address == record.address && stored.group == record.group && stored.flags.contains(.controller) == isController

    }

    if !isThere {

      modemRecords.append(record)

    }

  }

  /// Adds a responder record of the modem to a device's database, after its last record, with
  /// the device's level as Data 1.
  private func memorizeResponderLink(of device: InsteonAddress, group: AllLinkGroupNumber) {

    let count: Int = databases[device]?.count ?? 0
    let recordAddress: UInt16 = 0x0FFF - UInt16(count) * 8

    databases[device, default: [:]][recordAddress] = AllLinkRecord(
      flags: AllLinkRecordFlags(rawValue: 0xA2),
      group: group,
      address: address,
      data1: levels[device, default: 0x00],
      data2: 0x1C,
      data3: 0x01
    )

  }

  // MARK: - The modem's database

  private func manage(_ record: AllLinkRecord, action: AllLinkRecordAction) throws {

    switch action {
    case .modifyFirstControllerOrAdd, .modifyFirstResponderOrAdd:
      let isController = action == .modifyFirstControllerOrAdd

      var stored = record

      if isController {

        stored.flags.insert(.controller)

      } else {

        stored.flags.remove(.controller)

      }

      if let index = modemRecords.firstIndex(where: {

        $0.group == record.group && $0.address == record.address && $0.flags.contains(.controller) == isController

      }) {

        modemRecords[index] = stored

      } else {

        modemRecords.append(stored)

      }
    case .deleteFirst:
      // The modem matches a record to delete by its group and address, and NAKs when there's none.
      guard let index = modemRecords.firstIndex(where: { $0.group == record.group && $0.address == record.address }) else {

        throw ModemError.rejected(.manageAllLinkRecord)

      }

      modemRecords.remove(at: index)
      modemDeletions += 1
    default:
      break
    }

  }

}
