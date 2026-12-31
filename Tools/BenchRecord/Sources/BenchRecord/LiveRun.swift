import Foundation
import InsteonProtocol

/// A message a run can wait for.
public enum LiveMessage: Sendable, Equatable {
  case group(InsteonAddress, group: Int, command1: UInt8)
  case setButton(InsteonAddress)
}

/// The modem and devices a run uses.
public protocol LiveBench: Sendable {
  /// The device's settings, one line each.
  func settings(of device: InsteonAddress) async throws -> [String]
  /// Turns a device's load to a level, off at 0.
  func setLoad(of device: InsteonAddress, to level: Int) async throws
  /// What the modem hears from the call on.
  func messages() async -> AsyncStream<LiveMessage>
}

/// Runs a plan: reads every device's settings, lists every step before any wait starts, then takes the
/// steps in turn, ending each wait as soon as its message arrives.
public struct LiveRun: Sendable {
  private let plan: LivePlan
  private let bench: any LiveBench
  private let print: @Sendable (String) -> Void
  /// Returns once the person says the bench is ready.
  private let ready: @Sendable () async -> Void
  private let sleep: @Sendable (Duration) async throws -> Void

  public init(
    plan: LivePlan,
    bench: any LiveBench,
    print: @escaping @Sendable (String) -> Void,
    ready: @escaping @Sendable () async -> Void,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.plan = plan
    self.bench = bench
    self.print = print
    self.ready = ready
    self.sleep = sleep
  }

  /// Runs the plan and returns the numbers of the steps whose message never came.
  ///
  /// A read or a switch that fails ends the run there: a switch whose outcome is unknown isn't sent again.
  public func run() async throws -> [Int] {
    for label in plan.usedDevices {
      print("Settings of \(label):")
      for line in try await bench.settings(of: address(label)) { print("  \(line)") }
    }
    print("Steps:")
    for (index, step) in plan.steps.enumerated() { print("  \(index + 1). \(describe(step))") }
    print("Get the bench ready, then press Return. Nothing is timed until then.")
    await ready()

    var unseen: [Int] = []
    for (index, step) in plan.steps.enumerated() {
      let number = index + 1
      print("Step \(number) of \(plan.steps.count): \(describe(step))")
      if try await !take(step) {
        print("Step \(number): not heard within \(step.seconds) seconds.")
        unseen.append(number)
      } else {
        print("Step \(number): \(step.expect == nil ? "done" : "heard").")
      }
    }
    return unseen
  }

  /// Takes one step, and says whether its message arrived. A step with no message is done once switched.
  private func take(_ step: LivePlan.Step) async throws -> Bool {
    // Listening starts before the switch, so a message it causes isn't missed.
    let messages = await step.expect == nil ? nil : bench.messages()
    if let load = step.load { try await bench.setLoad(of: address(load.device), to: load.level) }
    guard let expect = step.expect, let messages else { return true }
    let wanted = address(expect.device)
    let sleep = self.sleep
    return await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        for await message in messages where Self.matches(message, expect.kind, from: wanted) { return true }
        return false
      }
      group.addTask {
        try? await sleep(.seconds(step.seconds))
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }

  static func matches(_ message: LiveMessage, _ kind: LivePlan.Expectation.Kind, from device: InsteonAddress) -> Bool {
    switch (message, kind) {
    case let (.group(sender, group, command1), .group(wantedGroup, wantedCommand)):
      sender == device && group == wantedGroup && (wantedCommand == nil || wantedCommand == command1)
    case let (.setButton(sender), .setButton):
      sender == device
    default:
      false
    }
  }

  private func address(_ label: String) -> InsteonAddress {
    // The plan refuses a label it doesn't list, so every step's label is here.
    plan.devices[label]!
  }

  private func describe(_ step: LivePlan.Step) -> String {
    var parts: [String] = []
    if let say = step.say { parts.append(say) }
    if let load = step.load { parts.append("The run sets \(load.device) to \(load.level)%") }
    if let expect = step.expect {
      let what: String
      switch expect.kind {
      case let .group(group, command1):
        what = "group \(group)" + (command1.map { " command 0x" + String(format: "%02X", $0) } ?? "")
      case .setButton:
        what = "the SET button"
      }
      parts.append("Waiting for \(what) from \(expect.device)")
    }
    return parts.joined(separator: ". ")
  }
}
