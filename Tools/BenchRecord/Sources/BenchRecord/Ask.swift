import Foundation
import InsteonProtocol

/// Everything a person is asked to do with the units on the bench: every unit by its label's ID and
/// model, and every step, in one list.
///
/// A person can't find "the older module" and can't follow "press the button", and each second
/// message asking for one more press costs them a trip. So a press names its button, whether it is a
/// tap, a double tap or a hold, and how often or how long.
///
/// The file holds the units' IDs, so it belongs outside the repository, and what it prints goes to
/// the person and never into a pull request.
public struct Ask: Equatable, Sendable {
  /// One thing the person does with a unit.
  public enum Step: Equatable, Sendable {
    /// Plug it in.
    case plugIn
    /// Press the button the unit names so.
    case press(button: String, Gesture)
    /// Wait before the next step.
    case wait(seconds: Int)
    /// Unplug it for this long, then plug it back in.
    case powerCycle(seconds: Int)
    /// Something else to do. It asks for no press: a press is always a `press` step.
    case also(String)
  }

  /// How a button is pressed.
  public enum Gesture: Equatable, Sendable {
    /// Single taps.
    case tap(times: Int)
    /// Pairs of quick taps.
    case doubleTap(times: Int)
    /// Kept down for this long.
    case hold(seconds: Int)
  }

  /// One unit and what is done with it.
  public struct Unit: Equatable, Sendable {
    /// The model as the unit's label prints it.
    public let model: String
    /// The Insteon ID as the unit's label prints it.
    public let id: InsteonAddress
    /// What is done with it, in order.
    public let steps: [Step]
  }

  /// The units, in the order the person gets them.
  public let units: [Unit]

  /// Reads the list from a file that is outside any git repository.
  public init(contentsOf url: URL) throws {
    try RecordFile.requireOutsideRepository(url, "It holds the units' IDs, so keep it outside.")
    try self.init(json: try Data(contentsOf: url))
  }

  /// Reads the list, refusing a unit nobody could find or a step nobody could follow.
  public init(json: Data) throws {
    let file: File
    do {
      file = try JSONDecoder().decode(File.self, from: json)
    } catch {
      throw BenchFailure.refused("The file isn't the JSON a list of steps has: units, each with a model, an id and steps.")
    }
    try Self.refuseUnknownKeys(json)
    guard !file.units.isEmpty else { throw BenchFailure.refused("The list has no units.") }
    var seen: Set<InsteonAddress> = []
    units = try file.units.enumerated().map { index, unit in
      let number = index + 1
      func refuse(_ reason: String) -> BenchFailure { .refused("Unit \(number) \(reason).") }
      guard Self.isCell(unit.model) else { throw refuse("has no model, as its label prints it") }
      guard let id = InsteonAddress(unit.id) else { throw refuse("has no ID such as 1A.2B.3C, as its label prints it") }
      guard seen.insert(id).inserted else { throw refuse("is listed already: give each unit all its steps at once") }
      guard !unit.steps.isEmpty else { throw refuse("has no steps") }
      let steps = try unit.steps.map { step in
        guard let read = Self.step(step) else {
          throw refuse(
            "has a step that can't be followed. A step is one of plugIn, press (with gesture tap or doubleTap and times, or hold and seconds), wait, powerCycle or also, and also asks for no press"
          )
        }
        return read
      }
      return Unit(model: unit.model, id: id, steps: steps)
    }
  }

  /// The one message to send: a table with a row for each unit.
  public func list() -> String {
    let rows = units.map { unit in
      let steps = unit.steps.enumerated().map { "\($0.offset + 1). \(Self.words($0.element))." }
      return "| \(unit.model) | \(unit.id) | \(steps.joined(separator: " ")) |"
    }
    return """
      Wait until I say I'm listening. Do each unit's steps in order, then say when all are done.

      | Model on label | ID on label | Steps |
      | --- | --- | --- |
      \(rows.joined(separator: "\n"))
      """
  }

  private static func words(_ step: Step) -> String {
    func seconds(_ count: Int) -> String { count == 1 ? "1 second" : "\(count) seconds" }
    func times(_ count: Int) -> String { count == 1 ? "once" : "\(count) times" }
    switch step {
    case .plugIn: return "Plug it in"
    case let .press(button, .tap(count)): return "Tap \(button) \(times(count))"
    case let .press(button, .doubleTap(count)): return "Double tap \(button) \(times(count))"
    case let .press(button, .hold(duration)): return "Hold \(button) for \(seconds(duration))"
    case let .wait(duration): return "Wait \(seconds(duration))"
    case let .powerCycle(duration): return "Unplug it for \(seconds(duration)), then plug it back in"
    case let .also(text): return text
    }
  }

  private static func isCell(_ text: String) -> Bool {
    text.contains { !$0.isWhitespace } && !text.contains { $0.isNewline || $0 == "|" }
  }

  /// The step, or `nil` when it says two things, none, or not enough.
  private static func step(_ step: File.Step) -> Step? {
    let kinds = [step.plugIn != nil, step.press != nil, step.wait != nil, step.powerCycle != nil, step.also != nil]
    guard kinds.filter({ $0 }).count == 1 else { return nil }
    if step.press == nil, step.gesture != nil || step.times != nil || step.seconds != nil { return nil }
    if let button = step.press {
      guard isCell(button) else { return nil }
      switch (step.gesture, step.times, step.seconds) {
      case let ("tap", times?, nil) where times > 0: return .press(button: button, .tap(times: times))
      case let ("doubleTap", times?, nil) where times > 0: return .press(button: button, .doubleTap(times: times))
      case let ("hold", nil, seconds?) where seconds > 0: return .press(button: button, .hold(seconds: seconds))
      default: return nil
      }
    }
    if step.plugIn == true { return .plugIn }
    if let seconds = step.wait, seconds > 0 { return .wait(seconds: seconds) }
    if let seconds = step.powerCycle, seconds > 0 { return .powerCycle(seconds: seconds) }
    let asksForAPress = #"(?i)\b(press(es|ed|ing)?|(double[ -]?)?(tap(s|ped|ping)?|click(s|ed|ing)?)|hold(s|ing)?|held|push(es|ed|ing)?|toggl(e|es|ed|ing)|flip(s|ped|ping)?|buttons?)\b"#
    if let text = step.also, isCell(text), text.range(of: asksForAPress, options: .regularExpression) == nil {
      return .also(text)
    }
    return nil
  }

  /// Refuses a key no list has, so that a misspelled one can't quietly ask for less.
  private static func refuseUnknownKeys(_ json: Data) throws {
    func check(_ value: Any?, _ known: Set<String>) throws -> [String: Any] {
      let object = value as? [String: Any] ?? [:]
      if let key = object.keys.sorted().first(where: { !known.contains($0) }) {
        throw BenchFailure.refused("The list has a key no list has: \(key).")
      }
      return object
    }
    let file = try check(try JSONSerialization.jsonObject(with: json), ["units"])
    for value in file["units"] as? [Any] ?? [] {
      let unit = try check(value, ["model", "id", "steps"])
      for step in unit["steps"] as? [Any] ?? [] {
        _ = try check(step, ["plugIn", "press", "gesture", "times", "seconds", "wait", "powerCycle", "also"])
      }
    }
  }

  private struct File: Decodable {
    struct Unit: Decodable {
      let model: String
      let id: String
      let steps: [Step]
    }
    struct Step: Decodable {
      let plugIn: Bool?
      let press: String?
      let gesture: String?
      let times: Int?
      let seconds: Int?
      let wait: Int?
      let powerCycle: Int?
      let also: String?
    }
    let units: [Unit]
  }
}
