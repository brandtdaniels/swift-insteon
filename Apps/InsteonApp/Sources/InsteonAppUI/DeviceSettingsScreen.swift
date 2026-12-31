import Foundation
import InsteonClient
import InsteonCore
import InsteonService
import Observation

/// One setting of a device as the screen shows it.
public struct SettingRow: Identifiable, Equatable, Sendable {
  /// The setting's key and button, which name the row.
  public var id: String { "\(key) \(button.map(String.init) ?? "")" }
  /// The setting's key.
  public let key: String
  /// The button the setting is of, or `nil`.
  public let button: Int?
  /// What it is called.
  public let title: String
  /// What it does.
  public let summary: String
  /// The value the device holds, or `nil` when it isn't known.
  public let value: String?
  /// The values to choose from, or `nil` for one typed.
  public let choices: [String]?
  /// Whether the app can change it.
  public let isWritable: Bool
  /// Whether the catalog is unsure of it.
  public let isUnverified: Bool
}

/// A device's settings: read them, change one, and warn before changing one the catalog is unsure of.
///
/// It calls the network and presents the answers. The service reads, writes and decides what a refusal means.
@MainActor
@Observable
public final class DeviceSettingsScreen<Network: DeviceSettingsEditing> {
  /// The settings, in the order the service lists them.
  public private(set) var rows: [SettingRow] = []
  /// Whether a read or a write is out.
  public private(set) var isBusy = false
  /// Why the settings couldn't be read, or `nil`.
  public private(set) var failure: String?
  /// What became of the last change, or `nil`.
  public var notice: String?
  /// What the person should know about the settings shown, or `nil`.
  public private(set) var status: String?
  /// What to accept before the change waiting on it is sent, or `nil`.
  public private(set) var warning: String?

  private var waiting: (row: SettingRow, value: String)?
  private let network: Network
  private let device: InsteonAddress

  /// Creates a screen for one device.
  public init(network: Network, device: InsteonAddress) {
    self.network = network
    self.device = device
  }

  /// Reads the device's settings. A failed read keeps the rows that were shown.
  public func load() async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }
    await read()
  }

  private func read() async {
    do {
      let settings = try await network.deviceSettings(of: device)
      rows = settings.entries.map(Self.row)
      failure = nil
      if settings.deviceAnswered == false {
        status = "The device didn't answer, so its values aren't known."
      } else {
        status = settings.entries.isEmpty ? "The device catalog gives this device no settings." : nil
      }
    } catch is CancellationError {
      return
    } catch {
      failure = AppErrorText.message(for: error, during: .settingsRead)
    }
  }

  /// Changes a setting. One the catalog is unsure of waits for ``confirmChange()``.
  public func change(_ row: SettingRow, to value: String) async {
    guard !isBusy, row.isWritable, value != row.value else { return }
    if row.isUnverified {
      waiting = (row, value)
      warning = "The device catalog isn't sure about \(row.title). Writing it may not do what the name says."
      return
    }
    await write(row, value)
  }

  /// A change a person accepted, to be sent.
  public struct Accepted: Sendable {
    fileprivate let row: SettingRow
    fileprivate let value: String
  }

  /// Takes the change that waited on the warning. A view takes it as the button is tapped, before the closing alert
  /// cancels what is waiting.
  public func acceptChange() -> Accepted? {
    let accepted = waiting.map { Accepted(row: $0.row, value: $0.value) }
    cancelChange()
    return accepted
  }

  /// Sends an accepted change.
  public func send(_ accepted: Accepted?) async {
    guard let accepted, !isBusy else { return }
    await write(accepted.row, accepted.value)
  }

  /// Sends the change that waited on the warning.
  public func confirmChange() async {
    await send(acceptChange())
  }

  /// Drops the change that waited on the warning.
  public func cancelChange() {
    waiting = nil
    warning = nil
  }

  private func write(_ row: SettingRow, _ value: String) async {
    isBusy = true
    defer { isBusy = false }
    notice = nil
    do {
      let outcome = try await network.setDeviceSetting(of: device, key: row.key, value: value, button: row.button)
      notice = switch outcome.result {
      case .applied: "\(row.title) was changed.\(Self.also(outcome.alsoChanged))"
      case .appliedUnverified: "\(row.title) was sent the change, which couldn't be read back. Read the settings again to see."
      case let .other(name): "The service gave an answer this app doesn't know (\(name)). Read the settings again to see."
      }
    } catch is CancellationError {
      return
    } catch let error as DeviceSettingNotChanged {
      notice = AppErrorText.message(for: error, during: .settingsWrite) + Self.also(error.alsoChanged)
    } catch {
      notice = AppErrorText.message(for: error, during: .settingsWrite)
    }
    // A change that may have been made is shown as the device now holds it. Nothing is sent again.
    await read()
  }

  /// Whether a value of this kind is one a person picks or types here.
  private static func isTyped(_ kind: DeviceSettings.Kind) -> Bool {
    switch kind {
    case .toggle, .choice, .number, .byte: true
    default: false
    }
  }

  /// Names the other settings a write changed.
  private static func also(_ changes: [DeviceSettingOutcome.AlsoChanged]) -> String {
    changes.isEmpty ? "" : " Also changed: \(changes.map(\.label).joined(separator: ", "))."
  }

  private static func row(_ entry: DeviceSettings.Entry) -> SettingRow {
    SettingRow(
      key: entry.key, button: entry.button, title: entry.button.map { "\(entry.label), button \($0)" } ?? entry.label, summary: entry.summary,
      value: entry.value, choices: entry.choices, isWritable: entry.isWritable && Self.isTyped(entry.kind), isUnverified: entry.isUnverified)
  }
}
