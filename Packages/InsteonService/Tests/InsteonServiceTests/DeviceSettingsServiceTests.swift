import Foundation
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonLinking
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// Reading and writing a device's settings in the service, as the catalog describes them: each setting with its label,
/// kind and the value the device reports, a write that is read back and says what it saw, the admission gate, the
/// cache and the `settingChanged` event afterward, and a refusal for what the catalog does not list, before anything is
/// sent. Every product and setting is made up, and the modem is in memory.
@Suite(.timeLimit(.minutes(1)))
struct DeviceSettingsServiceTests {
  let lamp = InsteonAddress(0x6A, 0x7B, 0x01)
  let blank = InsteonAddress(0x6A, 0x7B, 0x02)
  let firedAt = Date(timeIntervalSince1970: 1_800_000_000)
  static let lampIdentity = ReportedIdentity(category: 0x01, subcategory: 0x71, firmwareVersion: 0x45)
  static let blankIdentity = ReportedIdentity(category: 0x01, subcategory: 0x72, firmwareVersion: 0x45)

  /// A flag the example lamp turns on with Set Operating Flags `0x0A` and off with `0x0B`, and one the catalog keeps as it is.
  private static let glow = OperatingFlag(name: "glow", summary: "Glows.", query: .operatingFlags, bit: 0x02, on: 0x0A, off: 0x0B, label: "Glow")
  private static let seal = OperatingFlag(name: "seal", summary: "Seals.", query: .operatingFlags, bit: 0x08, on: 0x08, off: 0x09, label: "Seal", writeGuard: .keep)

  /// A flag the catalog only ever turns off, so a device is never left locked.
  private static let lock = OperatingFlag(name: "lock", summary: "Locks.", query: .operatingFlags, bit: 0x20, on: 0x10, off: 0x11, label: "Lock", writeGuard: .neverSet)

  /// A flag the catalog describes and gives no command for, so nothing writes it.
  private static let gauge = OperatingFlag(name: "gauge", summary: "Gauges.", query: .operatingFlags, bit: 0x40, label: "Gauge")

  private static let light = GroupType(name: "light", label: "Light", kind: .dimmer, state: GroupType.State(command: "readStatus"), actions: [])

  private static let lampCommands = CommandSet(
    id: "exampleSettingsLamp",
    name: "Example settings lamp",
    summary: "A glow and a seal.",
    operatingFlags: [glow, seal, lock, gauge],
    standardCommands: [
      DeviceStandardCommand(name: "readStatus", summary: "Reads the load's level.", command1: 0x19, command2: .fixed(0x00), reply: MessageField(name: "onLevel", summary: "The level.", location: .command2, kind: .number(scale: 0.392157, unit: .percent)), effect: .readOnly, isIdempotent: true)
    ],
    groupTypes: [light]
  )

  /// A product whose command set describes no setting.
  private static let blankCommands = CommandSet(id: "exampleSettingsBlank", name: "Example settings blank", summary: "No settings.", groupTypes: [light])

  private static let catalog = DeviceCatalog(
    profiles: [
      DeviceProfile(model: "9301", name: "Example Settings Lamp", identities: [DeviceIdentity(category: 0x01, subcategory: 0x71)], commandSets: [CommandSetEntry(commandSet: lampCommands.id, category: 0x01, subcategory: 0x71)], groups: [.init(number: 1, name: "Load", role: .both, type: "light")]),
      DeviceProfile(model: "9302", name: "Example Settings Blank", identities: [DeviceIdentity(category: 0x01, subcategory: 0x72)], commandSets: [CommandSetEntry(commandSet: blankCommands.id, category: 0x01, subcategory: 0x72)], groups: [.init(number: 1, name: "Load", role: .both, type: "light")])
    ],
    commandSets: [lampCommands, blankCommands]
  )

  private func service(_ modem: InMemoryModem, persistence: (any SnapshotPersisting)? = nil) -> InsteonService {
    let at = firedAt
    let network = DeviceNetwork(
      modem: modem,
      catalog: Self.catalog,
      snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: Self.lampIdentity, blank: Self.blankIdentity])),
      now: { at }
    )
    return InsteonService(network: network, persistence: persistence, now: { at })
  }

  /// A modem with the lamp, whose glow is bit `0x02` and whose seal is bit `0x08`.
  private func modem(flags: UInt8 = 0x08) async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setOperatingFlags(flags, of: lamp)
    await modem.setOperatingFlagCommand(0x0A, bit: 0x02, isSet: true, of: lamp)
    await modem.setOperatingFlagCommand(0x0B, bit: 0x02, isSet: false, of: lamp)
    await modem.setOperatingFlagCommand(0x10, bit: 0x20, isSet: true, of: lamp)
    await modem.setOperatingFlagCommand(0x11, bit: 0x20, isSet: false, of: lamp)
    return modem
  }

  /// The Set Operating Flags messages sent to the lamp.
  private func setFlagMessages(_ modem: InMemoryModem) async -> [Command] {
    await modem.linkingSteps.compactMap { step in
      if case let .device(address, command, _) = step, address == lamp, command.command1 == 0x20 { return command }
      return nil
    }
  }

  private func request(_ key: String, _ value: String, button: Int? = nil, on address: InsteonAddress? = nil) -> DeviceSettingRequest {
    DeviceSettingRequest(address: address ?? lamp, key: key, value: value, button: button)
  }

  // MARK: Reading

  @Test func listsWhatTheCatalogSaysTheDeviceHasWithItsLabelKindAndTheValueTheDeviceReports() async throws {
    let service = service(await modem(flags: 0x0A))

    let settings = try await service.deviceSettings(of: lamp)

    #expect(settings.address == lamp)
    #expect(settings.productName?.contains("Example Settings Lamp") == true)
    #expect(settings.entries.map(\.setting.key) == ["glow", "seal", "lock", "gauge"])
    #expect(settings.entries.map(\.setting.label) == ["Glow", "Seal", "Lock", "Gauge"])
    #expect(settings.entries.map(\.text) == ["on", "on", "off", "off"])
    #expect(settings.entries.map(\.setting.isWritable) == [true, false, true, false])
    #expect(settings.entries.map(\.setting.control) == [.toggle, .toggle, .toggle, .toggle])
  }

  @Test func readingSendsNoWriteAndChangesNothingOnTheDevice() async throws {
    let modem = await modem(flags: 0x0A)
    let service = service(modem)

    _ = try await service.deviceSettings(of: lamp)

    #expect(await setFlagMessages(modem).isEmpty)
    #expect(await modem.operatingFlags[lamp] == 0x0A)
  }

  @Test func listsNoSettingForAProductThatTheCatalogDescribesNone() async throws {
    let service = service(await modem())

    let settings = try await service.deviceSettings(of: blank)

    #expect(settings.entries.isEmpty)
  }

  @Test func saysNothingWasReportedForASettingTheDeviceDoesNotAnswer() async throws {
    let modem = await modem()
    await modem.setUnanswering(lamp)
    let service = service(modem)

    let settings = try await service.deviceSettings(of: lamp)

    #expect(settings.entries.map(\.setting.key) == ["glow", "seal", "lock", "gauge"])
    #expect(settings.entries.map(\.text) == [nil, nil, nil, nil])
  }

  @Test func readsTakeTheGateAndAreRefusedAsBusyWhileAnotherOperationHoldsIt() async throws {
    let modem = await modem()
    let service = service(modem)
    let pause = Pause()
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x1F { await pause.wait() }
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { _ = try await service.deviceSettings(of: lamp) }
      await pause.waitUntilPaused()
      await #expect(throws: ServiceControlError.busy) { try await service.deviceSettings(of: lamp) }
      await #expect(throws: ServiceControlError.busy) { try await service.writeDeviceSetting(request("glow", "on")) }
      await pause.release()
      try await group.waitForAll()
    }
    await modem.setBeforeOperation(nil)
    _ = try await service.deviceSettings(of: lamp)
  }

  @Test func refusesADeviceItDoesNotKnow() async throws {
    let modem = await modem()
    let service = service(modem)

    await #expect(throws: ServiceControlError.unknownDevice) { try await service.deviceSettings(of: InsteonAddress(0x6A, 0x7B, 0x77)) }
    #expect(await modem.linkingSteps.isEmpty)
  }

  // MARK: Writing

  @Test func writesASettingReadsItBackAndSaysSo() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)

    let receipt = try await service.writeDeviceSetting(request("glow", "on"))

    #expect(receipt.outcome == .applied)
    #expect(receipt.address == lamp)
    #expect(receipt.key == "glow")
    #expect(receipt.before == "off")
    #expect(receipt.requested == "on")
    #expect(receipt.reported == "on")
    #expect(receipt.alsoChanged.isEmpty)
    #expect(await modem.operatingFlags[lamp] == 0x0A)
    #expect(await setFlagMessages(modem).count == 1)
  }

  @Test func saysTheWriteWasNotConfirmedWhenTheDeviceDoesNotReportAfterwardAndDoesNotClaimItApplied() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)
    let written = Flag()
    await modem.setBeforeOperation { operation in
      guard case let .standardRequest(message) = operation else { return }
      if message.command.command1 == 0x20 { await written.set() }
      if message.command.command1 == 0x1F, await written.isSet { throw ModemError.deviceTimedOut(message.destination) }
    }

    let receipt = try await service.writeDeviceSetting(request("glow", "on"))

    #expect(receipt.outcome == .appliedUnverified)
    #expect(receipt.requested == "on")
    #expect(receipt.reported == nil)
    #expect(await setFlagMessages(modem).count == 1)
  }

  @Test func answersWhatTheDeviceReportsWhenItDoesNotTakeTheValueAndPublishesTheEvent() async throws {
    let modem = await modem(flags: 0x08)
    // The device carries the command out on another bit, so glow reads back as it was.
    await modem.setOperatingFlagCommand(0x0A, bit: 0x04, isSet: true, of: lamp)
    let service = service(modem)
    let events = await service.events()

    let receipt = try await service.writeDeviceSetting(request("glow", "on"))

    #expect(receipt.outcome == .notChanged)
    #expect(receipt.requested == "on")
    #expect(receipt.reported == "off")
    var reader = events.makeAsyncIterator()
    guard case let .settingChanged(changed)? = try await reader.next() else { Issue.record("expected a settingChanged event"); return }
    #expect(changed.outcome == .notChanged)
  }

  @Test func publishesOneSettingChangedEventAfterAConfirmedWriteThatNamesTheDeviceAndTheSettingButNoValue() async throws {
    let service = service(await modem(flags: 0x08))
    let events = await service.events()

    _ = try await service.writeDeviceSetting(request("glow", "on"))

    var reader = events.makeAsyncIterator()
    let event = try await reader.next()
    #expect(event == .settingChanged(SettingChanged(device: lamp, key: "glow", button: nil, source: .api, outcome: .applied, firedAt: firedAt)))
  }

  @Test func recordsTheAnswerInTheCacheAndSavesACheckpoint() async throws {
    let store = RecordingStore()
    let service = service(await modem(flags: 0x08), persistence: NetworkSnapshotPersistence(store: store))

    let receipt = try await service.writeDeviceSetting(request("glow", "on"))

    #expect(receipt.persistence == .saved)
    #expect(await store.saved != nil)
    #expect(try await service.devices().first { $0.address == lamp }?.lastAnsweredAt == firedAt)
  }

  @Test func writesTheSettingOffAsWell() async throws {
    let modem = await modem(flags: 0x0A)
    let service = service(modem)

    let receipt = try await service.writeDeviceSetting(request("glow", "off"))

    #expect(receipt.outcome == .applied)
    #expect(receipt.before == "on")
    #expect(await modem.operatingFlags[lamp] == 0x08)
  }

  // MARK: Refusals, each before anything is sent

  @Test func refusesASettingTheCatalogDoesNotListForTheDevice() async throws {
    let modem = await modem()
    let service = service(modem)
    let events = await service.events()

    await #expect(throws: ServiceControlError.unknownSetting) { try await service.writeDeviceSetting(request("sparkle", "on")) }
    await #expect(throws: ServiceControlError.unknownSetting) { try await service.writeDeviceSetting(request("glow", "on", on: blank)) }

    #expect(await modem.linkingSteps.isEmpty)
    #expect(await setFlagMessages(modem).isEmpty)
    try await expectOnlyTheEventOfAConfirmedWrite(events, service: service)
  }

  @Test func refusesASettingTheListingMarksNotWritableAsNotWritableWhateverTheValueIs() async throws {
    let modem = await modem()
    let service = service(modem)
    let listing = try await service.deviceSettings(of: lamp)
    let unwritable = listing.entries.filter { !$0.setting.isWritable }.map(\.setting.key)
    #expect(unwritable == ["seal", "gauge"])

    for key in unwritable {
      for value in ["on", "off", "sideways"] {
        await #expect(throws: ServiceControlError.settingNotWritable) { try await service.writeDeviceSetting(request(key, value)) }
      }
    }

    #expect(await setFlagMessages(modem).isEmpty)
  }

  @Test func refusesASettingTheCatalogGivesNoWayToWriteOrKeepsAsItIs() async throws {
    let modem = await modem()
    let service = service(modem)

    await #expect(throws: ServiceControlError.settingNotWritable) { try await service.writeDeviceSetting(request("seal", "on")) }
    await #expect(throws: ServiceControlError.settingNotWritable) { try await service.writeDeviceSetting(request("seal", "off")) }

    #expect(await setFlagMessages(modem).isEmpty)
  }

  @Test func turnsAFlagTheCatalogOnlyEverTurnsOffOffButNeverOnSoADeviceIsNotLeftLocked() async throws {
    let modem = await modem(flags: 0x28)
    let service = service(modem)

    await #expect(throws: ServiceControlError.settingValueRefused) { try await service.writeDeviceSetting(request("lock", "on")) }
    #expect(await setFlagMessages(modem).isEmpty)
    let receipt = try await service.writeDeviceSetting(request("lock", "off"))

    #expect(receipt.outcome == .applied)
    #expect(await modem.operatingFlags[lamp] == 0x08)
  }

  @Test func refusesAValueTheSettingDoesNotTakeAndAButtonForASettingOfTheWholeDevice() async throws {
    let modem = await modem()
    let service = service(modem)
    let events = await service.events()

    await #expect(throws: ServiceControlError.settingValueRefused) { try await service.writeDeviceSetting(request("glow", "sideways")) }
    await #expect(throws: ServiceControlError.settingValueRefused) { try await service.writeDeviceSetting(request("glow", "on", button: 2)) }

    #expect(await setFlagMessages(modem).isEmpty)
    try await expectOnlyTheEventOfAConfirmedWrite(events, service: service)
  }

  @Test func refusesBeforeAnythingIsSentWhileTheModemIsAway() async throws {
    let modem = await modem()
    let away = InsteonService(
      network: DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: Self.lampIdentity]))),
      opener: AwayOpener()
    )

    await #expect(throws: ServiceControlError.modemUnavailable(.connecting)) { try await away.deviceSettings(of: lamp) }
    await #expect(throws: ServiceControlError.modemUnavailable(.connecting)) { try await away.writeDeviceSetting(request("glow", "on")) }
    #expect(await modem.linkingSteps.isEmpty)
  }

  @Test func releasesTheGateAfterARefusalAndAfterAFailure() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)
    await #expect(throws: ServiceControlError.unknownSetting) { try await service.writeDeviceSetting(request("sparkle", "on")) }
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x20 { throw ModemError.connectionClosed }
    }
    await #expect(throws: ModemError.connectionClosed) { try await service.writeDeviceSetting(request("glow", "on")) }
    await modem.setBeforeOperation(nil)

    #expect(try await service.writeDeviceSetting(request("glow", "on")).outcome == .applied)
  }

  @Test func aWriteThatFailsAfterItWasSentPublishesAnUnknownOutcomeButMarksNoExchangeAndSavesNothingSinceTheDeviceAnsweredNothing() async throws {
    let modem = await modem(flags: 0x08)
    let store = RecordingStore()
    let service = service(modem, persistence: NetworkSnapshotPersistence(store: store))
    let events = await service.events()
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x20 { throw ModemError.connectionClosed }
    }

    await #expect(throws: ModemError.connectionClosed) { try await service.writeDeviceSetting(request("glow", "on")) }

    var reader = events.makeAsyncIterator()
    #expect(try await reader.next() == .settingChanged(SettingChanged(device: lamp, key: "glow", button: nil, source: .api, outcome: .unknown, firedAt: firedAt)))
    #expect(await service.health().lastHardwareExchange == nil)
    #expect(await store.saved == nil)
  }

  @Test(arguments: [0, 1])
  func aWriteThatFailsBeforeItWasSentIsAPlainFailureWithNoEventAndNoExchange(_ failure: Int) async throws {
    let modem = await modem(flags: 0x08)
    let store = RecordingStore()
    let service = service(modem, persistence: NetworkSnapshotPersistence(store: store))
    let events = await service.events()
    // The read that comes before the write fails, or the request is canceled before the first message.
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x1F { throw failure == 0 ? ModemError.connectionClosed : CancellationError() }
    }

    if failure == 0 {
      await #expect(throws: ModemError.connectionClosed) { try await service.writeDeviceSetting(request("glow", "on")) }
    } else {
      await #expect(throws: CancellationError.self) { try await service.writeDeviceSetting(request("glow", "on")) }
    }

    await modem.setBeforeOperation(nil)
    #expect(await setFlagMessages(modem).isEmpty)
    #expect(await service.health().lastHardwareExchange == nil)
    #expect(await store.saved == nil)
    try await expectOnlyTheEventOfAConfirmedWrite(events, service: service)
  }

  @Test func aLocalRefusalOfTheSendIsNotAWriteThatMayHaveLanded() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)
    let events = await service.events()
    // The send path refuses the message after the write was about to be sent: nothing left.
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x20 { throw SendRefusal.writesGuardedFlags(label: "Seal") }
    }

    await #expect(throws: SendRefusal.self) { try await service.writeDeviceSetting(request("glow", "on")) }

    await modem.setBeforeOperation(nil)
    #expect(await service.health().lastHardwareExchange == nil)
    try await expectOnlyTheEventOfAConfirmedWrite(events, service: service)
  }

  @Test func theServiceHoldsNoSettingsSoAReadAfterAnUnknownOutcomeAsksTheDeviceAgain() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x20 { throw ModemError.connectionClosed }
    }
    await #expect(throws: ModemError.connectionClosed) { try await service.writeDeviceSetting(request("glow", "on")) }
    await modem.setBeforeOperation(nil)
    // The write landed after all, which the failed read-back could not say.
    await modem.setOperatingFlags(0x0A, of: lamp)
    let readsBefore = await modem.linkingSteps.count

    let settings = try await service.deviceSettings(of: lamp)

    #expect(settings.entries.first { $0.setting.key == "glow" }?.text == "on")
    #expect(await modem.linkingSteps.count > readsBefore)
  }

  @Test func aCanceledWriteIsAlsoOfUnknownOutcome() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)
    let events = await service.events()
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x20 { throw CancellationError() }
    }

    await #expect(throws: CancellationError.self) { try await service.writeDeviceSetting(request("glow", "on")) }

    var reader = events.makeAsyncIterator()
    guard case let .settingChanged(changed)? = try await reader.next() else { Issue.record("expected a settingChanged event"); return }
    #expect(changed.outcome == .unknown)
  }

  @Test func aWriteTheModemOrDeviceRefusedPublishesNothingAndMarksNoExchange() async throws {
    let modem = await modem(flags: 0x08)
    let service = service(modem)
    let events = await service.events()
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.command.command1 == 0x20 { throw ModemError.deviceRejected(message.destination, NAKReason(rawValue: 0xFD)) }
    }

    await #expect(throws: ModemError.self) { try await service.writeDeviceSetting(request("glow", "on")) }

    await modem.setBeforeOperation(nil)
    #expect(await service.health().lastHardwareExchange == nil)
    try await expectOnlyTheEventOfAConfirmedWrite(events, service: service)
  }

  @Test(arguments: ["Glow", "GLOW", "glow ", " glow", "Seal "])
  func refusesAKeyThatIsNotTheCatalogsSpellingEvenWhenItNamesALabelOrAnotherCase(_ key: String) async throws {
    let modem = await modem()
    let service = service(modem)

    await #expect(throws: ServiceControlError.unknownSetting) { try await service.writeDeviceSetting(request(key, "on")) }

    #expect(await modem.linkingSteps.isEmpty)
  }

  @Test func aSilentDevicesListingSaysItDidNotAnswerAndHealthCountsItUntilItDoes() async throws {
    let modem = await modem()
    await modem.setUnanswering(lamp)
    let service = service(modem)
    #expect(await service.health().unansweredDevices == 0)

    let silent = try await service.deviceSettings(of: lamp)

    #expect(silent.deviceAnswered == false)
    #expect(await service.health().unansweredDevices == 1)
    #expect(await service.health().lastDeviceAnswer == nil)
  }

  @Test func anAnswerSaysSoAndClearsTheCount() async throws {
    let service = service(await modem())

    let listing = try await service.deviceSettings(of: lamp)

    #expect(listing.deviceAnswered == true)
    #expect(await service.health().unansweredDevices == 0)
    #expect(await service.health().lastDeviceAnswer == firedAt)
  }

  @Test func aProductWithNoSettingToAskAboutIsNeitherAnsweredNorSilent() async throws {
    let service = service(await modem())

    let listing = try await service.deviceSettings(of: blank)

    #expect(listing.deviceAnswered == nil)
    #expect(await service.health().unansweredDevices == 0)
    #expect(await service.health().lastDeviceAnswer == nil)
  }

  @Test func aCommandASilentDeviceDoesNotAnswerIsCounted() async throws {
    let modem = await modem()
    await modem.setUnanswering(lamp)
    let service = service(modem)

    await #expect(throws: ModemError.self) { try await service.execute(ServiceCommand(address: lamp, action: .status)) }

    #expect(await service.health().unansweredDevices == 1)
  }

  @Test func aRejectionIsAnAnswerThatClearsTheCount() async throws {
    let modem = await modem()
    await modem.setUnanswering(lamp)
    let service = service(modem)
    _ = try await service.deviceSettings(of: lamp)
    await modem.setUnanswering(lamp, false)
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation { throw ModemError.deviceRejected(message.destination, NAKReason(rawValue: 0xFD)) }
    }

    await #expect(throws: ModemError.self) { try await service.execute(ServiceCommand(address: lamp, action: .status)) }

    #expect(await service.health().unansweredDevices == 0)
  }

  @Test func readingStampsTheExchangeAndSavesACheckpointOnlyWhenTheDeviceReportedSomething() async throws {
    let silent = await modem()
    await silent.setUnanswering(lamp)
    let silentStore = RecordingStore()
    let silentService = service(silent, persistence: NetworkSnapshotPersistence(store: silentStore))
    _ = try await silentService.deviceSettings(of: lamp)
    #expect(await silentService.health().lastHardwareExchange == nil)
    #expect(await silentStore.saved == nil)

    let store = RecordingStore()
    let answering = service(await modem(), persistence: NetworkSnapshotPersistence(store: store))
    _ = try await answering.deviceSettings(of: lamp)
    #expect(await answering.health().lastHardwareExchange == firedAt)
    #expect(await store.saved != nil)
  }

  /// The first event of the subscription is the one of a confirmed write that follows, so no refused or failed write published one before it.
  private func expectOnlyTheEventOfAConfirmedWrite(_ events: ServiceEvents, service: InsteonService) async throws {
    _ = try await service.writeDeviceSetting(request("glow", "on"))
    var reader = events.makeAsyncIterator()
    #expect(try await reader.next() == .settingChanged(SettingChanged(device: lamp, key: "glow", button: nil, source: .api, outcome: .applied, firedAt: firedAt)))
  }
}

/// Whether a write was sent, for a hook that changes what a later read does.
private actor Flag {
  private(set) var isSet = false
  func set() { isSet = true }
}

/// An opener that is never asked, since the service in the test isn't run.
private struct AwayOpener: ServedNetworkOpening {
  func withServedNetwork(snapshot: NetworkSnapshot, onPollSucceeded: @escaping @Sendable () async -> Void, _ body: @escaping @Sendable (any ServedNetwork) async throws -> Void) async throws { throw ModemError.connectionClosed }
}
