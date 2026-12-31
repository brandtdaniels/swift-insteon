import Foundation
import RepoCheckSupport

/// A line that decides by what kind of device it deals with.
public struct DeviceConditionalViolation: Equatable {
  /// The path from the repository's root.
  public let path: String
  public let rule: String
  /// The line's code with its whitespace collapsed, as the allow-list holds it.
  public let code: String
  public let line: Int
}

/// Checks that no code branches on what kind of device it deals with.
///
/// `repo-check device-neutral` rules out the names of real products. This rules out the other
/// way a device creeps into code: a comparison or a `switch` on its category, subcategory,
/// product key, model number or engine, a literal that stands for one of them, or an enumeration
/// of device kinds. What a device is and does comes from the Insteon device catalog, so a line
/// that needs it reads it from the catalog, through a device's profile or capabilities.
///
/// The check reads each Swift file under `Packages`, `Apps` and `Tools`, comments and the insides
/// of strings left out, interpolations kept, as `repo-check cli-thin` does. It leaves out
/// `Packages/InsteonDeviceCatalog`, which reads the catalog.
///
/// InsteonProtocol defines the categories, so `identity-literal` leaves out the file that numbers
/// them, and it says which category a modem reports, so a comparison with `.networkBridges` there
/// isn't an `identity-comparison`. Every other rule but `engine-literal` reads it.
///
/// An engine is a protocol fact in the layers that speak the protocol, so `engine-literal`
/// leaves out InsteonProtocol, InsteonCore, InsteonLinking, InsteonModem, InsteonHubClient and InsteonHubPro, and
/// reads the service, server, client, demo, apps, command and tools, which take what an engine
/// means from the core. The other rules read every package.
///
/// A test's assertions (`#expect`, `#require`, `XCTAssert`) state what the code did, so they
/// are left out, and a test's invented fixture data isn't read by the literal rules. A test's
/// branching, and an enumeration of kinds in a test, are read like any other code. The demo
/// network (`Packages/InsteonDemo`), shipped for an app to run on with no Hub, and the in-memory
/// hardware tests run on (`Packages/InsteonTestSupport`) are invented fixture data too: their
/// made-up devices and modems report made-up identities, so `identity-literal` leaves them out,
/// and every other rule reads them.
///
/// The rules, each on one line of code (a line breaks a rule once however often it matches):
///
/// - `identity-comparison`: a value named for a category, subcategory, product key, model
///   number, device kind or device type, or named `model` or `sku`, compared with `==`, `!=`,
///   `<`, `>`, `<=`, `>=` or `~=`, on either side, switched on, or tested with `.contains(`. A
///   comparison with `nil` only asks whether the value is known, so it isn't one, and neither is
///   a comparison with a bare member such as `.category`, which names a field, nor a
///   `generalCategory`.
/// - `engine-literal`: an engine compared with, or matched against, `.i1`, `.i2`, `.i2cs` or
///   `.i3`, a `switch` on an engine, or an engine version compared. Passing an engine along,
///   storing it, and asking whether it is known, aren't.
/// - `model-literal`: a string literal in the shape of a model number (`1234A`, `2242-222`) or
///   of a product key (`0x00102A`) compared with `==` or `!=`, or matched by `case`; or any
///   string compared with a value named for a product key, model number, device kind, device
///   type, `model` or `sku`.
/// - `identity-literal`: a category or subcategory given as a number, in a label (`category: 0x01`),
///   as `DeviceCategory(rawValue: 1)`, `DeviceSubcategory(2)`, or `ProductKey(0x00, ...)`, or two
///   numbers side by side assigned to a value named for a category, subcategory or product key. Not read
///   in tests, whose invented fixtures give their devices any identity they like.
/// - `device-kind`: a device kind (`.dimmer`, `.relay`, `.fan`, `.keypad`, `.thermostat`,
///   `.outlet`, `.sensor` and the like) compared, matched by `case`, or listed in an array literal
///   that is searched.
/// - `device-kind-enum`: an `enum`, its brace on the line or a later one, with two or more cases that are device kinds. One such case,
///   among others, names a role and is left alone.
/// - `exemption-reason`: an exemption comment that names no rule of this check, gives no reason,
///   or has no code after it to excuse.
///
/// A rule is excused on a line by a comment `// device-neutral: RULE: REASON`, on the line or
/// alone above it, which then excuses the next line that holds code, past blank lines and
/// comments. It excuses only the rule it names, for a use that really is a protocol fact or a
/// sentinel. Each such comment is an entry (path, rule and the excused line's code) in
/// `Scripts/check-device-conditionals-exemptions.txt`, beside the allow-list when that has a path
/// of its own; a comment without an entry is a finding (`exemption-baseline`), and an entry
/// without a comment is stale. Since `allowlist-growth`
/// refuses a pull request that adds an entry, an exemption can't be added, only removed.
///
/// A line that's in the allow-list is known and waits to be made neutral; any other is new,
/// and so is a failure. An allow-list entry that matches nothing is a failure too, so the list
/// only shrinks.
public struct DeviceConditionalsCheck: RepoCheck {
  /// The known lines; `Scripts/check-device-conditionals-allowlist.txt` under the root by default.
  public var allowlist: URL?

  /// Whether to write the allow-list from the sources instead of checking them.
  public var update: Bool

  /// The known exemption comments; `Scripts/check-device-conditionals-exemptions.txt` under the root by default.
  public var exemptions: URL?

  public init(allowlist: URL? = nil, exemptions: URL? = nil, update: Bool = false) {
    self.allowlist = allowlist
    self.exemptions = exemptions
    self.update = update
  }

  /// The directories read, from the root.
  static let checked = ["Packages", "Apps", "Tools"]

  /// The packages left out, from the root: the catalog's reader.
  static let exemptPackages = ["Packages/InsteonDeviceCatalog/"]

  /// The protocol and wire layers, where an engine is a protocol fact: the form a message takes
  /// and what a device checks. Only the `engine-literal` rule leaves them out.
  static let protocolPackages = [
    "Packages/InsteonProtocol/", "Packages/InsteonCore/", "Packages/InsteonLinking/", "Packages/InsteonModem/",
    "Packages/InsteonHubClient/", "Packages/InsteonHubPro/"
  ]

  /// The packages whose products are invented, like a test's fixture data: the demo network,
  /// whose own catalog gives made-up devices the identities they report, and the in-memory
  /// hardware tests run on. Only the `identity-literal` rule leaves them out; they branch by
  /// the same rules as any other code.
  static let fixturePackages = ["Packages/InsteonDemo/", "Packages/InsteonTestSupport/"]

  /// The package that defines what a category is.
  static let protocolPackage = "Packages/InsteonProtocol/"

  /// The one file that numbers the categories.
  static let categoryFile = "Packages/InsteonProtocol/Sources/InsteonProtocol/Products/DeviceCategory.swift"

  static let rules: [Rule] = {
    let comparison = #"(?:==|!=|<=|>=|~=|\s<\s|\s>\s)"#
    let raw = #"\??(?:\.rawValue)?\??"#
    let identity =
      #"(?:\w*(?:[cC]ategory|[sS]ubcategory|[pP]roductKey|[mM]odelNumber|[dD]eviceKind|[dD]eviceType|[dD]eviceModel|[dD]evCat|[sS]ubCat)|\bmodel(?!\.)|\bsku(?!\.))\b"#
    let member = #"(?:[A-Za-z_][\w?]*\."# + #")*"#
    let engine = #"\.(?:i1|i2|i2cs|i3)\b"#
    let kinds =
      #"\.(?:dimmer|relay|fan|keypad|thermostat|outlet|sensor|motionSensor|leakSensor|doorSensor|garageDoor|irrigation|sprinkler|dimmerSwitch)\b"#
    let literal = #"(?:0[xX][0-9A-Fa-f]+|\d+)\b"#

    return [
      Rule(
        name: "identity-comparison",
        pattern: PythonPattern(
          python: identity + raw + #"\s*"# + comparison
            + "|" + comparison + #"\s*"# + member + identity
            + #"|\bswitch\s+[\w.?]*"# + identity
            + #"|\.contains\(\s*[\w.?]*"# + identity
        ),
        advice: "Read this from the catalog: what the device is or does comes from its profile or capabilities, not from its category, subcategory, product key or model."
      ),
      Rule(
        name: "engine-literal",
        pattern: PythonPattern(
          python: comparison + #"\s*"# + engine
            + "|" + engine + #"\s*"# + comparison
            + #"|\bcase\s+(?:let\s+)?"# + engine
            + #"|\bswitch\s+[\w.?]*[eE]ngine\w*\b"#
            + #"|\w*[eE]ngineVersion\w*"# + raw + #"\s*"# + comparison
        ),
        advice: "Take what an engine means from InsteonCore, such as a message form or InsteonEngine.wireName, instead of branching on or spelling it here."
      ),
      Rule(
        name: "model-literal",
        pattern: PythonPattern(python: #"(?!)"#),
        advice: "Read this from the catalog: look the product up by its identity and read what it does from the profile."
      ),
      Rule(
        name: "identity-literal",
        pattern: PythonPattern(
          python: #"\w*(?:[cC]ategory|[sS]ubcategory)\s*:\s*"# + literal
            + #"|\b(?:DeviceCategory|DeviceSubcategory)\s*\(\s*(?:rawValue\s*:\s*)?"# + literal
            + #"|\bProductKey\s*\(\s*(?:\w+\s*:\s*)?"# + literal
        ),
        advice: "Read this from the catalog, or from what the device reports, instead of writing a category, subcategory or product key."
      ),
      Rule(
        name: "device-kind",
        pattern: PythonPattern(
          python: #"(?:==|!=|~=)\s*"# + kinds
            + "|" + kinds + #"\s*(?:==|!=)"#
            + #"|\bcase\s+(?:let\s+)?"# + kinds
            + #"|\[\s*"# + kinds
        ),
        advice: "Read this from the catalog: ask the libraries what the device can do, such as its capabilities, not what kind it is."
      ),
      Rule(
        name: "device-kind-enum",
        pattern: PythonPattern(python: #"(?!)"#),
        advice: "Read this from the catalog: describe what a device does in its terms, such as capabilities, not as an enumeration of kinds."
      )
    ]
  }()

  struct Rule {
    let name: String
    let pattern: PythonPattern
    let advice: String
  }

  static let exemptionReason = Rule(
    name: "exemption-reason",
    pattern: PythonPattern(python: #"(?!)"#),
    advice: "Write `// device-neutral: RULE: REASON` with the rule it excuses and the protocol fact or sentinel that excuses it, directly above or on a line of code."
  )

  private static let nilComparison = PythonPattern(python: #"\s*(?:==|!=)\s*nil\b|\bnil\s*(?:==|!=)\s*"#)
  private static let modemCategory = PythonPattern(python: #"\bcategory\s*==\s*\.networkBridges\b"#)
  private static let generalCategory = PythonPattern(python: #"\bgeneralCategory\b"#)
  private static let numberPair = PythonPattern(
    python: #"(?:[cC]ategory|[sS]ubcategory|[pP]roductKey)\w*\s*(?::[^=]+)?=\s*[(\[]?\s*(?:0[xX][0-9A-Fa-f]+|\d+)\s*,\s*(?:0[xX][0-9A-Fa-f]+|\d+)\b"#)
  private static let comparisonOrCase = PythonPattern(python: #"==|!=|\bcase\b"#)
  private static let exemption = PythonPattern(python: #"^//\s*device-neutral\b(?::[ \t]*(.*?))?\s*$"#)
  private static let assertion = PythonPattern(python: #"^\s*(?:#expect|#require|XCTAssert\w*|Issue\.record)\b"#)
  private static let enumeration = PythonPattern(python: #"\benum(?:\s+\w+|\s*$)"#)

  private static let modelShape = #"(?:\d{4}[A-Za-z][A-Za-z0-9]*(?:-\d{2,3})?|\d{4}-\d{2,3}|0[xX][0-9A-Fa-f]{6})"#
  private static let stringNamed =
    #"(?:\w*(?:[pP]roductKey|[mM]odelNumber|[dD]eviceKind|[dD]eviceType|[dD]eviceModel)|\bmodel|\bsku)\b"#
  private static let quotedShape = "\"" + modelShape + "\""
  private static let modelLiteral = PythonPattern(
    python: #"(?:==|!=|\bcase)\s*"# + quotedShape
      + #"|"# + quotedShape + #"\s*(?:==|!=)"#
      + #"|"# + stringNamed + #"\??\s*(?:==|!=)\s*""#
      + #"|"[^"]*"\s*(?:==|!=)\s*(?:[A-Za-z_][\w?]*\.)*"# + stringNamed
  )

  private static let kindWords: Set<String> = [
    "dimmer", "relay", "fan", "keypad", "thermostat", "outlet", "sensor", "motionsensor", "leaksensor",
    "doorsensor", "garagedoor", "irrigation", "sprinkler", "dimmerswitch"
  ]

  static let allowlistHeader = """
    # Lines that `repo-check device-conditionals` knows branch on what kind of device they deal
    # with, waiting to read it from the catalog. Each entry is a path from the repository's root,
    # the rule, and the line's code without comments or strings, separated by tabs. Entries only
    # go: CI fails a pull request that adds one.

    """

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let allowlist = allowlist ?? root.appendingPathComponent("Scripts/check-device-conditionals-allowlist.txt")
    // With an allow-list of its own, the exemptions are beside it, so a run on another list
    // never reads or rewrites the repository's.
    let exemptionsName = "check-device-conditionals-exemptions.txt"
    let exemptions = exemptions
      ?? (self.allowlist.map { $0.deletingLastPathComponent().appendingPathComponent(exemptionsName) }
        ?? root.appendingPathComponent("Scripts/\(exemptionsName)"))
    let scan = try Self.scan(in: root)
    let found = scan.violations

    if update {
      let lines = found.map { "\($0.path)\t\($0.rule)\t\($0.code)" }
      try AllowListFile.write(header: Self.allowlistHeader, lines: lines, to: allowlist)
      try AllowListFile.write(
        header: Self.exemptionsHeader, lines: scan.exemptions.map { "\($0.path)\t\($0.rule)\t\($0.code)" }, to: exemptions)
      console.write(
        "Wrote \(found.count) known lines to \(allowlist.path) and \(scan.exemptions.count) exemptions to \(exemptions.path)."
      )
      return .passed
    }

    let allowed = try Self.readAllowlist(at: allowlist)
    var remaining = allowed
    let advice = Dictionary(uniqueKeysWithValues: (Self.rules + [Self.exemptionReason]).map { ($0.name, $0.advice) })
    var failed = false

    for violation in found {
      let key = Entry(path: violation.path, rule: violation.rule, code: violation.code)

      if remaining[key] > 0 {
        remaining[key] -= 1
        continue
      }

      failed = true
      console.write("\(violation.path):\(violation.line): \(violation.rule): \(violation.code)")
      console.write("  \(advice[violation.rule]!)")
    }

    for (entry, count) in remaining.counts.sorted(by: { AllowListFile.isOrdered($0.key.columns, before: $1.key.columns) }) where count > 0 {
      failed = true
      console.write("\(allowlist.lastPathComponent): no longer found, so remove it: \(entry.path)\t\(entry.rule)\t\(entry.code)")
    }

    var knownExemptions = try Self.readExemptions(at: exemptions)
    let exemptionCount = knownExemptions.total

    for use in scan.exemptions {
      let key = ExemptionEntry(path: use.path, rule: use.rule, code: use.code)

      if knownExemptions[key] > 0 {
        knownExemptions[key] -= 1
        continue
      }

      failed = true
      console.write("\(use.path):\(use.line): exemption-baseline: \(use.code)")
      console.write("  A `// device-neutral:` comment can't be added: \(exemptions.lastPathComponent) only shrinks, so read it from the catalog instead.")
    }

    for (entry, count) in knownExemptions.counts.sorted(by: { AllowListFile.isOrdered($0.key.columns, before: $1.key.columns) }) where count > 0 {
      failed = true
      console.write("\(exemptions.lastPathComponent): no longer found, so remove it: \(entry.path)\t\(entry.rule)\t\(entry.code)")
    }

    if failed {
      return .failed
    }

    console.write(
      "No code branches on a kind of device (\(allowed.total) known, in \(allowlist.lastPathComponent); \(exemptionCount) exemptions, in \(exemptions.lastPathComponent))."
    )
    return .passed
  }

  static let exemptionsHeader = """
    # The `// device-neutral: RULE: REASON` comments `repo-check device-conditionals` knows, each
    # a path from the repository's root, the rule and the code of the line it excuses, separated
    # by tabs.
    # Entries only go: CI fails a pull request that adds one.

    """

  struct ExemptionEntry: Hashable {
    let path: String
    let rule: String
    let code: String

    var columns: [String] { [path, rule, code] }
  }

  static func readExemptions(at url: URL) throws -> EntryCounter<ExemptionEntry> {
    var entries = EntryCounter<ExemptionEntry>()

    for line in try AllowListFile.entryLines(at: url) {
      let parts = AllowListFile.columns(of: line, splits: 2)

      if parts.count != 3 || PythonText.strip(parts[2]).isEmpty {
        throw CheckFailure("\(url.path): not an entry, which is a path, a rule and code separated by tabs: \(line)")
      }

      entries.add(ExemptionEntry(path: parts[0], rule: parts[1], code: parts[2]))
    }

    return entries
  }

  struct Entry: Hashable {
    let path: String
    let rule: String
    let code: String

    var columns: [String] { [path, rule, code] }
  }

  static func readAllowlist(at url: URL) throws -> EntryCounter<Entry> {
    var entries = EntryCounter<Entry>()

    for line in try AllowListFile.entryLines(at: url) {
      let parts = AllowListFile.columns(of: line, splits: 2)

      if parts.count != 3 {
        throw CheckFailure("\(url.path): not an entry, which is a path, a rule and code separated by tabs: \(line)")
      }

      entries.add(Entry(path: parts[0], rule: parts[1], code: parts[2]))
    }

    return entries
  }

  /// The lines that break a rule and the exemption comments, each in path and line order.
  struct Scan {
    var violations: [DeviceConditionalViolation] = []
    var exemptions: [ExemptionUse] = []
  }

  /// An exemption comment, with the code of the line it excuses.
  struct ExemptionUse: Equatable {
    let path: String
    let rule: String
    let code: String
    let line: Int
  }

  /// Each line that breaks a rule, in path, line and rule order.
  public static func violations(in root: URL) throws -> [DeviceConditionalViolation] {
    try scan(in: root).violations
  }

  static func scan(in root: URL) throws -> Scan {
    var scan = Scan()

    for directory in checked {
      let base = root.appendingPathComponent(directory, isDirectory: true)

      guard FileManager.default.fileExists(atPath: base.path) else {
        continue
      }

      for entry in try SourceFiles.entries(under: base) where !entry.isDirectory && entry.components.last!.hasSuffix(".swift") {
        let relative = directory + "/" + entry.relativePath

        if exemptPackages.contains(where: { relative.hasPrefix($0) }) {
          continue
        }

        let isTest = entry.components.contains("Tests")
        var skipped: Set<String> = protocolPackages.contains(where: { relative.hasPrefix($0) }) ? ["engine-literal"] : []
        if relative == categoryFile || fixturePackages.contains(where: { relative.hasPrefix($0) }) {
          skipped.insert("identity-literal")
        }
        let file = violations(in: try TextFile.read(entry.url(under: base)), path: relative, isTest: isTest, skipping: skipped)
        scan.violations += file.violations
        scan.exemptions += file.exemptions
      }
    }

    return scan
  }

  /// The order rules report in on one line.
  private static let order = ([exemptionReason] + rules).map(\.name)

  static func violations(in text: String, path: String, isTest: Bool, skipping: Set<String> = []) -> Scan {
    let lines = SwiftCodeScanner.lines(in: text)
    let raw = PythonText.splitLines(text)
    var found: [DeviceConditionalViolation] = []
    var uses: [ExemptionUse] = []

    // The rules a valid exemption excuses on each line, and the markers that are no exemption.
    var excused: [Int: Set<String>] = [:]
    let ruleNames = Set(rules.map(\.name))

    for (offset, line) in lines.enumerated() where offset < raw.count {
      guard let marker = exemption.search(line.lineComment) else {
        continue
      }

      // `RULE: REASON`, with a rule of this check and a reason.
      let body = marker.group(1) ?? ""
      let colon = body.firstIndex(of: ":")
      let named = PythonText.strip(colon.map { String(body[..<$0]) } ?? body)
      let reason = colon.map { PythonText.strip(String(body[body.index(after: $0)...])) } ?? ""

      // The line it excuses: its own, or the next one that holds code.
      var target: Int?
      if !PythonText.strip(line.code).isEmpty {
        target = line.number
      } else {
        target = lines[(offset + 1)...].first { !PythonText.strip($0.code).isEmpty }?.number
      }

      if ruleNames.contains(named), !reason.isEmpty, let target {
        excused[target, default: []].insert(named)
        uses.append(ExemptionUse(path: path, rule: named, code: PythonText.collapsingWhitespace(lines[target - 1].code), line: target))
      } else {
        found.append(
          DeviceConditionalViolation(
            path: path, rule: exemptionReason.name, code: PythonText.collapsingWhitespace(line.lineComment), line: line.number
          )
        )
      }
    }

    var assertionDepth = 0
    var depth = 0
    var enums: [(line: Int, code: String, bodyDepth: Int, kinds: Set<String>)] = []
    // An `enum` declaration whose opening brace is on a later line.
    var pendingEnum: (line: Int, code: String)?

    for (offset, line) in lines.enumerated() {
      let code = line.code
      let opens = code.filter { $0 == "{" }.count
      let closes = code.filter { $0 == "}" }.count

      defer {
        depth += opens - closes
        while let top = enums.last, depth < top.bodyDepth {
          enums.removeLast()
          if top.kinds.count >= 2 && !(excused[top.line]?.contains("device-kind-enum") ?? false) {
            found.append(
              DeviceConditionalViolation(path: path, rule: "device-kind-enum", code: PythonText.collapsingWhitespace(top.code), line: top.line)
            )
          }
        }
      }

      // The enumeration this line opens, and the cases of the one it is in.
      if enumeration.search(code) != nil, pendingEnum == nil {
        pendingEnum = (line.number, code)
      }

      if let pending = pendingEnum, opens > 0 {
        pendingEnum = nil
        enums.append((pending.line, pending.code, depth + 1, []))
        if let brace = code.firstIndex(of: "{") {
          enums[enums.count - 1].kinds.formUnion(kindCases(in: String(code[brace...])))
        }
      } else if pendingEnum != nil {
        // The declaration goes on: attributes, a generic or inheritance clause, a where clause.
      } else if let top = enums.last, depth == top.bodyDepth {
        enums[enums.count - 1].kinds.formUnion(kindCases(in: code))
      }

      let parens = code.filter { $0 == "(" }.count - code.filter { $0 == ")" }.count

      if assertionDepth > 0 || assertion.search(code) != nil {
        assertionDepth = max(assertionDepth + parens, 0)
        continue
      }

      var checked = nilComparison.replacingAll(in: code, with: " ")
      checked = generalCategory.replacingAll(in: checked, with: " ")
      if path.hasPrefix(protocolPackage) {
        checked = modemCategory.replacingAll(in: checked, with: " ")
      }
      let source = offset < raw.count ? raw[offset] : ""

      for rule in rules where !skipping.contains(rule.name) && !(excused[line.number]?.contains(rule.name) ?? false) {
        var hit = rule.pattern.search(checked) != nil

        if rule.name == "model-literal" {
          hit = comparisonOrCase.search(checked) != nil && modelLiteral.search(source) != nil
        }

        if rule.name == "identity-literal" {
          if isTest {
            continue
          }
          hit = hit || numberPair.search(checked) != nil
        }

        if hit {
          found.append(
            DeviceConditionalViolation(path: path, rule: rule.name, code: PythonText.collapsingWhitespace(code), line: line.number)
          )
        }
      }
    }

    let sorted = found.sorted {
      if $0.line != $1.line { return $0.line < $1.line }
      return order.firstIndex(of: $0.rule)! < order.firstIndex(of: $1.rule)!
    }
    return Scan(violations: sorted, exemptions: uses)
  }

  /// The device kinds among the cases a line declares, as lowercased names.
  private static func kindCases(in code: String) -> Set<String> {
    let trimmed = PythonText.strip(code)
    guard let match = PythonPattern(python: #"(?:^|[{;]\s*)(?:indirect\s+)?case\s+(.*?)(?:[;}]|$)"#).search(trimmed),
      let list = match.group(1)
    else {
      return []
    }

    var names: [String] = []
    var current = ""
    var parens = 0

    for character in list {
      if character == "(" { parens += 1 }
      if character == ")" { parens -= 1 }
      if character == ",", parens == 0 {
        names.append(current)
        current = ""
      } else {
        current.append(character)
      }
    }
    names.append(current)

    return Set(
      names.compactMap { name in
        let identifier = PythonText.strip(name).prefix { $0.isLetter || $0.isNumber || $0 == "_" }.lowercased()
        return kindWords.contains(identifier) ? identifier : nil
      }
    )
  }
}
