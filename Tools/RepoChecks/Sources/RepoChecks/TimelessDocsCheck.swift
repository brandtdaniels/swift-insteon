import Foundation
import RepoCheckSupport

/// Checks that the Markdown files are true at any time.
///
/// A dated report, a results file or a status note goes stale, and a reader then follows it as a
/// rule. Such things belong in a pull request. So no Markdown file is named for a report, results,
/// status or a date, and none holds a date in its prose or a project objective by its number, which
/// changes as work finishes. A date inside a fenced code block is example data and passes.
public struct TimelessDocsCheck: RepoCheck {
  private static let date = PythonPattern(
    python: #"\b20[0-9]{2}-[01][0-9]-[0-3][0-9]\b|\b(?:January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Sept|Oct|Nov|Dec)\.? [0-3]?[0-9](?:st|nd|rd|th)?,? 20[0-9]{2}\b"#)

  private static let objective = PythonPattern(python: #"(?i)\bobjectives? #?[0-9]"#)

  private static let datedName = PythonPattern(python: #"20[0-9]{2}-?[01][0-9]-?[0-3][0-9]"#)

  private static let reportWords: Set<String> = ["report", "reports", "results", "status"]

  /// Directories that hold what a build or git made, not the repository's own files.
  private static let skipped: Set<String> = [".build", ".git", ".swiftpm", "node_modules"]

  /// Dates that are facts of the protocol, each under the one file that may say it.
  private static let protocolDates = ["Packages/InsteonProtocol/Sources/InsteonProtocol/InsteonProtocol.docc/IdentifyingDevices.md": "February 1, 2007"]

  public init() {}

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    var failed = false
    var count = 0

    for path in try Self.markdownFiles(under: root) {
      count += 1
      let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
      let words = name.lowercased().split { !$0.isLetter }.map(String.init)

      if !Self.datedName.allMatches(in: name).isEmpty || words.contains(where: Self.reportWords.contains) {
        failed = true
        console.write("\(path): the name says it is a report, a status note or dated")
        console.write("  Instead, put what happened in the pull request, and keep only what is always true in a doc.")
      }

      var isInFence = false

      for (index, line) in try TextFile.read(root.appendingPathComponent(path)).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let text = line.drop { $0 == " " || $0 == "\t" }

        if text.hasPrefix("```") || text.hasPrefix("~~~") {
          isInFence.toggle()
          continue
        }

        if !isInFence, Self.objective.search(String(line)) != nil {
          failed = true
          console.write("\(path):\(index + 1): names a project objective by its number")
          console.write("  Instead, say what goes wrong without the work.")
        }

        if !isInFence, let found = Self.date.allMatches(in: String(line)).first(where: { $0 != Self.protocolDates[path] }) {
          failed = true
          console.write("\(path):\(index + 1): holds a date, \(found)")
          console.write("  Instead, say what is true now, without when it was found.")
        }
      }
    }

    if failed {
      return .failed
    }

    console.write("No dated report or date in \(count) Markdown files.")
    return .passed
  }

  /// The Markdown files under the root, as paths under it, in order.
  static func markdownFiles(under root: URL) throws -> [String] {
    var found: [String] = []
    var directories = [""]

    while let directory = directories.popLast() {
      let url = directory.isEmpty ? root : root.appendingPathComponent(directory, isDirectory: true)

      for name in try FileManager.default.contentsOfDirectory(atPath: url.path) where !skipped.contains(name) {
        let path = directory.isEmpty ? name : directory + "/" + name
        let type = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(path).path)[.type] as? FileAttributeType

        // A link, such as a skill's, is read where it points.
        if type == .typeDirectory {
          directories.append(path)
        } else if type == .typeRegular, name.lowercased().hasSuffix(".md") {
          found.append(path)
        }
      }
    }

    return found.sorted()
  }
}
