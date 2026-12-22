import Testing

@testable import BenchRecord

@Suite("Marking a bench record, and what it refuses")
struct BenchRecordTests {
  @Test("the unlink step is refused while an item is unmarked, and names it")
  func unlinkRefused() throws {
    var record = try BenchCatalog.finishedRecord()
    record.devices[0].marks["value/lingerTime"] = nil

    #expect(throws: BenchFailure.unresolved(["sparkler: value/lingerTime"])) {
      try record.unlinkStep(for: "sparkler", in: BenchCatalog.catalog())
    }
  }

  @Test("the unlink step is given once every item is marked, off-limits items aside")
  func unlinkGiven() throws {
    let step = try BenchCatalog.finishedRecord().unlinkStep(for: "sparkler", in: BenchCatalog.catalog())

    #expect(step.contains("insteon unlink ADDRESS --all"))
  }

  @Test("another device's open items don't hold an unlink, but hold the report")
  func otherDevice() throws {
    var record = try BenchCatalog.finishedRecord()
    try record.add(BenchDevice(name: "second", category: 0x01, subcategory: 0x7C, firmware: 0x41))

    #expect(throws: Never.self) { try record.unlinkStep(for: "sparkler", in: BenchCatalog.catalog()) }
    #expect(throws: BenchFailure.self) {
      try record.report(head: BenchCatalog.commit, result: "Passed.", left: "As found.", in: BenchCatalog.catalog())
    }
  }

  @Test("a setting passes only once it was put back")
  func putBack() throws {
    var record = try BenchCatalog.record()

    #expect(throws: BenchFailure.self) {
      try record.mark(["flag/sparkle"], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())
    }
    #expect(record.devices[0].marks.isEmpty)

    try record.mark(["flag/sparkle"], of: "sparkler", as: BenchMark(outcome: .passed, putBack: true), in: BenchCatalog.catalog())
    #expect(record.devices[0].marks["flag/sparkle"]?.outcome == .passed)
  }

  @Test("an outcome other than passed needs a reason", arguments: [BenchMark.Outcome.differed, .skipped, .untestable])
  func reason(outcome: BenchMark.Outcome) throws {
    var record = try BenchCatalog.record()

    for note in [nil, "", "  "] {
      #expect(throws: BenchFailure.self) {
        try record.mark(["read/ping"], of: "sparkler", as: BenchMark(outcome: outcome, note: note), in: BenchCatalog.catalog())
      }
    }
  }

  @Test("an off-limits item and an unknown one can't be marked, and nothing else in the call is")
  func refusedItems() throws {
    var record = try BenchCatalog.record()

    for item in ["command/eraseAll", "command/nothing"] {
      #expect(throws: BenchFailure.self) {
        try record.mark(["command/sparkNow", item], of: "sparkler", as: BenchMark(outcome: .passed), in: BenchCatalog.catalog())
      }
    }
    #expect(record.devices[0].marks.isEmpty)
  }

  @Test("a device's name is used once and an unknown one is refused")
  func names() throws {
    var record = try BenchCatalog.record()

    #expect(throws: BenchFailure.self) {
      try record.add(BenchDevice(name: "sparkler", category: 0x01, subcategory: 0x7B, firmware: 0x41))
    }
    #expect(throws: BenchFailure.self) { try record.device(named: "other") }
  }

  @Test("text that would put an address, a host or a path in the pull request is refused", arguments: [
    "1A.2B.3C", "left 1a:2b:3c alone", "1A2B3C", "at 192.168.1.20", "http://hub", "hub.local", "/Users/someone/x", "see ~/bench/out", "two\nlines"
  ])
  func privateText(text: String) throws {
    var record = try BenchCatalog.record()

    #expect(throws: BenchFailure.self) {
      try record.mark(["command/sparkNow"], of: "sparkler", as: BenchMark(outcome: .skipped, note: text), in: BenchCatalog.catalog())
    }
    #expect(throws: BenchFailure.self) {
      try record.add(BenchDevice(name: text, category: 0x01, subcategory: 0x7B, firmware: 0x41))
    }
    #expect(throws: BenchFailure.self) {
      try BenchCatalog.finishedRecord().report(head: BenchCatalog.commit, result: "Passed.", left: text, in: BenchCatalog.catalog())
    }
  }

  @Test("ordinary notes are kept", arguments: ["Answered 0x41, cmd2 0x00", "facade light and/or relay", "02 62 1A in the reply", "took 1.5 s"])
  func ordinaryText(text: String) throws {
    var record = try BenchCatalog.record()

    try record.mark(["command/sparkNow"], of: "sparkler", as: BenchMark(outcome: .skipped, note: text), in: BenchCatalog.catalog())
    #expect(record.devices[0].marks["command/sparkNow"]?.note == text)
  }
}

@Suite("The report for the pull request")
struct BenchReportTests {
  @Test("it has the template's lines, the counts, and each item that didn't pass with its reason")
  func report() throws {
    var record = try BenchCatalog.finishedRecord()
    try record.mark(["write/fuse"], of: "sparkler", as: BenchMark(outcome: .untestable, note: "Can't be read back"), in: BenchCatalog.catalog())

    let report = try record.report(head: BenchCatalog.commit, result: "The write read back.", left: "As found.", in: BenchCatalog.catalog())

    #expect(report == """
      Needed: yes

      - Head commit tested: \(BenchCatalog.commit)
      - Devices and firmware: sparkler (category 0x01, subcategory 0x7B, firmware 0x41)
      - Plan and result: The write read back.
        - sparkler: 14 passed, 0 differed, 0 skipped, 1 untestable, 3 off limits
          - `write/fuse` untestable: Can't be read back
          - Off limits, never sent: `flagCommand/sealOn`, `command/eraseAll`, `extended/newerThing`
      - State the devices were left in: As found.
      """)
  }

  @Test("a run on another commit than the head doesn't count")
  func otherCommit() throws {
    #expect(throws: BenchFailure.self) {
      try BenchCatalog.finishedRecord().report(head: "fedcba9876543210fedcba9876543210fedcba98", result: "Passed.", left: "As found.", in: BenchCatalog.catalog())
    }
  }

  @Test("a record with no device has nothing to report")
  func empty() throws {
    let record = BenchRecord(commit: BenchCatalog.commit, repository: "/invented", catalog: "/invented/catalog.json")

    #expect(throws: BenchFailure.self) {
      try record.report(head: BenchCatalog.commit, result: "Passed.", left: "As found.", in: BenchCatalog.catalog())
    }
  }
}
