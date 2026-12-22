import Foundation
import RepoCheckSupport

/// Checks that the HTTP server doesn't depend on the `insteon` command's libraries.
///
/// The server and the command are two front ends over the libraries. If the server imports
/// `InsteonCLISupport`, a change to the command's text or argument parsing can break or bloat
/// the server, so what both need lives in a library of its own, such as `InsteonConfiguration`.
/// The check reads the Swift sources and tests under `Packages/InsteonServer` for an import of a
/// module in ``forbiddenModules``, and the package's manifest for a dependency on one.
public struct ServerLayerCheck: RepoCheck {
  public init() {}

  /// The modules the server may not use.
  static let forbiddenModules: Set<String> = ["InsteonCLISupport"]

  static let serverDirectory = "Packages/InsteonServer"

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try problems(in: root)

    console.write(found.isEmpty ? "The server uses none of the command's libraries." : found.joined(separator: "\n"))

    return CheckStatus(findings: found)
  }

  func problems(in root: URL) throws -> [String] {
    let server = root.appendingPathComponent(Self.serverDirectory, isDirectory: true)
    guard FileManager.default.fileExists(atPath: server.path) else { return [] }
    var found: [String] = []

    for entry in try SourceFiles.entries(under: server) where entry.components.last!.hasSuffix(".swift") {
      let path = Self.serverDirectory + "/" + entry.relativePath
      let text = try TextFile.read(entry.url(under: server))

      if entry.components == ["Package.swift"] {
        // A dependency is named in a string, which the code scanner leaves out, so read the lines as they are.
        for (offset, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
          if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
          for module in Self.forbiddenModules.sorted() where line.contains("\"\(module)\"") {
            found.append("\(path):\(offset + 1): depends on \(module), which the server may not use")
          }
        }
        continue
      }

      for line in SwiftCodeScanner.lines(in: text) {
        for module in AppThinCheck.importedModules(in: line.code) where Self.forbiddenModules.contains(module) {
          found.append("\(path):\(line.number): imports \(module), which the server may not use; put what both need in a library of its own, such as InsteonConfiguration")
        }
      }
    }

    return found
  }
}
