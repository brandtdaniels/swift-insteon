import Foundation
import Testing
import InsteonProtocol

/// Holds the definitions to the command file, which gives every core of the protocol the same
/// commands. The copy here is the Insteon device catalog's `protocol/commands.json`.
struct CommandFileTests {

  private struct File: Decodable {

    var formatVersion: String
    var commands: [Entry]

  }

  /// A command, as the file and the definitions both state it.
  private struct Entry: Decodable, Equatable {

    struct Verification: Decodable, Equatable {

      var status: String

      private enum CodingKeys: CodingKey {

        case status

      }

    }

    var name: String
    var title: String
    var type: String
    var command1: String
    var command2: String?
    var toAddress: String?
    var categories: Set<String>?
    var requirement: String
    var fromEngine: String?
    var extendedFrom: String?
    var deprecated: Bool?
    var verification: Verification?
    var sources: [String]

  }

  private static func file() throws -> File {

    let url = try #require(Bundle.module.url(forResource: "commands", withExtension: "json", subdirectory: "Resources"))

    return try JSONDecoder().decode(File.self, from: Data(contentsOf: url))

  }

  private static func byte(_ value: UInt8) -> String {

    "0x" + (value < 0x10 ? "0" : "") + String(value, radix: 16, uppercase: true)

  }

  private static func engine(_ engine: InsteonEngine) -> String {

    switch engine {
    case .i1: "i1"
    case .i2: "i2"
    case .i2cs: "i2cs"
    }

  }

  private static func title(of source: CommandDefinition.Source) -> String {

    switch source {
    case .developersGuide: "Insteon Developer's Guide (2009)"
    case .i2csDeveloperNotes: "Insteon Firmware Update i2CS Developer Notes"
    case .i3DeveloperDocumentation: "i3 Paddle/Dial (Insteon Developer Documentation, October 2025)"
    case .shutterDeveloperNotes: "Micro Module Shutter Developer Notes"
    case .fanLincDeveloperNotes: "FanLinc Developer Notes"
    case .outletDeveloperNotes: "On/Off Outlet Developer Notes"
    case .sirenDeveloperNotes: "Siren Module Developer Notes"
    case .thermostatDeveloperNotes: "Thermostat Developer Notes"
    case .wirelessThermostatDeveloperNotes: "Wireless Thermostat Developer Notes"
    case .ezioAdvancedDetails: "EZIOxx Advanced Details"
    case .meterDeveloperNotes: "iMeter Developer Notes"
    case .energyDisplayDeveloperNotes: "Energy Display Developer Notes"
    }

  }

  private static func entry(_ definition: CommandDefinition) -> Entry {

    let type = switch definition.type {
    case .standardDirect: "standardDirect"
    case .extendedDirect: "extendedDirect"
    case .allLink: "allLink"
    case .broadcast: "broadcast"
    }
    let requirement = switch definition.requirement {
    case .allDevices: "allDevices"
    case .someDevices: "someDevices"
    case .category: "category"
    case .optional: "optional"
    }
    let status: String? = switch definition.certainty {
    case .documented: nil
    case .inferred: "inferred"
    case .conflicting: "conflicting"
    }
    let toAddress: String? = switch definition.toAddress {
    case .identity: "identity"
    case .zero: "zero"
    case .group: "group"
    case .groupReport: "groupReport"
    case nil: nil
    }

    return Entry(
      name: definition.name,
      title: definition.title,
      type: type,
      command1: byte(definition.command1),
      command2: definition.command2.map(byte),
      toAddress: toAddress,
      categories: definition.categories.map { Set($0.map { byte($0.rawValue) }) },
      requirement: requirement,
      fromEngine: definition.minimumEngine.map(engine),
      extendedFrom: definition.extendedFrom.map(engine),
      deprecated: definition.isDeprecated ? true : nil,
      verification: status.map { Entry.Verification(status: $0) },
      sources: definition.sources.map(title)
    )

  }

  @Test func theFileAndTheDefinitionsNameTheSameCommands() throws {

    let file = try Self.file()

    // A change of format changes what this test has to read.
    #expect(file.formatVersion == "0.2")
    #expect(file.commands.map(\.name).sorted() == CommandDefinition.all.map(\.name).sorted())

  }

  @Test func eachDefinitionSaysWhatTheFileSays() throws {

    let entries = Dictionary(try Self.file().commands.map { ($0.name, $0) }) { first, _ in first }

    for definition in CommandDefinition.all {

      #expect(Self.entry(definition) == entries[definition.name])

    }

  }

}
