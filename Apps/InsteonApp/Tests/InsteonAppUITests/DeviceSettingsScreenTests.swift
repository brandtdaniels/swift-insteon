import Foundation
import InsteonClient
import InsteonCore
import InsteonProtocol
import InsteonService
import Testing

@testable import InsteonAppUI

/// A network for the settings screen's tests: settings and outcomes a test queues, and a record of every write.
private actor ScriptedSettings: DeviceSettingsEditing {
  private(set) var writes: [(key: String, value: String, button: Int?)] = []
  private(set) var reads = 0
  private var answer: Result<DeviceSettingOutcome, any Error> = .failure(ServiceControlError.unknownSetting)
  private var entries: [DeviceSettings.Entry]

  private var answered: Bool?

  init(_ entries: [DeviceSettings.Entry]) { self.entries = entries }
  func setAnswered(_ answered: Bool) { self.answered = answered }
  func setAnswer(_ answer: Result<DeviceSettingOutcome, any Error>) { self.answer = answer }

  func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettings {
    reads += 1
    return DeviceSettings(address: address, productName: "Example Dimmer", entries: entries, deviceAnswered: answered)
  }

  func setDeviceSetting(of address: InsteonAddress, key: String, value: String, button: Int?, idempotencyKey: String?) async throws -> DeviceSettingOutcome {
    writes.append((key, value, button))
    return try answer.get()
  }
}

/// The settings screen's acceptance tests, through the calls the screen makes and without a view.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DeviceSettingsScreenTests {

  private static let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  private static func entry(_ key: String, verification: String? = nil, writable: Bool = true) -> DeviceSettings.Entry {
    DeviceSettings.Entry(
      key: key, label: "Beeper", section: nil, summary: "Whether it beeps.", button: nil, kind: .toggle, choices: ["on", "off"], minimum: nil, maximum: nil, unit: nil,
      isWritable: writable, isAdvanced: false, isPerButton: false, value: "off", raw: nil, defaultValue: nil, verification: verification)
  }

  private static func outcome(_ result: DeviceSettingOutcome.Result) -> DeviceSettingOutcome {
    DeviceSettingOutcome(address: device, key: "beeper", button: nil, result: result, before: "off", requested: "on", reported: "on", alsoChanged: [], persistence: nil)
  }

  private func screen(_ network: ScriptedSettings) async -> DeviceSettingsScreen<ScriptedSettings> {
    let screen = DeviceSettingsScreen(network: network, device: Self.device)
    await screen.load()
    return screen
  }

  @Test func aDocumentedSettingIsWrittenWhenAsked() async {
    let network = ScriptedSettings([Self.entry("beeper")])
    let screen = await screen(network)
    await network.setAnswer(.success(Self.outcome(.applied)))

    await screen.change(screen.rows[0], to: "on")

    #expect(await network.writes.map(\.value) == ["on"])
    #expect(screen.notice == "Beeper was changed.")
    #expect(await network.reads == 2)
  }

  @Test(arguments: ["inferred", "conflicting"])
  func anUnsureSettingIsWrittenOnlyAfterTheWarningIsAccepted(_ verification: String) async {
    let network = ScriptedSettings([Self.entry("beeper", verification: verification)])
    let screen = await screen(network)
    await network.setAnswer(.success(Self.outcome(.applied)))

    await screen.change(screen.rows[0], to: "on")

    #expect(await network.writes.isEmpty)
    #expect(screen.warning?.contains("isn't sure") == true)

    await screen.confirmChange()

    #expect(await network.writes.map(\.value) == ["on"])
    #expect(screen.warning == nil)
  }

  @Test func cancellingTheWarningWritesNothing() async {
    let network = ScriptedSettings([Self.entry("beeper", verification: "inferred")])
    let screen = await screen(network)
    await screen.change(screen.rows[0], to: "on")

    screen.cancelChange()
    await screen.confirmChange()

    #expect(await network.writes.isEmpty)
  }

  @Test(arguments: [
    (DeviceSettingOutcome.Result.appliedUnverified, "Beeper was sent the change, which couldn't be read back. Read the settings again to see."),
    (.other("partly"), "The service gave an answer this app doesn't know (partly). Read the settings again to see."),
  ])
  func anUnconfirmedOutcomeIsNeverSaidToBeDone(_ result: DeviceSettingOutcome.Result, _ text: String) async {
    let network = ScriptedSettings([Self.entry("beeper")])
    let screen = await screen(network)
    await network.setAnswer(.success(Self.outcome(result)))

    await screen.change(screen.rows[0], to: "on")

    #expect(screen.notice == text)
  }

  @Test func aLostAnswerSaysTheChangeMayHaveBeenMadeAndSendsItOnce() async {
    let network = ScriptedSettings([Self.entry("beeper")])
    let screen = await screen(network)
    await network.setAnswer(.failure(ConnectionError.outcomeUnknown(sent: true)))

    await screen.change(screen.rows[0], to: "on")

    #expect(screen.notice == "The change may have been made. Read the settings again to see.")
    #expect(await network.writes.count == 1)
  }

  /// The alert closes, and so cancels, before the task that confirms runs.
  @Test func theAcceptedChangeIsSentThoughTheAlertClosesFirst() async {
    let network = ScriptedSettings([Self.entry("beeper", verification: "inferred")])
    let screen = await screen(network)
    await network.setAnswer(.success(Self.outcome(.applied)))
    await screen.change(screen.rows[0], to: "on")

    let accepted = screen.acceptChange()
    screen.cancelChange()
    await screen.send(accepted)

    #expect(await network.writes.map(\.value) == ["on"])
  }

  @Test func whatElseChangedIsNamed() async {
    let network = ScriptedSettings([Self.entry("beeper")])
    let screen = await screen(network)
    let other = DeviceSettingOutcome.AlsoChanged(key: "light", label: "Status light", button: nil, before: "on", after: "off")
    await network.setAnswer(.success(DeviceSettingOutcome(address: Self.device, key: "beeper", button: nil, result: .applied, before: "off", requested: "on", reported: "on", alsoChanged: [other], persistence: nil)))

    await screen.change(screen.rows[0], to: "on")

    #expect(screen.notice == "Beeper was changed. Also changed: Status light.")
  }

  @Test func aDeviceThatDidNotAnswerAndOneWithNoSettingsAreSaid() async {
    let silent = ScriptedSettings([Self.entry("beeper")])
    await silent.setAnswered(false)
    let none = ScriptedSettings([])

    #expect(await screen(silent).status == "The device didn't answer, so its values aren't known.")
    #expect(await screen(none).status == "The device catalog gives this device no settings.")
  }

  @Test func aSettingThatCannotBeWrittenIsNotSent() async {
    let network = ScriptedSettings([Self.entry("beeper", writable: false)])
    let screen = await screen(network)

    await screen.change(screen.rows[0], to: "on")

    #expect(await network.writes.isEmpty)
  }
}
