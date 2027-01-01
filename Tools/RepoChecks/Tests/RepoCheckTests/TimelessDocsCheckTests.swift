import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

@Suite("check-timeless-docs")
struct TimelessDocsCheckTests {
  private func run(_ files: [String: String]) throws -> (status: CheckStatus, output: String) {
    let directory = try ScratchDirectory()
    for (path, text) in files {
      try directory.makeDirectory((path as NSString).deletingLastPathComponent)
      try directory.write(text, to: path)
    }
    let console = RecordingConsole()
    let status = try TimelessDocsCheck().run(in: directory.url, console: console)
    return (status, console.output)
  }

  @Test("passes docs with no date, with a month and year alone, and with a date in example data")
  func timeless() throws {
    let result = try run(["docs/guide.md": "The command set of May 2013.\n```\n2027-01-15T08:00:00Z\n```\n"])

    #expect(result.status == .passed, "\(result.output)")
  }

  @Test("passes a protocol date only in the file that states it")
  func protocolDate() throws {
    let path = "Packages/InsteonProtocol/Sources/InsteonProtocol/InsteonProtocol.docc/IdentifyingDevices.md"

    #expect(try run([path: "Made after February 1, 2007.\n"]).status == .passed)
    #expect(try run(["docs/guide.md": "Made after February 1, 2007.\n"]).status == .failed)
    #expect(try run([path: "Tried February 2, 2007.\n"]).status == .failed)
  }

  @Test("refuses a date in prose", arguments: ["Tried on 2027-01-15.", "Tried January 15, 2027.", "Tried Jan 5 2027."])
  func dated(line: String) throws {
    let result = try run(["docs/guide.md": "# Guide\n\(line)\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("docs/guide.md:2: holds a date"))
  }

  @Test("refuses a file named as a report or a status note", arguments: ["REPORT.md", "docs/bench-results.md", "STATUS.md", "docs/notes-2027-01-15.md"])
  func named(path: String) throws {
    let result = try run([path: "Nothing dated here.\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("\(path): the name says"))
  }

  @Test("refuses a project objective named by its number", arguments: ["Objective 3", "objective #3"])
  func objective(name: String) throws {
    let result = try run(["docs/guide.md": "This serves \(name).\n"])

    #expect(result.status == .failed)
    #expect(result.output.contains("docs/guide.md:1: names a project objective"))
  }

  @Test("does not read what a build made")
  func builds() throws {
    let result = try run(["Packages/A/.build/checkouts/other/REPORT.md": "2027-01-15\n"])

    #expect(result.status == .passed, "\(result.output)")
  }
}
