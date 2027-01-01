import Foundation
import RepoCheckSupport
import Testing

@testable import RepoChecks

// A made-up catalog: a pump and a modem the libraries talk through.
private let catalog = """
  {
    "devices": [
      {
        "model": "9801", "name": "Garden Pump", "aliases": ["GardenLinc"],
        "capabilities": [{"kind": "groupEvents", "events": [{"event": "flooded"}]}, {"kind": "pumping"}],
        "commandSets": [{"commandSet": "gardenPump"}]
      },
      {"model": "9899", "name": "Window Modem", "capabilities": [{"kind": "modem"}]}
    ],
    "commandSets": [
      {
        "id": "gardenPump",
        "operatingFlags": [{"name": "primeFirst"}],
        "standardCommands": [{"name": "startPump"}, {"name": "beep"}],
        "groupTypes": [{"name": "spout", "kind": "pump", "actions": [{"name": "on"}, {"name": "drain"}]}]
      }
    ]
  }
  """

private let categories = """
  public struct DeviceCategory {
    public static let networkBridges = DeviceCategory(rawValue: 0x03)
    /// Pumps.
    public static let gardenControl = DeviceCategory(rawValue: 0x04)
  }

  """

private let core = "Packages/InsteonCore/Sources/InsteonCore"

private struct Fixture {
  let directory = try! ScratchDirectory()

  init(catalog text: String = catalog, categories definitions: String = categories) throws {
    try write(DeviceVocabularyCheck.catalogFile, text)
    try write(DeviceConditionalsCheck.categoryFile, definitions)
  }

  func write(_ relative: String, _ text: String) throws {
    try directory.write(text, to: relative)
  }

  func run() throws -> (status: CheckStatus, lines: [String]) {
    let console = RecordingConsole()
    let status = try DeviceVocabularyCheck().run(in: directory.url, console: console)
    return (status, console.output.split(separator: "\n").map(String.init))
  }

  /// The rules a line breaks, written in a source file of its own.
  func rules(of code: String, at path: String = core + "/Snippet.swift") throws -> [String] {
    try write(path, code + "\n")
    let found = try DeviceVocabularyCheck().problems(in: directory.url, words: DeviceVocabularyCheck.words(in: directory.url))
    return found.map { $0.components(separatedBy: ": ")[1] }
  }
}

@Suite("check-device-vocabulary")
struct DeviceVocabularyCheckTests {
  @Test("refuses a string that is a name the catalog defines", arguments: [
    #"let c = commands.standardCommand(named: "startPump")"#,
    #"if event.rawValue == "flooded" {}"#,
    #"switch type.name { case "spout": break }"#,
    #"let action: SettingName = "drain""#,
    #"let kind = DeviceGroupKind(rawValue: "pump")"#,
    #"let text = "\(name(of: "startPump")) ran""#,
    ##"let raw = #"startPump"#"##,
    "let long = \"\"\"\n  startPump\n  \"\"\"",
  ])
  func refusesCatalogNames(code: String) throws {
    #expect(try Fixture().rules(of: code) == ["catalog-name"])
  }

  @Test("refuses a group kind or capability as a member", arguments: [
    "if group.kind == .pump {}", "let kinds: Set<Kind> = [.pump]", "if kinds.contains(.pump) {}",
    "if type.kind != GroupType.Kind.pump {}", "if case .pumping = capability {}",
    "if kind.rawValue == GroupType.Kind.pump.rawValue {}",
  ])
  func refusesKinds(code: String) throws {
    #expect(try Fixture().rules(of: code) == ["group-kind"])
  }

  @Test("lets only the files that define the protocol's commands use the catalog's names, and never branch on a category")
  func commandDefinitions() throws {
    let definitions = "Packages/InsteonProtocol/Sources/InsteonProtocol/Commands/CommandDefinition+S.swift"
    let beside = "Packages/InsteonProtocol/Sources/InsteonProtocol/Commands/S.swift"
    let code = #"static let all = [define(name: "startPump", title: "Garden Pump Control"), .pump]"#
    #expect(try Fixture().rules(of: code, at: definitions) == [])
    #expect(try Fixture().rules(of: code, at: beside) == ["group-kind", "catalog-name", "product-name"])
    #expect(try Fixture().rules(of: "if device.category == .gardenControl {}", at: definitions) == ["category"])
  }

  @Test("tells a kind on a line of its own from a property of the line before")
  func linesOfTheirOwn() throws {
    #expect(try Fixture().rules(of: "let kinds: [Kind] = [\n  .pump,\n  .pumping\n]") == ["group-kind", "group-kind"])
    #expect(try Fixture().rules(of: "let pump = station\n  .pump\n  .level") == [])
  }

  @Test("leaves a screen's button alone, but not a group's kind")
  func buttons() throws {
    #expect(try Fixture().rules(of: ".toggleStyle(.button)", at: "Apps/InsteonApp/Sources/InsteonAppUI/S.swift") == [])
    #expect(try Fixture().rules(of: "self.button = other.button") == [])
    #expect(try Fixture().rules(of: #"case "button": number"#) == [])
    for code in [
      "if group.kind == .button {}", "case .button: 1", "[.button].contains(group.kind)", "if .button == group.kind {}",
      "if kind == GroupType.Kind.button {}",
    ] {
      #expect(try Fixture().rules(of: code) == ["group-kind"], "\(code)")
    }
    for code in [#"DeviceGroupKind(rawValue: "button")"#, #"if group.kind.rawValue == "button" {}"#] {
      #expect(try Fixture().rules(of: code) == ["catalog-name"], "\(code)")
    }
  }

  @Test("lets an interface show a plain word the catalog also uses, but not a compound name")
  func plainWords() throws {
    let app = "Apps/InsteonApp/Sources/InsteonAppUI/S.swift"
    #expect(try Fixture().rules(of: #"let status = "drain""#, at: app) == [])
    #expect(try Fixture().rules(of: #"let command = "startPump""#, at: app) == ["catalog-name"])
    #expect(try Fixture().rules(of: #"let status = "drain""#) == ["catalog-name"])
  }

  @Test("refuses a category as a member, compared or not", arguments: [
    "let c = DeviceCategory.gardenControl", "if [.gardenControl].contains(it) {}", "case .gardenControl: break",
    "if category.rawValue == DeviceCategory.gardenControl.rawValue {}",
  ])
  func refusesCategories(code: String) throws {
    #expect(try Fixture().rules(of: code) == ["category"])
  }

  @Test("leaves the protocol's own words, properties, coding keys, comments and longer strings alone", arguments: [
    #"let c: SettingName = "beep""#, #"let on: SettingName = "on""#, "if target == .modem {}", "if category == .networkBridges {}",
    "self.pump = other.pump", "let p = pumps[0].pump", "try container.encode(pump, forKey: .pump)", #"// "startPump" and .pump"#,
    #"let text = "Run startPump first""#, "let startPump = 1",
  ])
  func leavesProtocolWords(code: String) throws {
    #expect(try Fixture().rules(of: code) == [])
  }

  @Test("says where, which rule and what to do instead")
  func reports() throws {
    let fixture = try Fixture()
    try fixture.write("\(core)/Pump.swift", "\nif kind == .pump {}\n")
    let (status, lines) = try fixture.run()
    #expect(status == .failed)
    #expect(lines == ["\(core)/Pump.swift:2: group-kind: names .pump; ask what the group's type does, such as its actions and state, not what kind it is"])
  }

  @Test("reads every package and app, a new one too", arguments: [
    "Packages/InsteonProtocol/Sources/InsteonProtocol/S.swift", "Packages/InsteonService/Sources/InsteonService/S.swift",
    "Packages/InsteonSomethingNew/Sources/InsteonSomethingNew/S.swift", "Apps/InsteonApp/Sources/InsteonAppUI/S.swift",
  ])
  func readsByDefault(path: String) throws {
    #expect(try Fixture().rules(of: "if kind == .pump {}", at: path) == ["group-kind"])
  }

  @Test("leaves tests and the demo network's invented catalog alone", arguments: [
    "Packages/InsteonCore/Tests/InsteonCoreTests/S.swift", "Packages/InsteonDemo/Sources/InsteonDemo/DemoCatalog.swift",
  ])
  func leavesFixtures(path: String) throws {
    #expect(try Fixture().rules(of: #"let kind: Kind = .pump; let name = "startPump""#, at: path) == [])
  }

  @Test("holds the catalog's reader to naming a category only in the fallback")
  func catalogReader() throws {
    let reader = "Packages/InsteonDeviceCatalog/Sources/InsteonDeviceCatalog"
    #expect(try Fixture().rules(of: #"let k = Kind(rawValue: "pump")"#, at: "\(reader)/GroupType.swift") == [])
    #expect(try Fixture().rules(of: "return category == .gardenControl", at: "\(reader)/DeviceDescription.swift") == ["category"])
    for code in [
      "return category == 0x01 || category == 0x02", "if 4 == identity.category {}", "if category.rawValue != 4 {}",
      "switch description.category {", "let pumps = DeviceCategory(rawValue: 0x04)", "let pumps = DeviceCategory(4)",
      "return [0x01, 0x02].contains(category)", "if (0x01...0x02).contains(category.rawValue) {}", "if category?.rawValue == 0x01 {}", "switch (category, subcategory) {", "switch (engine, identity.category) {",
      "let pumps: DeviceCategory = 0x04", "let pumps: Set<DeviceCategory> = [0x04, 0x05]", "if case 0x04 = category {}",
    ] {
      #expect(try Fixture().rules(of: code, at: "\(reader)/DeviceDescription.swift") == ["category"], "\(code)")
    }
    for code in ["if identity.category == category {}", "subcategory == 0x01", "category: DeviceCategory(rawValue: byte)"] {
      #expect(try Fixture().rules(of: code, at: "\(reader)/DeviceDescription.swift") == [], "\(code)")
    }
    #expect(try Fixture().rules(of: "case .gardenControl: .pump", at: "\(reader)/CategoryFallback.swift") == ["category"])
  }

  @Test("refuses a product in the code of a package that speaks the protocol, but not in its comments", arguments: [
    #"if name == "Garden Pump" {}"#, #"if name.hasPrefix("GardenLinc 9") {}"#, "let gardenPump = 1", "let model = 9801",
  ])
  func refusesProducts(code: String) throws {
    let wire = "Packages/InsteonProtocol/Sources/InsteonProtocol/S.swift"
    #expect(try Fixture().rules(of: code, at: wire) == ["product-name"])
    #expect(try Fixture().rules(of: "/// Seen on a GardenLinc 9801.\nlet id = 1", at: wire) == [])
    #expect(try Fixture().rules(of: "let primeFirst = \"Window Modem\"", at: wire) == [])
  }

  @Test("fails when its sources give no words, rather than passing blind")
  func failsWithoutWords() throws {
    #expect(throws: CheckFailure.self) { try Fixture(catalog: "{}").run() }
    #expect(throws: CheckFailure.self) { try Fixture(categories: "").run() }
    #expect(throws: CheckFailure.self) { try Fixture(catalog: "[]").run() }
  }
}
