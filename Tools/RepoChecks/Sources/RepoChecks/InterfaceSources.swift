import Foundation
import RepoCheckSupport

/// The repository's Swift targets, split into the libraries and the interfaces.
///
/// A target is an interface unless ``libraries`` names it. So a new command, app, server or plugin
/// is held to the rules for interfaces from its first line, and only an edit to this list, which
/// shows in review, says otherwise.
enum InterfaceSources {
  /// The libraries, by the directory of their sources: the layers an interface calls, the test
  /// doubles, and the tools' own logic.
  static let libraries: Set<String> = [
    "Packages/InsteonClient/Sources/InsteonClient",
    "Packages/InsteonConfiguration/Sources/InsteonConfiguration",
    "Packages/InsteonCore/Sources/InsteonCore",
    "Packages/InsteonDemo/Sources/InsteonDemo",
    "Packages/InsteonDeviceCatalog/Sources/InsteonDeviceCatalog",
    "Packages/InsteonHubClient/Sources/InsteonHubClient",
    "Packages/InsteonHubDiscovery/Sources/InsteonHubDiscovery",
    "Packages/InsteonHubPro/Sources/InsteonHubPro",
    "Packages/InsteonLinking/Sources/InsteonLinking",
    "Packages/InsteonModem/Sources/InsteonModem",
    "Packages/InsteonNetworking/Sources/InsteonNetworking",
    "Packages/InsteonNotifications/Sources/InsteonNotifications",
    "Packages/InsteonPluginKit/Sources/InsteonPluginKit",
    "Packages/InsteonProtocol/Sources/InsteonProtocol",
    "Packages/InsteonScheduling/Sources/InsteonScheduling",
    "Packages/InsteonService/Sources/InsteonService",
    "Packages/InsteonTestSupport/Sources/InsteonLinkingTestSupport",
    "Packages/InsteonTestSupport/Sources/InsteonTestSupport",
    "Tools/BenchRecord/Sources/BenchRecord",
    "Tools/RepoChecks/Sources/RepoCheckSupport",
    "Tools/RepoChecks/Sources/RepoChecks"
  ]

  struct File {
    /// The path from the repository's root.
    let path: String

    /// The path from the target's name, such as `insteon/Names.swift`.
    let pathFromTarget: String

    let url: URL
  }

  struct Target {
    /// The directory of the target's sources, from the repository's root.
    let directory: String

    var files: [File] = []

    var name: String { String(directory.split(separator: "/").last ?? "") }

    var isLibrary: Bool { InterfaceSources.libraries.contains(directory) }
  }

  /// Every target in the repository with a Swift source, in path order, wherever its files are.
  static func targets(in root: URL) throws -> [Target] {
    var targets: [String: Target] = [:]

    for entry in try SourceFiles.entries(under: root) where !entry.isDirectory && entry.components.last!.hasSuffix(".swift") {
      guard isSource(entry.components) else { continue }
      let depth = targetDepth(of: entry.components)
      let directory = entry.components.prefix(depth).joined(separator: "/")
      let file = File(
        path: entry.relativePath,
        pathFromTarget: entry.components.dropFirst(max(depth - 1, 0)).joined(separator: "/"),
        url: entry.url(under: root)
      )
      targets[directory, default: Target(directory: directory)].files.append(file)
    }

    return targets.values.sorted { PythonText.isOrdered($0.directory, before: $1.directory) }
  }

  /// Every target that isn't a library.
  static func interfaces(in root: URL) throws -> [Target] {
    try targets(in: root).filter { !$0.isLibrary }
  }

  /// Whether a Swift file is part of a target, rather than a test or a package's manifest.
  ///
  /// Everything under `Sources` is compiled into a target, whatever it's called. Outside it, a test
  /// is in a directory of `Tests` whose own name ends in `Tests`, and a manifest is at the root of
  /// the repository or of a package directly under `Packages`, `Apps` or `Tools`.
  static func isSource(_ components: [String]) -> Bool {
    let directories = Array(components.dropLast())
    let tests = directories.firstIndex(of: "Tests") ?? directories.count
    if let sources = directories.firstIndex(of: "Sources"), sources < tests { return true }
    if components.last == "Package.swift", directories.count <= 2 { return false }
    return !(tests + 1 < directories.count && directories[tests + 1].hasSuffix("Tests"))
  }

  /// How many components of a file's path name its target's directory: through the one after
  /// `Sources`, or the first two outside a `Sources` directory, as an Xcode project lays out an app.
  private static func targetDepth(of components: [String]) -> Int {
    let directories = components.count - 1
    if let sources = components.dropLast().firstIndex(of: "Sources") {
      return min(sources + 2, directories)
    }
    return min(2, directories)
  }
}
