import Foundation

/// Text a person or an agent types that ends up in a pull request, where no address, host or path
/// may appear.
enum PublicText {
  private static let refused: [(pattern: String, what: String)] = [
    (#"\b[0-9A-Fa-f]{2}[.:-][0-9A-Fa-f]{2}[.:-][0-9A-Fa-f]{2}\b"#, "an Insteon address"),
    // Six hexadecimal digits run together, with a digit among them so that a word isn't one.
    (#"\b(?=[A-Fa-f]*[0-9])[0-9A-Fa-f]{6}\b"#, "an Insteon address"),
    (#"\b\d{1,3}(\.\d{1,3}){3}\b"#, "an IP address"),
    (#"://|\b[\w-]+\.(local|lan|home)\b"#, "a host"),
    (#"(^|[\s"'(=])[~/][\w.~-]*/"#, "a path"),
    (#"[\r\n]"#, "a line break")
  ]

  /// Refuses text that is blank or holds something a pull request may not.
  static func check(_ text: String, as name: String) throws {
    guard text.contains(where: { !$0.isWhitespace }) else {
      throw BenchFailure.refused("\(name) is blank.")
    }
    for (pattern, what) in refused where text.range(of: pattern, options: .regularExpression) != nil {
      throw BenchFailure.refused("\(name) holds what looks like \(what), and it goes in the pull request. Take it out.")
    }
  }
}
