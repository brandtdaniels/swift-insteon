@testable import InsteonClient
import InsteonCore
import InsteonDemo
import InsteonProtocol
import InsteonService
import Testing

/// A service that answers settings calls from values a test gives it and records what it was asked.
private actor FakeSettingsService: DeviceSettingsManaging {
  var listing = DeviceSettingsListing(address: lamp, productName: nil, entries: [])
  var receipt = FakeSettingsService.receipt(.applied)
  var failure: (any Error)?
  var holdsWrite = false
  var holdsRead = false
  var writeFailure: (any Error)?
  private var heldRead: CheckedContinuation<Void, Never>?
  private var heldReadWatcher: CheckedContinuation<Void, Never>?
  private var isReadHeld = false
  private var heldWrite: CheckedContinuation<Void, Never>?
  private var heldWatcher: CheckedContinuation<Void, Never>?
  private var isHeld = false
  private(set) var requests: [DeviceSettingRequest] = []
  private(set) var reads: [InsteonAddress] = []

  static func receipt(_ outcome: DeviceSettingReceipt.Outcome, reported: String? = "on") -> DeviceSettingReceipt {
    DeviceSettingReceipt(
      address: lamp, key: "glow", button: nil, outcome: outcome, before: "off", requested: "on", reported: reported,
      alsoChanged: [DeviceSettingReceipt.AlsoChanged(key: "rampRate", label: "Ramp rate", button: nil, before: "0.5 s", after: "1 s")], persistence: .saved)
  }

  func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettingsListing {
    reads.append(address)
    if holdsRead {
      isReadHeld = true
      heldReadWatcher?.resume()
      heldReadWatcher = nil
      await withCheckedContinuation { heldRead = $0 }
    }
    if let failure { throw failure }
    return listing
  }

  func writeDeviceSetting(_ request: DeviceSettingRequest) async throws -> DeviceSettingReceipt {
    requests.append(request)
    if holdsWrite {
      isHeld = true
      heldWatcher?.resume()
      heldWatcher = nil
      await withCheckedContinuation { heldWrite = $0 }
    }
    if let failure = writeFailure ?? failure { throw failure }
    return receipt
  }

  func answer(with receipt: DeviceSettingReceipt) { self.receipt = receipt }
  func answer(with listing: DeviceSettingsListing) { self.listing = listing }
  func fail(with error: (any Error)?) { failure = error }
  func failWrites(with error: (any Error)?) { writeFailure = error }
  func holdRead() { holdsRead = true }
  func waitUntilReadHeld() async { if !isReadHeld { await withCheckedContinuation { heldReadWatcher = $0 } } }
  func releaseRead() { holdsRead = false; heldRead?.resume(); heldRead = nil }
  func holdWrite() { holdsWrite = true }
  func waitUntilHeld() async { if !isHeld { await withCheckedContinuation { heldWatcher = $0 } } }
  func letGo() { holdsWrite = false; heldWrite?.resume(); heldWrite = nil }
}

private let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
private struct Lost: Error {}

/// Waits, without a clock, until the adapter holds `count` writes that wait for the one running. It gives up after a fixed
/// number of turns and records an issue, so a write that never joins fails the test at once instead of waiting for its
/// time limit.
private func waitForWaiters(_ count: Int, on settings: ServiceSettings<FakeSettingsService>) async {
  for _ in 0..<100_000 {
    if await settings.waitingWrites >= count { return }
    await Task.yield()
  }
  Issue.record("no write joined the write that was running")
}

@Suite("A service's settings give the client's shapes", .timeLimit(.minutes(1)))
struct ServiceSettingsTests {

  @Test func aConnectionIsAlsoASettingsEditorSoAScreenTakesEither() {
    func accepts(_: some DeviceSettingsEditing) {}

    accepts(ClientConnection(paths: []))
    accepts(ServiceSettings(FakeSettingsService()))
  }

  // MARK: Reading

  @Test func theListingMapsEachControlToItsKindChoicesAndRange() async throws {
    func setting(_ key: String, _ control: DeviceSettingControl, writable: Bool = true, perButton: Bool = false) -> DeviceSetting {
      DeviceSetting(key: key, label: key.uppercased(), section: "Load", summary: "S \(key)", isAdvanced: key == "adv", isWritable: writable, isPerButton: perButton, control: control)
    }
    let entries = [
      DeviceSettingsReading.Entry(setting: setting("a", .toggle), button: nil, raw: 2, text: "on", defaultText: "off"),
      DeviceSettingsReading.Entry(setting: setting("b", .choice(["x", "y"])), button: nil, raw: nil, text: nil, defaultText: nil),
      DeviceSettingsReading.Entry(setting: setting("c", .number(range: 0.5...60, unit: "s"), writable: false), button: nil, raw: 7, text: "3.5 s", defaultText: nil),
      DeviceSettingsReading.Entry(setting: setting("d", .byte(range: 1...9)), button: nil, raw: 4, text: "0x04", defaultText: nil),
      DeviceSettingsReading.Entry(setting: setting("e", .reading), button: nil, raw: 9, text: "9", defaultText: nil),
      DeviceSettingsReading.Entry(setting: setting("f", .buttons), button: nil, raw: 1, text: "1", defaultText: nil),
      DeviceSettingsReading.Entry(setting: setting("g", .number(range: nil, unit: nil), perButton: true), button: 3, raw: 1, text: "1", defaultText: nil),
      DeviceSettingsReading.Entry(setting: setting("h", .byte(range: nil)), button: nil, raw: 1, text: "1", defaultText: nil)
    ]
    let service = FakeSettingsService()
    await service.answer(with: DeviceSettingsListing(address: lamp, productName: "Example Dimmer", entries: entries))

    let settings = try await ServiceSettings(service).deviceSettings(of: lamp)

    #expect(settings.address == lamp && settings.productName == "Example Dimmer")
    #expect(settings.entries.map(\.key) == ["a", "b", "c", "d", "e", "f", "g", "h"])
    #expect(settings.entries.map(\.kind) == [.toggle, .choice, .number, .byte, .reading, .buttons, .number, .byte])
    #expect(settings.entries[0].choices == ["on", "off"] && settings.entries[1].choices == ["x", "y"] && settings.entries[2].choices == nil)
    #expect(settings.entries[2].minimum == 0.5 && settings.entries[2].maximum == 60 && settings.entries[2].unit == "s")
    #expect(settings.entries[3].minimum == 1 && settings.entries[3].maximum == 9)
    #expect(settings.entries[6].minimum == nil && settings.entries[6].maximum == nil && settings.entries[6].unit == nil)
    #expect(settings.entries[0].value == "on" && settings.entries[0].raw == 2 && settings.entries[0].defaultValue == "off")
    #expect(settings.entries[1].value == nil && settings.entries[1].raw == nil, "a setting the device did not answer has no value")
    #expect(settings.entries[2].isWritable == false && settings.entries[2].label == "C" && settings.entries[2].section == "Load" && settings.entries[2].summary == "S c")
    #expect(settings.entries[6].isPerButton && settings.entries[6].button == 3)
  }

  @Test func theDemoNetworkListsWhatItsCatalogDescribesAndNothingTheCatalogDoesNot() async throws {
    let settings = try await ServiceSettings(DemoNetwork.make()).deviceSettings(of: DemoNetwork.lamp)

    #expect(settings.address == DemoNetwork.lamp)
    #expect(settings.entries.isEmpty, "the demo's catalog describes no settings")
  }

  @Test func theServicesReadRefusalsPassThroughAsTheirOwnErrors() async throws {
    let service = FakeSettingsService()
    for error in [ServiceControlError.settingsUnavailable, .busy, .notIdentified, .unknownDevice, .modemUnavailable(.connecting)] {
      await service.fail(with: error)

      await #expect(throws: error) { _ = try await ServiceSettings(service).deviceSettings(of: lamp) }
    }
  }

  // MARK: Writing

  private func change(_ settings: ServiceSettings<FakeSettingsService>, key: String = "glow", value: String = "on", button: Int? = nil, idempotencyKey: String? = nil) async throws -> DeviceSettingOutcome {
    try await settings.setDeviceSetting(of: lamp, key: key, value: value, button: button, idempotencyKey: idempotencyKey)
  }

  @Test func theRequestReachesTheServiceExactly() async throws {
    let service = FakeSettingsService()

    _ = try await change(ServiceSettings(service), key: "onLevel", value: "50%", button: 2)

    #expect(await service.requests == [DeviceSettingRequest(address: lamp, key: "onLevel", value: "50%", button: 2)])
  }

  @Test func anAppliedReceiptIsAConfirmedOutcomeWithWhatChangedWithItAndTheCheckpoint() async throws {
    let outcome = try await change(ServiceSettings(FakeSettingsService()))

    #expect(outcome.result == .applied && outcome.isConfirmed)
    #expect(outcome.before == "off" && outcome.requested == "on" && outcome.reported == "on")
    #expect(outcome.alsoChanged == [DeviceSettingOutcome.AlsoChanged(key: "rampRate", label: "Ramp rate", button: nil, before: "0.5 s", after: "1 s")])
    #expect(outcome.persistence == .saved)
  }

  @Test func anUnverifiedReceiptIsNotConfirmedAndHasNoReportedValue() async throws {
    let service = FakeSettingsService()
    await service.answer(with: FakeSettingsService.receipt(.appliedUnverified, reported: nil))

    let outcome = try await change(ServiceSettings(service))

    #expect(outcome.result == .appliedUnverified && !outcome.isConfirmed && outcome.reported == nil)
  }

  @Test func aDeviceThatReportedAnotherValueIsTheErrorWithWhatItReportedNeverAResult() async throws {
    let service = FakeSettingsService()
    await service.answer(with: FakeSettingsService.receipt(.notChanged, reported: "off"))

    let error = try await #require(throws: DeviceSettingNotChanged.self) { try await change(ServiceSettings(service)) }

    #expect(error.address == lamp && error.key == "glow" && error.requested == "on" && error.reported == "off" && error.before == "off")
    #expect(error.alsoChanged.map(\.key) == ["rampRate"] && error.persistence == .saved)
  }

  @Test func theServicesWriteRefusalsPassThroughAndAreNotRemembered() async throws {
    let service = FakeSettingsService()
    let settings = ServiceSettings(service)
    for error in [ServiceControlError.unknownSetting, .settingNotWritable, .settingValueRefused, .settingsUnavailable, .busy, .notIdentified, .unknownDevice] {
      await service.fail(with: error)

      await #expect(throws: error) { _ = try await change(settings, idempotencyKey: "k-1") }
    }
    await service.fail(with: nil)
    _ = try await change(settings, idempotencyKey: "k-1")
    #expect(await service.requests.count == 8, "a refusal that sent nothing frees its key")
  }

  @Test func aKeyThatCouldChangeThePathIsInvalidAndNothingIsSent() async throws {
    let service = FakeSettingsService()

    await #expect(throws: ConnectionError.invalidSetting) { _ = try await change(ServiceSettings(service), key: "a/b") }
    #expect(await service.requests.isEmpty)
  }

  // MARK: Keys

  @Test func aRepeatWithTheSameKeyReplaysTheAnswerAndWritesNothingMore() async throws {
    let service = FakeSettingsService()
    let settings = ServiceSettings(service)

    let first = try await change(settings, idempotencyKey: "w-1")
    let again = try await change(settings, idempotencyKey: "w-1")

    #expect(again == first)
    #expect(await service.requests.count == 1)
  }

  @Test func aRepeatOfAnAnswerThatWasNotChangedIsTheSameErrorAndWritesNothingMore() async throws {
    let service = FakeSettingsService()
    await service.answer(with: FakeSettingsService.receipt(.notChanged, reported: "off"))
    let settings = ServiceSettings(service)

    let first = try await #require(throws: DeviceSettingNotChanged.self) { try await change(settings, idempotencyKey: "w-1") }
    let again = try await #require(throws: DeviceSettingNotChanged.self) { try await change(settings, idempotencyKey: "w-1") }

    #expect(again == first)
    #expect(await service.requests.count == 1)
  }

  @Test func theSameKeyForAnotherWriteIsReused() async throws {
    let settings = ServiceSettings(FakeSettingsService())
    _ = try await change(settings, idempotencyKey: "w-1")

    await #expect(throws: ConnectionError.idempotencyKeyReused) { _ = try await change(settings, value: "off", idempotencyKey: "w-1") }
  }

  @Test func twoWritesWithOneKeyAtTheSameTimeSendOnceAndBothGetTheAnswer() async throws {
    let service = FakeSettingsService()
    await service.holdWrite()
    let settings = ServiceSettings(service)

    async let first = change(settings, idempotencyKey: "w-1")
    await service.waitUntilHeld()
    async let second = change(settings, idempotencyKey: "w-1")
    await waitForWaiters(1, on: settings)
    await service.letGo()

    let (one, two) = try await (first, second)
    #expect(one == two)
    #expect(await service.requests.count == 1)
  }

  @Test func twoWritesWithNoKeyAtTheSameTimeAreOneAttemptAndSendOnce() async throws {
    let service = FakeSettingsService()
    await service.holdWrite()
    let settings = ServiceSettings(service)

    async let first = change(settings)
    await service.waitUntilHeld()
    async let second = change(settings)
    await waitForWaiters(1, on: settings)
    await service.letGo()

    let (one, two) = try await (first, second)
    #expect(one == two)
    #expect(await service.requests.count == 1)
  }

  @Test func aWriteThatWasAnsweredIsDoneSoTheNextOneWithNoKeyIsAnotherWrite() async throws {
    let service = FakeSettingsService()
    let settings = ServiceSettings(service)

    _ = try await change(settings)
    _ = try await change(settings)

    #expect(await service.requests.count == 2)
  }

  // MARK: Lost

  @Test(arguments: [0, 1, 2])
  func aWriteThatFailedAfterItMayHaveBeenSentIsNeverSentAgainWithItsKeyAndTheRetryIsToldTheOutcomeIsUnknown(which: Int) async throws {
    let service = FakeSettingsService()
    let loss: any Error = [Lost() as any Error, CancellationError(), ServiceControlError.modemUnavailable(.connectionLost)][which]
    await service.fail(with: loss)
    let settings = ServiceSettings(service)

    await #expect(throws: (any Error).self) { _ = try await change(settings) }
    await service.fail(with: nil)
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true), "no key: the attempt's own") { _ = try await change(settings) }
    #expect(await service.requests.count == 1, "the retry sent nothing")
  }

  @Test func aSuccessfulReadOfTheDevicesSettingsFreesTheAttemptOfALostWriteSoTheSameWriteSendsAgain() async throws {
    let service = FakeSettingsService()
    await service.fail(with: Lost())
    let settings = ServiceSettings(service)
    await #expect(throws: Lost.self) { _ = try await change(settings) }

    await service.fail(with: nil)
    _ = try await settings.deviceSettings(of: lamp)
    let outcome = try await change(settings)

    #expect(outcome.result == .applied)
    #expect(await service.requests.count == 2, "the caller has seen the truth, so the write is a new attempt")
  }

  @Test func aWriteLostWhileAReadWasInFlightKeepsItsAttemptBecauseTheReadSnapshotPredatesIt() async throws {
    let service = FakeSettingsService()
    await service.holdRead()
    let settings = ServiceSettings(service)

    let read = Task { try await settings.deviceSettings(of: lamp) }
    await service.waitUntilReadHeld()
    await service.failWrites(with: Lost())
    await #expect(throws: Lost.self) { _ = try await change(settings) }
    await service.releaseRead()
    _ = try await read.value
    await service.failWrites(with: nil)
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await change(settings) }

    #expect(await service.requests.count == 1, "the write may have landed after the read looked, so the retry sent nothing")
  }

  @Test func aReadOfAnotherDeviceFreesNothing() async throws {
    let service = FakeSettingsService()
    await service.fail(with: Lost())
    let settings = ServiceSettings(service)
    await #expect(throws: Lost.self) { _ = try await change(settings) }

    await service.fail(with: nil)
    _ = try await settings.deviceSettings(of: InsteonAddress(0x4D, 0x5E, 0x6F))
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await change(settings) }
    #expect(await service.requests.count == 1)
  }

  @Test func aKeyThatStartsWithADigitIsInvalid() async throws {
    await #expect(throws: ConnectionError.invalidSetting) { _ = try await change(ServiceSettings(FakeSettingsService()), key: "1glow") }
  }

  @Test func aCallersKeyThatFailedAfterItMayHaveBeenSentIsRememberedAsUnknownToo() async throws {
    let service = FakeSettingsService()
    await service.fail(with: Lost())
    let settings = ServiceSettings(service)

    await #expect(throws: Lost.self) { _ = try await change(settings, idempotencyKey: "w-1") }
    await service.fail(with: nil)
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await change(settings, idempotencyKey: "w-1") }
    #expect(await service.requests.count == 1)
  }

  @Test func aWaiterOfAWriteThatWasLostIsToldTheOutcomeIsUnknown() async throws {
    let service = FakeSettingsService()
    await service.fail(with: Lost())
    await service.holdWrite()
    let settings = ServiceSettings(service)

    let first = Task { try await change(settings, idempotencyKey: "w-1") }
    await service.waitUntilHeld()
    let second = Task { try await change(settings, idempotencyKey: "w-1") }
    await waitForWaiters(1, on: settings)
    await service.letGo()

    await #expect(throws: Lost.self) { _ = try await first.value }
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await second.value }
    #expect(await service.requests.count == 1)
  }
}
