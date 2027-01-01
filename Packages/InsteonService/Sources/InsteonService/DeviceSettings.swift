import Foundation
import InsteonCore
import InsteonProtocol

/// A device's settings, as the Insteon device catalog describes them and the device reported them.
///
/// Each entry carries what a client needs to show and change a setting: its key, label, kind and allowed values from
/// the catalog, and the value the device reported, which is `nil` when it did not answer.
public struct DeviceSettingsListing: Equatable, Sendable {
  /// The device.
  public let address: InsteonAddress
  /// The catalog's product name, or `nil` when the catalog does not have the device.
  public let productName: String?
  /// The settings the catalog describes, in the order a settings page shows them. A value that is per button has one
  /// entry for each button the device was asked about when it was asked about more than one.
  public let entries: [DeviceSettingsReading.Entry]
  /// Whether the device reported anything the read asked for, or `nil` when nothing was asked of it. `false` means it
  /// is silent, or refused every request, and the settings have no values.
  public let deviceAnswered: Bool?

  /// The values a toggle setting takes, as a listing shows them. The JSON API and an in-process client both list them
  /// from here.
  public static let toggleChoices = ["on", "off"]

  /// Creates a listing.
  public init(address: InsteonAddress, productName: String?, entries: [DeviceSettingsReading.Entry], deviceAnswered: Bool? = nil) {
    self.deviceAnswered = deviceAnswered
    self.address = address
    self.productName = productName
    self.entries = entries
  }
}

/// A request to change one of a device's settings.
public struct DeviceSettingRequest: Equatable, Sendable {
  /// The device.
  public let address: InsteonAddress
  /// The setting's key in the catalog, such as `rampRate`, as the listing gives it.
  public let key: String
  /// The value as a settings page shows it, such as `on`, `0.5 s`, `50%` or `0x1C`.
  public let value: String
  /// The button or group, for a setting that is per button, or `nil` for button 1.
  public let button: Int?

  /// Creates a request. The service checks it against the catalog before it sends anything.
  public init(address: InsteonAddress, key: String, value: String, button: Int? = nil) {
    self.address = address
    self.key = key
    self.value = value
    self.button = button
  }
}

/// What a write to a device's setting came to, as the device reported it afterward.
public struct DeviceSettingReceipt: Equatable, Sendable {
  /// What the service saw.
  public enum Outcome: Equatable, Sendable {
    /// The device reported the requested value when asked afterward.
    case applied
    /// The device acknowledged the write but did not report the setting afterward, so the change is not confirmed.
    case appliedUnverified
    /// The device reported another value afterward. ``DeviceSettingReceipt/reported`` says which.
    case notChanged
  }

  /// Another setting whose value differs after the write, as the device reported it before and after. A write can
  /// change other settings as well.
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
  public let outcome: Outcome
  /// The value before the write, or `nil` when the device did not report it, or when the outcome is
  /// ``Outcome/notChanged``.
  public let before: String?
  /// The value the request asked for, as the setting shows it, such as `on`.
  public let requested: String
  /// The value the device reported afterward: the requested one when ``Outcome/applied``, the device's own when
  /// ``Outcome/notChanged``, and `nil` when ``Outcome/appliedUnverified``.
  public let reported: String?
  /// Each other setting the write changed. It is empty when none changed or when the comparison did not happen.
  public let alsoChanged: [AlsoChanged]
  /// The independent outcome of saving the learned network state.
  public let persistence: PersistenceOutcome

  /// Creates a receipt.
  public init(address: InsteonAddress, key: String, button: Int?, outcome: Outcome, before: String?, requested: String, reported: String?, alsoChanged: [AlsoChanged] = [], persistence: PersistenceOutcome = .notConfigured) {
    self.address = address
    self.key = key
    self.button = button
    self.outcome = outcome
    self.before = before
    self.requested = requested
    self.reported = reported
    self.alsoChanged = alsoChanged
    self.persistence = persistence
  }
}

/// A device's setting that was written, as the `settingChanged` event reports it. It carries no value: a client that
/// follows the event reads the settings again.
public struct SettingChanged: Equatable, Sendable {
  /// What started the change.
  public enum Source: Equatable, Sendable {
    /// A client's request to the service.
    case api
  }

  /// What a write came to.
  public enum Outcome: Equatable, Sendable {
    /// The device reported the requested value afterward.
    case applied
    /// The device acknowledged the write but did not report the setting afterward.
    case appliedUnverified
    /// The device reported another value afterward.
    case notChanged
    /// The write may have reached the device and failed or was canceled before the outcome was seen.
    case unknown

    init(_ outcome: DeviceSettingReceipt.Outcome) {
      switch outcome {
      case .applied: self = .applied
      case .appliedUnverified: self = .appliedUnverified
      case .notChanged: self = .notChanged
      }
    }
  }

  /// The device.
  public let device: InsteonAddress
  /// The setting's key in the catalog.
  public let key: String
  /// The button or group, for a setting that is per button.
  public let button: Int?
  /// What started the change.
  public let source: Source
  /// What the write came to. Anything but ``Outcome/applied`` says the setting may not hold the requested value, so a
  /// client reads the settings again.
  public let outcome: Outcome
  /// When the service handled the change.
  public let firedAt: Date

  /// Creates a change.
  public init(device: InsteonAddress, key: String, button: Int?, source: Source, outcome: Outcome, firedAt: Date) {
    self.device = device
    self.key = key
    self.button = button
    self.source = source
    self.outcome = outcome
    self.firedAt = firedAt
  }
}

/// The device settings role of an Insteon service.
public protocol DeviceSettingsManaging: Sendable {
  /// Reads a device's settings: what the Insteon device catalog says it has, with the value the device reports for
  /// each. A setting the device does not report is listed with no value, and one the catalog does not describe is
  /// not listed.
  ///
  /// It takes the admission gate while the device is asked, and writes nothing.
  ///
  /// - Throws: ``ServiceControlError/busy``, ``ServiceControlError/unknownDevice``,
  ///   ``ServiceControlError/settingsUnavailable`` for a network that gives out no settings, as a Hub Pro's gives
  ///   none, ``ServiceControlError/modemUnavailable(_:)`` (each before anything is sent),
  ///   ``ServiceControlError/notIdentified`` when the device has not reported what it is, `CancellationError`, and
  ///   the modem's error when it rejects a request or stops answering.
  func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettingsListing

  /// Changes one of a device's settings and reads it back to see whether the change took.
  ///
  /// The setting must be one the catalog lists for the device and gives a way to write; a setting that is never
  /// written, such as one that could cut the device off from the modem, is refused. The service takes the admission
  /// gate and never repeats a write. The receipt says whether the device reported the requested value afterward
  /// (``DeviceSettingReceipt/Outcome/applied``), did not report the setting
  /// (``DeviceSettingReceipt/Outcome/appliedUnverified``) or reported another value
  /// (``DeviceSettingReceipt/Outcome/notChanged``). Each of the three publishes a
  /// ``ServiceEvent/settingChanged(_:)`` event, records the device's answer and saves a checkpoint. A write that fails or
  /// is canceled after it may have reached the device does the same with the outcome ``SettingChanged/Outcome/unknown``
  /// and then throws.
  ///
  /// The key is the catalog's key for the device as the listing gives it, exactly: a label or another case is
  /// ``ServiceControlError/unknownSetting``.
  ///
  /// - Throws: ``ServiceControlError/busy``, ``ServiceControlError/unknownDevice``,
  ///   ``ServiceControlError/settingsUnavailable``, ``ServiceControlError/modemUnavailable(_:)``,
  ///   ``ServiceControlError/notIdentified``, ``ServiceControlError/unknownSetting``,
  ///   ``ServiceControlError/settingNotWritable`` and ``ServiceControlError/settingValueRefused``, each before
  ///   anything is sent; `CancellationError`, and the modem's error when it rejects a request or stops answering,
  ///   which can come after the write was sent.
  func writeDeviceSetting(_ request: DeviceSettingRequest) async throws -> DeviceSettingReceipt
}

extension DeviceSettingError {
  /// What the service says of an error the settings code threw, or `nil` when it is the write that came to nothing.
  var serviceError: ServiceControlError? {
    switch self {
    case .notIdentified: .notIdentified
    case .settingsAbsent, .noSuchSetting: .unknownSetting
    case .isReading, .readOnly, .neverWritten, .needsConsent: .settingNotWritable
    case .takesNoButton, .noSuchButton, .unreadableState, .noCommandForState, .unreadableValue, .valueOutOfRange, .missingValue, .unwritableValue, .leavesProgrammingLocked: .settingValueRefused
    case .engineRejected: .notLinked
    case .notChanged: nil
    }
  }
}
