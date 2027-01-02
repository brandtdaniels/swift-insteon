import Foundation
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// A device that lost its record of the modem refuses commands as not linked. The service makes the links the modem
/// still holds records for, asks once more and says so. Every device and product is made up, and the modem is in memory.
@Suite(.timeLimit(.minutes(1)))
struct LinkRepairServiceTests {
  let modemAddress = InsteonAddress(0x11, 0x22, 0x33)
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let identity = ReportedIdentity(category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45)

  private static let catalog: DeviceCatalog = {
    let load = GroupType(
      name: "load",
      label: "Load",
      kind: .dimmer,
      linkData: GroupType.LinkData(responder: [
        LinkDataByte(position: 1, name: "onLevel", summary: "The on-level.", defaultValue: 0xFF),
        LinkDataByte(position: 2, name: "rampRate", summary: "The ramp rate.", defaultValue: 0x1C),
        LinkDataByte(position: 3, name: "button", summary: "The device's own group.", isPerGroup: true)
      ])
    )
    let profile = DeviceProfile(
      model: "9001",
      name: "Example Dimmer",
      identities: [DeviceIdentity(category: 0x01, subcategory: 0x7D)],
      engines: [DeviceEngine(engine: .i2cs, category: 0x01, subcategory: 0x7D)],
      commandSets: [CommandSetEntry(commandSet: "madeUpDimmer", category: 0x01, subcategory: 0x7D)],
      groups: [.init(number: 1, name: "Load", role: .both, type: "load")],
      lifecycle: DeviceLifecycle(fromHub: DeviceLifecycle.HubLinking(legs: [
        DeviceLifecycle.HubLinking.Leg(modemRole: .controller, modemGroup: 0x00, deviceGroup: 0x01),
        DeviceLifecycle.HubLinking.Leg(modemRole: .responder, modemGroup: 0x01, deviceGroup: 0x01)
      ]))
    )
    return DeviceCatalog(profiles: [profile], commandSets: [CommandSet(id: "madeUpDimmer", name: "Made-Up Dimmer", summary: "A made-up command set.", groupTypes: [load])])
  }()

  private func modemRecord(_ group: UInt8, isController: Bool) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: isController ? 0xE2 : 0xA2), group: AllLinkGroupNumber(rawValue: group), address: lamp, data1: 0, data2: 0, data3: 0)
  }

  /// A lamp that holds no record of the modem and refuses it until it's linked again.
  private func modem(records: [AllLinkRecord]) async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setEngine(.i2cs, of: lamp)
    await modem.setModemRecords(records)
    await modem.setDatabase([:], of: lamp)
    await modem.setUnlinkedUntilLinked(lamp)
    await modem.setRecordsLinks()
    return modem
  }

  private func service(_ modem: InMemoryModem) -> InsteonService {
    InsteonService(network: DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: identity]))))
  }

  private var added: [AllLinkRecord] { [modemRecord(0, isController: true), modemRecord(1, isController: false)] }

  private func linkingCommands(_ modem: InMemoryModem) async -> Int {
    await modem.extendedRequests.filter { $0.command.command1 == 0x09 }.count
  }

  @Test func linksARefusingDeviceAgainAsksOnceMoreAndSaysSo() async throws {
    let modem = await modem(records: added)
    let service = service(modem)
    let events = await service.events()

    let receipt = try await service.execute(ServiceCommand(address: lamp, action: .status))

    #expect(receipt.linkRepair == .applied)
    #expect(receipt.outcome == .read)
    #expect(await linkingCommands(modem) == 2)
    var reader = events.makeAsyncIterator()
    guard case let .linkChanged(changed)? = try await reader.next() else { Issue.record("expected a linkChanged event"); return }
    #expect(changed.device == lamp)
    #expect(changed.source == .repair)
    #expect(changed.outcome == .applied)
    #expect(changed.stepsMade == 2)
  }

  @Test func writesTheLinkDataTheCatalogGivesNotTheLevelTheDeviceWasAt() async throws {
    let modem = await modem(records: added)
    await modem.setLevel(0x00, of: lamp)

    _ = try await service(modem).execute(ServiceCommand(address: lamp, action: .status))

    let record = await modem.record(of: lamp, at: 0x0FFF)
    #expect([record.data1, record.data2] == [0xFF, 0x1C])
  }

  @Test func leavesADeviceTheModemHoldsNoRecordForAsItIs() async throws {
    let modem = await modem(records: [])
    let service = service(modem)

    await #expect(throws: ServiceControlError.notLinked) { try await service.execute(ServiceCommand(address: lamp, action: .status)) }

    #expect(await linkingCommands(modem) == 0)
    #expect(await modem.writes.isEmpty)
  }

  @Test func doesNotTryAgainAfterALinkThatFailed() async throws {
    let modem = await modem(records: added)
    let tries = Counter()
    await modem.setBeforeOperation { operation in
      if case let .extendedRequest(message) = operation, message.command.command1 == 0x09 {
        _ = await tries.next()
        throw ModemError.deviceTimedOut(message.destination)
      }
    }
    let service = service(modem)

    for _ in 1...2 {
      await #expect(throws: ServiceControlError.notLinked) { try await service.execute(ServiceCommand(address: lamp, action: .status)) }
    }

    #expect(await tries.next() == 2)
  }

  @Test func saysTheRepairIsIncompleteWhenTheLinkDataCannotBeWritten() async throws {
    let modem = await modem(records: added)
    await modem.setBeforeOperation { operation in
      if case let .extendedRequest(message) = operation, message.command.command1 == 0x2F { throw ModemError.deviceTimedOut(message.destination) }
    }
    let service = service(modem)
    let events = await service.events()

    let receipt = try await service.execute(ServiceCommand(address: lamp, action: .status))

    #expect(receipt.linkRepair == .incomplete)
    var reader = events.makeAsyncIterator()
    guard case let .linkChanged(changed)? = try await reader.next() else { Issue.record("expected a linkChanged event"); return }
    #expect(changed.outcome == .incomplete)
  }

  @Test func makesNoFurtherLinkOnceTheModemsConnectionCloses() async throws {
    let modem = await modem(records: added)
    await modem.setBeforeOperation { operation in
      if case let .extendedRequest(message) = operation, message.command.command1 == 0x2F { throw ModemError.connectionClosed }
    }

    _ = try? await service(modem).execute(ServiceCommand(address: lamp, action: .status))

    #expect(await linkingCommands(modem) == 1)
  }

}

private actor Counter {
  private var count = 0
  func next() -> Int {
    count += 1
    return count
  }
}
