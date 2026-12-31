import InsteonProtocol
import InsteonService

/// A device's settings as the service lists them: what the Insteon device catalog says the device has, with the value
/// the device reported for each.
///
/// The client holds no settings logic. The service decides which settings a device has, which it can change and what a
/// value means; an entry carries what a screen needs to show it and to offer a change.
public struct DeviceSettings: Equatable, Sendable {

  /// What a setting is shown and changed with.
  public enum Kind: Equatable, Sendable {
    /// Two choices, `on` and `off`.
    case toggle
    /// One of the names in ``Entry/choices``.
    case choice
    /// A set of buttons, written as the settings page shows them.
    case buttons
    /// A number, with ``Entry/minimum``, ``Entry/maximum`` and ``Entry/unit`` when the catalog gives them.
    case number
    /// A byte, with ``Entry/minimum`` and ``Entry/maximum`` when the catalog gives its range.
    case byte
    /// A value the device reports and nothing writes.
    case reading
    /// A kind the service names that this library has no case for, kept as the service wrote it. Show the value as text
    /// and don't offer to change it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "toggle": self = .toggle
      case "choice": self = .choice
      case "buttons": self = .buttons
      case "number": self = .number
      case "byte": self = .byte
      case "reading": self = .reading
      default: self = .other(name)
      }
    }
  }

  /// One setting, for one button when its value is per button and the device was asked about more than one.
  public struct Entry: Equatable, Sendable {
    /// The setting's key in the catalog, which a change names exactly.
    public let key: String
    /// The setting's label.
    public let label: String
    /// The section a settings page groups it in, or `nil`.
    public let section: String?
    /// What the setting does.
    public let summary: String
    /// The button or group, for a value that is per button and was read for more than one; otherwise `nil`.
    public let button: Int?
    /// How the setting is shown and changed.
    public let kind: Kind
    /// The values a ``Kind/toggle`` or ``Kind/choice`` takes, or `nil`.
    public let choices: [String]?
    /// The least a ``Kind/number`` or ``Kind/byte`` takes, when the catalog gives it.
    public let minimum: Double?
    /// The most a ``Kind/number`` or ``Kind/byte`` takes, when the catalog gives it.
    public let maximum: Double?
    /// The unit of a ``Kind/number``, such as `s` or `%`, when the catalog gives it.
    public let unit: String?
    /// Whether the catalog gives a way to write the setting and doesn't keep it as it is. A change to a setting that is
    /// not writable is refused as `ServiceControlError.settingNotWritable`.
    public let isWritable: Bool
    /// Whether a settings page keeps the setting out of its first view.
    public let isAdvanced: Bool
    /// Whether the setting has a value for each button.
    public let isPerButton: Bool
    /// The value as the device reported it, as a settings page shows it, such as `on`, `0.5 s` or `50%`, or `nil` when
    /// the device did not answer. A setting with no value is not in error: the device did not report it.
    public let value: String?
    /// The byte the device reported, or `nil` when it did not answer.
    public let raw: Int?
    /// The value the device has when it leaves the factory, as a settings page shows it, when the catalog gives it.
    public let defaultValue: String?
    /// How sure the catalog is of the setting: `documented`, `observed`, `inferred` or `conflicting`, or `nil` when the
    /// service did not say. A page warns before a person trusts or writes a setting that is `inferred` or `conflicting`.
    public let verification: String?

    /// Whether the catalog is unsure of the setting: its status is `inferred` or `conflicting`.
    public var isUnverified: Bool { verification == "inferred" || verification == "conflicting" }

    /// Creates an entry.
    public init(
      key: String, label: String, section: String?, summary: String, button: Int?, kind: Kind, choices: [String]?, minimum: Double?, maximum: Double?, unit: String?,
      isWritable: Bool, isAdvanced: Bool, isPerButton: Bool, value: String?, raw: Int?, defaultValue: String?, verification: String? = nil
    ) {
      self.key = key
      self.label = label
      self.section = section
      self.summary = summary
      self.button = button
      self.kind = kind
      self.choices = choices
      self.minimum = minimum
      self.maximum = maximum
      self.unit = unit
      self.isWritable = isWritable
      self.isAdvanced = isAdvanced
      self.isPerButton = isPerButton
      self.value = value
      self.raw = raw
      self.defaultValue = defaultValue
      self.verification = verification
    }
  }

  /// The device.
  public let address: InsteonAddress
  /// The catalog's product name, or `nil` when the catalog doesn't have the device.
  public let productName: String?
  /// The settings the catalog describes, in the order a settings page shows them. A product the catalog describes no
  /// settings for has none.
  public let entries: [Entry]
  /// Whether the device reported anything the read asked for. `false` means it is silent, or refused every request, and
  /// every value is `nil`. `nil` when nothing was asked of it, or the service doesn't say.
  public let deviceAnswered: Bool?

  /// Creates a listing.
  public init(address: InsteonAddress, productName: String?, entries: [Entry], deviceAnswered: Bool? = nil) {
    self.deviceAnswered = deviceAnswered
    self.address = address
    self.productName = productName
    self.entries = entries
  }
}

/// What a change to a device's setting came to when the device's reading afterward is not another value than the one
/// asked for.
///
/// A device that reports another value is not an outcome here: it is the error ``DeviceSettingNotChanged``, so a caller
/// that only checks that the call returned never takes a change that did not take for one that did.
public struct DeviceSettingOutcome: Equatable, Sendable {

  /// What the service saw.
  public enum Result: Equatable, Sendable {
    /// The device reported the requested value when asked afterward.
    case applied
    /// The device acknowledged the write but did not report the setting afterward, so the change is not confirmed.
    /// Read the settings to check.
    case appliedUnverified
    /// A result the service names that this library has no case for, kept as the service wrote it. The write was
    /// sent, so read the settings.
    case other(String)
  }

  /// Another setting whose value differs after the write, as the device reported it before and after. A write can change
  /// other settings as well.
  public struct AlsoChanged: Equatable, Sendable {
    /// The setting's key in the catalog.
    public let key: String
    /// The setting's label.
    public let label: String
    /// The button or group, for a setting that is per button.
    public let button: Int?
    /// The value before the write.
    public let before: String
    /// The value after the write.
    public let after: String

    /// Creates a change.
    public init(key: String, label: String, button: Int?, before: String, after: String) {
      self.key = key
      self.label = label
      self.button = button
      self.before = before
      self.after = after
    }
  }

  /// The device.
  public let address: InsteonAddress
  /// The setting's key in the catalog.
  public let key: String
  /// The button or group, for a setting that is per button.
  public let button: Int?
  /// What the service saw.
  public let result: Result
  /// The value before the write, or `nil` when the device did not report it.
  public let before: String?
  /// The value the request asked for, as the setting shows it.
  public let requested: String
  /// The value the device reported afterward: the requested one when ``Result/applied``, and `nil` when
  /// ``Result/appliedUnverified``.
  public let reported: String?
  /// Each other setting the write changed. Empty when none changed or when the comparison did not happen.
  public let alsoChanged: [AlsoChanged]
  /// Whether the service saved what it learned, or `nil` for an answer this library has no case for.
  public let persistence: PersistenceOutcome?

  /// Whether the device reported the requested value afterward. Anything else is not confirmed.
  public var isConfirmed: Bool { result == .applied }

  /// Creates an outcome.
  public init(address: InsteonAddress, key: String, button: Int?, result: Result, before: String?, requested: String, reported: String?, alsoChanged: [AlsoChanged], persistence: PersistenceOutcome?) {
    self.address = address
    self.key = key
    self.button = button
    self.result = result
    self.before = before
    self.requested = requested
    self.reported = reported
    self.alsoChanged = alsoChanged
    self.persistence = persistence
  }
}

/// The device was sent the write and reported another value afterward, so the setting did not take.
///
/// It is an error, never a result: the write was sent, the service did not repeat it, and a caller that treated the
/// call as having worked would show a value the device does not hold. ``reported`` is what the device holds. The same
/// answer is recorded under the call's idempotency key, so asking again with the key gets it again and sends nothing.
public struct DeviceSettingNotChanged: Error, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  /// The device.
  public let address: InsteonAddress
  /// The setting's key in the catalog.
  public let key: String
  /// The button or group, for a setting that is per button.
  public let button: Int?
  /// The value the request asked for.
  public let requested: String
  /// The value the device reported afterward.
  public let reported: String?
  /// The value before the write, or `nil` when the device did not report it.
  public let before: String?
  /// Each other setting whose value differs after the write.
  public let alsoChanged: [DeviceSettingOutcome.AlsoChanged]
  /// Whether the service saved what it learned, or `nil` for an answer this library has no case for.
  public let persistence: PersistenceOutcome?

  /// What a log can say of it: the setting's key and that the device held another value, with no address and no value.
  public var description: String { "DeviceSettingNotChanged(\(key): the device reported another value)" }

  public var debugDescription: String { description }

  /// Creates the error.
  public init(address: InsteonAddress, key: String, button: Int?, requested: String, reported: String?, before: String?, alsoChanged: [DeviceSettingOutcome.AlsoChanged], persistence: PersistenceOutcome?) {
    self.address = address
    self.key = key
    self.button = button
    self.requested = requested
    self.reported = reported
    self.before = before
    self.alsoChanged = alsoChanged
    self.persistence = persistence
  }
}
