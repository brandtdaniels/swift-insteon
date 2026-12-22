import Foundation
import RepoCheckSupport

/// Checks that the instructions for agents live in files any agent reads.
///
/// AGENTS.md has the instructions and `.agents/skills` the skills. Claude Code reads CLAUDE.md and
/// `.claude/skills` instead, so those exist only to point at the real files:
///
/// - a CLAUDE.md, wherever it is, holds the one line `@AGENTS.md`, and each has an AGENTS.md
///   beside it, as each AGENTS.md has a CLAUDE.md;
/// - `.claude/skills` holds a relative symbolic link to each skill in `.agents/skills`, and
///   nothing else;
/// - a skill's front matter has a name and a description, one key and value to a line, with no
///   unquoted value YAML would split at a colon, so an agent that parses it strictly can load it.
///
/// Text added to a pointer would reach one agent and not the others, and a skill with no link
/// would reach every agent but Claude Code.
public struct AgentInstructionsCheck: RepoCheck {
  public init() {}

  /// All that a CLAUDE.md holds: the import of the AGENTS.md beside it.
  static let pointer = "@AGENTS.md"

  /// Directories not read: build output, git's own files, and worktrees, which are other checkouts.
  static let prunedNames = SourceFiles.defaultPrunedNames.union(["worktrees"])

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try pointerProblems(in: root) + skillProblems(in: root)

    console.write(found.isEmpty ? "CLAUDE.md only imports AGENTS.md, and .claude/skills only links to .agents/skills." : found.joined(separator: "\n"))

    return CheckStatus(findings: found)
  }

  /// A problem for each CLAUDE.md that isn't only the pointer, and each that lacks its AGENTS.md
  /// or the other way around.
  func pointerProblems(in root: URL) throws -> [String] {
    let files = try SourceFiles.entries(under: root, pruning: Self.prunedNames).filter { !$0.isDirectory }
    let paths = Set(files.map(\.relativePath))
    var found = ["AGENTS.md", "CLAUDE.md"].filter { !paths.contains($0) }.map { "\($0): is missing" }

    for file in files where file.components.last == "CLAUDE.md" {
      let text = try TextFile.read(file.url(under: root))

      if text != "\(Self.pointer)\n" {
        found.append("\(file.relativePath): holds only the line \(Self.pointer); put instructions in AGENTS.md, which any agent reads")
      }

      let target = (file.components.dropLast() + ["AGENTS.md"]).joined(separator: "/")

      if target != "AGENTS.md", !paths.contains(target) {
        found.append("\(file.relativePath): imports \(target), which is missing")
      }
    }

    for file in files where file.components.last == "AGENTS.md" && file.components.count > 1 {
      let pointer = (file.components.dropLast() + ["CLAUDE.md"]).joined(separator: "/")

      if !paths.contains(pointer) {
        found.append("\(file.relativePath): has no CLAUDE.md beside it; add one that holds the line \(Self.pointer)")
      }
    }

    return found
  }

  /// A problem for each way a skill's front matter isn't one `key: value` to a line, with a name
  /// and a description, closed by `---`.
  func frontMatterProblems(inText text: String, named path: String) -> [String] {
    let lines = PythonText.splitLines(text)

    guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else {
      return ["\(path): has no front matter, a name and a description between two lines of ---"]
    }

    var found: [String] = []
    var keys: Set<String> = []

    for index in 1..<end {
      guard let match = Self.keyAndValue.match(lines[index]) else {
        found.append("\(path):\(index + 1): isn't a key and its value on one line, as in name: value")
        continue
      }

      let value = match.group("value") ?? ""
      keys.insert(match.group("key") ?? "")

      if !value.hasPrefix("\""), !value.hasPrefix("'"), Self.separator.search(value) != nil {
        found.append("\(path):\(index + 1): has a colon that YAML reads as a separator in an unquoted value; reword it or quote the value")
      }
    }

    for key in ["name", "description"] where !keys.contains(key) {
      found.append("\(path): has no \(key) in its front matter")
    }

    return found
  }

  private static let keyAndValue = PythonPattern(python: #"^(?<key>[A-Za-z][A-Za-z0-9_-]*):[ \t]+(?<value>\S.*)$"#)

  // A colon before a space or a tab, or at the end, starts a value of its own in YAML.
  private static let separator = PythonPattern(python: #":(?:[ \t]|$)"#)

  /// A problem for each skill without its link or with unreadable front matter, and for anything else in `.claude/skills`.
  func skillProblems(in root: URL) throws -> [String] {
    let skills = try names(in: ".agents/skills", under: root)
    let links = try names(in: ".claude/skills", under: root)
    var found: [String] = []

    for name in skills {
      let target = "../../.agents/skills/\(name)"
      let link = root.appendingPathComponent(".claude/skills/\(name)")

      if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != target {
        found.append(".claude/skills/\(name): isn't a link to the skill; run ln -s \(target) .claude/skills/\(name)")
      }

      let file = ".agents/skills/\(name)/SKILL.md"
      let url = root.appendingPathComponent(file)

      if FileManager.default.fileExists(atPath: url.path) {
        found.append(contentsOf: frontMatterProblems(inText: try TextFile.read(url), named: file))
      } else {
        found.append("\(file): is missing")
      }
    }

    for name in links where !skills.contains(name) {
      found.append(".claude/skills/\(name): isn't a skill in .agents/skills; move it there and leave a link, or remove it")
    }

    return found
  }

  /// The names in a directory, sorted, without hidden files. A missing directory has none.
  private func names(in directory: String, under root: URL) throws -> [String] {
    let path = root.appendingPathComponent(directory).path

    guard FileManager.default.fileExists(atPath: path) else {
      return []
    }

    return try FileManager.default.contentsOfDirectory(atPath: path)
      .filter { !$0.hasPrefix(".") }
      .sorted { PythonText.isOrdered($0, before: $1) }
  }
}
