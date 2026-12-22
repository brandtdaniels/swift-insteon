import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("check-dependencies")
struct DependenciesCheckTests {
  private static let crypto = "https://github.com/apple/swift-crypto.git"
  private static let manifests: [String: Set<String>] = ["Package.swift": [crypto], "Packages/Server/Package.swift": []]

  private static let root = ".package(url: \"\(crypto)\", from: \"5.0.0\")\n"
  private static let server = ".package(name: \"root\", path: \"../..\")\n"

  /// Runs the check on a repository with a root package and a server package, with these files in their place.
  private func run(_ files: [String: String?] = [:]) throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    let standard: [String: String?] = ["Package.swift": Self.root, "Packages/Server/Package.swift": Self.server]
    for case let (path, text?) in standard.merging(files, uniquingKeysWith: { $1 }) {
      let folder = (path as NSString).deletingLastPathComponent
      if !folder.isEmpty { try directory.makeDirectory(folder) }
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try DependenciesCheck(manifests: Self.manifests).run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("passes manifests that depend on what they list and on this repository's packages")
  func listed() throws {
    let result = try run()

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("refuses an outside package the manifest doesn't list, however it is written", arguments: [
    ".package(url: \"https://example.com/tunnel.git\", from: \"1.0.0\")",
    ".package(\n  url: \"https://example.com/tunnel.git\", from: \"1.0.0\")",
    "let extra = Package.Dependency.package (name: \"tunnel (new)\", url : \"https://example.com/tunnel.git\", from: \"1.0.0\")",
    ".package(url: /* the tunnel */ \"https://example.com/tunnel.git\", from: \"1.0.0\") // \"quoted\""
  ])
  func unlisted(dependency: String) throws {
    let result = try run(["Package.swift": Self.root + dependency + "\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("Package.swift:2: depends on https://example.com/tunnel.git, which it doesn't list"))
  }

  @Test("holds each manifest to its own list")
  func ownList() throws {
    let result = try run(["Packages/Server/Package.swift": Self.root])

    #expect(result.status == .failed)
    #expect(result.output.contains("Packages/Server/Package.swift:1: depends on \(Self.crypto)"))
  }

  @Test("refuses a dependency whose address it can't read", arguments: [
    ".package(url: address, from: \"1.0.0\")",
    ".package(url: \"https://github.com/apple/swift-crypto.git\" + suffix, from: \"1.0.0\")",
    ".package(path: \"Packages/Server\" + suffix)",
    ".package(id: \"example.tunnel\", from: \"1.0.0\")",
    ".package(url: #\"https://example.com/tunnel.git\"#, from: \"1.0.0\")",
    ".package(url: \"https://example.com/tunnel.git\", from: \"1.0.0\""
  ])
  func unreadable(dependency: String) throws {
    let result = try run(["Package.swift": Self.root + dependency + "\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("Package.swift:2: has a dependency this check can't read"))
  }

  @Test("refuses a path to anything but a listed package of this repository", arguments: ["../tunnel", "/tmp/tunnel", "Packages/Tunnel", "~/tunnel"])
  func outsidePath(path: String) throws {
    let result = try run(["Package.swift": Self.root + ".package(path: \"\(path)\")\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("Package.swift:2: depends on the path \(path)"))
  }

  @Test("refuses a binary target, whose code nobody can read here", arguments: [".", "Target."])
  func binaryTarget(prefix: String) throws {
    let result = try run(["Package.swift": Self.root + prefix + "binaryTarget(name: \"Tunnel\", path: \"Tunnel.xcframework\")\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("Package.swift:2: has a binary target"))
  }

  @Test("refuses a manifest nobody listed, wherever it is", arguments: ["Packages/Tunnel/Package.swift", "Package@swift-6.4.swift"])
  func unlistedManifest(path: String) throws {
    let result = try run([path: "let package = Package(name: \"Tunnel\")\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("\(path): is a manifest"))
  }

  @Test("refuses a listed package or manifest that is gone, so the list only holds what is used")
  func unused() throws {
    let result = try run(["Package.swift": "let package = Package(name: \"root\")\n", "Packages/Server/Package.swift": nil])

    #expect(result.status == .failed)
    #expect(result.output.contains("Package.swift: no longer depends on \(Self.crypto)"))
    #expect(result.output.contains("Packages/Server/Package.swift: is listed, but there is no such manifest"))
  }

  @Test("does not read a dependency in a comment, or a product's package")
  func ignoresWhatIsNotADependency() throws {
    let result = try run([
      "Package.swift": Self.root + """
        // .package(url: "https://example.com/tunnel.git", from: "1.0.0")
        /* .package(url: "https://example.com/tunnel.git", from: "1.0.0") */
        let package = Package(name: "root", dependencies: [.product(name: "Crypto", package: "swift-crypto")])

        """
    ])

    #expect(result.status == .passed, "\(result.output)")
  }
}
