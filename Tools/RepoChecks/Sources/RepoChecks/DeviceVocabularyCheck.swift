import Foundation
import RepoCheckSupport

/// Checks that no code outside the catalog's reader names what only the catalog defines.
///
/// `repo-check device-neutral` rules out products and operating flags, and
/// `repo-check device-conditionals` rules out comparing a device's identity. This rules out the
/// words left to know a device by. The words come from the bundled catalog and InsteonProtocol's
/// categories as the check runs, so a device added to the catalog is held out of the code from
/// then on. The rules, each on a line of code, comments left out:
///
/// - `catalog-name`: a string literal that is the name of a command, action, event, reading,
///   report, group type, group kind or capability in the catalog. Code takes the name from the
///   device's profile instead. In an interface, a name that is one lowercase word, such as
///   `open`, is left alone, since it's also a word an interface shows or sends;
///   `repo-check cli-thin` holds device behavior out of those.
/// - `group-kind`: a group kind or capability as a member, such as `.fan`.
/// - `category`: a category as a member, such as `.climateControl`, compared or not. The catalog's
///   reader is held to it too, and names none either. Elsewhere it may
///   not compare a category with a number or switch on one either, which
///   `repo-check device-conditionals` refuses in every other package.
/// - `product-name`: a product's name, alias, model or command set in the code or strings of the
///   packages `device-neutral` doesn't read. Their comments may name the product a fact was seen on.
///
/// It reads every Swift source under `Packages` and `Apps`, so a new package or app is read by
/// default, apart from tests, the catalog's reader (but for `category`) and the demo network, whose
/// invented catalog has to name its commands. ``commandDefinitions`` is read only for `category`, since
/// the protocol names its own commands there, as the Insteon Developer's Guide does. The words in ``protocolNames``, ``protocolMembers``
/// and ``modemCategories`` are the protocol's own. There is no allow-list and no exemption
/// comment: a finding fails.
public struct DeviceVocabularyCheck: RepoCheck {
  public init() {}

  static let checked = ["Packages", "Apps"]

  static let catalogPackage = "Packages/InsteonDeviceCatalog/"

  static let catalogFile = catalogPackage + "Sources/InsteonDeviceCatalog/Resources/catalog.json"

  /// The packages whose catalog is invented.
  static let fixturePackages = ["Packages/InsteonDemo/"]

  /// The start of each file where the protocol defines its commands, some of which share a name with a product or a
  /// group kind the catalog has.
  static let commandDefinitions = "Packages/InsteonProtocol/Sources/InsteonProtocol/Commands/CommandDefinition"

  /// The names in the catalog that are the protocol's or an interface's own: the standard
  /// commands of the Insteon Developer's Guide, what the libraries talk through, the key of a
  /// button's number, a level that's only on or off, and the message a battery-powered device sends.
  static let protocolNames: Set<String> = [
    "beep", "button", "factoryReset", "heartbeat", "hub", "hubPro", "instantChange", "lightOffFast", "lightOnFast", "modem",
    "off", "on", "onOff"
  ]

  /// The group kinds and capabilities that are also members of other types: what the libraries talk
  /// through, the messages the protocol has, and a button on a screen. A library shows
  /// no screen, so `.button` is refused there all the same.
  static let protocolMembers: Set<String> = ["button", "groupEvents", "heartbeat", "hub", "hubPro", "modem", "onOff"]

  /// The category of the modems the libraries talk through.
  static let modemCategories: Set<String> = ["networkBridges"]

  struct Words {
    var names: Set<String> = []
    var kinds: Set<String> = []
    var categories: Set<String> = []
    var products: [String: (anyCase: Bool, spellings: [String])] = [:]
  }

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try problems(in: root, words: Self.words(in: root))

    console.write(
      found.isEmpty ? "No code outside the catalog's reader names what only the catalog defines." : found.joined(separator: "\n"))

    return CheckStatus(findings: found)
  }

  /// The words ruled out. A source that gives none is a failure, so the check can't go blind.
  static func words(in root: URL) throws -> Words {
    let url = root.appendingPathComponent(catalogFile)
    let data = try Data(contentsOf: url)
    guard let catalog = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw CheckFailure("\(catalogFile): isn't a JSON object")
    }

    var words = Words()

    for commandSet in catalog["commandSets"] as? [[String: Any]] ?? [] {
      for list in ["standardCommands", "extendedCommands", "serialCommands", "flagCommands", "readings", "directMessages", "groupTypes"] {
        for item in commandSet[list] as? [[String: Any]] ?? [] {
          words.names.formUnion([item["name"] as? String].compactMap(\.self))
        }
      }
      for type in commandSet["groupTypes"] as? [[String: Any]] ?? [] {
        words.kinds.formUnion([type["kind"] as? String].compactMap(\.self))
        words.names.formUnion((type["actions"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
      }
    }

    for device in catalog["devices"] as? [[String: Any]] ?? [] {
      for capability in device["capabilities"] as? [[String: Any]] ?? [] {
        words.kinds.formUnion([capability["kind"] as? String].compactMap(\.self))
        words.names.formUnion((capability["events"] as? [[String: Any]] ?? []).compactMap { $0["event"] as? String })
      }
    }

    words.names.formUnion(words.kinds)

    let definition = PythonPattern(python: #"\bstatic\s+let\s+(\w+)\s*(?::\s*DeviceCategory\s*)?=\s*(?:DeviceCategory|Self)\("#)
    for line in SwiftCodeScanner.lines(in: try TextFile.read(root.appendingPathComponent(DeviceConditionalsCheck.categoryFile))) {
      if let name = definition.search(line.code)?.group(1) { words.categories.insert(name) }
    }

    guard !words.names.isEmpty, !words.kinds.isEmpty, !words.categories.isEmpty else {
      throw CheckFailure("\(catalogFile) and \(DeviceConditionalsCheck.categoryFile) give no names, kinds or categories to rule out")
    }

    words.names.subtract(protocolNames)
    words.kinds.subtract(protocolMembers)
    words.categories.subtract(modemCategories)
    words.products = try DeviceNeutralCheck.forbiddenWords(catalog: url, settings: false)
    return words
  }

  func problems(in root: URL, words: Words) throws -> [String] {
    let kind = Self.member(words.kinds)
    let category = Self.member(words.categories)
    let button = Self.member(["button"])
    let products = words.products.sorted { PythonText.isOrdered($0.key, before: $1.key) }
      .map { (word: $0.key, pattern: DeviceNeutralCheck.pattern(spellings: $0.value.spellings, anyCase: $0.value.anyCase)) }
    var found: [String] = []

    for directory in Self.checked {
      let base = root.appendingPathComponent(directory, isDirectory: true)
      guard FileManager.default.fileExists(atPath: base.path) else { continue }

      for entry in try SourceFiles.entries(under: base) where !entry.isDirectory && entry.components.last!.hasSuffix(".swift") {
        let path = directory + "/" + entry.relativePath
        guard InterfaceSources.isSource([directory] + entry.components),
          !Self.fixturePackages.contains(where: { path.hasPrefix($0) })
        else { continue }

        let isCatalog = path.hasPrefix(Self.catalogPackage)
        let readsProducts = !isCatalog && DeviceNeutralCheck.unreadPackages.contains { path.hasPrefix($0) }

        let isLibrary = InterfaceSources.libraries.contains { path.hasPrefix($0 + "/") }
        var before = ""

        for line in SwiftCodeScanner.lines(in: try TextFile.read(entry.url(under: base))) {
          func report(_ rule: String, _ word: String, _ advice: String) {
            found.append("\(path):\(line.number): \(rule): names \(word); \(advice)")
          }

          // A line that starts with a dot goes on from the one before unless that one is waiting
          // for a value, so its first member is then a property of what came before.
          let trimmed = PythonText.strip(line.code)
          let isContinuation = trimmed.hasPrefix(".") && Self.awaitsValue.search(before) == nil
          let code = isContinuation ? "x" + trimmed : line.code
          if !trimmed.isEmpty { before = trimmed }

          if let name = category?.search(code)?.group(1) {
            report("category", ".\(name)", "read what the device does from its profile or the catalog's category fallback")
          }

          if isCatalog {
            if Self.numberedCategory.search(line.code) != nil {
              report("category", "a category by its number", "read what the device does from its profile or the catalog's category fallback")
            }
            continue
          }

          if path.hasPrefix(Self.commandDefinitions) { continue }

          if let name = (kind?.search(code) ?? (isLibrary ? button?.search(code) : nil))?.group(1) {
            report("group-kind", ".\(name)", "ask what the group's type does, such as its actions and state, not what kind it is")
          }

          if line.strings.contains("button"), Self.kindFromName.search(line.code) != nil {
            report("catalog-name", "\"button\"", "ask what the group's type does, such as its actions and state, not what kind it is")
          }

          for name in line.strings where words.names.contains(name) && (isLibrary || name != name.lowercased()) {
            report("catalog-name", "\"\(name)\"", "take the name from the device's profile or command set, or if it's the protocol's own word, add it to protocolNames in the check")
          }

          if readsProducts {
            let text = ([line.code] + line.strings).joined(separator: "\n")
            for product in products where product.pattern.search(text) != nil {
              report("product-name", product.word, "say it in protocol terms, or put it in the catalog")
            }
          }
        }
      }
    }

    return found
  }

  /// The end of a line whose next line gives a value, such as an array's element.
  private static let awaitsValue = PythonPattern(python: #"^$|(?:[\[({,:=?|&<>]|\b(?:return|case|in|else))$"#)

  /// A kind made from its name.
  private static let kindFromName = PythonPattern(python: #"Kind\(\s*rawValue:|\bkind\b\S*\s*(?:==|!=)"#)

  /// A category compared or matched with a number, made from one, searched for or switched on.
  private static let numberedCategory: PythonPattern = {
    let category = #"\b(?:\w+\??\.)*(?:\w*C|c)ategory\b(?:\??\.rawValue\b)?"#
    let number = #"(?:0[xX][0-9A-Fa-f]+|\d+)\b"#
    let comparison = #"\s*(?:==|!=|~=|<=|>=|<|>)\s*"#
    return PythonPattern(
      python: category + comparison + number + "|" + number + comparison + category
        + #"|\bswitch\s+\(?(?:[^{]*,\s*)?"# + category
        + #"|\bcase\s+\(?"# + number + #"[^=]*=\s*\(?"# + category
        + #"|\.contains\(\s*"# + category
        + #"|\bDeviceCategory\??\s*=\s*"# + number + #"|\bDeviceCategory>?\]?\s*=\s*\["#
        + #"|\bDeviceCategory\(\s*(?:rawValue:\s*)?"# + number)
  }()

  /// A pattern that finds a member by one of the names: after a bare dot, or after the name of a
  /// type, but not a property of a value, such as `self.button`, nor a coding key.
  private static func member(_ names: Set<String>) -> PythonPattern? {
    guard !names.isEmpty else { return nil }
    let list = names.sorted().map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
    return PythonPattern(python: #"(?<!forKey: )(?:(?<![\w)\]?!>}"`])|\b[A-Z]\w*)\.("# + list + #")\b"#)
  }
}
