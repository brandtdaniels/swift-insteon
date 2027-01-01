import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("private-details")
struct PrivateDetailsCheckTests {
  private func run(_ files: [String: String], owner: String? = "Robin Example") throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    for (path, text) in files {
      try directory.makeDirectory((path as NSString).deletingLastPathComponent)
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try PrivateDetailsCheck(owner: { _ in owner }).run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("passes rules that hold for anyone")
  func general() throws {
    let result = try run(["AGENTS.md": "Ask the owner before making noise. Keep records in `~/` out of it. Robinson's rule, robin-example/repo.\n"])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test(
    "refuses a person, home or device in the instructions",
    arguments: [
      "Ask Robin first.", "Ask Example first.", "The plug 1A.2B.3C is the test one.", "See /Users/robin/bench.", "See /home/robin.", "Records go in ~/bench.", "Keep them in `~/Documents/bench`.", "The plug 1a.2b.3c is the test one.",
      "Write to robin@example.com."
    ])
  func named(line: String) throws {
    for path in ["AGENTS.md", "docs/adr/0001-a.md", ".agents/skills/a/SKILL.md"] {
      let result = try run([path: "# Rules\n\(line)\n"])

      #expect(result.status == .failed)
      #expect(result.output.contains("\(path):2: holds"))
    }
  }

  @Test("reads only the instructions, where a README may show an invented address")
  func elsewhere() throws {
    #expect(try run(["Packages/A/README.md": "insteon device 1A.2B.3C on\n"]).status == .passed)
  }

  @Test("a one-word author is a login, not a person's name, and no author refuses no name")
  func login() throws {
    for owner in ["robin", nil] {
      #expect(try run(["AGENTS.md": "robin\n"], owner: owner).status == .passed)
    }
  }
}
