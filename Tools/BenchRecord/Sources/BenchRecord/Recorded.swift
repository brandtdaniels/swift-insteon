import Foundation

extension BenchRecord {
  /// Whether the catalog already holds a test of this identity on this firmware version, in which
  /// case testing another unit of it teaches nothing.
  public static func isRecorded(_ device: BenchDevice, inCatalog data: Data) throws -> Bool {
    let catalog = try JSONDecoder().decode(RecordedCatalog.self, from: data)
    let identity = [device.category, device.subcategory, device.firmware].map(hex)
    return catalog.devices.flatMap { $0.commandSupport ?? [] }
      .contains { [$0.category, $0.subcategory, $0.firmware] == identity }
  }

  private struct RecordedCatalog: Decodable {
    struct Device: Decodable {
      struct Support: Decodable {
        let category: String
        let subcategory: String
        let firmware: String
      }
      let commandSupport: [Support]?
    }
    let devices: [Device]
  }
}
