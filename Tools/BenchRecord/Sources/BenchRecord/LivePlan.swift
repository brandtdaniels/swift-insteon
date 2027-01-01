import Foundation
import InsteonProtocol

/// A bench test run as one command: the devices it uses and, in order, what a person does, what the
/// run switches itself and what it waits to hear.
///
/// The file holds the devices' addresses, so it belongs outside the repository. What a run prints
/// names a device only by its label in the plan.
public struct LivePlan: Sendable, Equatable {
  /// Switching a load on a dimmer, or anything else that takes a level.
  public struct Load: Sendable, Equatable {
    public let device: String
    public let level: Int
  }

  /// The message that ends a wait.
  public struct Expectation: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
      /// A group command, with the command byte when the plan gives one.
      case group(Int, command1: UInt8?)
      /// A press of the SET button.
      case setButton
    }

    public let device: String
    public let kind: Kind
  }

  public struct Step: Sendable, Equatable {
    /// What the person does, or `nil` for a step the run makes by itself.
    public let say: String?
    public let load: Load?
    public let expect: Expectation?
    /// The longest the run waits for the message.
    public let seconds: Int
  }

  /// Each device's address by its label.
  public let devices: [String: InsteonAddress]
  public let steps: [Step]

  /// The longest a wait is when a step names no time.
  public static let defaultSeconds = 120

  /// Reads a plan, refusing one that could fail partway: an unknown label, a level out of range, or a
  /// step that does nothing or asks for something nothing would confirm.
  public init(json: Data) throws {
    let file: File
    do {
      file = try JSONDecoder().decode(File.self, from: json)
    } catch {
      throw BenchFailure.refused("The plan isn't the JSON a plan has: \(Self.reason(error)).")
    }
    try Self.refuseUnknownKeys(json)
    var devices: [String: InsteonAddress] = [:]
    for (label, text) in file.devices {
      // Labels and what a step says are printed, and the print goes in a pull request.
      try PublicText.check(label, as: "A device's label")
      guard let address = InsteonAddress(text) else { throw BenchFailure.refused("The device \(label) has no address such as 11.22.33.") }
      devices[label] = address
    }
    guard !file.steps.isEmpty else { throw BenchFailure.refused("The plan has no steps.") }
    self.devices = devices
    steps = try file.steps.enumerated().map { index, step in try Self.step(step, number: index + 1, devices: devices) }
  }

  /// The labels the steps use, in the order they first appear.
  public var usedDevices: [String] {
    var seen: [String] = []
    for label in steps.flatMap({ [$0.load?.device, $0.expect?.device] }).compactMap({ $0 }) where !seen.contains(label) {
      seen.append(label)
    }
    return seen
  }

  private static func step(_ step: File.Step, number: Int, devices: [String: InsteonAddress]) throws -> Step {
    func refuse(_ reason: String) -> BenchFailure { .refused("Step \(number) \(reason).") }
    if let say = step.say { try PublicText.check(say, as: "What step \(number) says") }
    func known(_ label: String) throws -> String {
      try PublicText.check(label, as: "A step's device label")
      guard devices[label] != nil else { throw refuse("names the device \(label), which the plan doesn't list") }
      return label
    }

    let load = try step.load.map { load in
      guard (0...100).contains(load.level) else { throw refuse("sets a level outside 0 to 100") }
      return Load(device: try known(load.device), level: load.level)
    }
    let expect = try step.expect.map { expect in
      let device = try known(expect.device)
      switch (expect.group, expect.setButton ?? false) {
      case let (group?, false):
        guard (0...255).contains(group) else { throw refuse("waits for a group outside 0 to 255") }
        let command1 = try expect.command.map { text in
          guard text.hasPrefix("0x"), let value = UInt8(text.dropFirst(2), radix: 16) else { throw refuse("has a command that isn't a byte such as 0x11") }
          return value
        }
        return Expectation(device: device, kind: .group(group, command1: command1))
      case (nil, true) where expect.command == nil:
        return Expectation(device: device, kind: .setButton)
      default:
        throw refuse("waits for either a group or the SET button")
      }
    }
    guard load != nil || expect != nil else { throw refuse("neither switches a load nor waits for a message") }
    guard step.say == nil || expect != nil else { throw refuse("asks for something and waits for nothing that shows it was done") }
    let seconds = step.seconds ?? defaultSeconds
    guard (1...3600).contains(seconds) else { throw refuse("waits outside 1 to 3600 seconds") }
    return Step(say: step.say, load: load, expect: expect, seconds: seconds)
  }

  /// Refuses a key no plan has, so that a misspelled one can't quietly ask for less.
  private static func refuseUnknownKeys(_ json: Data) throws {
    func check(_ value: Any?, _ known: Set<String>) throws -> [String: Any] {
      let object = value as? [String: Any] ?? [:]
      if let key = object.keys.sorted().first(where: { !known.contains($0) }) {
        try PublicText.check(key, as: "A key in the plan")
        throw BenchFailure.refused("The plan has a key no plan has: \(key).")
      }
      return object
    }
    let file = try check(try JSONSerialization.jsonObject(with: json), ["devices", "steps"])
    for value in file["steps"] as? [Any] ?? [] {
      let step = try check(value, ["say", "load", "expect", "seconds"])
      _ = try check(step["load"], ["device", "level"])
      _ = try check(step["expect"], ["device", "group", "command", "setButton"])
    }
  }

  private static func reason(_ error: any Error) -> String {
    switch error {
    case let DecodingError.keyNotFound(key, _): "\(key.stringValue) is missing"
    case let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context):
      // A key under "devices" is the person's own text, which may be an address.
      context.codingPath.first?.stringValue == "devices"
        ? "a device's address has the wrong kind of value"
        : "\(context.codingPath.map(\.stringValue).joined(separator: ".")) has the wrong kind of value"
    default: "it can't be read"
    }
  }

  private struct File: Decodable {
    struct Step: Decodable {
      struct Load: Decodable {
        let device: String
        let level: Int
      }
      struct Expect: Decodable {
        let device: String
        let group: Int?
        let command: String?
        let setButton: Bool?
      }
      let say: String?
      let load: Load?
      let expect: Expect?
      let seconds: Int?
    }
    let devices: [String: String]
    let steps: [Step]
  }
}
