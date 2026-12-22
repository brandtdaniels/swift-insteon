import Foundation
import RepoCheckSupport

/// Checks that the libraries that stand alone import no other Insteon module.
///
/// InsteonNetworking sends HTTP requests and InsteonScheduling works out times. Neither needs the
/// protocol, a device or the service, so either could become a package of its own. InsteonPluginKit
/// knows the service only by its HTTP contract, as a plugin in any language does, so it reaches
/// neither the service's code nor the server's. An import of an Insteon module would end that.
public struct GenericLibrariesCheck: RepoCheck {
  public init() {}

  /// The libraries, each a package directly under `Packages`.
  static let libraries = ["InsteonNetworking", "InsteonPluginKit", "InsteonScheduling"]

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try problems(in: root)

    console.write(found.isEmpty ? "\(Self.libraries.joined(separator: ", ")) import no other Insteon module." : found.joined(separator: "\n"))

    return CheckStatus(findings: found)
  }

  func problems(in root: URL) throws -> [String] {
    var found: [String] = []

    for library in Self.libraries {
      let directory = "Packages/\(library)/Sources"
      let sources = root.appendingPathComponent(directory, isDirectory: true)
      let exists = FileManager.default.fileExists(atPath: sources.path)
      let files = try exists ? SourceFiles.entries(under: sources).filter { !$0.isDirectory && $0.components.last!.hasSuffix(".swift") } : []

      // A library that moved would otherwise pass unread.
      if files.isEmpty { found.append("\(directory): has no Swift source, so \(library) isn't checked; correct GenericLibrariesCheck.libraries") }

      for file in files {
        for line in SwiftCodeScanner.lines(in: try TextFile.read(file.url(under: sources))) {
          for module in AppThinCheck.importedModules(in: line.code) where module.hasPrefix("Insteon") && module != library {
            found.append("\(directory)/\(file.relativePath):\(line.number): imports \(module), which a library that stands alone may not; put what needs it in another library")
          }
        }
      }
    }

    return found
  }
}
