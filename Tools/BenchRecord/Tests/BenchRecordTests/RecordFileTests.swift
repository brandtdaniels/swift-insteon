import Foundation
import Testing

@testable import BenchRecord

@Suite("The record's file")
final class RecordFileTests {
  private let directory: URL

  init() throws {
    directory = FileManager.default.temporaryDirectory.appendingPathComponent("bench-record-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  deinit {
    try? FileManager.default.removeItem(at: directory)
  }

  @Test("a record reads back as it was written, readable only by its owner")
  func roundTrip() throws {
    let file = RecordFile(url: directory.appendingPathComponent("record.json"))
    let record = try BenchCatalog.finishedRecord()

    try file.create(record)

    #expect(try file.read() == record)
    let mode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)
  }

  @Test("an existing record isn't replaced by a new one")
  func existing() throws {
    let file = RecordFile(url: directory.appendingPathComponent("record.json"))
    try file.create(BenchCatalog.record())

    #expect(throws: BenchFailure.self) { try file.create(BenchCatalog.finishedRecord()) }
  }

  @Test("a record inside a git repository is refused, through a symbolic link too")
  func insideRepository() throws {
    let nested = directory.appendingPathComponent("repository/notes", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    // A worktree's .git is a file, and a clone's a directory; either marks a repository.
    try Data().write(to: directory.appendingPathComponent("repository/.git"))
    let link = directory.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: nested)

    for parent in [nested, link] {
      let file = RecordFile(url: parent.appendingPathComponent("record.json"))
      #expect(throws: BenchFailure.self) { try file.create(BenchCatalog.record()) }
      #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }
  }

  @Test("marks made at the same time are all kept")
  func concurrentUpdates() throws {
    let file = RecordFile(url: directory.appendingPathComponent("record.json"))
    try file.create(BenchCatalog.record())
    let catalog = try BenchCatalog.catalog()
    let names = ["read/engineVersion", "read/idRequest", "read/productData", "read/status", "command/sparkNow"]

    DispatchQueue.concurrentPerform(iterations: names.count) { index in
      try? file.update { try $0.mark([names[index]], of: "sparkler", as: BenchMark(outcome: .passed), in: catalog) }
    }

    #expect(try Set(file.read().devices[0].marks.keys) == Set(names))
  }

  @Test("a catalog that changed after the run started is refused")
  func changedCatalog() throws {
    let url = directory.appendingPathComponent("catalog.json")
    let data = Data(BenchCatalog.json.utf8)
    try data.write(to: url)
    let record = BenchRecord(commit: BenchCatalog.commit, repository: "/invented", catalog: url.path, catalogDigest: BenchRecord.digest(of: data))

    #expect(throws: Never.self) { try record.loadCatalog() }
    try (data + Data(" ".utf8)).write(to: url)
    #expect(throws: BenchFailure.self) { try record.loadCatalog() }
  }

  @Test("a file that isn't a record is refused")
  func damaged() throws {
    let url = directory.appendingPathComponent("record.json")
    try Data("{}".utf8).write(to: url)

    #expect(throws: BenchFailure.self) { try RecordFile(url: url).read() }
  }
}
