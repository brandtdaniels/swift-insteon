import Foundation
import Testing
@testable import InsteonProtocol

/// The engine traits are defined once, agree with the commands' minimum engines and are what the
/// documentation's table says.
struct InsteonEngineTraitTests {

  @Test(arguments: [(UInt8(0x00), InsteonEngine.i1), (0x01, .i2), (0x02, .i2cs)])
  func readsAnEngineFromItsVersionReply(reply: UInt8, engine: InsteonEngine) {

    #expect(InsteonEngine(rawValue: reply) == engine)

  }

  @Test(arguments: InsteonEngine.allCases)
  func takesRemoteLinkingFromEnterLinkingModesMinimumEngine(engine: InsteonEngine) throws {

    let minimum: InsteonEngine = try #require(StandardDirectCommand.enterLinkingMode(group: 0x01).minimumEngine)

    #expect(engine.has(.takesRemoteLinking) == (engine >= minimum))

  }

  @Test func givesOnlyI2CSTheStricterRules() {

    for trait in [InsteonEngineTrait.requiresChecksum, .rejectsUnlinkedModem, .requiresExtendedFlagWrites] {

      #expect(InsteonEngine.allCases.filter { $0.has(trait) } == [.i2cs])

    }

  }

  @Test(arguments: InsteonEngineTrait.allCases)
  func claimsNothingSeenOnI1(trait: InsteonEngineTrait) {

    #expect(!InsteonEngine.i1.isSeenOnHardware(trait))

  }

  @Test func documentsTheTableTheCodeHolds() throws {

    let article: URL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("../../../Sources/InsteonProtocol/InsteonProtocol.docc/Engines.md")
      .standardizedFileURL
    let written: [String] = try String(contentsOf: article, encoding: .utf8)
      .split(separator: "\n")
      .filter { $0.hasPrefix("|") }
      .map(String.init)

    #expect(written == Self.table)

  }

  /// The table of the article, one row for each trait.
  static var table: [String] {

    let names: [InsteonEngine] = InsteonEngine.allCases
    var rows: [String] = [
      "| Trait | " + names.map(\.name).joined(separator: " | ") + " |",
      "| --- |" + String(repeating: " --- |", count: names.count),
    ]

    for trait in InsteonEngineTrait.allCases {

      let cells: [String] = names.map { (engine: InsteonEngine) -> String in
        (engine.has(trait) ? "Yes" : "No") + (engine.isSeenOnHardware(trait) ? ", seen" : ", untested")
      }

      rows.append("| \(title(trait)) | " + cells.joined(separator: " | ") + " |")

    }

    return rows

  }

  private static func title(_ trait: InsteonEngineTrait) -> String {

    switch trait {
    case .reportsItsVersion: "Reports its own version (`0x00`, `0x01`, `0x02`)"
    case .takesRemoteLinking: "Takes Enter Linking Mode"
    case .readsDatabaseByRecord: "Database read and written by record"
    case .requiresChecksum: "Requires a checksum"
    case .rejectsUnlinkedModem: "Rejects a modem it isn't linked to"
    case .requiresExtendedFlagWrites: "Set Operating Flags only as extended"
    }

  }

}
