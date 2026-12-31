import Foundation
import InsteonProtocol
import Testing

@testable import BenchRecord

/// A bench that hands out scripted messages and records, in order, what the run asked of it.
private final class ScriptedBench: LiveBench, @unchecked Sendable {
  private let lock = NSLock()
  private var scripts: [[LiveMessage]]
  private var entries: [String] = []
  private let failsToSwitch: Bool

  init(_ scripts: [[LiveMessage]] = [], failsToSwitch: Bool = false) {
    self.scripts = scripts
    self.failsToSwitch = failsToSwitch
  }

  var log: [String] { lock.withLock { entries } }
  func note(_ entry: String) { lock.withLock { entries.append(entry) } }

  struct Failure: Error {}

  func settings(of device: InsteonAddress) async throws -> [String] {
    note("settings")
    return ["Beep: on"]
  }

  func setLoad(of device: InsteonAddress, to level: Int) async throws {
    note("load \(level)")
    if failsToSwitch { throw Failure() }
  }

  func messages() async -> AsyncStream<LiveMessage> {
    note("listen")
    let script = lock.withLock { scripts.isEmpty ? [] : scripts.removeFirst() }
    let (stream, continuation) = AsyncStream<LiveMessage>.makeStream()
    for message in script { continuation.yield(message) }
    continuation.finish()
    return stream
  }
}

private let lamp = InsteonAddress("11.22.33")!

private func plan(_ steps: String) throws -> LivePlan {
  try LivePlan(json: Data(#"{"devices": {"dimmer": "11.22.33"}, "steps": [\#(steps)]}"#.utf8))
}

/// Runs a plan whose waits never run out, so a test ends only when the messages do.
private func run(_ plan: LivePlan, _ bench: ScriptedBench) async throws -> [Int] {
  try await LiveRun(plan: plan, bench: bench, print: { bench.note($0) }, ready: { bench.note("ready") }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }).run()
}

@Suite("A live run")
struct LiveRunTests {
  private let press = #"{"say": "Press the top button", "expect": {"device": "dimmer", "group": 1, "command": "0x11"}}"#

  @Test("settings are read and every step is listed before the person is waited for")
  func order() async throws {
    let bench = ScriptedBench([[.group(lamp, group: 1, command1: 0x11)]])
    _ = try await run(try plan(press), bench)
    let log = bench.log
    let settings = try #require(log.firstIndex(of: "settings"))
    let listed = try #require(log.firstIndex { $0.hasPrefix("  1. Press the top button") })
    let ready = try #require(log.firstIndex(of: "ready"))
    let listening = try #require(log.firstIndex(of: "listen"))
    #expect(settings < listed && listed < ready && ready < listening)
  }

  @Test("a wait ends at the expected message and passes over any other")
  func matching() async throws {
    let other = InsteonAddress("44.55.66")!
    let bench = ScriptedBench([[.group(other, group: 1, command1: 0x11), .group(lamp, group: 2, command1: 0x11), .group(lamp, group: 1, command1: 0x13), .group(lamp, group: 1, command1: 0x11)]])
    #expect(try await run(try plan(press), bench) == [])
  }

  @Test("a step whose message never comes is reported and the next still runs")
  func unheard() async throws {
    let bench = ScriptedBench([[.setButton(lamp)], [.setButton(lamp)]])
    let both = press + #", {"say": "Press SET", "expect": {"device": "dimmer", "setButton": true}}"#
    #expect(try await run(try plan(both), bench) == [1])
  }

  @Test("the run listens before it switches a load")
  func load() async throws {
    let bench = ScriptedBench([[.group(lamp, group: 1, command1: 0x11)]])
    _ = try await run(try plan(#"{"load": {"device": "dimmer", "level": 100}, "expect": {"device": "dimmer", "group": 1}}, {"load": {"device": "dimmer", "level": 0}}"#), bench)
    #expect(bench.log.filter { $0 == "listen" || $0.hasPrefix("load") } == ["listen", "load 100", "load 0"])
  }

  @Test("a switch that fails ends the run and is not sent again")
  func failedSwitch() async throws {
    let bench = ScriptedBench(failsToSwitch: true)
    let steps = #"{"load": {"device": "dimmer", "level": 100}}, {"load": {"device": "dimmer", "level": 0}}"#
    await #expect(throws: ScriptedBench.Failure.self) { try await run(try plan(steps), bench) }
    #expect(bench.log.filter { $0.hasPrefix("load") } == ["load 100"])
  }

  @Test("what a run prints names no address")
  func noAddresses() async throws {
    let bench = ScriptedBench()
    _ = try await run(try plan(press), bench)
    #expect(!bench.log.contains { $0.contains("11.22.33") })
  }

  @Test(
    "a plan that could fail partway is refused",
    arguments: [
      "",
      #"{"load": {"device": "other", "level": 0}}"#,
      #"{"load": {"device": "dimmer", "level": 101}}"#,
      #"{"say": "Press it"}"#,
      #"{"say": "Press it", "load": {"device": "dimmer", "level": 0}}"#,
      #"{"expect": {"device": "dimmer"}}"#,
      #"{"expect": {"device": "dimmer", "group": 1, "setButton": true}}"#,
      #"{"expect": {"device": "dimmer", "group": 1, "command": "11"}}"#,
      #"{"expect": {"device": "dimmer", "group": 1}, "seconds": 0}"#
    ])
  func refused(_ steps: String) {
    #expect(throws: BenchFailure.self) { try plan(steps) }
  }
}
