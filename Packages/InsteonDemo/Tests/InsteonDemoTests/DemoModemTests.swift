import InsteonLinking
import InsteonModem
import InsteonProtocol
import Testing

@testable import InsteonDemo

/// The demo modem answers as a modem and devices do, for the few commands the service sends.
@Suite(.timeLimit(.minutes(1)))
struct DemoModemTests {
  private let lamp = DemoNetwork.lamp
  private let modem = DemoModem()

  private func status(of device: InsteonAddress) async throws -> UInt8 {
    let reply = try await modem.request(StandardMessage(to: device, command: Command(command1: 0x19, command2: 0x00)), timeout: .seconds(1))
    return reply.command.command2
  }

  @Test func aDeviceStartsOff() async throws {
    #expect(try await status(of: lamp) == 0x00)
  }

  @Test func lightOnSetsTheLevelTheNextStatusReports() async throws {
    _ = try await modem.request(StandardMessage(to: lamp, command: Command(command1: 0x11, command2: 0xFF)), timeout: .seconds(1))

    #expect(try await status(of: lamp) == 0xFF)
  }

  @Test func lightOnAtALevelDimsToIt() async throws {
    _ = try await modem.request(StandardMessage(to: lamp, command: Command(command1: 0x11, command2: 0x80)), timeout: .seconds(1))

    #expect(try await status(of: lamp) == 0x80)
  }

  @Test func lightOffTurnsItOff() async throws {
    _ = try await modem.request(StandardMessage(to: lamp, command: Command(command1: 0x11, command2: 0xFF)), timeout: .seconds(1))
    _ = try await modem.request(StandardMessage(to: lamp, command: Command(command1: 0x13, command2: 0x00)), timeout: .seconds(1))

    #expect(try await status(of: lamp) == 0x00)
  }

  @Test func aDeviceThatIsNotInTheDemoDoesNotAnswer() async {
    let stranger = InsteonAddress(0x01, 0x02, 0x03)

    await #expect(throws: ModemError.deviceTimedOut(stranger)) {
      _ = try await modem.request(StandardMessage(to: stranger, command: Command(command1: 0x19, command2: 0x00)), timeout: .seconds(1))
    }
  }

  @Test func theModemControlsTheScenesAndEachMemberRespondsToThem() async throws {
    let records = try await modem.allLinkRecords()
    let scenes = Dictionary(grouping: records.filter { $0.flags.contains(.controller) }, by: \.group)

    #expect(scenes.count >= 2)
    #expect(scenes.values.allSatisfy { $0.count >= 1 })

    let member = try #require(scenes.values.first?.first).address
    let database = try await modem.readAllLinkDatabase(of: member, timeout: .seconds(1))
    let responders = database.filter { $0.record.flags.contains(.inUse) && !$0.record.flags.contains(.controller) }

    #expect(!responders.isEmpty)
    #expect(database.last?.isEndOfDatabase == true)
  }

  // MARK: Databases

  private let outsider = InsteonAddress(0x7E, 0x00, 0x99)

  @Test func deletingTheFirstRecordOfAGroupAndAddressTakesOnlyOneOfTwoRecordsAsTheModemDoes() async throws {
    // Delete First names a group and an address and takes the first record found, whatever its role, so a device that is
    // both controller and responder of one group keeps the other record.
    let controller = AllLinkRecord(flags: [.inUse, .controller, .usedBefore], group: 30, address: lamp, data1: 0x00)
    let responder = AllLinkRecord(flags: [.inUse, .usedBefore], group: 30, address: lamp, data1: 0x00)
    try await modem.send(.manageAllLinkRecord(action: .modifyFirstControllerOrAdd, record: controller))
    try await modem.send(.manageAllLinkRecord(action: .modifyFirstResponderOrAdd, record: responder))

    try await modem.send(.deleteFirstAllLinkRecord(group: 30, address: lamp))

    let left = try await modem.allLinkRecords(group: 30, device: lamp)
    #expect(left.count == 1 && left.first?.flags.contains(.controller) == false)
  }

  @Test func aWriteToADeviceTheDemoDoesNotHaveIsRefusedAsAReadIs() async throws {
    let bytes: [UInt8] = [0, 0, 0x02, 0x0F, 0xEF, 0x08, 0xA2, 0x14, 0x7E, 0x00, 0x01, 0xFF, 0x1F, 0x01]
    let write = ExtendedMessage(to: outsider, command: ExtendedDirectCommand.readWriteAllLinkDatabase.command, userData: try UserData(bytes), integrity: UnprotectedIntegrity())

    await #expect(throws: ModemError.deviceTimedOut(outsider)) { _ = try await modem.request(write, timeout: .seconds(1)) }
    await #expect(throws: ModemError.deviceTimedOut(outsider)) { _ = try await modem.readAllLinkDatabase(of: outsider, timeout: .seconds(1)) }
  }

  @Test func aFreedSlotInTheMiddleOfADeviceDatabaseDoesNotHideTheRecordsBelowIt() async throws {
    let freed = AllLinkRecord(flags: [.usedBefore], group: 20, address: DemoNetwork.modem, data1: 0xFF, data2: 0x1F, data3: 0x01)
    var bytes: [UInt8] = [0, 0, 0x02, 0x0F, 0xFF, 0x08, freed.flags.rawValue, 20, DemoNetwork.modem.high, DemoNetwork.modem.middle, DemoNetwork.modem.low, 0xFF, 0x1F, 0x01]
    bytes[2] = 0x02
    let write = ExtendedMessage(to: lamp, command: ExtendedDirectCommand.readWriteAllLinkDatabase.command, userData: try UserData(bytes), integrity: UnprotectedIntegrity())
    _ = try await modem.request(write, timeout: .seconds(1))

    let read = try await modem.readAllLinkDatabase(of: lamp, timeout: .seconds(1))

    #expect(read.map(\.address) == [0x0FFF, 0x0FF7, 0x0FEF])
    #expect(read.map(\.isEndOfDatabase) == [false, false, true])
    #expect(read[1].record.group == 21)
  }
}
