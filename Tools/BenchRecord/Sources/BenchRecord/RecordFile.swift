import Foundation
import InsteonDeviceCatalog

extension BenchRecord {
  /// A digest that tells two catalogs apart (FNV-1a, 64 bits). It guards against a file replaced
  /// during a run, not against forgery.
  public static func digest(of data: Data) -> String {
    let hash = data.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    return String(hash, radix: 16)
  }

  /// Reads the record's catalog, and refuses one that changed after the run started.
  public func loadCatalog() throws -> DeviceCatalog {
    let data = try Data(contentsOf: URL(fileURLWithPath: catalog))
    guard Self.digest(of: data) == catalogDigest else {
      throw BenchFailure.refused("The catalog changed after the run started. Put it back, or start a new record.")
    }
    return try DeviceCatalog(json: data)
  }
}

/// The file a bench record is kept in: outside any git repository and readable only by its owner.
public struct RecordFile: Sendable {
  public let url: URL

  public init(url: URL) {
    self.url = url
  }

  /// Refuses a file that holds private facts and sits in a git repository.
  static func requireOutsideRepository(_ url: URL, _ instead: String) throws {
    var directory = url.deletingLastPathComponent().resolvingSymlinksInPath()
    while directory.path != "/" {
      guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) else {
        throw BenchFailure.refused("\(url.path) is in a git repository. \(instead)")
      }
      directory.deleteLastPathComponent()
    }
  }

  /// Writes a new record, and refuses to replace one.
  public func create(_ record: BenchRecord) throws {
    guard !FileManager.default.fileExists(atPath: url.path) else {
      throw BenchFailure.refused("\(url.path) exists. Give each run a record of its own.")
    }
    try write(record)
  }

  public func read() throws -> BenchRecord {
    do {
      return try JSONDecoder().decode(BenchRecord.self, from: Data(contentsOf: url))
    } catch {
      throw BenchFailure.refused("\(url.path) can't be read as a bench record.")
    }
  }

  /// Changes the record. A lock on its directory is held from the read to the write, so two
  /// commands run at once don't lose each other's marks.
  public func update(_ change: (inout BenchRecord) throws -> Void) throws {
    let lock = open(url.deletingLastPathComponent().path, O_RDONLY)
    guard lock >= 0, flock(lock, LOCK_EX) == 0 else {
      throw BenchFailure.refused("The directory of \(url.path) can't be locked.")
    }
    defer { close(lock) }

    var record = try read()
    try change(&record)
    try write(record)
  }

  func write(_ record: BenchRecord) throws {
    try Self.requireOutsideRepository(url, "Keep the record outside, with the backups.")

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(record).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}
