import Foundation
import Testing

@testable import BenchRecord

@Suite("Asking a person for units and presses")
struct AskTests {
  private static func list(_ units: String) throws -> String {
    try Ask(json: Data(#"{"units": [\#(units)]}"#.utf8)).list()
  }

  private static func unit(_ steps: String, id: String = "1A.2B.3C", model: String = "9701") -> String {
    #"{"model": "\#(model)", "id": "\#(id)", "steps": [\#(steps)]}"#
  }

  @Test("every unit and step is in one table, by the label's model and ID, button, gesture and count")
  func oneList() throws {
    let first = Self.unit(#"{"plugIn": true}, {"press": "SET", "gesture": "hold", "seconds": 3}, {"wait": 60}, {"press": "SET", "gesture": "tap", "times": 1}"#)
    let second = Self.unit(#"{"press": "Bright", "gesture": "doubleTap", "times": 2}, {"powerCycle": 10}, {"also": "Put a lamp in it, switched off"}"#, id: "4D.5E.6F", model: "9702")
    let list = try Self.list("\(first), \(second)")

    #expect(list.contains("| 9701 | 1A.2B.3C | 1. Plug it in. 2. Hold SET for 3 seconds. 3. Wait 60 seconds. 4. Tap SET once. |"))
    #expect(list.contains("| 9702 | 4D.5E.6F | 1. Double tap Bright 2 times. 2. Unplug it for 10 seconds, then plug it back in. 3. Put a lamp in it, switched off. |"))
    #expect(list.hasPrefix("Wait until I say I'm listening."))
  }

  @Test(
    "a step nobody could follow is refused",
    arguments: [
      #"{"press": "SET"}"#,
      #"{"press": "SET", "gesture": "tap"}"#,
      #"{"press": "SET", "gesture": "hold"}"#,
      #"{"press": "SET", "gesture": "hold", "times": 1}"#,
      #"{"press": "SET", "gesture": "press", "times": 1}"#,
      #"{"also": "Press the button"}"#,
      #"{"also": "Tap it twice"}"#,
      #"{"also": "Hold it down"}"#,
      #"{"also": "Flip the paddle up twice"}"#,
      #"{"plugIn": true, "wait": 3}"#,
      #"{"wait": 3, "seconds": 3}"#,
      #"{}"#
    ]
  )
  func vague(step: String) {
    #expect(throws: BenchFailure.self) { try Self.list(Self.unit(step)) }
  }

  @Test("words that only look like a press pass", arguments: ["Tape the label back on", "Put it in the lamp holder"])
  func notAPress(text: String) throws {
    #expect(try Self.list(Self.unit(#"{"also": "\#(text)"}"#)).contains(text))
  }

  @Test("a unit without its ID or model, twice in the list, or with no steps is refused")
  func unfindable() {
    let step = #"{"plugIn": true}"#
    for units in [
      Self.unit(step, id: "the older one"), Self.unit(step, model: " "), "\(Self.unit(step)), \(Self.unit(step))", Self.unit(""), ""
    ] {
      #expect(throws: BenchFailure.self) { try Self.list(units) }
    }
  }

  @Test("a key no list has is refused")
  func misspelled() {
    #expect(throws: BenchFailure.self) { try Self.list(Self.unit(#"{"plugIn": true, "button": "SET"}"#)) }
  }

  @Test("the file is refused inside a git repository, since it holds IDs")
  func inRepository() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory.appendingPathComponent(".git"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appendingPathComponent("ask.json")
    try Data(#"{"units": [\#(Self.unit(#"{"plugIn": true}"#))]}"#.utf8).write(to: file)

    #expect(throws: BenchFailure.self) { try Ask(contentsOf: file) }
  }
}

@Suite("Units the catalog already records")
struct RecordedTests {
  private static let catalog = Data(#"{"devices": [{"commandSupport": [{"category": "0x01", "subcategory": "0x7B", "firmware": "0x41", "notTested": [{}, {}]}]}, {}]}"#.utf8)

  @Test("the same identity on the same firmware is recorded, and another firmware isn't")
  func byFirmware() throws {
    #expect(try BenchRecord.untestedInCatalog(BenchDevice(name: "a", category: 0x01, subcategory: 0x7B, firmware: 0x41), data: Self.catalog) == 2)
    #expect(try BenchRecord.untestedInCatalog(BenchDevice(name: "b", category: 0x01, subcategory: 0x7B, firmware: 0x42), data: Self.catalog) == nil)
  }
}
