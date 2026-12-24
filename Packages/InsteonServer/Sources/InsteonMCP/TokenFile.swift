import Foundation

/// The file that holds the assistant's client token.
public enum TokenFile {
  /// Why the file isn't used. A description never carries the token.
  public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
    /// It isn't there, or isn't text.
    case unreadable
    /// Someone other than its owner can read or write it.
    case open

    public var description: String {
      switch self {
      case .unreadable: "The token file can't be read."
      case .open: "Others can open the token file. Run chmod 600 on it."
      }
    }
  }

  /// The file's text, when only its owner can open it.
  public static func read(_ path: String) throws(Problem) -> String {
    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    guard let mode = (try? FileManager.default.attributesOfItem(atPath: resolved))?[.posixPermissions] as? Int else { throw .unreadable }
    guard mode & 0o077 == 0 else { throw .open }
    guard let contents = try? String(contentsOfFile: resolved, encoding: .utf8) else { throw .unreadable }
    return contents
  }
}
