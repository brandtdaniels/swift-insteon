import Foundation
import InsteonProtocol

/// A message a run can wait for.
public enum LiveMessage: Sendable, Equatable {
  /// A group command. `command1` is `nil` when the event doesn't carry it, as a heartbeat's doesn't.
  case group(InsteonAddress, group: Int, command1: UInt8?)
  case setButton(InsteonAddress)
}

/// The modem and devices a run uses.
public protocol LiveBench: Sendable {
  /// The device's settings, one line each.
  func settings(of device: InsteonAddress) async throws -> [String]
  /// Turns a device's load to a level, off at 0. Returns the level asked for when the load can't take it and
  /// was turned fully on instead.
  func setLoad(of device: InsteonAddress, to level: Int) async throws -> Int?
  /// Why something failed, in words that carry no address or host.
  func reason(for error: any Error) -> String
  /// What the modem hears from the call on, a repeat of a message once.
  func messages() async -> AsyncStream<LiveMessage>
}

/// Runs a plan: reads every device's settings, lists every step before any wait starts, then takes the
/// steps in turn, ending each wait as soon as its message arrives.
public struct LiveRun: Sendable {
  /// How long after a heard message a load is first switched. The sender is still sending its cleanups
  /// then, and a command sent over them can go unanswered.
  static let settle = Duration.seconds(5)

  private let plan: LivePlan
  private let bench: any LiveBench
  private let print: @Sendable (String) -> Void
  /// Returns once the person says the bench is ready, or `false` when nobody can say so.
  private let ready: @Sendable () async -> Bool
  private let sleep: @Sendable (Duration) async throws -> Void

  public init(
    plan: LivePlan,
    bench: any LiveBench,
    print: @escaping @Sendable (String) -> Void,
    ready: @escaping @Sendable () async -> Bool,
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
  /// Settings that can't be read, as of a device asleep, are said so and the run goes on. A switch that
  /// fails ends the run: one whose outcome is unknown isn't sent again.
  public func run() async throws -> [Int] {
    for label in plan.usedDevices {
      print("Settings of \(label):")
      do {
        for line in try await bench.settings(of: address(label)) { print("  \(line)") }
      } catch {
        print("  Not read: \(bench.reason(for: error))")
      }
    }
    print("Steps:")
    for (index, step) in plan.steps.enumerated() { print("  \(index + 1). \(describe(step))") }
    print("Get the bench ready, then press Return. Nothing is timed until then.")
    guard await ready() else { throw BenchFailure.refused("Nobody said the bench is ready, so nothing was switched.") }

    // One stream for the whole run: a repeat of an earlier message stays a repeat. A message heard while a
    // step's load is being switched is kept for that step.
    let inbox = Inbox()
    let messages = await bench.messages()
    let listening = Task {
      for await message in messages { await inbox.deliver(message) }
      await inbox.close()
    }
    defer { listening.cancel() }

    var unseen: [Int] = []
    var deviceMayBeSending = false
    for (index, step) in plan.steps.enumerated() {
      let number = index + 1
      // What was heard before a wait ended doesn't answer this step, such as a press that came too late. After a
      // step that waited for nothing it does, as does what comes while the run pauses: the person has the list and
      // may act ahead.
      if index == 0 || plan.steps[index - 1].expect != nil { await inbox.discard() }
      if step.load != nil, deviceMayBeSending {
        try await sleep(Self.settle)
        deviceMayBeSending = false
      }
      print("Step \(number) of \(plan.steps.count): \(describe(step))")
      if let load = step.load {
        do {
          if let ignored = try await bench.setLoad(of: address(load.device), to: load.level), ignored != 100 {
            print("Step \(number): \(load.device) doesn't dim, so it was turned fully on, not to \(ignored)%.")
          }
        } catch {
          throw BenchFailure.refused("Step \(number): switching \(load.device) failed, and it isn't sent again. \(bench.reason(for: error))")
        }
      }
      guard let expect = step.expect else {
        print("Step \(number): done.")
        continue
      }
      let timeout = Task { [sleep] in
        try await sleep(.seconds(step.seconds))
        await inbox.expire(number)
      }
      let outcome = await inbox.wait(number, for: expect.kind, from: address(expect.device))
      timeout.cancel()
      switch outcome {
      case .heard:
        print("Step \(number): heard.")
        deviceMayBeSending = true
      case .expired:
        print("Step \(number): not heard within \(step.seconds) seconds.")
        unseen.append(number)
      case .closed:
        throw BenchFailure.refused("Step \(number): the modem stopped listening, so this says nothing about the device.")
      }
    }
    return unseen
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

/// The messages heard and not yet taken, and the one wait for them.
actor Inbox {
  enum Outcome { case heard, expired, closed }

  private var heard: [LiveMessage] = []
  private var isClosed = false
  /// A step whose time ran out before its wait began.
  private var expired: Int?
  private var waiting: (step: Int, kind: LivePlan.Expectation.Kind, device: InsteonAddress, continuation: CheckedContinuation<Outcome, Never>)?

  func deliver(_ message: LiveMessage) {
    guard let waiting else {
      heard.append(message)
      return
    }
    if LiveRun.matches(message, waiting.kind, from: waiting.device) { finish(.heard) }
  }

  func discard() {
    heard = []
  }

  func wait(_ step: Int, for kind: LivePlan.Expectation.Kind, from device: InsteonAddress) async -> Outcome {
    while !heard.isEmpty {
      if LiveRun.matches(heard.removeFirst(), kind, from: device) { return .heard }
    }
    if isClosed { return .closed }
    if expired == step { return .expired }
    return await withCheckedContinuation { waiting = (step, kind, device, $0) }
  }

  func expire(_ step: Int) {
    if waiting?.step == step { finish(.expired) } else { expired = step }
  }

  func close() {
    isClosed = true
    finish(.closed)
  }

  private func finish(_ outcome: Outcome) {
    waiting?.continuation.resume(returning: outcome)
    waiting = nil
  }
}
