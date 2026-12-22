import Foundation
import RepoCheckSupport

/// Checks that the libraries with nothing about Insteon in them import no Insteon module.
///
/// InsteonNetworking sends HTTP requests and InsteonScheduling works out times. Neither needs the
/// protocol, a device or the service, so either could become a package of its own. An import of an
/// Insteon module would tie it to this repository.
public struct GenericLibrariesCheck: RepoCheck {
  public init() {}

  /// The libraries, each a package directly under `Packages`.
  static let libraries = ["InsteonNetworking", "InsteonScheduling"]

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try problems(in: root)

    console.write(found.isEmpty ? "\(Self.libraries.joined(separator: " and ")) import no Insteon module." : found.joined(separator: "\n"))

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
            found.append("\(directory)/\(file.relativePath):\(line.number): imports \(module), which a generic library may not; put what needs it in a library above")
          }
        }
      }
    }

    return found
  }
}
