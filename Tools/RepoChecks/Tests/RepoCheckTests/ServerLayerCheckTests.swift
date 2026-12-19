import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("check-server-layers")
struct ServerLayerCheckTests {
  private func run(_ files: [String: String]) throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    for (path, text) in files {
      try directory.makeDirectory((path as NSString).deletingLastPathComponent)
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try ServerLayerCheck().run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("passes on a server that imports the libraries and the configuration library")
  func allowedImports() throws {
    let result = try run([
      "Packages/InsteonServer/Sources/InsteonServerSupport/Runner.swift": "import Foundation\nimport InsteonConfiguration\nimport InsteonService\n",
      "Packages/InsteonServer/Package.swift": "let a = [\"InsteonConfiguration\", \"InsteonService\"]\n"
    ])

    #expect(result.status == .passed)
  }

  @Test("fails on an import of the command's library, naming the file and line")
  func importOfCommandLibrary() throws {
    let result = try run([
      "Packages/InsteonServer/Sources/InsteonServerSupport/Runner.swift": "import Foundation\nimport InsteonCLISupport\n"
    ])

    #expect(result.status == .failed)
    #expect(result.output.contains("Packages/InsteonServer/Sources/InsteonServerSupport/Runner.swift:2: imports InsteonCLISupport"))
  }

  @Test("fails on the same import in the server's tests")
  func importInTests() throws {
    let result = try run([
      "Packages/InsteonServer/Tests/InsteonServerTests/RunnerTests.swift": "@testable import InsteonCLISupport\n"
    ])

    #expect(result.status == .failed)
    #expect(result.output.contains("RunnerTests.swift:1: imports InsteonCLISupport"))
  }

  @Test("fails on a manifest dependency on the command's library")
  func manifestDependency() throws {
    let result = try run([
      "Packages/InsteonServer/Package.swift": "let a = 1\nlet b = .product(name: \"InsteonCLISupport\", package: \"swift-insteon\")\n"
    ])

    #expect(result.status == .failed)
    #expect(result.output.contains("Package.swift:2: depends on InsteonCLISupport"))
  }

  @Test("does not read an import in a comment or a string")
  func ignoresWhatIsNotAnImport() throws {
    let result = try run([
      "Packages/InsteonServer/Sources/InsteonServerSupport/Runner.swift": "// import InsteonCLISupport\nlet text = \"import InsteonCLISupport\"\n"
    ])

    #expect(result.status == .passed)
  }

  @Test("passes when there is no server")
  func noServer() throws {
    #expect(try run(["README.md": "x\n"]).status == .passed)
  }
}
