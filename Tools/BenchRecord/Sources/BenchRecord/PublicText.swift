import Foundation

/// Text a person or an agent types that ends up in a pull request, where no address, host or path
/// may appear.
enum PublicText {
  // Strict on purpose: a note that is refused can be reworded, and an address in a pull request
  // can't be taken back.
  private static let refused: [(pattern: String, what: String)] = [
    (#"\b(0x)?[0-9A-Fa-f]{2}([\s.,:/_-]+(0x)?[0-9A-Fa-f]{2}){2}(?![0-9A-Za-z])"#, "an Insteon address"),
    // Six hexadecimal digits run together. In lowercase, with a digit among them, so that a word
    // such as facade isn't one.
    (#"\b(0x)?([0-9A-F]{6}|(?=[A-Fa-f]*[0-9])[0-9A-Fa-f]{6})\b"#, "an Insteon address"),
    (#"\b\d{1,3}(\.\d{1,3}){3}\b"#, "an IP address"),
    (#"::|\b[0-9A-Fa-f]{1,4}(:[0-9A-Fa-f]{1,4}){2,}\b"#, "an IP address"),
    (#"://|\b[\w-]*[A-Za-z][\w-]*\.[A-Za-z]{2,}\b|\b[A-Za-z][\w-]*:\d{2,5}\b"#, "a host"),
    (#"(^|[^\w])~?/\w|~/|\w/[\w.-]+/|\\"#, "a path")
  ]

  /// Refuses text that is blank or holds something a pull request may not.
  static func check(_ text: String, as name: String) throws {
    guard text.contains(where: { !$0.isWhitespace }) else {
      throw BenchFailure.refused("\(name) is blank.")
    }
    // Not a pattern: on macOS a regular expression search didn't find a line break here.
    guard !text.contains(where: \.isNewline) else {
      throw BenchFailure.refused("\(name) has a line break, and it goes on one line of the pull request.")
    }
    for (pattern, what) in refused where text.range(of: pattern, options: .regularExpression) != nil {
      throw BenchFailure.refused("\(name) holds what looks like \(what), and it goes in the pull request. Take it out.")
    }
  }
}
