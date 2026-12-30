import Foundation
import InsteonCore
import InsteonService

/// A device's settings as they go on the wire: what the catalog lists, with each value the device reported.
struct DeviceSettingsDTO: Encodable {
  let version = 1
  let address: String
  let productName: String?
  let deviceAnswered: Bool?
  let settings: [Entry]

  /// One setting, for one button when its value is per button and the device was asked about more than one.
  struct Entry: Encodable {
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
    let verification: String

    init(_ entry: DeviceSettingsReading.Entry) {
      let setting = entry.setting
      key = setting.key
      label = setting.label
      section = setting.section
      summary = setting.summary
      button = entry.button
      isWritable = setting.isWritable
      isAdvanced = setting.isAdvanced
      isPerButton = setting.isPerButton
      value = entry.text
      raw = entry.raw.map(Int.init)
      defaultValue = entry.defaultText
      verification = setting.verification
      switch setting.control {
      case .toggle:
        kind = SettingKindName.toggle.rawValue; choices = DeviceSettingsListing.toggleChoices; minimum = nil; maximum = nil; unit = nil
      case let .choice(names):
        kind = SettingKindName.choice.rawValue; choices = names; minimum = nil; maximum = nil; unit = nil
      case .buttons:
        kind = SettingKindName.buttons.rawValue; choices = nil; minimum = nil; maximum = nil; unit = nil
      case let .number(range, symbol):
        kind = SettingKindName.number.rawValue; choices = nil; minimum = range?.lowerBound; maximum = range?.upperBound; unit = symbol
      case let .byte(range):
        kind = SettingKindName.byte.rawValue; choices = nil; minimum = range.map { Double($0.lowerBound) }; maximum = range.map { Double($0.upperBound) }; unit = nil
      case .reading:
        kind = SettingKindName.reading.rawValue; choices = nil; minimum = nil; maximum = nil; unit = nil
      }
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(key, forKey: .key)
      try container.encode(label, forKey: .label)
      try container.encode(section, forKey: .section)
      try container.encode(summary, forKey: .summary)
      try container.encode(button, forKey: .button)
      try container.encode(kind, forKey: .kind)
      try container.encode(choices, forKey: .choices)
      try container.encode(minimum, forKey: .minimum)
      try container.encode(maximum, forKey: .maximum)
      try container.encode(unit, forKey: .unit)
      try container.encode(isWritable, forKey: .isWritable)
      try container.encode(isAdvanced, forKey: .isAdvanced)
      try container.encode(isPerButton, forKey: .isPerButton)
      try container.encode(value, forKey: .value)
      try container.encode(raw, forKey: .raw)
      try container.encode(defaultValue, forKey: .defaultValue)
      try container.encode(verification, forKey: .verification)
    }
    private enum CodingKeys: String, CodingKey { case key, label, section, summary, button, kind, choices, minimum, maximum, unit, isWritable, isAdvanced, isPerButton, value, raw, defaultValue, verification }
  }

  init(_ listing: DeviceSettingsListing) {
    address = listing.address.description
    productName = listing.productName
    deviceAnswered = listing.deviceAnswered
    settings = listing.entries.map(Entry.init)
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(address, forKey: .address)
    try container.encode(productName, forKey: .productName)
    try container.encode(deviceAnswered, forKey: .deviceAnswered)
    try container.encode(settings, forKey: .settings)
  }
  private enum CodingKeys: String, CodingKey { case version, address, productName, deviceAnswered, settings }
}

/// What a write to a setting came to, as it goes on the wire. A write the device answered with another value is also
/// an error body: `code` `settingNotChanged` with `sent` true.
struct DeviceSettingWriteDTO: Encodable {
  let version = 1
  let address: String
  let key: String
  let button: Int?
  let outcome: String
  let before: String?
  let requested: String
  let reported: String?
  let alsoChanged: [AlsoChanged]
  let persistence: String
  let message: String?
  let code: String?
  let sent: Bool?
  let requestId: String?

  struct AlsoChanged: Encodable {
    let key: String
    let label: String
    let button: Int?
    let before: String
    let after: String

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(key, forKey: .key)
      try container.encode(label, forKey: .label)
      try container.encode(button, forKey: .button)
      try container.encode(before, forKey: .before)
      try container.encode(after, forKey: .after)
    }
    private enum CodingKeys: String, CodingKey { case key, label, button, before, after }
  }

  init(_ receipt: DeviceSettingReceipt, requestID: String) {
    address = receipt.address.description
    key = receipt.key
    button = receipt.button
    outcome = DeviceSettingOutcomeName(receipt.outcome).rawValue
    before = receipt.before
    requested = receipt.requested
    reported = receipt.reported
    alsoChanged = receipt.alsoChanged.map { AlsoChanged(key: $0.key, label: $0.label, button: $0.button, before: $0.before, after: $0.after) }
    persistence = PersistenceName(receipt.persistence).rawValue
    switch receipt.outcome {
    case .applied:
      message = nil; code = nil; sent = nil; requestId = nil
    case .appliedUnverified:
      message = "The device acknowledged the write but did not report the setting afterward, so the change is not confirmed. Read the settings to check."
      code = nil; sent = nil; requestId = nil
    case .notChanged:
      message = APIErrorCode.settingNotChanged.message
      code = APIErrorCode.settingNotChanged.rawValue; sent = true; requestId = requestID
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(address, forKey: .address)
    try container.encode(key, forKey: .key)
    try container.encode(button, forKey: .button)
    try container.encode(outcome, forKey: .outcome)
    try container.encode(before, forKey: .before)
    try container.encode(requested, forKey: .requested)
    try container.encode(reported, forKey: .reported)
    try container.encode(alsoChanged, forKey: .alsoChanged)
    try container.encode(persistence, forKey: .persistence)
    try container.encodeIfPresent(message, forKey: .message)
    try container.encodeIfPresent(code, forKey: .code)
    try container.encodeIfPresent(sent, forKey: .sent)
    try container.encodeIfPresent(requestId, forKey: .requestId)
  }
  private enum CodingKeys: String, CodingKey { case version, address, key, button, outcome, before, requested, reported, alsoChanged, persistence, message, code, sent, requestId }
}
