import Foundation

extension BenchRecord {
  /// How many items the catalog's test of this identity on this firmware version left untested, or
  /// `nil` when it records none. Another unit of it teaches only those.
  public static func untestedInCatalog(_ device: BenchDevice, data: Data) throws -> Int? {
    let catalog = try JSONDecoder().decode(RecordedCatalog.self, from: data)
    let identity = [device.category, device.subcategory, device.firmware].map(hex)
    return catalog.devices.flatMap { $0.commandSupport ?? [] }
      .filter { [$0.category, $0.subcategory, $0.firmware] == identity }
      .map { $0.notTested?.count ?? 0 }
      .min()
  }

  private struct RecordedCatalog: Decodable {
    struct Device: Decodable {
      struct Support: Decodable {
        struct Item: Decodable {}
        let category: String
        let subcategory: String
        let firmware: String
        let notTested: [Item]?
      }
      let commandSupport: [Support]?
    }
    let devices: [Device]
  }
}
