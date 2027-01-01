import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

/// A check that reports what it was made with and ends as it was told.
private struct FixedCheck: RepoCheck {
  var status: CheckStatus = .passed
  var report: String = ""
  var failure: String?
  var unreadable: String?

  func run(in root: URL, console: Console) throws -> CheckStatus {
    if let failure {
      throw CheckFailure(failure)
    }
    if let unreadable {
      throw TextFileError(path: unreadable, reason: "isn't UTF-8")
    }
    if !report.isEmpty {
      console.write(report)
    }
    return status
  }
}

@Suite("check-all")
struct AllChecksTests {
  private func run(_ checks: [AllChecks.Entry]) throws -> (status: CheckStatus, console: RecordingConsole) {
    let console = RecordingConsole()
    let status = try AllChecks(checks: checks).run(in: URL(fileURLWithPath: "/"), console: console)
    return (status, console)
  }

  @Test("passes when every check passes, and heads each check's report with its name")
  func everyCheckPasses() throws {
    let result = try run([
      .init(name: "first", check: FixedCheck(report: "First found nothing.")),
      .init(name: "second", check: FixedCheck(report: "Second found nothing.")),
    ])

    #expect(result.status == .passed)
    #expect(
      result.console.lines == [
        "== first", "First found nothing.",
        "== second", "Second found nothing.",
        "Every check passed: first, second.",
      ])
  }

  @Test("runs every check after one fails, and names the ones that failed")
  func oneCheckFails() throws {
    let result = try run([
      .init(name: "first", check: FixedCheck(status: .failed, report: "a.swift:3: breaks a rule")),
      .init(name: "second", check: FixedCheck(report: "Second found nothing.")),
      .init(name: "third", check: FixedCheck(status: .failed)),
    ])

    #expect(result.status == .failed)
    #expect(result.console.lines.contains("Second found nothing."))
    #expect(result.console.errorLines == ["Failed: first, third."])
  }

  @Test("counts a check that can't run as failed and goes on to the next")
  func checkThrows() throws {
    let result = try run([
      .init(name: "first", check: FixedCheck(failure: "The list can't be read.")),
      .init(name: "second", check: FixedCheck(report: "Second found nothing.")),
    ])

    #expect(result.status == .failed)
    #expect(result.console.lines.contains("Second found nothing."))
    #expect(result.console.errorLines == ["The list can't be read.", "Failed: first."])
  }

  @Test("counts a check that stops on any other error as failed and goes on to the next")
  func checkThrowsAnotherError() throws {
    let result = try run([
      .init(name: "first", check: FixedCheck(unreadable: "notes.md")),
      .init(name: "second", check: FixedCheck(report: "Second found nothing.")),
    ])

    #expect(result.status == .failed)
    #expect(result.console.lines.contains("Second found nothing."))
    #expect(result.console.errorLines == [TextFileError(path: "notes.md", reason: "isn't UTF-8").description, "Failed: first."])
  }

  @Test("runs each check that reads the working tree, and not the ones that need a base or a file")
  func standardChecks() {
    #expect(
      AllChecks.standard.map(\.name) == [
        "terms", "agent-instructions", "workflows", "time-limits", "cli-thin", "app-thin", "server-layers", "command-layers",
        "interface-layers", "generic-libraries", "dependencies", "concurrency", "credentials", "device-neutral", "device-conditionals",
        "device-vocabulary", "public-api", "timeless-docs", "private-details",
      ])
  }
}
