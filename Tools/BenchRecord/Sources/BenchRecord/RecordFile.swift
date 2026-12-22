import Foundation

/// The file a bench record is kept in: outside any git repository and readable only by its owner.
public struct RecordFile {
  public let url: URL

  public init(url: URL) {
    self.url = url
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

  public func write(_ record: BenchRecord) throws {
    var directory = url.deletingLastPathComponent().resolvingSymlinksInPath()
    while directory.path != "/" {
      guard !FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) else {
        throw BenchFailure.refused("\(url.path) is in a git repository. Keep the record outside, with the backups.")
      }
      directory.deleteLastPathComponent()
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(record).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}
