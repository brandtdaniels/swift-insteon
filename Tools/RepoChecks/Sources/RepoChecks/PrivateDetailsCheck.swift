import Foundation
import RepoCheckSupport

/// Checks that the instructions name no person, home or owned device.
///
/// The repository is public, and its rules are for whoever works on it. A rule that names the owner,
/// a folder on their computer, their email or a device by its address tells the world about them
/// and holds for nobody else. So AGENTS.md, CLAUDE.md, CONVENTIONS.md, the skills and the decision
/// records hold none of these.
///
/// No file names the owner: the name is read from the author of the first commit, and each word of
/// it is refused. A name of one word, such as a login, isn't read as a person's name, and a shallow
/// clone, which doesn't hold the first commit, refuses no name and says so.
public struct PrivateDetailsCheck: RepoCheck {
  private static let details: [(pattern: PythonPattern, what: String)] = [
    (PythonPattern(python: #"\b[0-9A-Fa-f]{2}\.[0-9A-Fa-f]{2}\.[0-9A-Fa-f]{2}\b"#), "a device's address"),
    (PythonPattern(python: #"(?:/Users/|/home/)[A-Za-z0-9._-]+|(?<!\w)~/[\w.]"#), "a folder in someone's home"),
    (PythonPattern(python: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"#), "an email address"),
  ]

  /// The author of the repository's first commit, or `nil` when git can't say.
  private let owner: @Sendable (URL) -> String?

  public init(owner: @escaping @Sendable (URL) -> String? = PrivateDetailsCheck.firstAuthor) {
    self.owner = owner
  }

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let words = (owner(root) ?? "").split(separator: " ").map(String.init)
    let names = words.count < 2 ? [] : words.filter { $0.count > 2 }
    var found: [String] = []
    var count = 0
    if words.isEmpty {
      console.write("The first commit isn't known, so no name is looked for.")
    }

    for path in try TimelessDocsCheck.markdownFiles(under: root) where Self.isInstructions(path) {
      count += 1
      for (index, line) in try TextFile.read(root.appendingPathComponent(path)).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let line = String(line)
        var what = Self.details.filter { $0.pattern.search(line) != nil }.map(\.what)
        if names.contains(where: { name in line.range(of: "\\b\(NSRegularExpression.escapedPattern(for: name))\\b", options: .regularExpression) != nil }) {
          what.append("the owner's name")
        }
        found += what.map { "\(path):\(index + 1): holds \($0); say it as a rule that holds for anyone" }
      }
    }

    console.write(found.isEmpty ? "No person, home or device in \(count) instruction files." : found.joined(separator: "\n"))
    return CheckStatus(findings: found)
  }

  private static func isInstructions(_ path: String) -> Bool {
    let name = (path as NSString).lastPathComponent
    return ["AGENTS.md", "CLAUDE.md", "CONVENTIONS.md"].contains(name) || path.hasPrefix(".agents/skills/") || path.hasPrefix("docs/adr/")
  }

  /// The first commit's author, or `nil` where git has no full history to say.
  public static func firstAuthor(of root: URL) -> String? {
    guard git(["rev-parse", "--is-shallow-repository"], in: root) == "false" else { return nil }
    return git(["log", "--first-parent", "--max-parents=0", "--format=%an", "HEAD"], in: root)
  }

  private static func git(_ arguments: [String], in root: URL) -> String? {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["git", "-C", root.path] + arguments
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(decoding: data, as: UTF8.self).split(separator: "\n").first.map(String.init)
  }
}
