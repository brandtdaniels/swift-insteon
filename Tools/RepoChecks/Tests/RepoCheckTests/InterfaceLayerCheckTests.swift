import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("check-interface-layers")
struct InterfaceLayerCheckTests {
  private func run(_ files: [String: String]) throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    for (path, text) in files {
      let folder = (path as NSString).deletingLastPathComponent
      if !folder.isEmpty { try directory.makeDirectory(folder) }
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try InterfaceLayerCheck().run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("refuses a lower-level library in a target nobody named, wherever it is", arguments: [
    "Packages/InsteonPanel/Sources/InsteonPanel/Screen.swift",
    "Packages/InsteonCLI/Sources/InsteonCLISupport/PanelText.swift",
    "Packages/InsteonCLI/Sources/insteon-panel/main.swift",
    "Packages/InsteonServer/Sources/InsteonHTTP/PanelAPI.swift",
    "Packages/InsteonServer/Sources/insteon-panel/main.swift",
    "Packages/InsteonCore/Sources/InsteonPanel/Screen.swift",
    "Apps/InsteonWatch/InsteonWatch/Main.swift",
    "Tools/Panel/Sources/panel/main.swift",
    "Packages/InsteonPanel/Sources/InsteonPanel/Tests/PanelTests/Screen.swift",
    "Packages/InsteonPanel/Sources/InsteonPanel/Package.swift",
    "Packages/InsteonPanel/Tests/InsteonPanel/Screen.swift",
    "Web/Screen.swift",
    "Screen.swift"
  ])
  func newInterface(path: String) throws {
    let result = try run([path: "import Foundation\nimport InsteonModem\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("\(path):2: imports InsteonModem, which an interface may not"))
  }

  @Test("refuses each library below the ones made for an interface", arguments: [
    "InsteonDeviceCatalog", "InsteonHubClient", "InsteonHubDiscovery", "InsteonHubPro", "InsteonLinking", "InsteonModem",
    "InsteonNetworking", "InsteonNotifications", "InsteonProtocol", "InsteonTestSupport", "InsteonUnheardOf"
  ])
  func lowerLibraries(module: String) throws {
    #expect(try run(["Packages/InsteonPanel/Sources/InsteonPanel/Screen.swift": "import \(module)\n"]).status == .failed)
  }

  @Test("passes an interface that calls the libraries made for one, another interface's module and any framework")
  func thinInterface() throws {
    let result = try run([
      "Packages/InsteonPanel/Sources/InsteonPanel/Screen.swift": """
        import Foundation
        import InsteonClient
        import InsteonConfiguration
        import InsteonCore
        import InsteonDemo
        import InsteonPanelText
        import InsteonPluginKit
        import InsteonScheduling
        import InsteonService
        import SwiftUI

        """,
      "Packages/InsteonPanel/Sources/InsteonPanelText/Text.swift": "import InsteonCore\n"
    ])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("lets a library import the libraries below it")
  func libraries() throws {
    let result = try run(["Packages/InsteonCore/Sources/InsteonCore/Device.swift": "import InsteonModem\nimport InsteonProtocol\n"])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("refuses an interface's framework or module in a library", arguments: ["SwiftUI", "Hummingbird", "ArgumentParser", "InsteonPanel"])
  func interfaceInLibrary(module: String) throws {
    let result = try run([
      "Packages/InsteonCore/Sources/InsteonCore/Screen.swift": "import \(module)\n",
      "Packages/InsteonPanel/Sources/InsteonPanel/Screen.swift": "import InsteonCore\n"
    ])

    #expect(result.status == .failed)
    #expect(result.output.contains("InsteonCore/Screen.swift:1: imports \(module), which a library may not"))
  }

  @Test("refuses a source file in a language no check reads", arguments: ["js", "tsx", "html", "kt", "storyboard", "rs", "go"])
  func otherLanguage(language: String) throws {
    let result = try run(["Web/panel.\(language)": "anything\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("Web/panel.\(language): is a .\(language) file"))
  }

  @Test("does not read an import in a comment or a string, the tests or a manifest")
  func ignoresWhatIsNotAnImport() throws {
    let result = try run([
      "Packages/InsteonPanel/Sources/InsteonPanel/Screen.swift": "// import InsteonModem\nlet text = \"import InsteonModem\"\n",
      "Packages/InsteonPanel/Tests/InsteonPanelTests/ScreenTests.swift": "import InsteonModem\n",
      "Packages/InsteonPanel/Package.swift": "import PackageDescription\n"
    ])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("allows a listed file and module, and nothing else in the same target")
  func allowlist() throws {
    let list = "# Known.\nPackages/InsteonServer/Sources/InsteonHTTP/Old.swift\tInsteonModem\tNames its error.\n"
    let old = ["Packages/InsteonServer/Sources/InsteonHTTP/Old.swift": "import InsteonModem\n", InterfaceLayerCheck.allowlistPath: list]

    #expect(try run(old).status == .passed)

    let grown = try run(old.merging(["Packages/InsteonServer/Sources/InsteonHTTP/New.swift": "import InsteonModem\n"]) { $1 })
    #expect(grown.status == .failed)
    #expect(grown.output.contains("New.swift:1: imports InsteonModem"))
    #expect(!grown.output.contains("Old.swift"))
  }

  @Test("fails on an entry that matches nothing, and refuses one without a reason")
  func staleAndMalformedEntries() throws {
    let stale = try run([InterfaceLayerCheck.allowlistPath: "Web/Old.swift\tInsteonModem\tNames its error.\n"])
    #expect(stale.status == .failed)
    #expect(stale.output.contains("no longer found, so remove it: Web/Old.swift\tInsteonModem"))

    #expect(throws: CheckFailure.self) { try run([InterfaceLayerCheck.allowlistPath: "Web/Old.swift\tInsteonModem\n"]) }
  }

  @Test("passes on this repository, where every listed library exists")
  func repositoryPasses() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let console = RecordingConsole()

    #expect(try InterfaceLayerCheck().run(in: root, console: console) == .passed, "\(console.output)")
    let found = Set(try InterfaceSources.targets(in: root).filter(\.isLibrary).map(\.directory))
    #expect(found == InterfaceSources.libraries)
  }
}
