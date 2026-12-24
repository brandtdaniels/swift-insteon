import Foundation
import InsteonProtocol

/// What a person calls a device and where it is.
public struct DeviceLabel: Equatable, Sendable {
  /// The longest a name or a room may be, in characters.
  public static let longestLength = 64
  /// What the person calls the device, if they named it.
  public let name: String?
  /// The room it is in, if they said.
  public let room: String?

  /// Creates a label. Surrounding spaces are dropped, and an empty name or room is `nil`.
  ///
  /// - Returns: `nil` when a name or a room is longer than ``longestLength`` or holds a control character.
  public init?(name: String?, room: String?) {
    func clean(_ text: String?) -> String?? {
      guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .some(nil) }
      guard text.count <= Self.longestLength, !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
      return text
    }
    guard let name = clean(name), let room = clean(room) else { return nil }
    self.name = name
    self.room = room
  }

  /// Whether the label says nothing, so there is nothing to keep.
  public var isEmpty: Bool { name == nil && room == nil }
}

/// Where the names live between runs.
public protocol DeviceNamePersisting: Sendable {
  /// The stored labels, or `nil` when none have been stored.
  func load() async throws -> [InsteonAddress: DeviceLabel]?
  /// Replaces the stored labels.
  func save(_ labels: [InsteonAddress: DeviceLabel]) async throws
}

/// The role of a service that keeps what people call their devices.
public protocol DeviceNaming: Sendable {
  /// Names a known device. An empty label removes its name. Nothing is sent to the device.
  ///
  /// - Throws: ``ServiceControlError/unknownDevice``, or ``DeviceNameError/notSaved`` when the names
  ///   can't be read or stored, which changes nothing.
  func setLabel(_ label: DeviceLabel, for address: InsteonAddress) async throws
  /// Every device's name and room.
  ///
  /// - Throws: ``DeviceNameError/notSaved`` when the stored names can't be read.
  func deviceLabels() async throws -> [InsteonAddress: DeviceLabel]
}

/// Why a name wasn't kept.
public enum DeviceNameError: Error, Equatable {
  /// The stored names can't be read or written. Nothing changed.
  case notSaved
}
