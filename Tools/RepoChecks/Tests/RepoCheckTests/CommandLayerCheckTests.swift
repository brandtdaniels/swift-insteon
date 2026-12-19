import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("check-command-layers")
struct CommandLayerCheckTests {
  /// A root manifest whose insteon target depends on what it may.
  static let rootManifest = """
    let package = Package(
      targets: [
        .executableTarget(
          name: "insteon",
          dependencies: ["InsteonCLISupport", "InsteonConfiguration", "InsteonCore"],
          path: "Packages/InsteonCLI/Sources/insteon"
        )
      ]
    )

    """

  private func run(_ files: [String: String]) throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    var all: [String: String] = ["Package.swift": Self.rootManifest]
    all.merge(files) { _, new in new }
    for (path, text) in all {
      let folder = (path as NSString).deletingLastPathComponent
      if !folder.isEmpty { try directory.makeDirectory(folder) }
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try CommandLayerCheck().run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("passes when the command uses its three libraries")
  func allowed() throws {
    let result = try run([
      "Packages/InsteonCLI/Sources/insteon/Main.swift": "import Foundation\nimport InsteonCLISupport\nimport InsteonConfiguration\nimport InsteonCore\n"
    ])

    #expect(result.status == .passed)
  }

  @Test("fails when the command imports a lower-level Insteon module")
  func commandImport() throws {
    let result = try run(["Packages/InsteonCLI/Sources/insteon/Main.swift": "import Foundation\nimport InsteonModem\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("Packages/InsteonCLI/Sources/insteon/Main.swift:2: imports InsteonModem"))
  }

  @Test("fails when the insteon target depends on another module, as a name or a product")
  func commandDependency() throws {
    let result = try run([
      "Package.swift": """
        let package = Package(
          targets: [
            .executableTarget(
              name: "insteon",
              dependencies: ["InsteonCLISupport", "InsteonCore", "InsteonModem", .product(name: "Crypto", package: "swift-crypto")]
            )
          ]
        )

        """
    ])

    #expect(result.status == .failed)
    #expect(result.output.contains("the insteon target depends on InsteonModem"))
    #expect(result.output.contains("the insteon target depends on Crypto"))
    #expect(!result.output.contains("depends on swift-crypto"))
  }

  @Test("fails when the root manifest has no insteon target to check")
  func missingTarget() throws {
    let result = try run(["Package.swift": "let package = Package(targets: [])\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("no insteon target"))
  }

  @Test("does not read an import in a comment or a string, or a commented-out dependency")
  func ignoresWhatIsNotCode() throws {
    let result = try run([
      "Packages/InsteonCLI/Sources/insteon/Main.swift": "// import InsteonModem\nlet text = \"import InsteonModem\"\nimport InsteonCore\n",
      "Package.swift": Self.rootManifest + "// .executableTarget(name: \"insteon\", dependencies: [\"InsteonModem\"])\n"
    ])

    #expect(result.status == .passed)
  }
}
