import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("check-generic-libraries")
struct GenericLibrariesCheckTests {
  /// Runs the check on a repository with every library the check holds, with these files as well.
  private func run(_ files: [String: String] = [:]) throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    let standard = Dictionary(uniqueKeysWithValues: GenericLibrariesCheck.libraries.map { ("Packages/\($0)/Sources/\($0)/Library.swift", "import Foundation\n") })
    for (path, text) in standard.merging(files, uniquingKeysWith: { $1 }) {
      try directory.makeDirectory((path as NSString).deletingLastPathComponent)
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try GenericLibrariesCheck().run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("passes libraries that import only frameworks")
  func frameworks() throws {
    let result = try run(["Packages/InsteonNetworking/Sources/InsteonNetworking/Client.swift": "import Foundation\nimport FoundationNetworking\n"])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("refuses an Insteon module in any of the libraries", arguments: ["InsteonNetworking", "InsteonPluginKit", "InsteonScheduling"], ["InsteonHTTP", "InsteonProtocol", "InsteonUnheardOf"])
  func insteonModule(library: String, module: String) throws {
    let path = "Packages/\(library)/Sources/\(library)/Extra.swift"
    let result = try run([path: "import Foundation\npublic import struct \(module).Thing\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("\(path):2: imports \(module), which a library that stands alone may not"))
  }

  @Test("lets the libraries' tests and the other libraries import Insteon modules")
  func otherSources() throws {
    let result = try run([
      "Packages/InsteonNetworking/Tests/InsteonNetworkingTests/ClientTests.swift": "import InsteonNetworking\nimport InsteonTestSupport\n",
      "Packages/InsteonCore/Sources/InsteonCore/Device.swift": "import InsteonProtocol\n"
    ])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("does not read an import in a comment or a string")
  func ignoresWhatIsNotAnImport() throws {
    let result = try run([
      "Packages/InsteonScheduling/Sources/InsteonScheduling/Extra.swift": "// import InsteonProtocol\nlet text = \"import InsteonProtocol\"\n"
    ])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("fails when a library it holds has no sources where it looks")
  func missingLibrary() throws {
    let directory = try ScratchDirectory()
    let console = RecordingConsole()

    #expect(try GenericLibrariesCheck().run(in: directory.url, console: console) == .failed)
    #expect(console.output.contains("Packages/InsteonNetworking/Sources: has no Swift source"))
  }
}
