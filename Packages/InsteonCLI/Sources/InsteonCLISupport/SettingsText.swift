import InsteonCore

/// One line of `insteon device ADDRESS settings`, and its JSON.
public struct SettingLine: Hashable, Sendable, Encodable {

  /// The section, such as `"Load"`, or `"Other"` when the catalog gives none.
  public var section: String

  /// The setting's name in the catalog, such as `"rampRate"`.
  public var name: String

  /// What to call the setting, such as `"Ramp rate"`.
  public var label: String

  /// The button or group, for a value that's per button, or `nil`.
  public var button: Int?

  /// The value as shown, such as `"0.5 s"` or `"on"`, or `nil` if the device didn't report it.
  public var value: String?

  /// The byte the value was read from, such as `"0x1C"`, or `nil` if the device didn't report
  /// it. A flag's is its reply's whole cmd2.
  public var raw: String?

  /// The value as the device leaves the factory, if the catalog gives it.
  public var defaultValue: String?

  /// Whether the catalog gives a way to change the setting.
  public var isWritable: Bool

  /// Whether the catalog keeps the setting out of sight unless asked.
  public var isAdvanced: Bool

  /// How sure the catalog is of the setting: `"documented"`, `"inferred"`, `"conflicting"` or
  /// `"observed"`.
  public var verification: String

  /// Creates a line.
  ///
  /// - Parameters:
  ///   - section: The section.
  ///   - name: The setting's name.
  ///   - label: What to call the setting.
  ///   - button: The button or group, for a value that's per button.
  ///   - value: The value as shown.
  ///   - raw: The byte the value was read from.
  ///   - defaultValue: The value as the device leaves the factory.
  ///   - isWritable: Whether the setting can be changed.
  ///   - isAdvanced: Whether the setting is advanced.
  ///   - verification: How sure the catalog is of the setting. Defaults to `"documented"`.
  public init(
    section: String,
    name: String,
    label: String,
    button: Int? = nil,
    value: String?,
    raw: String?,
    defaultValue: String? = nil,
    isWritable: Bool,
    isAdvanced: Bool = false,
    verification: String = "documented"
  ) {

    self.section = section
    self.name = name
    self.label = label
    self.button = button
    self.value = value
    self.raw = raw
    self.defaultValue = defaultValue
    self.isWritable = isWritable
    self.isAdvanced = isAdvanced
    self.verification = verification

  }

  /// The label, with the button for a value that's per button, such as
  /// `"Ramp rate (button 2)"`.
  public var title: String {

    button.map { "\(label) (button \($0))" } ?? label

  }

  /// The value, or `"not reported"`.
  public var valueText: String {

    value ?? "not reported"

  }

  /// Whether the catalog is unsure of the setting: it marks it `"inferred"` or `"conflicting"`.
  public var isUnverified: Bool {

    verification == "inferred" || verification == "conflicting"

  }

  /// The notes after the value: its default, whether it can be changed, and how sure the catalog
  /// is when it isn't, such as `"default 0.5 s, writable, inferred"`.
  public var notes: String {

    let access: String = (isWritable ? "writable" : "read-only") + (isUnverified ? ", " + verification : "")

    guard let defaultValue else {

      return access

    }

    return "default \(defaultValue), \(access)"

  }

}

/// The lines `insteon device ADDRESS settings` prints, and what `insteon device ADDRESS set`
/// says, from what InsteonCore read from or wrote to a device.
public enum SettingsText {

  /// The section of settings the catalog gives none.
  public static let otherSection = "Other"

  /// A flag's state in words.
  ///
  /// - Parameter isSet: Whether the bit is 1.
  /// - Returns: `"on"` or `"off"`.
  public static func flag(_ isSet: Bool) -> String {

    isSet ? "on" : "off"

  }

  /// The lines for a device's settings, in the catalog's order of sections: one for each of
  /// the reading's entries, so a value that's per button gets a line for each button read.
  ///
  /// - Parameter reading: The settings a device reported.
  /// - Returns: The lines.
  public static func lines(for reading: DeviceSettingsReading) -> [SettingLine] {

    reading.entries.map { (entry: DeviceSettingsReading.Entry) -> SettingLine in

      SettingLine(
        section: entry.setting.section ?? otherSection,
        name: entry.setting.key,
        label: entry.setting.label,
        button: entry.button,
        value: entry.text,
        raw: entry.raw.map(Hex.byte),
        defaultValue: entry.defaultText,
        isWritable: entry.setting.isWritable,
        isAdvanced: entry.setting.isAdvanced,
        verification: entry.setting.verification
      )

    }

  }

  /// What values a setting takes, for an error, such as
  /// `"a label such as 0.5 s, or a byte such as 0x1C"`. A value table whose entries stand
  /// for durations also takes a duration, such as `2s`.
  ///
  /// - Parameter input: What the setting takes.
  /// - Returns: The description.
  public static func expectedInput(_ input: DeviceSettingInput) -> String {

    var kinds: [String] = []

    switch input.form {
    case let .label(examples, durationExample):
      kinds.append("a label such as " + examples.joined(separator: ", "))

      if let durationExample {

        kinds.append("a duration such as " + durationExample)

      }
    case .buttons:
      kinds.append("buttons such as 1,3, or none")
    case let .number(unit, symbol):
      kinds.append("a number in \(unit) such as 50\(symbol)")
    case let .range(range):
      kinds.append("a number from \(range.lowerBound) to \(range.upperBound)")
    case .byte:
      break
    }

    kinds.append("a byte from \(Hex.byte(input.bytes.lowerBound)) to \(Hex.byte(input.bytes.upperBound))")

    return kinds.joined(separator: ", or ")

  }

  /// What `insteon device ADDRESS set` warns before it writes a setting the catalog is unsure of,
  /// or `nil` for a setting that is documented or observed.
  ///
  /// - Parameters:
  ///   - name: The setting as the command was given it: its key, or its key or label in any case.
  ///   - settings: The device's settings.
  /// - Returns: The line, or `nil`.
  public static func caution(writing name: String, among settings: [DeviceSetting]) -> String? {

    let lowercased: String = name.lowercased()
    let setting: DeviceSetting? = settings.first { $0.key == name } ?? settings.first { $0.key.lowercased() == lowercased || $0.label.lowercased() == lowercased }

    guard let setting, setting.verification == "inferred" || setting.verification == "conflicting" else {

      return nil

    }

    let why: String = setting.verification == "inferred" ? "it is inferred" : "its sources conflict"

    return "Warning: the catalog isn't sure of \(setting.label): \(why). Read the settings afterward to check what changed."

  }

  /// What `insteon device ADDRESS set` says a setting changed from and to, such as
  /// `"Ramp rate: 0.5 s → 0.1 s"`, and that it isn't confirmed when the device didn't report it
  /// afterward.
  ///
  /// - Parameter change: The change.
  /// - Returns: The line.
  public static func change(_ change: DeviceSettingChange) -> String {

    let before: String = change.before ?? "not reported"

    guard let after = change.after else {

      let what: String = change.setting.control == .toggle ? "flag" : "value"

      return "\(change.title): \(before) → \(change.requested), not confirmed: the device didn't report the \(what) afterward."

    }

    return "\(change.title): \(before) → \(after)"

  }

  /// Everything `insteon device ADDRESS set` prints about a write: the setting written, as
  /// ``change(_:)`` says it, then a line for each other setting the write changed, such as
  /// `"Also changed: Ramp rate: 0.5 s → 0.1 s"`, and a line naming the other settings that
  /// couldn't be read again, or saying none could.
  ///
  /// - Parameters:
  ///   - change: The change.
  ///   - device: The device's address, as the command was given it, for the command that
  ///     reads its settings.
  /// - Returns: The lines.
  public static func report(_ change: DeviceSettingChange, device: String) -> [String] {

    let others: DeviceSettingChange.OtherSettings = change.otherSettings
    let settings: String = "run 'insteon device \(device) settings' to see them"
    var lines: [String] = [Self.change(change)]

    lines += others.changes.map { (other: DeviceSettingChange.OtherChange) -> String in "Also changed: \(other.title): \(other.before) → \(other.after)" }

    if !others.unread.isEmpty {

      let titles: [String] = others.unread.map(\.title)

      lines.append("Couldn't be read again after the write: \(titles.joined(separator: ", ")); \(settings).")

    }

    if others.outcome == .notReread {

      lines.append("The write succeeded, but the device's other settings couldn't be read again (\(rereadFailure(others.rereadFailure))), so what else it changed isn't known; \(settings).")

    }

    return lines

  }

  /// Why the other settings couldn't be read again, as a phrase.
  private static func rereadFailure(_ failure: DeviceSettingChange.OtherSettings.ReadFailure?) -> String {

    switch failure {
    case .notAnswered?:
      "the device didn't answer"
    case .connectionClosed?:
      "the connection to the modem closed"
    case .canceled?:
      "the command was canceled"
    default:
      "the modem failed"
    }

  }

  /// Why a device's settings couldn't be read or a setting written, as a sentence.
  ///
  /// - Parameters:
  ///   - error: The error.
  ///   - device: The device's address, as it's printed.
  /// - Returns: The sentence.
  public static func failure(_ error: DeviceSettingError, device: String) -> String {

    switch error {
    case .notIdentified:
      return "\(device) didn't report its identity, so its settings can't be looked up. Check that it's linked and in range."
    case let .settingsAbsent(product):
      return "The Insteon device catalog doesn't describe the settings of \(product)."
    case let .noSuchSetting(name, product):
      return "The Insteon device catalog has no setting '\(name)' for \(product). 'insteon device \(device) settings --advanced' lists them."
    case let .isReading(label):
      return "\(label) is a reading the device reports, so it can't be changed."
    case let .takesNoButton(label):
      return "\(label) is the whole device's, so it takes no --button."
    case let .noSuchButton(button, label):
      return "Button \(button) has no \(label) of its own on this device. 'insteon device \(device) settings --advanced' lists the buttons that do."
    case let .unreadableState(text, label):
      return "'\(text)' isn't a state for \(label): expected on or off."
    case let .noCommandForState(label, isOn):
      return "\(label) can't be turned \(flag(isOn)) on this device: "
        + "the Insteon device catalog gives no command that does it."
    case let .readOnly(label):
      return "\(label) is read-only for this device: the Insteon device catalog gives no command that writes it."
    case let .unreadableValue(text, label, accepts):
      return "'\(text)' isn't a value \(label) takes: expected \(expectedInput(accepts))."
    case let .valueOutOfRange(_, label, accepts):
      return "That's outside what \(label) takes: expected \(expectedInput(accepts))."
    case let .missingValue(label, other):
      return "Writing \(label) also writes \(other), which the device didn't report, so nothing was changed."
    case let .unwritableValue(problem, label, value):
      return "The Insteon device catalog's command for \(label) can't take \(value): \(fieldProblem(problem)), so nothing was changed."
    case let .needsConsent(label, effect):
      return "Writing \(label) sends a message that \(ConsentText.clause(effect)), which 'insteon device \(device) set' doesn't grant, so nothing was changed."
    case .engineRejected:
      return "\(device) rejected Get Insteon Engine Version, as an i2CS device does when it isn't linked to the modem, "
        + "so its settings can't be written. Link it first with 'insteon link \(device)'."
    case let .notChanged(title, requested, reported):
      return "\(title) wasn't changed to \(requested): the device reports \(reported)."
    case let .neverWritten(label):
      return "\(label) is never changed, since a wrong value can cut the device off from the modem."
    case let .leavesProgrammingLocked(label):
      return "\(label) is never turned on, so the device isn't left locked. Turning it off is allowed."
    }

  }

  /// Why a catalog's extended command couldn't take a value, as a clause.
  private static func fieldProblem(_ problem: DeviceSettingFieldProblem) -> String {

    switch problem {
    case let .mismatchedKind(name):
      "its parameter \(name) is a different kind of value"
    case let .outOfRange(name):
      "it's outside what its parameter \(name) takes"
    case let .unknownName(name):
      "its parameter \(name) has no such name"
    case let .missingValue(name):
      "it has no parameter for \(name)"
    }

  }

}

/// What `insteon device ADDRESS set --json` prints: the setting written, its values before
/// and after, each other setting the write changed, and each that couldn't be read again.
public struct SettingChangeJSON: Hashable, Sendable, Encodable {

  /// Another setting the write changed.
  public struct ChangedSetting: Hashable, Sendable, Encodable {

    /// The setting's name in the catalog.
    public var name: String

    /// What to call the setting.
    public var label: String

    /// The button or group, for a setting that's per button and was read for more than one.
    public var button: Int?

    /// The value before the write, as shown.
    public var before: String

    /// The value after the write, as shown.
    public var after: String

    /// The JSON for another setting's change.
    ///
    /// - Parameter other: The change.
    public init(_ other: DeviceSettingChange.OtherChange) {

      name = other.setting.key
      label = other.setting.label
      button = other.button
      before = other.before
      after = other.after

    }

  }

  /// Another setting the device reported before the write but not after it.
  public struct UnreadSetting: Hashable, Sendable, Encodable {

    /// The setting's name in the catalog.
    public var name: String

    /// What to call the setting.
    public var label: String

    /// The button or group, for a setting that's per button and was read for more than one.
    public var button: Int?

    /// The JSON for an unread setting.
    ///
    /// - Parameter unread: The setting.
    public init(_ unread: DeviceSettingChange.UnreadSetting) {

      name = unread.setting.key
      label = unread.setting.label
      button = unread.button

    }

  }

  /// The setting's name in the catalog, such as `"rampRate"`.
  public var name: String

  /// What to call the setting, such as `"Ramp rate"`.
  public var label: String

  /// The button or group written, for a setting that's per button.
  public var button: Int?

  /// The value before, as shown, or `nil` if the device didn't report it.
  public var before: String?

  /// The value asked for, as shown.
  public var requested: String

  /// The value the device reported afterward, as shown, or `nil` if it didn't, so the change
  /// isn't confirmed.
  public var after: String?

  /// How the comparison of the other settings ended, by the name of its
  /// `DeviceSettingChange.OtherSettings.Outcome`: `"compared"`, `"nothingToCompare"`,
  /// `"notReportedBefore"`, `"notConfirmed"` or `"notReread"`.
  public var otherSettingsOutcome: String

  /// Why the other settings couldn't be read again, when `otherSettingsOutcome` is `"notReread"`:
  /// `"notAnswered"`, `"connectionClosed"`, `"canceled"` or `"failed"`.
  public var rereadFailure: String?

  /// Each other setting whose value differs after the write.
  public var changedSettings: [ChangedSetting]

  /// Each other setting the device reported before the write but not after it.
  public var unreadSettings: [UnreadSetting]

  /// Creates the JSON for a change.
  ///
  /// - Parameter change: The change.
  public init(_ change: DeviceSettingChange) {

    name = change.setting.key
    label = change.setting.label
    button = change.button
    before = change.before
    requested = change.requested
    after = change.after
    otherSettingsOutcome = change.otherSettings.outcome.rawValue
    rereadFailure = change.otherSettings.rereadFailure?.rawValue
    changedSettings = change.changedSettings.map(ChangedSetting.init)
    unreadSettings = change.unreadSettings.map(UnreadSetting.init)

  }

}
