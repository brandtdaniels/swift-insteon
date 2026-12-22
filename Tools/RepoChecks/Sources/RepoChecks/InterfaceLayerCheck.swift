import Foundation
import RepoCheckSupport

/// Checks that every interface calls the libraries made for one, and that no library is an interface.
///
/// An interface is any target ``InterfaceSources`` doesn't list as a library, so a new command,
/// app, server route or plugin is refused by default when it reaches lower. It fails on:
///
/// - an interface's import of an Insteon library outside ``interfaceLibraries``, such as
///   InsteonModem, unless the allow-list has that file and module;
/// - a library's import of a framework that draws, serves or parses an interface, or of an
///   interface's own module, so an interface can't hide in a library;
/// - a source file in a language an interface could be written in and the checks can't read.
///
/// The allow-list names files, not targets, so a new route in the server gets no exception. An
/// entry that matches nothing is a failure, so the list only shrinks.
public struct InterfaceLayerCheck: RepoCheck {
  public init() {}

  static let allowlistPath = "Scripts/check-interface-layers-allowlist.txt"

  /// The libraries any interface may import. None makes an interface handle the protocol:
  /// InsteonScheduling holds times and days, InsteonConfiguration which modem to use, and
  /// InsteonPluginKit the service's HTTP contract as a plugin sees it.
  static let interfaceLibraries: Set<String> = [
    "InsteonClient", "InsteonConfiguration", "InsteonCore", "InsteonDemo", "InsteonPluginKit", "InsteonScheduling", "InsteonService"
  ]

  /// The frameworks only an interface imports.
  static let interfaceFrameworks: Set<String> = [
    "AppIntents", "AppKit", "ArgumentParser", "Hummingbird", "HummingbirdCore", "SwiftUI", "TVUIKit", "UIKit", "Vapor",
    "WatchKit", "WebKit", "WidgetKit"
  ]

  /// The extensions of languages an interface could be written in and the checks can't read.
  static let unreadLanguages: Set<String> = [
    "cjs", "cs", "css", "dart", "go", "htm", "html", "java", "js", "jsx", "kt", "m", "mjs", "mm", "py", "rb", "rs", "storyboard",
    "svelte", "ts", "tsx", "vue", "xib"
  ]

  struct Entry: Hashable {
    let path: String
    let module: String
  }

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let allowed = try Self.readAllowlist(in: root)
    let found = try problems(in: root, allowed: allowed)

    console.write(
      found.isEmpty
        ? "Every interface calls only the libraries made for one (\(allowed.count) known imports, in \((Self.allowlistPath as NSString).lastPathComponent))."
        : found.joined(separator: "\n")
    )

    return CheckStatus(findings: found)
  }

  func problems(in root: URL, allowed: Set<Entry>) throws -> [String] {
    let targets = try InterfaceSources.targets(in: root)
    let interfaces = Set(targets.filter { !$0.isLibrary }.map(\.name))
    let libraries = Set(InterfaceSources.libraries.map { ($0 as NSString).lastPathComponent })
    var seen = Set<Entry>()
    var found: [String] = []

    for target in targets {
      for file in target.files {
        for line in SwiftCodeScanner.lines(in: try TextFile.read(file.url)) {
          for module in AppThinCheck.importedModules(in: line.code) {
            let place = "\(file.path):\(line.number): imports \(module), which"

            if target.isLibrary {
              if Self.interfaceFrameworks.contains(module) || (interfaces.contains(module) && !libraries.contains(module)) {
                found.append("\(place) a library may not; put the interface in a target of its own")
              }
              continue
            }

            // An Insteon module that's neither a library nor an interface here is unknown, so it's refused too.
            let isInsteon = libraries.contains(module) || (module.hasPrefix("Insteon") && !interfaces.contains(module))
            let isTheToolsOwn = file.path.hasPrefix("Tools/") && InterfaceSources.libraries.contains { $0.hasPrefix("Tools/") && $0.hasSuffix("/" + module) }
            guard isInsteon, !isTheToolsOwn, !Self.interfaceLibraries.contains(module) else { continue }

            let entry = Entry(path: file.path, module: module)
            seen.insert(entry)
            if !allowed.contains(entry) {
              found.append("\(place) an interface may not; use \(Self.interfaceLibraries.sorted().joined(separator: ", ")), or ask InsteonCore for a typealias")
            }
          }
        }
      }
    }

    for entry in try SourceFiles.entries(under: root) where !entry.isDirectory {
      let language = (entry.components.last! as NSString).pathExtension.lowercased()
      if Self.unreadLanguages.contains(language) {
        found.append("\(entry.relativePath): is a .\(language) file, which no check can hold to the rules for an interface; write it in Swift, or teach repo-check to read it first")
      }
    }

    for entry in allowed.subtracting(seen).sorted(by: { AllowListFile.isOrdered([$0.path, $0.module], before: [$1.path, $1.module]) }) {
      found.append("\((Self.allowlistPath as NSString).lastPathComponent): no longer found, so remove it: \(entry.path)\t\(entry.module)")
    }

    return found
  }

  static func readAllowlist(in root: URL) throws -> Set<Entry> {
    let url = root.appendingPathComponent(allowlistPath)
    return try Set(AllowListFile.entryLines(at: url).map { line in
      let parts = AllowListFile.columns(of: line)
      if parts.count != 3 || PythonText.strip(parts[2]).isEmpty {
        throw CheckFailure("\(url.path): not an entry, which is a path, a module and a reason separated by tabs: \(line)")
      }
      return Entry(path: parts[0], module: parts[1])
    })
  }
}
