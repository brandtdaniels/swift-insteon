import Foundation
import Testing

@testable import BenchRecord

@Suite("The catalog's record of what one firmware version supports")
struct SupportExportTests {
  private struct Record: Decodable {
    struct Result: Decodable {
      var item: String
      var reason: String
    }

    var firmware: String
    var supported: [String]
    var notSupported: [Result]
    var notTested: [Result]
  }

  private func export(_ record: BenchRecord) throws -> Record {
    let text = try record.support(for: "sparkler", observedWith: "An invented Hub", head: BenchCatalog.commit, in: BenchCatalog.catalog())
    return try JSONDecoder().decode(Record.self, from: Data(text.utf8))
  }

  @Test("it is refused while any item is unmarked")
  func unmarked() throws {
    var record = try BenchCatalog.finishedRecord()
    record.devices[0].marks["command/answer"] = nil

    #expect(throws: BenchFailure.unresolved(["sparkler: command/answer"])) { _ = try export(record) }
  }

  @Test("every item has one result, and only a passed one is supported")
  func results() throws {
    var record = try BenchCatalog.finishedRecord()
    let catalog = try BenchCatalog.catalog()
    try record.mark(["command/answer"], of: "sparkler", as: BenchMark(outcome: .unsupported, note: "Refused"), replacing: true, in: catalog)
    try record.mark(["command/sparkNow"], of: "sparkler", as: BenchMark(outcome: .skipped, note: "No time"), replacing: true, in: catalog)

    let exported = try export(record)
    let items = try record.device(named: "sparkler").items(in: catalog).map(\.name)

    #expect(exported.firmware == "0x41")
    #expect(exported.notSupported.map(\.item) == ["command/answer"])
    #expect(exported.notTested.first { $0.item == "command/sparkNow" }?.reason == "skipped: No time")
    #expect(exported.notTested.contains { $0.item == "command/eraseAll" })
    #expect((exported.supported + exported.notSupported.map(\.item) + exported.notTested.map(\.item)).sorted() == items.sorted())
  }
}
