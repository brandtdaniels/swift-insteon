import Testing

@testable import BenchRecord

@Suite("What a device's checklist holds")
struct BenchItemTests {
  private func items(firmware: UInt8 = 0x41, subcategory: UInt8 = 0x7B) throws -> [String: BenchItem.Kind] {
    let device = BenchDevice(name: "sparkler", category: 0x01, subcategory: subcategory, firmware: firmware)
    return Dictionary(uniqueKeysWithValues: device.items(in: try BenchCatalog.catalog()).map { ($0.name, $0.kind) })
  }

  @Test("every flag, reading, setting, write and command the catalog lists is an item")
  func everyEntry() throws {
    let catalogItems = try items().filter { !$0.key.hasPrefix("read/") }

    #expect(catalogItems == [
      "flag/sparkle": .setting,
      "flag/silence": .test,
      "flag/sealed": .test,
      "flag/glitter": .test,
      "reading/sparkCount": .test,
      "flagCommand/sealOn": .offLimits,
      "value/lingerTime": .setting,
      "value/sparkBits": .setting,
      "value/sparkNoise": .test,
      "write/fuse": .setting,
      "command/sparkNow": .test,
      "command/answer": .test,
      "command/eraseAll": .offLimits,
      "extended/newerThing": .offLimits,
      "serial/openPairing": .setting
    ])
  }

  @Test("the standard reads are items, apart from one the catalog lists already")
  func standardReads() throws {
    let reads = try Set(items().keys.filter { $0.hasPrefix("read/") })

    #expect(reads == ["read/engineVersion", "read/idRequest", "read/productData", "read/status", "read/allLinkDatabase"])
  }

  @Test("the firmware version chooses the command set")
  func firmware() throws {
    let old = try items(firmware: 0x42)

    #expect(old["command/sparkOnce"] == .test)
    #expect(old["flag/sparkle"] == nil)
  }

  @Test("a device the catalog doesn't describe has the standard reads and its category's commands to test")
  func undescribed() throws {
    let items = try items(subcategory: 0x7C)

    #expect(items["read/ping"] == .test)
    #expect(items.keys.contains { $0.hasPrefix("command/") })
    #expect(items.values.allSatisfy { $0 == .test })
  }

  @Test("a value whose byte holds guarded flags names them")
  func guardedFlags() throws {
    let items = try BenchCatalog.record().devices[0].items(in: BenchCatalog.catalog())

    #expect(items.first { $0.name == "value/sparkBits" }?.guardedFlags == ["silence", "sealed"])
    #expect(items.first { $0.name == "value/lingerTime" }?.guardedFlags == [])
  }
}
