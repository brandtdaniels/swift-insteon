import Foundation
import InsteonCore

/// The warnings about the cached copy of the Insteon device catalog that
/// ``CatalogCache/choose(_:reading:bundled:warn:)`` gives, so the command and the server say the same.
public enum CachedCatalogText {

  /// The warning when the cached copy would let more be sent or written to a device than the
  /// bundled copy does, so the bundled copy is used.
  ///
  /// - Parameters:
  ///   - path: The cached copy's file.
  ///   - weakenings: The weakened guards.
  /// - Returns: The warning.
  public static func cachedWeakensGuards(path: String, _ weakenings: [GuardWeakening]) -> String {

    "insteon: warning: the cached Insteon device catalog at \(path) would let more be sent or written to a device than the bundled copy does, "
      + "weakening the guards that keep it reachable and unlocked (\(list(weakenings))), so the bundled copy is used. "
      + "'insteon catalog update' replaces it."

  }

  /// The warning when the cached copy can't be checked, since the bundled copy is missing or
  /// can't be read, so it isn't used.
  ///
  /// - Parameters:
  ///   - path: The cached copy's file.
  ///   - bundledIsMissing: Whether the bundled copy is missing, rather than unreadable.
  /// - Returns: The warning.
  public static func cachedUnchecked(path: String, bundledIsMissing: Bool) -> String {

    let problem: String = bundledIsMissing ? "isn't next to it" : "couldn't be read"

    return "insteon: warning: the cached Insteon device catalog at \(path) isn't used: the catalog the command ships with \(problem), "
      + "so nothing can check the cached copy's guards. Scripts/install-insteon.sh installs the command with it."

  }

  /// Weakened guards as a list, such as `0x01/0x7A flagBits Get Operating Flags 0x00 kept bits 0x40`.
  static func list(_ weakenings: [GuardWeakening]) -> String {

    weakenings.map(\.description).joined(separator: ", ")

  }

}
