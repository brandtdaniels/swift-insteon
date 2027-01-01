import Foundation
import InsteonProtocol
import Testing

@testable import BenchRecord

/// A bench whose stream hands out each step's scripted messages as the run asks for that step, and records
/// in order what the run asked of it. The stream ends after the last script unless it is kept open.
private final class ScriptedBench: LiveBench, @unchecked Sendable {
  private let lock = NSLock()
  private var scripts: [[LiveMessage]]
  private let staysOpen: Bool
  private let failsToRead: Bool
  private let failsToSwitch: Bool
  private var entries: [String] = []
  private var continuation: AsyncStream<LiveMessage>.Continuation?
  private var duringSettle: [LiveMessage] = []
  var dims = true

  func sendDuringSettle(_ messages: [LiveMessage]) { duringSettle = messages }
  func settle() {
    note("settle")
    for message in duringSettle { continuation?.yield(message) }
  }
  func reason(for error: any Error) -> String { "no answer" }

  init(_ scripts: [[LiveMessage]] = [], staysOpen: Bool = false, failsToRead: Bool = false, failsToSwitch: Bool = false) {
    self.scripts = scripts
    self.staysOpen = staysOpen
    self.failsToRead = failsToRead
    self.failsToSwitch = failsToSwitch
  }

  var log: [String] { lock.withLock { entries } }
  func note(_ entry: String) {
    lock.withLock {
      entries.append(entry)
      guard entry.hasPrefix("Step "), entry.contains(" of ") else { return }
      for message in scripts.isEmpty ? [] : scripts.removeFirst() { continuation?.yield(message) }
      if scripts.isEmpty, !staysOpen { continuation?.finish() }
    }
  }

  struct Failure: Error, CustomStringConvertible {
    let description = "Device 11.22.33 didn't answer the modem at 44.55.66."
  }

  func settings(of device: InsteonAddress) async throws -> [String] {
    note("settings")
    if failsToRead { throw Failure() }
    return ["Beep: on"]
  }

  func setLoad(of device: InsteonAddress, to level: Int) async throws -> Int? {
    note("load \(level)")
    if failsToSwitch { throw Failure() }
    return dims || level == 0 ? nil : level
  }

  func messages() async -> AsyncStream<LiveMessage> {
    note("listen")
    let (stream, continuation) = AsyncStream<LiveMessage>.makeStream()
    lock.withLock { self.continuation = continuation }
    return stream
  }
}

private let lamp = InsteonAddress("11.22.33")!

private func plan(_ steps: String) throws -> LivePlan {
  try LivePlan(json: Data(#"{"devices": {"dimmer": "11.22.33"}, "steps": [\#(steps)]}"#.utf8))
}

/// Runs a plan whose waits never run out unless `expires`, so a test ends only when the messages do.
private func run(_ plan: LivePlan, _ bench: ScriptedBench, ready: Bool = true, expires: Bool = false) async throws -> [Int] {
  try await LiveRun(
    plan: plan,
    bench: bench,
    print: { bench.note($0) },
    ready: {
      bench.note("ready")
      return ready
    },
    sleep: { duration in
      guard duration != LiveRun.settle else { return bench.settle() }
      if !expires { try await Task.sleep(for: .seconds(3600)) }
    }
  ).run()
}

@Suite("A live run")
struct LiveRunTests {
  private let press = #"{"say": "Press the top button", "expect": {"device": "dimmer", "group": 1, "command": "0x11"}}"#
  private let setButton = #"{"say": "Press SET", "expect": {"device": "dimmer", "setButton": true}}"#
  private let on = LiveMessage.group(lamp, group: 1, command1: 0x11)

  @Test("settings are read and every step is listed before the person is waited for")
  func order() async throws {
    let bench = ScriptedBench([[on]])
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
    let bench = ScriptedBench([[.group(other, group: 1, command1: 0x11), .group(lamp, group: 2, command1: 0x11), .group(lamp, group: 1, command1: 0x13), on]])
    #expect(try await run(try plan(press), bench) == [])
  }

  @Test("one stream serves every step, so each takes a message of its own")
  func oneStream() async throws {
    let bench = ScriptedBench([[on], [.setButton(lamp)]])
    #expect(try await run(try plan(press + ", " + setButton), bench) == [])
    #expect(bench.log.filter { $0 == "listen" }.count == 1)
  }

  @Test("a message left over from an earlier step doesn't answer the next")
  func leftOver() async {
    let inbox = Inbox()
    await inbox.deliver(on)
    await inbox.discard()
    await inbox.close()
    #expect(await inbox.wait(2, for: .group(1, command1: 0x11), from: lamp) == .closed)
  }

  @Test("a step whose message never comes is reported and the next still runs", .timeLimit(.minutes(1)))
  func unheard() async throws {
    let bench = ScriptedBench(staysOpen: true)
    #expect(try await run(try plan(press + ", " + setButton), bench, expires: true) == [1, 2])
  }

  @Test("a modem that stops listening ends the run rather than blaming the device")
  func closed() async throws {
    await #expect(throws: BenchFailure.self) { try await run(try plan(press), ScriptedBench()) }
  }

  @Test("the run listens before it switches a load")
  func load() async throws {
    let bench = ScriptedBench([[on]])
    _ = try await run(try plan(#"{"load": {"device": "dimmer", "level": 100}, "expect": {"device": "dimmer", "group": 1}}, {"load": {"device": "dimmer", "level": 0}}"#), bench)
    #expect(bench.log.filter { $0 == "listen" || $0.hasPrefix("load") } == ["listen", "load 100", "load 0"])
  }

  @Test("a load is switched after a heard message only once the sender has had time to finish")
  func settles() async throws {
    let bench = ScriptedBench([[on], []])
    _ = try await run(try plan(press + #", {"load": {"device": "dimmer", "level": 0}}, {"load": {"device": "dimmer", "level": 100}}"#), bench)
    #expect(bench.log.filter { $0 == "settle" || $0.hasPrefix("load") } == ["settle", "load 0", "load 100"])
  }

  @Test("a message heard while the run pauses answers the step after the pause", .timeLimit(.minutes(1)))
  func actedAhead() async throws {
    let bench = ScriptedBench([[on], []], staysOpen: true)
    bench.sendDuringSettle([.setButton(lamp)])
    let second = #"{"say": "Press SET", "load": {"device": "dimmer", "level": 0}, "expect": {"device": "dimmer", "setButton": true}}"#
    #expect(try await run(try plan(press + ", " + second), bench) == [])
  }

  @Test("a message heard while a step that waits for nothing runs answers the step after it", .timeLimit(.minutes(1)))
  func actedAheadOfALoad() async throws {
    let bench = ScriptedBench([[on], [.setButton(lamp)], []], staysOpen: true)
    let steps = press + #", {"load": {"device": "dimmer", "level": 0}}, "# + setButton
    #expect(try await run(try plan(steps), bench) == [])
  }

  @Test("a time that runs out before the wait begins still ends it")
  func expiredEarly() async {
    let inbox = Inbox()
    await inbox.expire(1)
    #expect(await inbox.wait(1, for: .setButton, from: lamp) == .expired)
  }

  @Test("a heartbeat answers a wait for its group, not one for a command it doesn't carry")
  func heartbeat() {
    let beat = LiveMessage.group(lamp, group: 4, command1: nil)
    #expect(LiveRun.matches(beat, .group(4, command1: nil), from: lamp))
    #expect(!LiveRun.matches(beat, .group(4, command1: 0x11), from: lamp))
  }

  @Test("a load that can't take the level asked for is said to be fully on")
  func doesNotDim() async throws {
    let bench = ScriptedBench()
    bench.dims = false
    _ = try await run(try plan(#"{"load": {"device": "dimmer", "level": 30}}"#), bench)
    #expect(bench.log.contains("Step 1: dimmer doesn't dim, so it was turned fully on, not to 30%."))
  }

  @Test("settings that can't be read are said so, by label, and the run goes on")
  func unreadSettings() async throws {
    let bench = ScriptedBench([[on]], failsToRead: true)
    #expect(try await run(try plan(press), bench) == [])
    #expect(bench.log.contains("  Not read: no answer"))
  }

  @Test("a switch that fails ends the run, names the device by label and is not sent again")
  func failedSwitch() async throws {
    let bench = ScriptedBench(failsToSwitch: true)
    let steps = #"{"load": {"device": "dimmer", "level": 100}}, {"load": {"device": "dimmer", "level": 0}}"#
    do {
      _ = try await run(try plan(steps), bench)
      Issue.record("The run went on.")
    } catch {
      #expect("\(error)".contains("switching dimmer failed"))
      #expect(!"\(error)".contains("11.22.33"))
    }
    #expect(bench.log.filter { $0.hasPrefix("load") } == ["load 100"])
  }

  @Test("nothing is switched when nobody can say the bench is ready")
  func notReady() async throws {
    let bench = ScriptedBench()
    await #expect(throws: BenchFailure.self) { try await run(try plan(#"{"load": {"device": "dimmer", "level": 100}}"#), bench, ready: false) }
    #expect(!bench.log.contains { $0.hasPrefix("load") })
  }

  @Test(
    "a plan that could fail partway, ask less than it says or print an address is refused",
    arguments: [
      "",
      #"{"load": {"device": "other", "level": 0}}"#,
      #"{"load": {"device": "dimmer", "level": 101}}"#,
      #"{"say": "Press it"}"#,
      #"{"say": "Press it", "load": {"device": "dimmer", "level": 0}}"#,
      #"{"say": "Press 11.22.33", "expect": {"device": "dimmer", "group": 1}}"#,
      #"{"expect": {"device": "dimmer"}}"#,
      #"{"expect": {"device": "dimmer", "group": 1, "setButton": true}}"#,
      #"{"expect": {"device": "dimmer", "group": 1, "command": "11"}}"#,
      #"{"expect": {"device": "dimmer", "group": 1, "comand": "0x11"}}"#,
      #"{"load": {"device": "dimmer", "level": 0}, "expects": {}}"#,
      #"{"expect": {"device": "dimmer", "group": 1}, "seconds": 0}"#
    ])
  func refused(_ steps: String) {
    #expect(throws: BenchFailure.self) { try plan(steps) }
  }
}
