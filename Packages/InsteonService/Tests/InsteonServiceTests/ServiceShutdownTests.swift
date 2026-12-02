import Foundation
import InsteonCore
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// Asking the service to shut down cancels the reads in flight, including a read that waits on a
/// device the modem can't reach, and leaves what was read intact.
@Suite(.timeLimit(.minutes(1)))
struct ServiceShutdownTests {
  let modemAddress = InsteonAddress(0x11, 0x22, 0x33)
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let keypad = InsteonAddress(0x4D, 0x5E, 0x6F)
  let identity = ReportedIdentity(category: 1, subcategory: 125, firmwareVersion: 69)

  private func network(_ modem: InMemoryModem, engineKnownFor known: [InsteonAddress]? = nil) -> DeviceNetwork {
    let devices = [lamp, keypad]
    let identities = Dictionary(uniqueKeysWithValues: devices.map { ($0, identity) })
    let states = Dictionary(uniqueKeysWithValues: devices.map { ($0, NetworkDeviceState(engine: (known ?? devices).contains($0) ? .i2 : nil)) })
    return DeviceNetwork(modem: modem, catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: identities), devices: states), now: { Date(timeIntervalSince1970: 1_800_000_000) })
  }

  /// A modem whose scene 3 has the lamp and the keypad as members. The lamp is read before the keypad.
  private func modem() async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setModemRecords([
      AllLinkRecord(flags: [.inUse, .controller], group: 3, address: lamp, data1: 0, data2: 0, data3: 0),
      AllLinkRecord(flags: [.inUse, .controller], group: 3, address: keypad, data1: 0, data2: 0, data3: 0)
    ])
    await modem.setDatabase([0x0FFF: AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xA2), group: 3, address: modemAddress, data1: 0xFF, data2: 0x1F, data3: 0x01)], of: lamp)
    await modem.setDatabase([0x0FFF: AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xA2), group: 3, address: modemAddress, data1: 0x80, data2: 0x1C, data3: 0x00)], of: keypad)
    return modem
  }

  /// Makes the keypad wait on the modem until the task reading it is canceled, as a silent device does.
  private func silenceKeypad(_ modem: InMemoryModem, gate: CancelAwareGate) async {
    let keypad = keypad
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.destination == keypad { try await gate.wait() }
    }
  }

  @Test func shuttingDownCancelsARefreshWaitingOnADeviceAndKeepsWhatItAlreadyRead() async throws {
    let modem = await modem()
    let gate = CancelAwareGate()
    await silenceKeypad(modem, gate: gate)
    let store = RecordingStore()
    let service = InsteonService(network: network(modem), persistence: NetworkSnapshotPersistence(store: store))
    let events = await service.events()
    let refresh = Task { try await service.refreshScenes() }
    await gate.waitUntilWaiting()

    await service.beginShutdown()

    await #expect(throws: CancellationError.self) { try await refresh.value }
    // What the refresh read before it stopped is in the cache and the saved checkpoint, and nothing else is.
    let listing = await service.scenes()
    #expect(listing.unreadable == [keypad])
    #expect(listing.unreadableReason(of: keypad) == .notCached)
    let saved = try #require(await store.saved)
    #expect(saved.devices[lamp]?.allLinkDatabase != nil)
    #expect(saved.devices[keypad]?.allLinkDatabase == nil)
    // Nothing was written, and no event says anything changed: the next event is the one the test asks for.
    #expect(await modem.writes.isEmpty)
    let command = ServiceCommand(address: lamp, action: .status)
    let receipt = try await service.execute(command)
    var reader = events.makeAsyncIterator()
    #expect(try await reader.next() == .commandCompleted(command, receipt))
  }

  @Test func shuttingDownCancelsTheEngineRequestToADeviceThatDoesNotAnswer() async throws {
    let modem = await modem()
    let gate = CancelAwareGate()
    await silenceKeypad(modem, gate: gate)
    let service = InsteonService(network: network(modem, engineKnownFor: [lamp]))
    let refresh = Task { try await service.refreshScenes() }
    await gate.waitUntilWaiting()

    await service.beginShutdown()

    await #expect(throws: CancellationError.self) { try await refresh.value }
    #expect(await modem.databaseReads[keypad] == nil)
  }

  @Test func shuttingDownReleasesTheGateAndRefusesNewReads() async throws {
    let modem = await modem()
    let gate = CancelAwareGate()
    await silenceKeypad(modem, gate: gate)
    let service = InsteonService(network: network(modem))
    let refresh = Task { try await service.refreshScenes() }
    await gate.waitUntilWaiting()
    await service.beginShutdown()
    _ = await refresh.result

    // The gate is free, so the refusal is the shutdown's, not "busy".
    await #expect(throws: CancellationError.self) { try await service.refreshScenes() }
    await #expect(throws: CancellationError.self) { try await service.deviceSettings(of: lamp) }
    #expect(await modem.databaseReads[keypad] == nil)
  }

  @Test func shuttingDownWithNothingInFlightChangesNothing() async throws {
    let modem = await modem()
    let service = InsteonService(network: network(modem))
    await service.beginShutdown()
    #expect(await service.scenes().scenes.isEmpty)
    #expect(await modem.databaseReads.isEmpty)
  }
}

/// A wait on the modem that a canceled task leaves, as a real modem's wait for a device's answer does.
actor CancelAwareGate {
  private var waiting = false
  private var started: CheckedContinuation<Void, Never>?
  private var waiter: CheckedContinuation<Void, any Error>?

  func wait() async throws {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
        waiter = continuation
        waiting = true
        started?.resume()
        started = nil
      }
    } onCancel: {
      Task { await self.leave() }
    }
  }

  private func leave() {
    waiter?.resume(throwing: CancellationError())
    waiter = nil
  }

  func waitUntilWaiting() async {
    if !waiting { await withCheckedContinuation { started = $0 } }
  }
}
