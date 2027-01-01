import Foundation
import RepoCheckSupport

/// Checks that a pull request's description follows `.github/pull_request_template.md`.
///
/// The description keeps the template's sections in order with no other `## ` heading, no section
/// is empty, Hardware test says whether a test is needed, a test that's needed names the models it
/// takes, a ready pull request that needs one names its head commit, and no attribution line is in it.
/// HTML comments and fenced code blocks aren't read for those. The title and the whole description,
/// which a squash commit's message can carry, hold no em dash or en dash.
///
/// The Why job runs it. The description is the author's text, so it arrives in the environment and
/// is only ever read as data.
public struct PullRequestDescriptionCheck: RepoCheck {
  /// The description.
  public var body: String
  /// Whether the pull request is a draft.
  public var isDraft: Bool
  /// The head commit's full hash.
  public var headCommit: String

  /// The title.
  public var title: String

  public init(title: String = "", body: String, isDraft: Bool, headCommit: String) {
    self.title = title
    self.body = body
    self.isDraft = isDraft
    self.headCommit = headCommit
  }

  /// The pull request the job's environment describes, in `PR_TITLE`, `PR_BODY`, `PR_DRAFT` and `HEAD_SHA`.
  ///
  /// A missing variable reads as an empty string, so a job that passes none fails.
  public init(environment: [String: String]) {
    self.init(title: environment["PR_TITLE"] ?? "", body: environment["PR_BODY"] ?? "", isDraft: environment["PR_DRAFT"] == "true", headCommit: environment["HEAD_SHA"] ?? "")
  }

  static let sections = ["Why", "What changes", "Checks", "Hardware test", "Open decisions"]

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = problems()

    if found.isEmpty {
      console.write("The description has every section, filled in.")
    } else {
      console.writeError(found.joined(separator: "\n"))
    }

    return CheckStatus(findings: found)
  }

  /// Every way the description departs from the template, one message each.
  func problems() -> [String] {
    var text = body.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
    text = PythonPattern("(?s)<!--.*?-->").replacingAll(in: text, with: "")
    text = PythonPattern(#"(?ms)^(```|~~~).*?^\1[ \t]*$"#).replacingAll(in: text, with: "")

    // The text before the first heading, then a title and its text for each section.
    let heading = PythonPattern("(?m)^## (.*)$")
    let found = heading.allMatches(in: text).map { PythonText.strip(String($0.dropFirst(3))) }
    let prefixes = heading.allMatchPrefixes(in: text)
    let whole = PythonPattern.ns(text)
    let headings = heading.allMatches(in: text)
    var sections: [String: String] = [:]

    for index in found.indices {
      let start = PythonPattern.ns(prefixes[index]).length + PythonPattern.ns(headings[index]).length
      let end = index + 1 < found.count ? PythonPattern.ns(prefixes[index + 1]).length : whole.length
      sections[found[index]] = PythonText.strip(whole.substring(with: NSRange(location: start, length: end - start)))
    }

    var problems: [String] = []
    let prose = PythonPattern("`[^`\n]*`").replacingAll(in: text, with: "")
    let attribution = PythonPattern(
      python: #"(?im)^[^\p{L}\p{N}]*Generated with \[?Claude Code|^[^\p{L}\p{N}]*Requested by\b|claude\.ai/code/(session_|project/)"#
    )

    if attribution.search(prose) != nil {
      problems.append(#"The description carries a "Generated with Claude Code" line, a "Requested by" line or a claude.ai session or project link. Take them out: pull request text carries no attribution lines."#)
    }

    if (title + body).unicodeScalars.contains(where: { $0 == "\u{2013}" || $0 == "\u{2014}" }) {
      problems.append("The title or description has an em dash or en dash, which the squash commit would carry. Use a comma, a colon or a period.")
    }

    if found != Self.sections {
      problems.append(
        "The description has the sections " + (found.isEmpty ? "none" : found.joined(separator: ", ")) + ". It needs " + Self.sections.joined(separator: ", ")
          + ", in that order, as .github/pull_request_template.md has them, and no other \"## \" heading: put detail under \"### \" headings."
      )
    }

    for title in Self.sections where sections[title]?.isEmpty == true {
      problems.append("The \"\(title)\" section is empty.")
    }

    if let hardware = sections["Hardware test"], !hardware.isEmpty, let problem = hardwareProblem(hardware) {
      problems.append(problem)
    }

    return problems
  }

  private func hardwareProblem(_ section: String) -> String? {
    let needed = PythonPattern(python: #"(?i)Needed:[ \t]*[*_]*(yes|no)[*_]*(?=[\s,.;:)]|$)(.*)"#)

    guard let answer = needed.match(section), let choice = answer.group(1)?.lowercased() else {
      return #"The Hardware test section starts with "Needed: yes", or "Needed: no" and why not."#
    }

    if choice == "no" {
      return PythonPattern(python: #"\w"#).search(answer.group(2) ?? "") == nil ? #""Needed: no" says why not on the same line."# : nil
    }

    // Drafts too: a run is matched to the devices on the bench while the pull request waits.
    if !namesModels(section) {
      return #"A hardware test names the models it takes, on one line: "- Models: 9701 (firmware 0x41); 9702A", or "- Models: any" when any device will do."#
    }

    if isDraft {
      return nil
    }

    let head = headCommit.lowercased()
    let tested = PythonPattern(python: #"(?im)^[-*][ \t]+Head commit tested:.*?\b([0-9a-f]{7,40})\b"#).search(section)

    if let commit = tested?.group(1)?.lowercased(), head.hasPrefix(commit) {
      return nil
    }

    return "A pull request that needs a hardware test is ready only once the test ran on its head commit: \"- Head commit tested:\" names "
      + (head.isEmpty ? "the head commit" : String(head.prefix(12))) + "."
  }

  /// Whether the section has a "Models:" line that is `any` or a list of models, each with the
  /// firmware versions that matter, if any do.
  private func namesModels(_ section: String) -> Bool {
    let line = PythonPattern(python: #"(?im)^[-*][ \t]+Models:[ \t]*(.*)$"#).search(section)

    guard let list = line?.group(1).map(PythonText.strip), !list.isEmpty else {
      return false
    }

    if list == "any" {
      return true
    }

    let model = #"([0-9A-Z]+(-[0-9A-Z]+)*|0x[0-9A-F]{2}/0x[0-9A-F]{2})( \(firmware 0x[0-9A-F]{2}(, 0x[0-9A-F]{2})*\))?"#
    return PythonPattern(python: "^\(model)(; \(model))*$").match(list) != nil
  }
}
