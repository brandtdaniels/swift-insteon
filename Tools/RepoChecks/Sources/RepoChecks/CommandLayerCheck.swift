import Foundation
import RepoCheckSupport

/// Checks that the `insteon` command stays thin: the Swift files under
/// `Packages/InsteonCLI/Sources/insteon` and the `insteon` target in the root `Package.swift`
/// import and depend on no Insteon module but InsteonCore, InsteonConfiguration and
/// InsteonCLISupport. `repo-check server-layers` holds the server's side of the same rule.
///
/// Imports are read as `repo-check app-thin` reads them, comments and strings left out. A
/// manifest's lines that start with `//` are left out. There is no allow-list: a finding fails.
public struct CommandLayerCheck: RepoCheck {
  public init() {}

  /// The Insteon modules the command may import and depend on.
  static let commandModules: Set<String> = ["InsteonCore", "InsteonConfiguration", "InsteonCLISupport"]

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try problems(in: root)

    console.write(
      found.isEmpty
        ? "The command uses only InsteonCore, InsteonConfiguration and InsteonCLISupport."
        : found.joined(separator: "\n")
    )

    return CheckStatus(findings: found)
  }

  func problems(in root: URL) throws -> [String] {
    var found: [String] = []

    found += try importProblems(under: "Packages/InsteonCLI/Sources/insteon", in: root) { module in
      module.hasPrefix("Insteon") && !Self.commandModules.contains(module)
        ? "imports \(module), which the insteon command may not; use \(Self.commandModules.sorted().joined(separator: ", ")), or ask InsteonCore for a typealias"
        : nil
    }

    let rootManifest = root.appendingPathComponent("Package.swift")

    if FileManager.default.fileExists(atPath: rootManifest.path) {
      let text = Self.withoutCommentLines(try TextFile.read(rootManifest))

      if let dependencies = Self.commandDependencies(in: text) {
        for name in dependencies where !Self.commandModules.contains(name) {
          found.append("Package.swift: the insteon target depends on \(name), which it may not; it depends only on \(Self.commandModules.sorted().joined(separator: ", "))")
        }
      } else {
        found.append("Package.swift: no insteon target with a dependencies list was found, so its dependencies can't be checked")
      }
    }

    return found
  }

  /// Each import under a directory that `judge` refuses, as `PATH:LINE: REASON`.
  private func importProblems(under directory: String, in root: URL, judge: (String) -> String?) throws -> [String] {
    let base = root.appendingPathComponent(directory, isDirectory: true)
    guard FileManager.default.fileExists(atPath: base.path) else { return [] }
    var found: [String] = []

    for entry in try SourceFiles.entries(under: base) where entry.components.last!.hasSuffix(".swift") {
      let path = directory + "/" + entry.relativePath

      for line in SwiftCodeScanner.lines(in: try TextFile.read(entry.url(under: base))) {
        guard let module = AppThinCheck.importedModule(in: line.code), let reason = judge(module) else { continue }
        found.append("\(path):\(line.number): \(reason)")
      }
    }

    return found
  }

  /// A manifest without its lines that start with `//`.
  static func withoutCommentLines(_ text: String) -> String {
    text.split(separator: "\n", omittingEmptySubsequences: false)
      .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
      .joined(separator: "\n")
  }

  /// The names in the `insteon` target's dependencies list, products by their names, or `nil`
  /// if the manifest has no such target with a list.
  static func commandDependencies(in manifest: String) -> [String]? {
    let target = try! NSRegularExpression(pattern: #"name:\s*"insteon"\s*,\s*dependencies:\s*\[([^\]]*)\]"#)
    let whole = NSRange(manifest.startIndex..., in: manifest)

    guard let match = target.firstMatch(in: manifest, range: whole), let range = Range(match.range(at: 1), in: manifest) else {
      return nil
    }

    var list = String(manifest[range])
    var names: [String] = []
    let product = try! NSRegularExpression(pattern: #"\.\w+\(\s*name:\s*"([^"]+)"[^)]*\)"#)

    for found in product.matches(in: list, range: NSRange(list.startIndex..., in: list)).reversed() {
      if let name = Range(found.range(at: 1), in: list), let all = Range(found.range, in: list) {
        names.append(String(list[name]))
        list.removeSubrange(all)
      }
    }

    let plain = try! NSRegularExpression(pattern: #""([^"]+)""#)

    for found in plain.matches(in: list, range: NSRange(list.startIndex..., in: list)) {
      if let name = Range(found.range(at: 1), in: list) {
        names.append(String(list[name]))
      }
    }

    return names.sorted()
  }
}
