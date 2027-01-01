import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

private let head = "0123456789abcdef0123456789abcdef01234567"

private func description(
  why: String = "Lights stay on.",
  hardware: String = "Needed: no, only the docs change.",
  before: String = ""
) -> String {
  """
  \(before)
  ## Why

  \(why)

  ## What changes

  The docs.

  ## Checks

  - [x] CI

  ## Hardware test

  \(hardware)

  ## Open decisions

  None
  """
}

private func problems(_ body: String, draft: Bool = false, headCommit: String = head) -> [String] {
  PullRequestDescriptionCheck(body: body, isDraft: draft, headCommit: headCommit).problems()
}

@Suite("pull-request-description")
struct PullRequestDescriptionCheckTests {
  @Test("accepts the template's sections, filled in, with either line ending")
  func acceptsAFilledTemplate() {
    #expect(problems(description()) == [])
    #expect(problems(description().replacingOccurrences(of: "\n", with: "\r\n")) == [])
    #expect(problems(description(before: "A note before the first section.\n### Detail")) == [])
  }

  @Test("refuses an empty description, naming the sections it needs")
  func refusesAnEmptyDescription() {
    #expect(problems("") == ["The description has the sections none. It needs Why, What changes, Checks, Hardware test, Open decisions, in that order, as .github/pull_request_template.md has them, and no other \"## \" heading: put detail under \"### \" headings."])
  }

  @Test("refuses a section that is renamed, added or out of order")
  func refusesOtherSections() {
    for body in [
      description().replacingOccurrences(of: "## Why", with: "## Motivation"),
      description() + "\n## Notes\n\nMore.",
      description().replacingOccurrences(of: "## Why", with: "## Checks")
    ] {
      #expect(problems(body).contains { $0.hasPrefix("The description has the sections ") }, "\(body)")
    }
  }

  @Test("refuses a section holding only a comment or a fenced block")
  func refusesAnEmptySection() {
    #expect(problems(description(why: "<!-- Why this change\nis needed. -->")) == ["The \"Why\" section is empty."])
    #expect(problems(description(why: "```\ncode\n```")) == ["The \"Why\" section is empty."])
    #expect(problems(description(why: "~~~\ncode\n~~~")) == ["The \"Why\" section is empty."])
  }

  @Test("reads no heading inside a comment or a fenced block")
  func ignoresHiddenHeadings() {
    #expect(problems(description(before: "<!--\n## Hidden\n-->\n```\n## Also hidden\n```")) == [])
  }

  @Test(
    "refuses an attribution line or link",
    arguments: [
      "Generated with Claude Code", "🤖 Generated with [Claude Code](https://claude.com/claude-code)", "_Requested by **someone**_",
      "https://claude.ai/code/session_01ABC", "[thread](https://claude.ai/code/project/chan_1)"
    ])
  func refusesAttribution(line: String) {
    #expect(problems(description(before: line)).map { $0.hasPrefix("The description carries") } == [true])
  }

  @Test("refuses an em dash or en dash", arguments: ["\u{2014}", "\u{2013}"])
  func refusesDashes(dash: String) {
    let refused = { (found: [String]) in found.map { $0.hasPrefix("The title or description has an em dash") } == [true] }

    #expect(refused(problems(description(why: "Slow \(dash) and stuck."))))
    #expect(refused(problems(description(why: "Fails with:\n```\nslow \(dash) stuck\n```"))))
    #expect(
      refused(PullRequestDescriptionCheck(title: "Ask once \(dash) by label", body: description(), isDraft: true, headCommit: "").problems())
    )
  }

  @Test("accepts attribution words quoted as code or used inside a sentence")
  func acceptsQuotedAttribution() {
    #expect(problems(description(why: "The job fails a `Requested by` line.")) == [])
    #expect(problems(description(why: "Nobody requested by name is left out.")) == [])
  }

  @Test("refuses a Hardware test section that doesn't open with yes or no", arguments: ["Maybe.", "Needed: nothing", "No hardware test is needed."])
  func refusesNoAnswer(answer: String) {
    #expect(problems(description(hardware: answer)) == [#"The Hardware test section starts with "Needed: yes", or "Needed: no" and why not."#])
  }

  @Test("refuses a no with no reason on its line", arguments: ["Needed: no", "Needed: **no**.", "Needed: no\nonly docs"])
  func refusesNoWithoutAReason(answer: String) {
    #expect(problems(description(hardware: answer)) == [#""Needed: no" says why not on the same line."#])
  }

  @Test("lets a draft that needs a test wait for it")
  func acceptsADraftAwaitingItsTest() {
    #expect(problems(description(hardware: "Needed: yes\n\n- Models: any"), draft: true) == [])
  }

  @Test("holds a ready pull request until the test ran on its head commit")
  func requiresTheHeadCommit() {
    let refusal = "A pull request that needs a hardware test is ready only once the test ran on its head commit: \"- Head commit tested:\" names 0123456789ab."
    #expect(problems(description(hardware: "Needed: yes\n\n- Models: any\n- Head commit tested:")) == [refusal])
    #expect(problems(description(hardware: "Needed: yes\n\n- Models: any\n- Head commit tested: fedcba9")) == [refusal])
    #expect(problems(description(hardware: "Needed: yes\n\n- Models: any\n- Head commit tested: 012345")) == [refusal])
    #expect(problems(description(hardware: "Needed: yes\n\n- Models: any\n- Head commit tested: `0123456789AB`")) == [])
    #expect(problems(description(hardware: "Needed: **Yes**\n\n- Models: any\n* head commit tested: \(head)")) == [])
  }

  @Test("reads the pull request from the environment, and reports on the console")
  func readsTheEnvironment() throws {
    let check = PullRequestDescriptionCheck(environment: ["PR_BODY": description(hardware: "Needed: yes\n\n- Models: any"), "PR_DRAFT": "true", "HEAD_SHA": head])
    let console = RecordingConsole()
    #expect(try check.run(in: URL(fileURLWithPath: "/"), console: console) == .passed)
    #expect(console.lines == ["The description has every section, filled in."])

    let empty = RecordingConsole()
    #expect(try PullRequestDescriptionCheck(environment: [:]).run(in: URL(fileURLWithPath: "/"), console: empty) == .failed)
    #expect(empty.lines == [] && empty.errorLines.count == 1)
  }

  @Test(arguments: ["any", "9701", "9701 (firmware 0x41); 9702A", "9703-222 (firmware 0x41, 0x45)", "0x01/0x7B (firmware 0x41)"])
  func takesAHardwareTestThatNamesItsModels(list: String) {
    #expect(problems(description(hardware: "Needed: yes\n\n- Models: \(list)"), draft: true) == [])
  }

  @Test(arguments: ["", "- Models:", "- Models: a plug", "- Models: 9701, 9702", "- Models: 9701 (0x41)"])
  func refusesAHardwareTestThatDoesNotNameItsModels(line: String) {
    #expect(problems(description(hardware: "Needed: yes\n\n\(line)"), draft: true).count == 1)
  }

}
