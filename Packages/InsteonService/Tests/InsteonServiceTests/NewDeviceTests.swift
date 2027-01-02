import Foundation
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// A device linked while the service wasn't looking is in the modem's records and has never said what it is. The
/// service asks it. Every device is made up, and the modem is in memory.
@Suite(.timeLimit(.minutes(1)))
struct NewDeviceTests {
  private let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)

  private func modem(answers: Bool = true) async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setModemRecords([AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xE2), group: AllLinkGroupNumber(rawValue: 1), address: lamp, data1: 0, data2: 0, data3: 0)])
    await modem.setIdentity(SetButtonPressed(sender: lamp, role: .responder, category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45))
    if !answers { await modem.setUnanswering(lamp) }
    return modem
  }

  @Test func aConnectionAsksANewDeviceWhatItIsAndSaysSo() async throws {
    let opener = ScriptedOpener([.connect(ScriptedLink(modem: await modem()))])
    let service = InsteonService(network: DeviceNetwork.offline(catalog: ProductCatalog.madeUpFallback, snapshot: NetworkSnapshot(), hub: nil), opener: opener)
    let events = await service.events()
    try await withThrowingTaskGroup(of: Void.self) { group in
      let hostStopped = AsyncStream<Void>.makeStream()
      group.addTask { _ = try await service.run { for await _ in hostStopped.stream {} } }
      var reader = events.makeAsyncIterator()
      #expect(try await reader.next() == .modemReconnected)
      guard case let .identified(address, _)? = try await reader.next() else { Issue.record("expected an identified event"); hostStopped.continuation.finish(); return }
      #expect(address == lamp)
      let devices = try await service.devices()
      #expect(devices.map(\.isIdentified) == [true])
      hostStopped.continuation.finish()
      try await group.waitForAll()
    }
  }

  @Test func readingTheDatabasesAsksANewDeviceWhatItIs() async throws {
    let service = InsteonService(network: DeviceNetwork(modem: await modem(), catalog: DeviceCatalog.madeUpFallback))
    _ = try await service.refreshScenes()
    let devices = try await service.devices()
    #expect(devices.map(\.isIdentified) == [true])
  }

  @Test func aDeviceThatDoesNotAnswerStaysListedAndTheReadStillSucceeds() async throws {
    let service = InsteonService(network: DeviceNetwork(modem: await modem(answers: false), catalog: DeviceCatalog.madeUpFallback))
    _ = try await service.refreshScenes()
    let devices = try await service.devices()
    #expect(devices.map(\.isIdentified) == [false])
  }

  @Test func anOperationWaitsForTheQuestionOnItsWayAndTheRestAreAskedAfterIt() async throws {
    let fan = InsteonAddress(0x4D, 0x5E, 0x6F)
    let modem = await modem()
    await modem.setModemRecords([lamp, fan].map { AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xE2), group: AllLinkGroupNumber(rawValue: 1), address: $0, data1: 0, data2: 0, data3: 0) })
    await modem.setIdentity(SetButtonPressed(sender: fan, role: .responder, category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45))
    let asked = AsyncStream<Void>.makeStream()
    let answer = AsyncStream<Void>.makeStream()
    // The first device is slow: nothing reaches a device until the test lets it answer.
    await modem.setBeforeOperation { operation in
      guard case .standardRequest = operation else { return }
      asked.continuation.yield()
      for await _ in answer.stream {}
    }
    let opener = ScriptedOpener([.connect(ScriptedLink(modem: modem))])
    let service = InsteonService(network: DeviceNetwork.offline(catalog: ProductCatalog.madeUpFallback, snapshot: NetworkSnapshot(), hub: nil), opener: opener)
    let events = await service.events()
    try await withThrowingTaskGroup(of: Void.self) { group in
      let hostStopped = AsyncStream<Void>.makeStream()
      group.addTask { _ = try await service.run { for await _ in hostStopped.stream {} } }
      var asking = asked.stream.makeAsyncIterator()
      _ = await asking.next()
      group.addTask {
        await #expect(throws: ServiceControlError.unknownScene) { try await service.runScene(SceneCommand(number: 200, action: .on)) }
      }
      answer.continuation.finish()
      var identified: Set<InsteonAddress> = []
      for try await event in events {
        if case let .identified(address, _) = event { identified.insert(address) }
        if identified.count == 2 { break }
      }
      #expect(identified == [lamp, fan])
      hostStopped.continuation.finish()
      try await group.waitForAll()
    }
  }
}
