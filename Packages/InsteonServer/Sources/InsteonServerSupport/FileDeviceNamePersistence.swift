import Foundation
import InsteonHTTP
import InsteonCore
import InsteonService

/// Keeps what people call their devices in a JSON file readable only by the current user.
///
/// The file sits beside the state file, because the state file's format is the device network's. It holds
/// each named device's address, name and room. A file that can't be read, is in a newer format or is not
/// a regular file is left as it is.
struct FileDeviceNamePersistence: DeviceNamePersisting {
  let url: URL

  /// The names file for a state file: the same directory and name, ending in `-names.json`.
  static func url(besideState statePath: String) -> URL {
    let state = URL(fileURLWithPath: statePath)
    return state.deletingLastPathComponent().appendingPathComponent(state.deletingPathExtension().lastPathComponent + "-names.json")
  }

  private var file: PrivateJSONFile<DeviceNameDocument> { PrivateJSONFile(url: url, accepts: { $0.version == 1 && (try? $0.labels()) != nil }) }

  func load() async throws -> [InsteonAddress: DeviceLabel]? {
    try file.load()?.labels()
  }

  func save(_ labels: [InsteonAddress: DeviceLabel]) async throws {
    try file.save(DeviceNameDocument(labels))
  }
}

/// What the names file holds.
struct DeviceNameDocument: Codable, Sendable {
  struct Device: Codable, Sendable {
    let address: String
    let name: String?
    let room: String?
  }

  /// The file's format.
  var version = 1
  var devices: [Device]

  struct Unreadable: Error {}

  init(_ labels: [InsteonAddress: DeviceLabel]) {
    devices = labels.map { Device(address: $0.key.description, name: $0.value.name, room: $0.value.room) }.sorted { $0.address < $1.address }
  }

  /// - Throws: An error when a record isn't a device's name.
  func labels() throws -> [InsteonAddress: DeviceLabel] {
    var labels: [InsteonAddress: DeviceLabel] = [:]
    for device in devices {
      guard let address = InsteonAddress(device.address), let label = DeviceLabel(name: device.name, room: device.room) else { throw Unreadable() }
      labels[address] = label
    }
    return labels
  }
}
