import Foundation
import Testing

@testable import BenchRecord

@Suite("Saying a device may be unplugged")
struct ReleaseTests {
  private static let head = BenchCatalog.commit

  private static func release(_ record: BenchRecord, pending: [PendingRun] = []) throws -> String {
    try record.release("sparkler", head: head, pending: pending, in: BenchCatalog.catalog())
  }

  private static func waiting(_ models: String, tested: String = "", needed: String = "yes", number: Int = 7) throws -> [PendingRun] {
    let body = "## Hardware test\r\n\r\nNeeded: \(needed)\r\n\r\n- Models: \(models)\r\n- Head commit tested: \(tested)\r\n\r\n## Open decisions\r\n\r\nNone"
    let page: [[String: Any]] = [["number": number, "body": body, "head": ["sha": Self.head]]]
    return try PendingRun.waiting(in: JSONSerialization.data(withJSONObject: page), repository: "invented/sparks")
  }

  @Test("a device is released once everything is marked and it is unlinked")
  func released() throws {
    #expect(try Self.release(BenchCatalog.releasableRecord()).hasPrefix("sparkler may be unplugged."))
  }

  @Test("an open catalog item, observation or unlink holds it, and each is named")
  func open() throws {
    var record = try BenchCatalog.releasableRecord()
    record.devices[0].marks["value/lingerTime"] = nil
    record.devices[0].marks["observe/controller"] = nil
    record.devices[0].marks["release/unlinked"] = nil

    #expect(throws: BenchFailure.unresolved(["sparkler: value/lingerTime", "sparkler: observe/controller", "sparkler: release/unlinked"])) {
      try Self.release(record)
    }
  }

  @Test("the observations hold the unlink step too, and the report leaves them out")
  func unlinkNeedsObservations() throws {
    let record = try BenchCatalog.finishedRecord(observed: false)

    #expect(throws: BenchFailure.unresolved(BenchRecord.observations.map { "sparkler: \($0.name)" })) {
      try record.unlinkStep(for: "sparkler", head: Self.head, pending: [], in: BenchCatalog.catalog())
    }
    #expect(throws: Never.self) { try record.report(head: Self.head, result: "Passed.", left: "As found.", in: BenchCatalog.catalog()) }
  }

  @Test("what only a person at the device can learn may be skipped")
  func skippedByHand() throws {
    var record = try BenchCatalog.releasableRecord()
    try record.mark(["observe/controller"], of: "sparkler", as: BenchMark(outcome: .skipped, note: "No press"), replacing: true, in: BenchCatalog.catalog())
    try record.mark([BenchRecord.unlinked], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())

    #expect(throws: Never.self) { try Self.release(record) }
  }

  @Test("something that could be tested and was skipped holds it")
  func skipped() throws {
    var record = try BenchCatalog.releasableRecord()
    try record.mark(["read/status"], of: "sparkler", as: BenchMark(outcome: .skipped, note: "No time"), replacing: true, in: BenchCatalog.catalog())
    try record.mark([BenchRecord.unlinked], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())

    #expect(throws: BenchFailure.unresolved(["sparkler: read/status"])) { try Self.release(record) }
    #expect(throws: BenchFailure.unresolved(["sparkler: read/status"])) {
      try record.unlinkStep(for: "sparkler", head: Self.head, pending: [], in: BenchCatalog.catalog())
    }
  }

  @Test("an observation says what was seen, even when it passed")
  func observationNote() throws {
    var record = try BenchCatalog.record()

    #expect(throws: BenchFailure.self) {
      try record.mark(["observe/controller"], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())
    }
  }

  @Test("the unlink passes only as passed, so a link is never left")
  func unlinked() throws {
    var record = try BenchCatalog.finishedRecord()

    #expect(throws: BenchFailure.self) {
      try record.mark(["release/unlinked"], of: "sparkler", as: BenchMark(outcome: .untestable, note: "Left it"), in: BenchCatalog.catalog())
    }
  }

  @Test("a pull request waiting on the model holds it", arguments: ["9701", "9702; 9701 (firmware 0x40, 0x41)", "any", "Any", "0x01/0x7B", "9702, 9701", "`9702`", "9702."])
  func pendingRun(models: String) throws {
    let pending = try Self.waiting(models)
    let record = try BenchCatalog.releasableRecord()

    #expect(throws: BenchFailure.unresolved(["sparkler: pr/invented/sparks#7@0123456789ab"])) { try Self.release(record, pending: pending) }
    #expect(throws: BenchFailure.unresolved(["sparkler: pr/invented/sparks#7@0123456789ab"])) {
      try record.unlinkStep(for: "sparkler", head: Self.head, pending: pending, in: BenchCatalog.catalog())
    }
  }

  @Test("one for another model or firmware doesn't", arguments: ["9702", "9701 (firmware 0x42)", "0x01/0x7C"])
  func otherModel(models: String) throws {
    #expect(throws: Never.self) { try Self.release(BenchCatalog.releasableRecord(), pending: Self.waiting(models)) }
  }

  @Test("a device with no profile is held by any product model, which can't be ruled out")
  func undescribed() throws {
    var record = try BenchCatalog.releasableRecord()
    try record.add(BenchDevice(name: "unknown", category: 0x02, subcategory: 0x7C, firmware: 0x41), undescribed: true, in: BenchCatalog.catalog())
    let device = try record.device(named: "unknown")

    #expect(try Self.waiting("9702")[0].takes(device, in: BenchCatalog.catalog()))
    #expect(try !Self.waiting("0x01/0x7B")[0].takes(device, in: BenchCatalog.catalog()))
    #expect(try !Self.waiting("9702 (firmware 0x42)")[0].takes(device, in: BenchCatalog.catalog()))
  }

  @Test("one whose models can't be read holds it")
  func unreadable() throws {
    #expect(throws: BenchFailure.self) { try Self.release(BenchCatalog.releasableRecord(), pending: Self.waiting("")) }
  }

  @Test("only a section that says no run is needed is left out", arguments: ["", "<!-- yes or no -->", "**Needed:** yes"])
  func unreadSection(needed: String) throws {
    let page: [[String: Any]] = [["number": 7, "body": "## Hardware test\n\n\(needed)\n", "head": ["sha": Self.head]]]
    let waiting = try PendingRun.waiting(in: JSONSerialization.data(withJSONObject: page), repository: "invented/sparks")

    #expect(waiting.count == 1)
  }

  @Test("a run that no longer counts doesn't release")
  func movedHead() throws {
    #expect(throws: BenchFailure.self) {
      try BenchCatalog.releasableRecord().release("sparkler", head: "fedcba98", pending: [], in: BenchCatalog.catalog())
    }
  }

  @Test("a run is needed when the section opens so, whatever it says later")
  func laterNo() throws {
    let body = "## Hardware test\n\nNeeded: yes\n\n- Models: any\n- Plan and result: a second run is needed: no writes after it\n"
    let page: [[String: Any]] = [["number": 7, "body": body, "head": ["sha": Self.head]]]

    #expect(try PendingRun.waiting(in: JSONSerialization.data(withJSONObject: page), repository: "invented/sparks").count == 1)
  }

  @Test("more testing after the unlink asks for the unlink again")
  func testedAfterUnlink() throws {
    var record = try BenchCatalog.releasableRecord()
    try record.mark(["read/status"], of: "sparkler", as: BenchMark(outcome: .passed), replacing: true, in: BenchCatalog.catalog())

    #expect(throws: BenchFailure.unresolved(["sparkler: release/unlinked"])) { try Self.release(record) }
  }

  @Test("a run on the head, or none needed, isn't waiting")
  func notWaiting() throws {
    #expect(try Self.waiting("any", tested: "`\(Self.head.prefix(12))`").isEmpty)
    #expect(try Self.waiting("any", needed: "no, docs only").isEmpty)
    #expect(try Self.waiting("any", tested: "fedcba987654").count == 1)
  }

  @Test("a waiting run is set aside only as untestable, with why")
  func setAside() throws {
    let pending = try Self.waiting("any")
    var record = try BenchCatalog.releasableRecord()

    #expect(throws: BenchFailure.self) {
      try record.mark(["pr/invented/sparks#7@0123456789ab"], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())
    }
    try record.mark(["pr/invented/sparks#7@0123456789ab"], of: "sparkler", as: BenchMark(outcome: .untestable, note: "Needs a second device"), in: BenchCatalog.catalog())
    try record.mark([BenchRecord.unlinked], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())
    #expect(throws: Never.self) { try Self.release(record, pending: pending) }
  }
}
