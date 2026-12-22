import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

private let skill = "---\nname: paint\ndescription: Paint a wall.\n---\n\nNote: stir first.\n"

/// A repository whose pointers are right, for a test to break.
private struct Fixture {
  let directory: ScratchDirectory

  init() throws {
    directory = try ScratchDirectory()
    try directory.write("# Instructions\n", to: "AGENTS.md")
    try directory.write("@AGENTS.md\n", to: "CLAUDE.md")
    try directory.write(skill, to: ".agents/skills/paint/SKILL.md")
    try directory.makeDirectory(".claude/skills")
    try link("paint", to: "../../.agents/skills/paint")
  }

  func link(_ name: String, to target: String) throws {
    try FileManager.default.createSymbolicLink(atPath: directory.url(for: ".claude/skills/\(name)").path, withDestinationPath: target)
  }

  func remove(_ path: String) throws {
    try FileManager.default.removeItem(at: directory.url(for: path))
  }

  func run() throws -> (status: CheckStatus, lines: [String]) {
    let console = RecordingConsole()
    let status = try AgentInstructionsCheck().run(in: directory.url, console: console)
    return (status, console.lines.flatMap { $0.components(separatedBy: "\n") })
  }
}

private let textAdvice = "holds only the line @AGENTS.md; put instructions in AGENTS.md, which any agent reads"

@Suite("check-agent-instructions")
struct AgentInstructionsCheckTests {
  @Test("passes when CLAUDE.md is the pointer and each skill has its link")
  func passes() throws {
    let result = try Fixture().run()

    #expect(result.status == .passed)
    #expect(result.lines == ["CLAUDE.md only imports AGENTS.md, and .claude/skills only links to .agents/skills."])
  }

  @Test("fails when CLAUDE.md holds anything but the pointer", arguments: ["@AGENTS.md\n\nUse tabs.\n", "# Rules\n@AGENTS.md\n", "See AGENTS.md\n", "@AGENTS.md\n\n", ""])
  func extraText(text: String) throws {
    let fixture = try Fixture()
    try fixture.directory.write(text, to: "CLAUDE.md")
    let result = try fixture.run()

    #expect(result.status == .failed)
    #expect(result.lines == ["CLAUDE.md: \(textAdvice)"])
  }

  @Test("fails when AGENTS.md or CLAUDE.md is missing", arguments: ["AGENTS.md", "CLAUDE.md"])
  func missingFile(name: String) throws {
    let fixture = try Fixture()
    try fixture.remove(name)

    #expect(try fixture.run().lines == ["\(name): is missing"])
  }

  @Test("holds a CLAUDE.md in any directory to the same rule, but not another checkout's")
  func nested() throws {
    let fixture = try Fixture()
    try fixture.directory.write("Use tabs.\n", to: "Apps/CLAUDE.md")
    try fixture.directory.write("Use tabs.\n", to: ".claude/CLAUDE.md")
    try fixture.directory.write("Use tabs.\n", to: ".claude/worktrees/other/CLAUDE.md")

    #expect(
      try fixture.run().lines == [
        ".claude/CLAUDE.md: \(textAdvice)", ".claude/CLAUDE.md: imports .claude/AGENTS.md, which is missing",
        "Apps/CLAUDE.md: \(textAdvice)", "Apps/CLAUDE.md: imports Apps/AGENTS.md, which is missing",
      ])
  }

  @Test("fails on an AGENTS.md with no CLAUDE.md beside it")
  func missingPointer() throws {
    let fixture = try Fixture()
    try fixture.directory.write("Use tabs.\n", to: "Apps/AGENTS.md")

    #expect(try fixture.run().lines == ["Apps/AGENTS.md: has no CLAUDE.md beside it; add one that holds the line @AGENTS.md"])
  }

  @Test("reads a colon in a quoted front matter value")
  func frontMatter() throws {
    let fixture = try Fixture()
    try fixture.directory.write("---\nname: paint\ndescription: \"Paint: a wall\"\n---\n", to: ".agents/skills/paint/SKILL.md")
    #expect(try fixture.run().status == .passed)
  }

  @Test("fails on front matter a strict YAML parser refuses or finds nothing in", arguments: [
    ("name: paint\ndescription: Paint: a wall", ":3: has a colon that YAML reads as a separator in an unquoted value; reword it or quote the value"),
    ("name: paint\ndescription: Use when:", ":3: has a colon that YAML reads as a separator in an unquoted value; reword it or quote the value"),
    ("name: paint\ndescription: Paint\n  Use when: bare", ":4: isn't a key and its value on one line, as in name: value"),
    ("name: paint", ": has no description in its front matter"),
    ("description: Paint a wall.", ": has no name in its front matter"),
  ])
  func badFrontMatter(lines: String, problem: String) throws {
    let fixture = try Fixture()
    try fixture.directory.write("---\n\(lines)\n---\n\nNote: stir: first.\n", to: ".agents/skills/paint/SKILL.md")

    #expect(try fixture.run().lines == [".agents/skills/paint/SKILL.md\(problem)"])
  }

  @Test("fails on a skill with no closed front matter or no SKILL.md")
  func unreadableSkill() throws {
    let fixture = try Fixture()
    for text in ["# Paint\n", "---\nname: paint\ndescription: Paint a wall.\n"] {
      try fixture.directory.write(text, to: ".agents/skills/paint/SKILL.md")
      #expect(try fixture.run().lines == [".agents/skills/paint/SKILL.md: has no front matter, a name and a description between two lines of ---"])
    }

    try fixture.remove(".agents/skills/paint/SKILL.md")
    #expect(try fixture.run().lines == [".agents/skills/paint/SKILL.md: is missing"])
  }

  @Test("fails on a skill with no link, and says how to make it")
  func missingLink() throws {
    let fixture = try Fixture()
    try fixture.directory.write(skill, to: ".agents/skills/sand/SKILL.md")

    #expect(
      try fixture.run().lines == [
        ".claude/skills/sand: isn't a link to the skill; run ln -s ../../.agents/skills/sand .claude/skills/sand"
      ])
  }

  @Test("fails on a copy of a skill, and on a link to somewhere else")
  func wrongLinks() throws {
    let fixture = try Fixture()
    try fixture.remove(".claude/skills/paint")
    try fixture.directory.write("# A skill\n", to: ".claude/skills/paint/SKILL.md")
    #expect(try fixture.run().status == .failed)

    try fixture.remove(".claude/skills/paint")
    try fixture.link("paint", to: "/tmp/paint")
    #expect(try fixture.run().status == .failed)
  }

  @Test("fails on a skill written in .claude/skills, and on a link whose skill is gone")
  func strays() throws {
    let fixture = try Fixture()
    try fixture.directory.write("# Local\n", to: ".claude/skills/local/SKILL.md")
    try fixture.link("old", to: "../../.agents/skills/old")

    #expect(
      try fixture.run().lines == ["local", "old"].map {
        ".claude/skills/\($0): isn't a skill in .agents/skills; move it there and leave a link, or remove it"
      })
  }

  @Test("passes on this repository")
  func repositoryPasses() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let console = RecordingConsole()

    #expect(try AgentInstructionsCheck().run(in: root, console: console) == .passed, "\(console.output)")
  }
}
