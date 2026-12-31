import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

private let source = "Packages/InsteonService/Sources/InsteonService"
private let core = "Packages/InsteonCore/Sources/InsteonCore"
private let tests = "Packages/InsteonService/Tests/InsteonServiceTests"

// A deliberately failing sample: each rule fires once, on a known line.
private let sample = """
  struct Sample {
    func decide(_ device: Description) {
      if device.category == 0x02 { print("dimmer") }
      switch device.subcategory { default: break }
      if engine == .i2cs { print("checksum") }
      if device.productKey == "0x00102A" { print("known") }
      if model == "1234A" { print("known") }
      let identity = (category: 0x01, subcategory: 0x0D)
      if kind == .relay { print("relay") }
    }
  }
  enum Product { case dimmer, relay }

  """

private struct Fixture {
  let directory = try! ScratchDirectory()
  var allowlist: URL { directory.url(for: "allowlist.txt") }
  var exemptions: URL { directory.url(for: "exemptions.txt") }

  func write(_ relative: String, _ text: String) throws {
    try directory.write(text, to: relative)
  }

  func run(update: Bool = false) throws -> (status: CheckStatus, output: String) {
    let console = RecordingConsole()
    let status = try DeviceConditionalsCheck(allowlist: allowlist, exemptions: exemptions, update: update).run(in: directory.url, console: console)
    return (status, console.output)
  }

  func found() throws -> [DeviceConditionalViolation] {
    try DeviceConditionalsCheck.violations(in: directory.url)
  }

  /// The rules a snippet breaks, written as a source file of the core.
  func rules(of code: String, in folder: String = source) throws -> [String] {
    try write("\(folder)/Snippet.swift", code)
    return Array(Set(try found().map(\.rule))).sorted()
  }
}

@Suite("check-device-conditionals")
struct DeviceConditionalsCheckTests {
  @Test("fires every rule on the failing sample, with file, line and what to do")
  func firesEveryRule() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Sample.swift", sample)

    let (status, output) = try fixture.run()

    #expect(status == .failed)
    #expect(
      try fixture.found().map { "\($0.line) \($0.rule)" } == [
        "3 identity-comparison", "4 identity-comparison", "5 engine-literal", "6 identity-comparison",
        "6 model-literal", "7 identity-comparison", "7 model-literal", "8 identity-literal",
        "9 device-kind", "12 device-kind-enum",
      ])
    #expect(output.contains("\(source)/Sample.swift:3: identity-comparison:"))
    #expect(output.contains("Read this from the catalog"))
  }

  // identity-comparison

  @Test("finds a category, subcategory, product key or model compared, switched on or matched")
  func findsIdentityComparisons() throws {
    let fixture = Fixture()
    for code in [
      "if info.category == .lighting {}",
      "if info.category != other.category {}",
      "guard description.subcategory >= 0x10 else { return }",
      "if 0x02 == device.category {}",
      "switch device.category {\n}",
      "let ok = DeviceCategory.lighting == hub.category",
      "if productKey.rawValue == key {}",
      "if device.deviceKind != kind {}",
      "if model == name {}",
      "if modelNumber ~= name {}",
      "let same = lhs.category == rhs.category",
    ] {
      #expect(try fixture.rules(of: code + "\n") == ["identity-comparison"], "\(code)")
    }
  }

  @Test("leaves a presence check, a bound value, a field name and an unrelated category alone")
  func leavesNonComparisons() throws {
    let fixture = Fixture()
    for code in [
      "if description.category == nil {}",
      "if nil != description.subcategory {}",
      "guard let category = description.category else { return }",
      "if let category, let subcategory { print(category, subcategory) }",
      "if byte.identity == .category {}",
      "case categoryFallback",
      "if scalar.properties.generalCategory == .control {}",
      "let viewModel = model",
      "if viewModel == other {}",
      "let categories = [1, 2]",
    ] {
      #expect(try fixture.rules(of: code + "\n") == [], "\(code)")
    }
  }

  // engine-literal

  @Test("finds an engine compared or matched with a version literal")
  func findsEngineLiterals() throws {
    let fixture = Fixture()
    for code in [
      "if engine == .i2cs {}",
      "if state.engine != .i2 {}",
      ".i3 == engine ? 1 : 2",
      "guard registered?.info.engine == .i2 else { return }",
      "switch kind {\ncase .i1, .i2:\n  break\ndefault: break }",
      "if engine >= .i2cs {}",
    ] {
      #expect(try fixture.rules(of: code + "\n") == ["engine-literal"], "\(code)")
    }
  }

  @Test("leaves an engine that is only passed, stored or checked for presence")
  func leavesEnginePlumbing() throws {
    let fixture = Fixture()
    for code in [
      "if state.engine == nil {}",
      "let engine: InsteonEngine = .i2cs",
      "send(message, engine: .i2)",
      "let engines = [InsteonEngine.i1, .i2]",
      "// if engine == .i2cs",
      "let text = \"engine == .i2cs\"",
    ] {
      #expect(try fixture.rules(of: code + "\n") == [], "\(code)")
    }
  }

  // model-literal

  @Test("finds a product key or model number compared with a string literal")
  func findsModelLiterals() throws {
    let fixture = Fixture()
    for code in [
      "if name == \"1234A\" {}",
      "if \"5678B\" != name {}",
      "switch name {\ncase \"9876-222\":\n  break\ndefault: break }",
      "if device.model == \"2242\" {}",
      "if key == \"0x00102A\" {}",
    ] {
      let rules = try fixture.rules(of: code + "\n")
      #expect(rules.contains("model-literal"), "\(code)")
    }
  }

  @Test("leaves other string comparisons alone")
  func leavesOtherStrings() throws {
    let fixture = Fixture()
    for code in [
      "if method == \"GET\" {}",
      "if port == \"8080\" {}",
      "if address == \"1A.2B.3C\" {}",
      "let model = \"1234A\"",
      "print(\"1234A\")",
      "// if name == \"1234A\"",
    ] {
      #expect(try fixture.rules(of: code + "\n") == [], "\(code)")
    }
  }

  // identity-literal

  @Test("finds a category and subcategory given as literals")
  func findsIdentityLiterals() throws {
    let fixture = Fixture()
    for code in [
      "let identity = (category: 0x01, subcategory: 0x0D)",
      "let id = Identity(category: 1, subcategory: 13)",
      "let category = DeviceCategory(rawValue: 0x02)",
      "let subcategory = DeviceSubcategory(0x2A)",
      "let key = ProductKey(0x00, 0x10, 0x2A)",
      "let categoryPair = (0x01, 0x0D)",
      "var productKey: (UInt8, UInt8) = (1, 2)",
    ] {
      #expect(try fixture.rules(of: code + "\n").contains("identity-literal"), "\(code)")
    }
  }

  @Test("leaves other numbers, and names, alone")
  func leavesOtherNumbers() throws {
    let fixture = Fixture()
    for code in [
      "let size = (0x01, 0x0D)",
      "let id = Identity(category: reported.category, subcategory: reported.subcategory)",
      "let category = description.category ?? .unknown",
      "let command = Command(command1: 0x11, command2: 0xFF)",
      "let limit = DeviceCategory.maximum",
      "let bytes: [UInt8] = [0x00] + key.bytes + [data.category.rawValue, data.subcategory.rawValue, 0xFF, 0xFF]",
      "send(category, 0xFF, 0xFF)",
    ] {
      #expect(try fixture.rules(of: code + "\n") == [], "\(code)")
    }
  }

  // device-kind

  @Test("finds a device kind compared or matched")
  func findsDeviceKinds() throws {
    let fixture = Fixture()
    for code in [
      "if kind == .dimmer {}",
      "if group.kind != .relay {}",
      "switch kind {\ncase .thermostat:\n  break\ndefault: break }",
      "if case .keypad = kind {}",
      "if [.fan, .outlet].contains(kind) {}",
    ] {
      #expect(try fixture.rules(of: code + "\n").contains("device-kind"), "\(code)")
    }
  }

  @Test("finds an enumeration whose cases name device kinds, and only then")
  func findsKindEnumerations() throws {
    let fixture = Fixture()
    #expect(try fixture.rules(of: "enum Kind {\n  case dimmer\n  case relay\n}\n") == ["device-kind-enum"])
    #expect(try fixture.rules(of: "enum Kind: String {\n  case fan, keypad, other\n}\n") == ["device-kind-enum"])
    // One kind word alone, or the words among other names, is no catalog of devices.
    #expect(try fixture.rules(of: "enum Role {\n  case sensor\n  case hub\n}\n") == [])
    #expect(try fixture.rules(of: "enum Mode {\n  case on, off\n}\nstruct Dimmer {}\n") == [])
    // A switch over something else inside a type isn't an enumeration of kinds.
    #expect(try fixture.rules(of: "struct S {\n  func f() {\n    switch x {\n    case 1: break\n    default: break }\n  }\n}\n") == [])
  }

  // engines in the protocol and wire layers

  @Test("leaves an engine alone in the protocol and wire layers, and reads it everywhere else")
  func engineInProtocolLayers() throws {
    for package in ["InsteonCore", "InsteonLinking", "InsteonModem", "InsteonHubClient", "InsteonHubPro"] {
      let fixture = Fixture()
      try fixture.write("Packages/\(package)/Sources/\(package)/S.swift", "if engine == .i2cs {}\n")
      try fixture.write("Packages/\(package)/Tests/\(package)Tests/S.swift", "if engine == .i2cs {}\n")
      #expect(try fixture.found().isEmpty, "\(package)")
    }

    for path in [
      "Packages/InsteonService/Sources/InsteonService/S.swift",
      "Packages/InsteonServer/Sources/InsteonHTTP/S.swift",
      "Packages/InsteonClient/Sources/InsteonClient/S.swift",
      "Packages/InsteonDemo/Sources/InsteonDemo/S.swift",
      "Packages/InsteonCLI/Sources/insteon/S.swift",
      "Apps/InsteonApp/Sources/InsteonAppUI/S.swift",
      "Tools/RepoChecks/Sources/RepoChecks/S.swift",
    ] {
      let fixture = Fixture()
      try fixture.write(path, "if engine == .i2cs {}\n")
      #expect(try fixture.found().map(\.rule) == ["engine-literal"], "\(path)")
    }
  }

  @Test("still reads a category in the protocol and wire layers")
  func categoryInProtocolLayers() throws {
    let fixture = Fixture()
    try fixture.write("\(core)/S.swift", "if info.category == 1 {}\n")
    #expect(try fixture.found().map(\.rule) == ["identity-comparison"])
  }

  // the exemptions' baseline

  @Test("an exemption must be in the exemptions list, which a pull request can't add to")
  func exemptionsAreBaselined() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Exempt.swift", "// device-neutral: engine-literal: a protocol fact\nif engine == .i2 {}\n")

    var (status, output) = try fixture.run()
    #expect(status == .failed)
    #expect(output.contains("Exempt.swift:2: exemption-baseline: if engine == .i2 {}"), "\(output)")

    #expect(try fixture.run(update: true).status == .passed)
    (status, output) = try fixture.run()
    #expect(status == .passed, "\(output)")
    #expect(output.contains("1 exemptions"), "\(output)")
  }

  @Test("a second exemption of the same line of code, or one in another file, is new")
  func exemptionsAreCounted() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Exempt.swift", "if engine == .i2 {} // device-neutral: engine-literal: a protocol fact\n")
    #expect(try fixture.run(update: true).status == .passed)

    try fixture.write(
      "\(source)/Exempt.swift",
      "if engine == .i2 {} // device-neutral: engine-literal: a protocol fact\nif engine == .i2 {} // device-neutral: engine-literal: a protocol fact\n")
    var (status, output) = try fixture.run()
    #expect(status == .failed)
    #expect(output.contains("Exempt.swift:2: exemption-baseline"), "\(output)")

    try fixture.write("\(source)/Exempt.swift", "if engine == .i2 {} // device-neutral: engine-literal: a protocol fact\n")
    try fixture.write("\(source)/Other.swift", "if engine == .i2 {} // device-neutral: engine-literal: a protocol fact\n")
    (status, output) = try fixture.run()
    #expect(status == .failed)
    #expect(output.contains("Other.swift:1: exemption-baseline"), "\(output)")
  }

  @Test("an exemption that is gone must leave the list")
  func staleExemption() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Exempt.swift", "if engine == .i2 {} // device-neutral: engine-literal: a protocol fact\n")
    #expect(try fixture.run(update: true).status == .passed)
    try fixture.write("\(source)/Exempt.swift", "")

    let (status, output) = try fixture.run()
    #expect(status == .failed)
    #expect(output.contains("exemptions.txt: no longer found, so remove it"), "\(output)")
  }

  @Test("only a rule that means reading it from the catalog says so")
  func adviceMatchesRule() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/A.swift", "if info.category == 1 {}\nif engine == .i2 {}\nif engine == .i3 {} // device-neutral:\n")
    let output = try fixture.run().output.split(separator: "\n").map(String.init)

    func advice(after prefix: String) -> String {
      let at = output.firstIndex { $0.contains(prefix) }!
      return output[at + 1]
    }

    #expect(advice(after: "identity-comparison").contains("Read this from the catalog"))
    #expect(!advice(after: "engine-literal").contains("Read this from the catalog"))
    #expect(advice(after: "engine-literal").contains("InsteonCore"))
    #expect(!advice(after: "exemption-reason").contains("Read this from the catalog"))
    #expect(advice(after: "exemption-reason").contains("// device-neutral: RULE: REASON"))
  }

  @Test("with its own allow-list, the check reads and writes the exemptions beside it, not the repository's")
  func exemptionsBesideTheAllowlist() throws {
    let fixture = Fixture()
    try fixture.write("Scripts/check-device-conditionals-exemptions.txt", "# real\n")
    try fixture.write("\(source)/A.swift", "if engine == .i2 {} // device-neutral: engine-literal: a fact\n")
    let console = RecordingConsole()

    let status = try DeviceConditionalsCheck(allowlist: fixture.allowlist, update: true).run(in: fixture.directory.url, console: console)

    #expect(status == .passed)
    #expect(try String(contentsOf: fixture.directory.url(for: "Scripts/check-device-conditionals-exemptions.txt"), encoding: .utf8) == "# real\n")
    let beside = try String(contentsOf: fixture.directory.url(for: "check-device-conditionals-exemptions.txt"), encoding: .utf8)
    #expect(beside.contains("A.swift\tengine-literal\tif engine == .i2 {}"))
  }

  @Test("an exemptions line that isn't an entry is refused")
  func refusesMalformedExemptions() throws {
    let fixture = Fixture()
    try fixture.write("exemptions.txt", "just a path\n")
    #expect(throws: CheckFailure.self) { try fixture.run() }
  }

  @Test("finds an enumeration whose brace is on a later line, or whose declaration is split")
  func findsSplitEnumerations() throws {
    let fixture = Fixture()
    for code in [
      "enum Kind\n{\n  case dimmer\n  case relay\n}\n",
      "@frozen public enum Kind: String,\n  Sendable,\n  Hashable\n{\n  case dimmer, relay\n}\n",
      "enum Kind<T>\n  where T: Hashable {\n  case dimmer\n  case relay\n}\n",
      "public enum\n  Kind {\n  case fan, outlet\n}\n",
    ] {
      #expect(try fixture.rules(of: code) == ["device-kind-enum"], "\(code)")
    }
    // The finding is on the line the declaration starts.
    try fixture.write("\(source)/Snippet.swift", "// x\npublic enum Kind\n{\n  case fan, outlet\n}\n")
    #expect(try fixture.found().map(\.line) == [2])
    // A brace that closes before the next enum doesn't carry over.
    #expect(try fixture.rules(of: "enum Kind {\n  case dimmer\n}\nenum Other\n{\n  case relay\n}\n") == [])
  }

  // where it applies

  @Test("leaves the catalog package alone")
  func leavesCatalog() throws {
    let fixture = Fixture()
    try fixture.write("Packages/InsteonDeviceCatalog/Sources/InsteonDeviceCatalog/Profile.swift", sample)

    let (status, output) = try fixture.run()
    #expect(status == .passed, "\(output)")
  }

  @Test("reads the protocol package, but not its engines, its numbers for the categories or the modem's category")
  func readsProtocol() throws {
    let folder = "Packages/InsteonProtocol/Sources/InsteonProtocol/Products"
    #expect(try Fixture().rules(of: "case .i2cs: 1", in: folder) == [])
    #expect(try Fixture().rules(of: "category == .networkBridges", in: folder) == [])
    #expect(try Fixture().rules(of: "category == .networkBridges", in: source) == ["identity-comparison"])
    #expect(try Fixture().rules(of: "category == .networkBridges || category == .lighting", in: folder) == ["identity-comparison"])
    #expect(try Fixture().rules(of: "category == .networkBridges && subcategory == 0x15", in: folder) == ["identity-comparison"])
    #expect(try Fixture().rules(of: "enum Kind { case dimmer, relay }", in: folder) == ["device-kind-enum"])

    let fixture = Fixture()
    let numbered = "static let lighting = DeviceCategory(rawValue: 0x01)\n"
    try fixture.write(DeviceConditionalsCheck.categoryFile, numbered)
    #expect(try fixture.found().isEmpty)
    #expect(try fixture.rules(of: numbered, in: folder) == ["identity-literal"])
  }

  @Test("reads the other packages, the apps, the tools and test support")
  func readsEverythingElse() throws {
    for path in [
      "Packages/InsteonService/Sources/InsteonService/S.swift",
      "Packages/InsteonTestSupport/Sources/InsteonLinkingTestSupport/InMemoryModem.swift",
      "Apps/InsteonApp/Sources/InsteonAppUI/S.swift",
      "Tools/RepoChecks/Sources/RepoChecks/S.swift",
    ] {
      let fixture = Fixture()
      try fixture.write(path, "if device.category == 0x02 {}\n")
      #expect(try fixture.run().status == .failed, "\(path)")
    }
  }

  @Test("holds tests to the branching rules, but not their assertions or their invented fixture data")
  func holdsTestsToBranching() throws {
    let fixture = Fixture()
    try fixture.write(
      "\(tests)/Fixture.swift",
      """
      let description = Description(category: 0x01, subcategory: 0x0D)
      let key = ProductKey(0x00, 0xAB, 0xCE)
      enum Product { case dimmer, relay }
      @Test func reads() {
        #expect(description.category == 0x01)
        #expect(
          description.subcategory == 0x0D
            && engine == .i2cs)
        #require(kind == .relay)
      }

      """)

    #expect(try fixture.found().map(\.rule) == ["device-kind-enum"])

    try fixture.write("\(tests)/Helper.swift", "func pick(_ d: Description) -> Int { d.category == 0x01 ? 1 : 2 }\n")
    #expect(try fixture.found().map(\.rule) == ["device-kind-enum", "identity-comparison"])
  }

  @Test("holds the demo network to the branching rules, but not its invented identities")
  func holdsDemoToBranching() throws {
    let demo = "Packages/InsteonDemo/Sources/InsteonDemo"
    let fixture = Fixture()
    try fixture.write(
      "\(demo)/DemoCatalog.swift",
      """
      static let dimmer = ReportedIdentity(category: 0x01, subcategory: 0x7C, firmwareVersion: 0x45)
      let key = ProductKey(0x00, 0xAB, 0xCE)

      """)

    #expect(try fixture.found().isEmpty)

    try fixture.write("\(demo)/DemoModem.swift", "if engine == .i2cs || info.category == 0x01 || kind == .relay {}\n")
    #expect(try fixture.found().map(\.rule).sorted() == ["device-kind", "engine-literal", "identity-comparison"])

    try fixture.write("Packages/InsteonService/Sources/InsteonService/S.swift", "let d = Description(category: 0x01, subcategory: 0x0D)\n")
    #expect(try fixture.found().map(\.rule).contains("identity-literal"))
  }

  // exemptions

  @Test("holds test support to the branching rules, but not its invented identities")
  func holdsTestSupportToBranching() throws {
    let support = "Packages/InsteonTestSupport/Sources/InsteonLinkingTestSupport"
    let fixture = Fixture()
    try fixture.write("\(support)/InMemoryModem.swift", "let info = ModemInfo(category: .networkBridges, subcategory: 0x7E)\n")
    #expect(try fixture.found().isEmpty)

    try fixture.write("\(support)/InMemoryModem.swift", "if info.category == 0x01 {}\n")
    #expect(try fixture.run().status == .failed)
  }

  @Test("an exemption comment with a reason, on the line or the line above, excuses it")
  func exemptionComment() throws {
    let fixture = Fixture()
    try fixture.write(
      "\(source)/Exempt.swift",
      """
      if engine == .i2cs {} // device-neutral: engine-literal: the checksum form is a protocol fact
      // device-neutral: engine-literal: the checksum form is a protocol fact
      if engine == .i2 {}
      if engine == .i3 {}

      """)

    #expect(try fixture.found().map(\.line) == [4])
  }

  @Test("a marker inside a string literal is no exemption and no marker")
  func markerInString() throws {
    let fixture = Fixture()
    try fixture.write(
      "\(source)/Strings.swift",
      "let a = \"x // device-neutral: no\"\nlet b = \"\"\"\n// device-neutral\n// device-neutral: reason\n\"\"\"\nif engine == .i2 {}\n")

    #expect(try fixture.found().map { "\($0.line) \($0.rule)" } == ["6 engine-literal"])
    #expect(try DeviceConditionalsCheck.scan(in: fixture.directory.url).exemptions.isEmpty)
  }

  @Test("an exemption comment without a reason is a finding of its own")
  func exemptionNeedsReason() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Exempt.swift", 
      """
      if engine == .i2cs {} // device-neutral:
      // device-neutral
      if engine == .i2 {}
      if engine == .i2 {} // device-neutral: a protocol fact
      if engine == .i2 {} // device-neutral: engine-literal:
      if engine == .i2 {} // device-neutral: no-such-rule: a protocol fact

      """)

    let (status, output) = try fixture.run()

    #expect(status == .failed)
    #expect(try fixture.found().map { "\($0.line) \($0.rule)" } == [
      "1 exemption-reason", "1 engine-literal", "2 exemption-reason", "3 engine-literal",
      "4 exemption-reason", "4 engine-literal", "5 exemption-reason", "5 engine-literal",
      "6 exemption-reason", "6 engine-literal",
    ])
    #expect(output.contains("Exempt.swift:1: exemption-reason"))
  }

  @Test("an exemption excuses only the rule it names")
  func exemptionNamesItsRule() throws {
    let fixture = Fixture()
    try fixture.write(
      "\(source)/Exempt.swift",
      """
      if info.category == 1 && engine == .i2 {} // device-neutral: engine-literal: a protocol fact
      // device-neutral: identity-comparison: the stub answers for one invented category
      if info.category == 1 && engine == .i2 {}
      let key = ProductKey(0, 0, 0) // device-neutral: identity-comparison: no key
      """)

    #expect(try fixture.found().map { "\($0.line) \($0.rule)" } == ["1 identity-comparison", "3 engine-literal", "4 identity-literal"])
  }

  @Test("a comment alone on a line excuses the next line of code, past blank lines and comments")
  func exemptionFindsItsCode() throws {
    let fixture = Fixture()
    try fixture.write(
      "\(source)/Exempt.swift",
      """
      // device-neutral: engine-literal: a protocol fact

      // a note about it
      /* and another */
      if engine == .i2 {}
      if engine == .i3 {}

      """)

    #expect(try fixture.found().map { "\($0.line) \($0.rule)" } == ["6 engine-literal"])
    let uses = try DeviceConditionalsCheck.scan(in: fixture.directory.url).exemptions
    #expect(uses.map { "\($0.rule) \($0.code)" } == ["engine-literal if engine == .i2 {}"])
  }

  @Test("a comment alone with no code after it excuses nothing and is a finding")
  func exemptionWithoutCode() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Exempt.swift", "if engine == .i2 {} // device-neutral: engine-literal: x\n// device-neutral: engine-literal: nothing follows\n\n")

    #expect(try fixture.found().map { "\($0.line) \($0.rule)" } == ["2 exemption-reason"])
    #expect(try DeviceConditionalsCheck.scan(in: fixture.directory.url).exemptions.map(\.code) == ["if engine == .i2 {}"])
  }

  @Test("an exemption can excuse an enumeration of kinds, by its rule")
  func exemptionOfEnum() throws {
    let fixture = Fixture()
    try fixture.write(
      "\(source)/Kinds.swift",
      """
      // device-neutral: device-kind-enum: the invented demo's own kinds
      enum Kind { case dimmer, relay }
      // device-neutral: engine-literal: not the enum's rule
      enum Other { case dimmer, relay }

      """)

    #expect(try fixture.found().map { "\($0.line) \($0.rule)" } == ["4 device-kind-enum"])
  }

  @Test("an allow-list entry excuses a known line, a new line fails, and a stale entry fails")
  func allowList() throws {
    let fixture = Fixture()
    try fixture.write("\(source)/Sample.swift", "if engine == .i2cs { print(1) }\n")
    #expect(try fixture.run(update: true).status == .passed)

    var (status, output) = try fixture.run()
    #expect(status == .passed, "\(output)")
    #expect(output.contains("1 known"))

    try fixture.write("\(source)/Other.swift", "if info.category == 1 {}\n")
    (status, output) = try fixture.run()
    #expect(status == .failed)
    #expect(output.contains("Other.swift:1: identity-comparison"))
    #expect(!output.contains("Sample.swift"))

    try fixture.write("\(source)/Other.swift", "")
    try fixture.write("\(source)/Sample.swift", "")
    (status, output) = try fixture.run()
    #expect(status == .failed)
    #expect(output.contains("no longer found, so remove it"))
  }

  @Test("an allow-list line that isn't an entry is refused")
  func refusesMalformed() throws {
    let fixture = Fixture()
    try fixture.write("allowlist.txt", "not an entry\n")
    #expect(throws: CheckFailure.self) { try fixture.run() }
  }

  @Test("ignores comments and strings, and reads interpolations")
  func commentsStringsInterpolations() throws {
    let fixture = Fixture()
    #expect(try fixture.rules(of: "// if device.category == 2 {}\nlet s = \"device.category == 2\"\n/* engine == .i2 */\n") == [])
    #expect(try fixture.rules(of: "print(\"\\(device.category == 2 ? 1 : 0)\")\n") == ["identity-comparison"])
  }

  @Test("passes on this repository, within its allow-list")
  func repositoryPasses() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let console = RecordingConsole()

    #expect(try DeviceConditionalsCheck().run(in: root, console: console) == .passed, "\(console.output)")
  }
}
