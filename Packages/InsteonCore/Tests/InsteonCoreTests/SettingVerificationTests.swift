import Testing
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonProtocol

/// A setting says how sure the catalog is of it, so a page can warn before a person trusts or writes a value nobody
/// has checked. The catalog here is invented.
@Suite(.timeLimit(.minutes(1)))
struct SettingVerificationTests {
  private let commands = CommandSet(
    id: "example",
    name: "Example",
    summary: "An invented command set.",
    operatingFlags: [
      OperatingFlag(name: "hum", summary: "Hums.", query: .operatingFlags, bit: 0x02, on: 0x0A, off: 0x0B),
      OperatingFlag(name: "glow", summary: "Glows.", query: .operatingFlags, bit: 0x04, on: 0x04, off: 0x05, verification: Verification(status: .inferred)),
      OperatingFlag(name: "buzz", summary: "Buzzes.", query: .operatingFlags, bit: 0x08, on: 0x06, off: 0x07, verification: Verification(status: .conflicting))
    ],
    readings: [OperatingReading(name: "murmur", summary: "A murmur.", query: .operatingFlags, verification: Verification(status: .observed))],
    extendedSettings: ExtendedSettings(isPerButton: false, values: [SettingValue(name: "linger", summary: "Lingers.", position: 3, verification: Verification(status: .inferred))])
  )

  private func verification(of name: String) throws -> String {
    let item = try #require(commands.settingItems.first { $0.name.rawValue == name })
    return SettingPresentation.setting(for: item, in: commands).verification
  }

  @Test func aSettingCarriesTheStatusOfTheFlagReadingOrValueItComesFrom() throws {
    #expect(try verification(of: "hum") == "documented")
    #expect(try verification(of: "glow") == "inferred")
    #expect(try verification(of: "buzz") == "conflicting")
    #expect(try verification(of: "murmur") == "observed")
    #expect(try verification(of: "linger") == "inferred")
  }

  @Test func aSettingBuiltWithoutAStatusIsDocumented() {
    let setting = DeviceSetting(key: "k", label: "K", section: nil, summary: "s", isAdvanced: false, isWritable: false, isPerButton: false, control: .toggle)
    #expect(setting.verification == "documented")
  }
}
