import Foundation
import InsteonProtocol
import InsteonService

/// A device's settings as the service writes them.
struct WireSettings: Decodable {
  let version: Int
  let address: String
  let productName: String?
  let deviceAnswered: Bool?
  let settings: [Entry]

  struct Entry: Decodable {
    let key: String
    let label: String
    let section: String?
    let summary: String
    let button: Int?
    let kind: String
    let choices: [String]?
    let minimum: Double?
    let maximum: Double?
    let unit: String?
    let isWritable: Bool
    let isAdvanced: Bool
    let isPerButton: Bool
    let value: String?
    let raw: Int?
    let defaultValue: String?
    let verification: String?
  }

  /// The listing, or a bad response for anything the service's contract doesn't allow. One entry that can't be read fails
  /// the whole listing, since a partial one would look complete.
  func listing() throws -> DeviceSettings {
    guard version == 1, let subject = InsteonAddress(address) else { throw ConnectionPathError.badResponse }
    return DeviceSettings(
      address: subject, productName: productName,
      entries: settings.map {
        DeviceSettings.Entry(
          key: $0.key, label: $0.label, section: $0.section, summary: $0.summary, button: $0.button, kind: DeviceSettings.Kind($0.kind), choices: $0.choices, minimum: $0.minimum,
          maximum: $0.maximum, unit: $0.unit, isWritable: $0.isWritable, isAdvanced: $0.isAdvanced, isPerButton: $0.isPerButton, value: $0.value, raw: $0.raw,
          defaultValue: $0.defaultValue, verification: $0.verification)
      }, deviceAnswered: deviceAnswered)
  }
}

/// What a write to a setting came to, as the service writes it, in the 200 answer and in the 502 that carries the same
/// body with the error's fields.
struct WireSettingWrite: Decodable {
  let version: Int
  let address: String
  let key: String
  let button: Int?
  let outcome: String
  let before: String?
  let requested: String
  let reported: String?
  let alsoChanged: [AlsoChanged]?
  let persistence: String?

  struct AlsoChanged: Decodable {
    let key: String
    let label: String
    let button: Int?
    let before: String
    let after: String
  }

  /// Whether the device reported another value afterward.
  var isNotChanged: Bool { outcome == "notChanged" }

  /// Whether a body is a write's answer rather than another error's: a version 1 object with the strings only a write
  /// carries. It tells the 502 of a device that reported another value from the 502 of any other error, such as an apply's,
  /// which also has an `outcome`.
  static func isWrite(_ body: Data) -> Bool {
    guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any], object["version"] as? Int == 1 else { return false }
    return ["outcome", "address", "key", "requested"].allSatisfy { object[$0] is String }
  }

  private func changes() -> [DeviceSettingOutcome.AlsoChanged] {
    (alsoChanged ?? []).map { DeviceSettingOutcome.AlsoChanged(key: $0.key, label: $0.label, button: $0.button, before: $0.before, after: $0.after) }
  }

  /// The answer of a write that was sent: the outcome, or the error that says the device holds another value. A name the
  /// client has no case for is kept by name, never taken for a success.
  func answer() throws -> DeviceSettingOutcome {
    guard version == 1, let subject = InsteonAddress(address) else { throw ConnectionError.outcomeUnknown(sent: true) }
    let persistence = persistence.flatMap(PersistenceOutcome.init(wireName:))
    if isNotChanged {
      throw DeviceSettingNotChanged(address: subject, key: key, button: button, requested: requested, reported: reported, before: before, alsoChanged: changes(), persistence: persistence)
    }
    let result: DeviceSettingOutcome.Result
    switch outcome {
    case "applied": result = .applied
    case "appliedUnverified": result = .appliedUnverified
    default: result = .other(outcome)
    }
    return DeviceSettingOutcome(address: subject, key: key, button: button, result: result, before: before, requested: requested, reported: reported, alsoChanged: changes(), persistence: persistence)
  }
}
