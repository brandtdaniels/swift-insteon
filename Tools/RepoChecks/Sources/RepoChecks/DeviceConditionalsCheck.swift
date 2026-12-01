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
/// of strings left out, interpolations kept, as `repo-check cli-thin` does. It leaves out:
///
/// - `Packages/InsteonDeviceCatalog`, which reads the catalog, and
/// - `Packages/InsteonProtocol`, where a category, a subcategory, a product key and an engine are
///   protocol facts: the fields of a message and the form a message takes.
///
/// A test's assertions (`#expect`, `#require`, `XCTAssert`) state what the code did, so they
/// are left out, and a test's invented fixture data isn't read by the literal rules. A test's
/// branching, and an enumeration of kinds in a test, are read like any other code.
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
///   numbers side by side on a line that names a category, subcategory or product key. Not read
///   in tests, whose invented fixtures give their devices any identity they like.
/// - `device-kind`: a device kind (`.dimmer`, `.relay`, `.fan`, `.keypad`, `.thermostat`,
///   `.outlet`, `.sensor` and the like) compared, matched by `case`, or listed in an array literal
///   that is searched.
/// - `device-kind-enum`: an `enum` with two or more cases that are device kinds. One such case,
///   among others, names a role and is left alone.
/// - `exemption-reason`: an exemption comment with no reason.
///
/// A line is excused by a comment `// device-neutral: REASON` on it or alone on the line above,
/// for a use that really is a protocol fact. The reason is required.
///
/// A line that's in the allow-list is known and waits to be made neutral; any other is new,
/// and so is a failure. An allow-list entry that matches nothing is a failure too, so the list
/// only shrinks.
public struct DeviceConditionalsCheck: RepoCheck {
  /// The known lines; `Scripts/check-device-conditionals-allowlist.txt` under the root by default.
  public var allowlist: URL?

  /// Whether to write the allow-list from the sources instead of checking them.
  public var update: Bool

  public init(allowlist: URL? = nil, update: Bool = false) {
    self.allowlist = allowlist
    self.update = update
  }

  /// The directories read, from the root.
  static let checked = ["Packages", "Apps", "Tools"]

  /// The packages left out, from the root: the catalog's reader and the protocol's own facts.
  static let exemptPackages = ["Packages/InsteonDeviceCatalog/", "Packages/InsteonProtocol/"]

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
    let named = #"[cC]ategory|[sS]ubcategory|[pP]roductKey"#

    return [
      Rule(
        name: "identity-comparison",
        pattern: PythonPattern(
          python: identity + raw + #"\s*"# + comparison
            + "|" + comparison + #"\s*"# + member + identity
            + #"|\bswitch\s+[\w.?]*"# + identity
            + #"|\.contains\(\s*[\w.?]*"# + identity
        ),
        advice: "read what the device is or does from the catalog, such as a device's profile or capabilities, not from its category, subcategory, product key or model"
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
        advice: "let the catalog say what the device's engine allows, or take the engine's form from the protocol layer"
      ),
      Rule(
        name: "model-literal",
        pattern: PythonPattern(python: #"(?!)"#),
        advice: "look the product up in the catalog by its identity, and read what it does from the profile"
      ),
      Rule(
        name: "identity-literal",
        pattern: PythonPattern(
          python: #"\w*(?:[cC]ategory|[sS]ubcategory)\s*:\s*"# + literal
            + #"|\b(?:DeviceCategory|DeviceSubcategory)\s*\(\s*(?:rawValue\s*:\s*)?"# + literal
            + #"|\bProductKey\s*\(\s*(?:\w+\s*:\s*)?"# + literal
        ),
        advice: "read the category and subcategory from the catalog, or from what the device reports",
        pairNames: PythonPattern(python: named)
      ),
      Rule(
        name: "device-kind",
        pattern: PythonPattern(
          python: #"(?:==|!=|~=)\s*"# + kinds
            + "|" + kinds + #"\s*(?:==|!=)"#
            + #"|\bcase\s+(?:let\s+)?"# + kinds
            + #"|\[\s*"# + kinds
        ),
        advice: "ask the libraries what the device can do, such as its capabilities, and read the kind from the catalog"
      ),
      Rule(
        name: "device-kind-enum",
        pattern: PythonPattern(python: #"(?!)"#),
        advice: "describe what a device does in the catalog's terms, such as capabilities, and not as an enumeration of kinds"
      )
    ]
  }()

  struct Rule {
    let name: String
    let pattern: PythonPattern
    let advice: String
    /// A rule that reads two numbers side by side on a line naming a category, a subcategory or
    /// a product key too.
    var pairNames: PythonPattern? = nil
  }

  static let exemptionReason = Rule(
    name: "exemption-reason",
    pattern: PythonPattern(python: #"(?!)"#),
    advice: "write `// device-neutral: REASON` with the protocol fact that excuses the line"
  )

  private static let nilComparison = PythonPattern(python: #"\s*(?:==|!=)\s*nil\b|\bnil\s*(?:==|!=)\s*"#)
  private static let generalCategory = PythonPattern(python: #"\bgeneralCategory\b"#)
  private static let numberPair = PythonPattern(python: #"(?:0[xX][0-9A-Fa-f]+|\d+)\s*,\s*(?:0[xX][0-9A-Fa-f]+|\d+)\b"#)
  private static let comparisonOrCase = PythonPattern(python: #"==|!=|\bcase\b"#)
  private static let exemption = PythonPattern(python: #"(?<!/)//\s*device-neutral\b(?::[ \t]*(\S.*?)?)?\s*$"#)
  private static let assertion = PythonPattern(python: #"^\s*(?:#expect|#require|XCTAssert\w*|Issue\.record)\b"#)
  private static let enumeration = PythonPattern(python: #"\benum\s+\w+"#)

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
    let found = try Self.violations(in: root)

    if update {
      let lines = found.map { "\($0.path)\t\($0.rule)\t\($0.code)" }
      try AllowListFile.write(header: Self.allowlistHeader, lines: lines, to: allowlist)
      console.write("Wrote \(found.count) known lines to \(allowlist.path).")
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
      console.write("  Read this from the catalog: \(advice[violation.rule]!).")
    }

    for (entry, count) in remaining.counts.sorted(by: { AllowListFile.isOrdered($0.key.columns, before: $1.key.columns) }) where count > 0 {
      failed = true
      console.write("\(allowlist.lastPathComponent): no longer found, so remove it: \(entry.path)\t\(entry.rule)\t\(entry.code)")
    }

    if failed {
      return .failed
    }

    console.write("No code branches on a kind of device (\(allowed.total) known, in \(allowlist.lastPathComponent)).")
    return .passed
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

  /// Each line that breaks a rule, in path, line and rule order.
  public static func violations(in root: URL) throws -> [DeviceConditionalViolation] {
    var found: [DeviceConditionalViolation] = []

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
        found += violations(in: try TextFile.read(entry.url(under: base)), path: relative, isTest: isTest)
      }
    }

    return found
  }

  /// The order rules report in on one line.
  private static let order = ([exemptionReason] + rules).map(\.name)

  static func violations(in text: String, path: String, isTest: Bool) -> [DeviceConditionalViolation] {
    let lines = SwiftCodeScanner.lines(in: text)
    let raw = PythonText.splitLines(text)
    var found: [DeviceConditionalViolation] = []

    // The lines a valid exemption excuses, and the markers without a reason.
    var excused = Set<Int>()

    for (offset, line) in lines.enumerated() where offset < raw.count {
      guard let marker = exemption.search(raw[offset]) else {
        continue
      }

      if let reason = marker.group(1), !PythonText.strip(reason).isEmpty {
        excused.insert(PythonText.strip(line.code).isEmpty ? line.number + 1 : line.number)
      } else {
        found.append(
          DeviceConditionalViolation(
            path: path, rule: exemptionReason.name, code: PythonText.collapsingWhitespace(raw[offset]), line: line.number
          )
        )
      }
    }

    var assertionDepth = 0
    var depth = 0
    var enums: [(line: Int, code: String, bodyDepth: Int, kinds: Set<String>)] = []

    for (offset, line) in lines.enumerated() {
      let code = line.code
      let opens = code.filter { $0 == "{" }.count
      let closes = code.filter { $0 == "}" }.count

      defer {
        depth += opens - closes
        while let top = enums.last, depth < top.bodyDepth {
          enums.removeLast()
          if top.kinds.count >= 2 && !excused.contains(top.line) {
            found.append(
              DeviceConditionalViolation(path: path, rule: "device-kind-enum", code: PythonText.collapsingWhitespace(top.code), line: top.line)
            )
          }
        }
      }

      // The enumeration this line opens, and the cases of the one it is in.
      if enumeration.search(code) != nil, opens > 0 {
        enums.append((line.number, code, depth + 1, []))
        if let brace = code.firstIndex(of: "{") {
          enums[enums.count - 1].kinds.formUnion(kindCases(in: String(code[brace...])))
        }
      } else if let top = enums.last, depth == top.bodyDepth {
        enums[enums.count - 1].kinds.formUnion(kindCases(in: code))
      }

      let parens = code.filter { $0 == "(" }.count - code.filter { $0 == ")" }.count

      if assertionDepth > 0 || assertion.search(code) != nil {
        assertionDepth = max(assertionDepth + parens, 0)
        continue
      }

      if excused.contains(line.number) {
        continue
      }

      var checked = nilComparison.replacingAll(in: code, with: " ")
      checked = generalCategory.replacingAll(in: checked, with: " ")
      let source = offset < raw.count ? raw[offset] : ""

      for rule in rules {
        var hit = rule.pattern.search(checked) != nil

        if rule.name == "model-literal" {
          hit = comparisonOrCase.search(checked) != nil && modelLiteral.search(source) != nil
        }

        if rule.name == "identity-literal" {
          if isTest {
            continue
          }
          hit = hit || (rule.pairNames!.search(checked) != nil && numberPair.search(checked) != nil)
        }

        if hit {
          found.append(
            DeviceConditionalViolation(path: path, rule: rule.name, code: PythonText.collapsingWhitespace(code), line: line.number)
          )
        }
      }
    }

    return found.sorted {
      if $0.line != $1.line { return $0.line < $1.line }
      return order.firstIndex(of: $0.rule)! < order.firstIndex(of: $1.rule)!
    }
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
