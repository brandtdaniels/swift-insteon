import InsteonLinking
import InsteonModem
import InsteonProtocol

/// A modem that holds a few made-up devices in memory.
///
/// Each device answers Light On, Light Off and Light Status Request, and keeps the level it was
/// given. The modem's ALL-Link database holds a controller record for each scene member, and
/// each member's database holds the matching responder record. Both databases take writes, so a
/// scene's members can be added and removed: a device's record is written with Read/Write
/// ALL-Link Database, and the modem's with Manage ALL-Link Record.
actor DemoModem: LinkingModem {

  private let address: InsteonAddress
  private var levels: [InsteonAddress: UInt8]
  private var modemRecords: [AllLinkRecord]
  /// Each device's records by address, counting down by 8 from `0x0FFF`. An address that was never
  /// written holds the record that marks the end of the database.
  private var memberRecords: [InsteonAddress: [UInt16: AllLinkRecord]]

  /// Creates a modem for these devices and scenes.
  ///
  /// - Parameters:
  ///   - address: The modem's address.
  ///   - devices: The devices, all off.
  ///   - scenes: Each scene's group and its members.
  init(
    address: InsteonAddress = DemoNetwork.modem,
    devices: [InsteonAddress] = DemoNetwork.devices.map(\.address),
    scenes: [DemoNetwork.Scene] = DemoNetwork.scenes
  ) {

    self.address = address
    self.levels = Dictionary(uniqueKeysWithValues: devices.map { ($0, 0x00) })

    var controllers: [AllLinkRecord] = []
    var responders: [InsteonAddress: [UInt16: AllLinkRecord]] = [:]

    for scene in scenes {

      for member in scene.members {

        controllers.append(AllLinkRecord(flags: [.inUse, .controller, .usedBefore], group: scene.group, address: member, data1: 0x00))
        let held: Int = responders[member, default: [:]].count
        responders[member, default: [:]][0x0FFF - UInt16(held) * 8] = AllLinkRecord(flags: [.inUse, .usedBefore], group: scene.group, address: address, data1: 0xFF, data2: 0x1F, data3: 0x01)

      }

    }

    self.modemRecords = controllers
    self.memberRecords = responders

  }

  func send(_ command: SerialCommand) async throws {

    guard case let .manageAllLinkRecord(action, record) = command else {

      return

    }

    switch action {

    case .modifyFirstControllerOrAdd, .modifyFirstResponderOrAdd:
      let isController: Bool = action == .modifyFirstControllerOrAdd
      var stored: AllLinkRecord = record

      if isController {

        stored.flags.insert(.controller)

      } else {

        stored.flags.remove(.controller)

      }

      if let index = modemRecords.firstIndex(where: { $0.group == record.group && $0.address == record.address && $0.flags.contains(.controller) == isController }) {

        modemRecords[index] = stored

      } else {

        modemRecords.append(stored)

      }

    case .deleteFirst:
      guard let index = modemRecords.firstIndex(where: { $0.group == record.group && $0.address == record.address }) else {

        throw ModemError.rejected(.manageAllLinkRecord)

      }

      modemRecords.remove(at: index)

    default:
      break

    }

  }

  func modemInfo() async throws -> ModemInfo {

    ModemInfo(address: address, category: .networkBridges, subcategory: 0x7E, firmwareVersion: 0x9E)

  }

  func request(_ message: StandardMessage, timeout: Duration) async throws -> ReceivedMessage {

    let device: InsteonAddress = message.destination

    guard levels[device] != nil else {

      throw ModemError.deviceTimedOut(device)

    }

    let sent: Command = message.command

    switch sent.command1 {

    case 0x11, 0x12:
      levels[device] = sent.command2

    case 0x13, 0x14:
      levels[device] = 0x00

    case 0x0D:
      // Get Insteon Engine Version's acknowledgment carries the engine in cmd2, and the demo's devices are i2CS.
      return acknowledgment(from: device, Command(command1: 0x0D, command2: InsteonEngine.i2cs.rawValue))

    case 0x19:
      // A status request's acknowledgment carries the database delta in cmd1 and the level in cmd2.
      return acknowledgment(from: device, Command(command1: 0x00, command2: levels[device] ?? 0x00))

    default:
      break

    }

    return acknowledgment(from: device, sent)

  }

  func request(_ message: ExtendedMessage, timeout: Duration) async throws -> ReceivedMessage {

    guard levels[message.destination] != nil else {

      throw ModemError.deviceTimedOut(message.destination)

    }

    let data: UserData = message.userData

    // Read/Write ALL-Link Database, write: D3 is 0x02, D4 and D5 the record's address, D7 through D14 the record.
    if message.command == ExtendedDirectCommand.readWriteAllLinkDatabase.command, data[2] == 0x02 {

      memberRecords[message.destination, default: [:]][UInt16(data[3]) << 8 | UInt16(data[4])] = AllLinkRecord(
        flags: AllLinkRecordFlags(rawValue: data[6]), group: AllLinkGroupNumber(rawValue: data[7]),
        address: InsteonAddress(data[8], data[9], data[10]), data1: data[11], data2: data[12], data3: data[13])

    }

    return acknowledgment(from: message.destination, message.command)

  }

  func readAllLinkDatabase(of device: InsteonAddress, timeout: Duration) async throws -> [AllLinkRecordResponse] {

    guard levels[device] != nil else {

      throw ModemError.deviceTimedOut(device)

    }

    var responses: [AllLinkRecordResponse] = []
    var recordAddress: UInt16 = 0x0FFF

    while true {

      let response: AllLinkRecordResponse = record(of: device, at: recordAddress)

      responses.append(response)

      guard !response.isEndOfDatabase, recordAddress > 8 else {

        return responses

      }

      recordAddress -= 8

    }

  }

  func readAllLinkRecord(of device: InsteonAddress, at address: UInt16, timeout: Duration) async throws -> AllLinkRecordResponse {

    guard levels[device] != nil else {

      throw ModemError.deviceTimedOut(device)

    }

    return record(of: device, at: address == 0x0000 ? 0x0FFF : address)

  }

  func allLinkRecords(group: AllLinkGroupNumber, device: InsteonAddress) async throws -> [AllLinkRecord] {

    modemRecords.filter { $0.group == group && $0.address == device }

  }

  func allLinkRecords() async throws -> [AllLinkRecord] {

    modemRecords

  }

  func sendAllLinkCommand(group: AllLinkGroupNumber, command: Command, wait: AllLinkCleanupWait) async throws -> AllLinkCleanupReport {

    var members: [InsteonAddress] = []

    for record in modemRecords where record.flags.contains(.controller) && record.group == group && !members.contains(record.address) {

      members.append(record.address)

    }

    guard !members.isEmpty else {

      throw ModemError.rejected(.sendAllLinkCommand)

    }

    for member in members {

      switch command.command1 {

      case 0x11, 0x12:
        levels[member] = command.command2

      case 0x13, 0x14:
        levels[member] = 0x00

      default:
        break

      }

    }

    return AllLinkCleanupReport(acknowledged: members, unacknowledged: [], isComplete: true)

  }

  func replies() async -> AsyncStream<ModemReply> {

    AsyncStream<ModemReply> { _ in }

  }

  /// The record that marks the end of a database.
  private static let end = AllLinkRecord(flags: [], group: 0x00, address: InsteonAddress(0x00, 0x00, 0x00))

  private func record(of device: InsteonAddress, at address: UInt16) -> AllLinkRecordResponse {

    AllLinkRecordResponse(sender: device, address: address, record: memberRecords[device]?[address] ?? Self.end, hasIntactChecksum: true)

  }

  private func acknowledgment(from device: InsteonAddress, _ command: Command) -> ReceivedMessage {

    ReceivedMessage(sender: device, destination: address, flags: MessageFlags(messageType: .directAcknowledgment), command: command)

  }

}
