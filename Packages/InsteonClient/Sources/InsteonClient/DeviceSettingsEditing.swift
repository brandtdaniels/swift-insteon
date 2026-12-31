import InsteonCore
import InsteonProtocol
import InsteonService

/// The calls a screen needs to read a device's settings and change one, the same on a connection to a service and on a
/// service in the same process.
///
/// The client holds no settings logic: the service says from the Insteon device catalog what a device has and what each
/// setting takes, reads each value from the device, refuses a change the catalog doesn't allow before it sends
/// anything, and reads the setting back after a write to say whether it took.
public protocol DeviceSettingsEditing: Sendable {

  /// Reads a device's settings: what the catalog says it has, with the value the device reports for each. A setting the
  /// device did not report has no value. The service asks the device, so the call can take a while, and it holds the
  /// service's one admission gate meanwhile. It writes nothing, so a lost call may be asked again.
  ///
  /// - Parameter address: The device's address.
  /// - Throws: `ServiceControlError.busy`, `ServiceControlError.unknownDevice`,
  ///   `ServiceControlError.notIdentified`, `ServiceControlError.settingsUnavailable` for a network that gives out
  ///   no settings, and the other errors of a read.
  func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettings

  /// Changes one of a device's settings and says whether the device then reported the value asked for.
  ///
  /// The write is sent at most once. A call that returns means the write was sent and the device was asked again
  /// afterward: ``DeviceSettingOutcome/Result/applied`` when it reported the requested value,
  /// ``DeviceSettingOutcome/Result/appliedUnverified`` when it did not report the setting, which is not confirmed. A
  /// device that reported another value is the error ``DeviceSettingNotChanged``, never a result, which carries
  /// what the device reported.
  ///
  /// - Parameters:
  ///   - address: The device's address.
  ///   - key: The setting's key from ``DeviceSettings/Entry/key``, exactly.
  ///   - value: The value as the listing shows it, such as `on`, `0.5 s`, `50%` or `0x1C`.
  ///   - button: The button or group, for a setting that is per button, or `nil`.
  ///   - idempotencyKey: A token of the caller's own, or `nil` to use the key of this attempt. A repeat with the key of
  ///     a write that was answered returns that answer and sends nothing. A caller's key is kept nowhere by the client:
  ///     asking again after a lost answer is the caller's to do with the same key. With `nil`, one key is made for a
  ///     device, setting, button and value and kept while the answer is lost, so asking again carries the same key. Once
  ///     an answer settles the attempt, asking again is a new write with a new key.
  /// - Throws: ``DeviceSettingNotChanged``; `ServiceControlError.unknownSetting`,
  ///   `ServiceControlError.settingNotWritable` and `ServiceControlError.settingValueRefused`, each before anything
  ///   is sent; and the errors of a read.
  func setDeviceSetting(of address: InsteonAddress, key: String, value: String, button: Int?, idempotencyKey: String?) async throws -> DeviceSettingOutcome

}

extension DeviceSettingsEditing {

  /// Changes one of a device's settings, with the key of this attempt.
  public func setDeviceSetting(of address: InsteonAddress, key: String, value: String, button: Int? = nil) async throws -> DeviceSettingOutcome {
    try await setDeviceSetting(of: address, key: key, value: value, button: button, idempotencyKey: nil)
  }

}

extension ClientConnection: DeviceSettingsEditing {}

/// What makes one attempt to change a setting, so a key made for one write is never used for another.
enum SettingAttempt {

  /// The prefix every attempt for a device starts with. ``name(address:key:value:button:)`` is made from it, so the two
  /// can never disagree.
  static func prefix(address: InsteonAddress) -> String { "\(address)\n" }

  /// The device, key, button and value, which a service names a write by.
  static func name(address: InsteonAddress, key: String, value: String, button: Int?) -> String {
    prefix(address: address) + "\(key)\n\(button.map(String.init) ?? "-")\n\(value)"
  }

  /// A key becomes part of a path, so it is a token that can never change it: a letter, then letters, digits, `.`, `_` and
  /// `-`, up to 64 characters, as the service's own rule says. A key that fails is ``ConnectionError/invalidSetting``,
  /// before anything is sent.
  static func check(key: String) throws {
    let bytes = Array(key.utf8)
    func isLetter(_ byte: UInt8) -> Bool { (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) }
    let isToken = bytes.dropFirst().allSatisfy { isLetter($0) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2E || $0 == 0x5F || $0 == 0x2D }
    guard let first = bytes.first, isLetter(first), isToken, bytes.count <= 64 else { throw ConnectionError.invalidSetting }
  }
}

/// A service in this process, answering the calls of ``DeviceSettingsEditing`` in the client's shapes.
///
/// It maps the service's listing and receipt. It adds no behavior but the one a route has: a repeat of a key replays the
/// answer recorded for it and writes nothing. The service decides what a setting is, whether it can be written and what
/// a refusal means.
public struct ServiceSettings<Service: DeviceSettingsManaging>: DeviceSettingsEditing {

  private enum Written: Sendable {
    case outcome(DeviceSettingOutcome)
    case notChanged(DeviceSettingNotChanged)
  }

  private let service: Service
  private let applied = AppliedPlans<Written>(remembersUnknown: true, isLost: AttemptKeys.isLost)
  private let attempts = AttemptKeys()

  /// Creates the adapter.
  ///
  /// - Parameter service: The service that reads and writes settings.
  public init(_ service: Service) {
    self.service = service
  }

  public func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettings {
    // Only the answers lost before this read began are freed: one lost while it was in flight may have landed afterward.
    let mark = await attempts.mark()
    let listing = try await service.deviceSettings(of: address)
    await attempts.forget(attemptsStartingWith: SettingAttempt.prefix(address: address), lostThrough: mark)
    return DeviceSettings(
      address: listing.address, productName: listing.productName,
      entries: listing.entries.map(Self.entry), deviceAnswered: listing.deviceAnswered)
  }

  /// Writes a setting once. The service has no record of what it wrote, so this adapter keeps one, as the route does:
  ///
  /// - A repeat with the key of a write that was answered returns that answer, which may be ``DeviceSettingNotChanged``.
  /// - A call that arrives while another call with its key is running waits and shares its answer.
  /// - A write that failed after it may have been sent, or was canceled, is remembered as unknown: a repeat with its key
  ///   is told ``ConnectionError/outcomeUnknown(sent:)`` and sends nothing. A successful ``deviceSettings(of:)`` of the
  ///   device ends that for the attempts that made no key of the caller's: the same write asked next is a new attempt.
  /// - A refusal that sent nothing is not recorded.
  ///
  /// - Throws: ``ConnectionError/invalidSetting`` for a key that is not a token a path can hold, and
  ///   ``ConnectionError/idempotencyKeyReused`` for a key already used for another write, each before anything is sent.
  public func setDeviceSetting(of address: InsteonAddress, key: String, value: String, button: Int?, idempotencyKey: String? = nil) async throws -> DeviceSettingOutcome {
    try SettingAttempt.check(key: key)
    let question = SettingAttempt.name(address: address, key: key, value: value, button: button)
    let write: @Sendable () async throws -> Written = {
      let receipt = try await self.service.writeDeviceSetting(DeviceSettingRequest(address: address, key: key, value: value, button: button))
      return Self.written(receipt)
    }
    let answer = try await attempts.run(attempt: question, idempotencyKey: idempotencyKey) { key in try await self.applied.perform(key: key, question: question, write) }
    switch answer {
    case let .outcome(outcome): return outcome
    case let .notChanged(error): throw error
    }
  }

  /// How many writes wait for another write of the same key that is running.
  var waitingWrites: Int { get async { await applied.waiting } }

  private static func written(_ receipt: DeviceSettingReceipt) -> Written {
    let changes = receipt.alsoChanged.map { DeviceSettingOutcome.AlsoChanged(key: $0.key, label: $0.label, button: $0.button, before: $0.before, after: $0.after) }
    let result: DeviceSettingOutcome.Result
    switch receipt.outcome {
    case .applied: result = .applied
    case .appliedUnverified: result = .appliedUnverified
    case .notChanged:
      return .notChanged(DeviceSettingNotChanged(address: receipt.address, key: receipt.key, button: receipt.button, requested: receipt.requested, reported: receipt.reported, before: receipt.before, alsoChanged: changes, persistence: receipt.persistence))
    }
    return .outcome(DeviceSettingOutcome(address: receipt.address, key: receipt.key, button: receipt.button, result: result, before: receipt.before, requested: receipt.requested, reported: receipt.reported, alsoChanged: changes, persistence: receipt.persistence))
  }

  private static func entry(_ entry: DeviceSettingsReading.Entry) -> DeviceSettings.Entry {
    let setting = entry.setting
    let kind: DeviceSettings.Kind
    var choices: [String]?
    var minimum: Double?
    var maximum: Double?
    var unit: String?
    switch setting.control {
    case .toggle: kind = .toggle; choices = DeviceSettingsListing.toggleChoices
    case let .choice(names): kind = .choice; choices = names
    case .buttons: kind = .buttons
    case let .number(range, symbol): kind = .number; minimum = range?.lowerBound; maximum = range?.upperBound; unit = symbol
    case let .byte(range): kind = .byte; minimum = range.map { Double($0.lowerBound) }; maximum = range.map { Double($0.upperBound) }
    case .reading: kind = .reading
    }
    return DeviceSettings.Entry(
      key: setting.key, label: setting.label, section: setting.section, summary: setting.summary, button: entry.button, kind: kind, choices: choices, minimum: minimum,
      maximum: maximum, unit: unit, isWritable: setting.isWritable, isAdvanced: setting.isAdvanced, isPerButton: setting.isPerButton, value: entry.text,
      raw: entry.raw.map(Int.init), defaultValue: entry.defaultText, verification: setting.verification)
  }

}
