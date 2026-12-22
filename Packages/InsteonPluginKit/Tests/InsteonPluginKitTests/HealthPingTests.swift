import Foundation
import Testing
@testable import InsteonPluginKit

/// Answers each health read from a script. When the script is spent, it refuses the credential, which ends a run.
final class ScriptedHealth: HealthReading, @unchecked Sendable {
  private let lock = NSLock()
  private var script: [Result<HealthReport, PluginError>]
  private var reads = 0

  init(_ script: [Result<HealthReport, PluginError>]) { self.script = script }

  var readCount: Int { lock.withLock { reads } }

  func health() async throws -> HealthReport {
    let next: Result<HealthReport, PluginError> = lock.withLock {
      reads += 1
      return script.isEmpty ? .failure(.unauthorized(status: 401, code: nil)) : script.removeFirst()
    }
    return try next.get()
  }
}

/// Answers ready, after the task reading it was asked to stop.
struct CancelingHealth: HealthReading {
  func health() async throws -> HealthReport {
    withUnsafeCurrentTask { $0?.cancel() }
    return HealthReport(status: "ready", modemConnected: true)
  }
}

/// Counts pings, and fails the ones it was told to.
final class RecordingPinger: PingSending, @unchecked Sendable {
  private let lock = NSLock()
  private var failures: [PingError?]
  private var sent = 0
  private var taken = 0

  init(failures: [PingError?] = []) { self.failures = failures }

  var attempts: Int { lock.withLock { sent } }
  var received: Int { lock.withLock { taken } }

  func ping() async throws {
    let failure: PingError? = lock.withLock {
      sent += 1
      let failure = failures.isEmpty ? nil : failures.removeFirst()
      if failure == nil { taken += 1 }
      return failure
    }
    if let failure { throw failure }
  }
}

final class HealthPingReports: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [HealthPingReport] = []
  var all: [HealthPingReport] { lock.withLock { items } }
  func add(_ report: HealthPingReport) { lock.withLock { items.append(report) } }
}

private let ready = HealthReport(status: "ready", modemConnected: true)
private let hubAway = HealthReport(status: "degraded", modemConnected: false, cause: "hubUnreachable")
private let starting = HealthReport(status: "starting", modemConnected: false, cause: "connecting")

@Suite(.timeLimit(.minutes(1)))
struct HealthPingTests {
  private func run(_ ping: HealthPing<ScriptedHealth>) async -> (any Error)? {
    do { try await ping.run(); return nil } catch { return error }
  }

  private func ping(_ source: ScriptedHealth, _ pinger: RecordingPinger, clock: RecordingClock = RecordingClock(), interval: Duration = .seconds(300), reports: HealthPingReports = HealthPingReports()) -> HealthPing<ScriptedHealth> {
    HealthPing(source: source, pinger: pinger, interval: interval, clock: clock, report: reports.add)
  }

  // MARK: Healthy

  @Test func aReadyServiceConnectedToItsModemIsPingedAtOnceAndThenEachInterval() async throws {
    let source = ScriptedHealth([.success(ready), .success(ready), .success(ready)])
    let pinger = RecordingPinger()
    let clock = RecordingClock()
    let reports = HealthPingReports()
    let error = await run(ping(source, pinger, clock: clock, reports: reports))
    #expect(error as? PluginError == .unauthorized(status: 401, code: nil))
    #expect(pinger.received == 3)
    #expect(reports.all == [.pinged, .pinged, .pinged])
    // The first check comes before any wait; each later one follows one interval.
    #expect(clock.sleeps == [.seconds(300), .seconds(300), .seconds(300)])
  }

  // MARK: Withheld, so the monitor alerts

  @Test func noPingIsSentWhileTheHubIsAwayAndPingingResumesWhenItIsBack() async throws {
    let source = ScriptedHealth([.success(ready), .success(hubAway), .success(hubAway), .success(ready)])
    let pinger = RecordingPinger()
    let reports = HealthPingReports()
    _ = await run(ping(source, pinger, reports: reports))
    #expect(pinger.attempts == 2)
    #expect(reports.all == [.pinged, .withheld(status: "degraded", cause: "hubUnreachable"), .withheld(status: "degraded", cause: "hubUnreachable"), .pinged])
  }

  @Test func aServiceStillStartingIsNotVouchedFor() async throws {
    let source = ScriptedHealth([.success(starting)])
    let pinger = RecordingPinger()
    let reports = HealthPingReports()
    _ = await run(ping(source, pinger, reports: reports))
    #expect(pinger.attempts == 0)
    #expect(reports.all.first == .withheld(status: "starting", cause: "connecting"))
  }

  @Test func aReadyStatusWithoutAConnectedModemIsNotVouchedFor() async throws {
    let source = ScriptedHealth([.success(HealthReport(status: "ready", modemConnected: false))])
    let pinger = RecordingPinger()
    _ = await run(ping(source, pinger))
    #expect(pinger.attempts == 0)
  }

  @Test func aServiceThatDoesNotAnswerGetsNoPingAndIsAskedAgainNextInterval() async throws {
    let source = ScriptedHealth([.failure(.unreachable), .failure(.rejected(status: 500, code: nil)), .failure(.malformedResponse), .success(ready)])
    let pinger = RecordingPinger()
    let clock = RecordingClock()
    let reports = HealthPingReports()
    _ = await run(ping(source, pinger, clock: clock, reports: reports))
    #expect(pinger.attempts == 1)
    #expect(reports.all == [.serviceUnavailable(.unreachable), .serviceUnavailable(.rejected(status: 500, code: nil)), .serviceUnavailable(.malformedResponse), .pinged])
    // An unanswered check waits the ordinary interval, not a backoff.
    #expect(Set(clock.sleeps) == [.seconds(300)])
  }

  @Test func aHubWhosePollsHaveGoneQuietIsNotVouchedForEvenWhileTheServiceCallsItConnected() async throws {
    let source = ScriptedHealth([
      .success(HealthReport(status: "ready", modemConnected: true, lastPollAgeSeconds: 900)),
      .success(HealthReport(status: "ready", modemConnected: true, lastPollAgeSeconds: 120)),
      .success(HealthReport(status: "ready", modemConnected: true, lastPollAgeSeconds: nil))
    ])
    let pinger = RecordingPinger()
    let reports = HealthPingReports()
    _ = await run(ping(source, pinger, reports: reports))
    // At the limit still counts; a serial modem, which isn't polled, reports no age.
    #expect(reports.all == [.pollStale(ageSeconds: 900), .pinged, .pinged])
  }

  @Test func aHealthPingToldToStopWhileItReadsSendsNoPing() async throws {
    let pinger = RecordingPinger()
    let ping = HealthPing(source: CancelingHealth(), pinger: pinger, interval: .seconds(300))
    await #expect(throws: CancellationError.self) { try await ping.check() }
    #expect(pinger.attempts == 0)
  }

  // MARK: The monitor

  @Test func aPingTheMonitorDidNotTakeIsReportedAndNotRetriedBeforeTheNextCheck() async throws {
    let source = ScriptedHealth([.success(ready), .success(ready)])
    let pinger = RecordingPinger(failures: [.rejected(status: 503)])
    let reports = HealthPingReports()
    _ = await run(ping(source, pinger, reports: reports))
    #expect(pinger.attempts == 2)
    #expect(reports.all == [.pingFailed(.rejected(status: 503)), .pinged])
  }

  // MARK: Stopping

  @Test func aRefusedTokenStopsTheRunBecauseWaitingCannotFixIt() async throws {
    let source = ScriptedHealth([.failure(.unauthorized(status: 403, code: "forbidden")), .success(ready)])
    let pinger = RecordingPinger()
    let error = await run(ping(source, pinger))
    #expect(error as? PluginError == .unauthorized(status: 403, code: "forbidden"))
    #expect(source.readCount == 1)
    #expect(pinger.attempts == 0)
  }

  @Test func theIntervalIsHeldBetweenAMinuteAndADay() async throws {
    for (asked, used) in [(Duration.seconds(5), Duration.seconds(60)), (.seconds(200_000), .seconds(86_400))] {
      let clock = RecordingClock(ceiling: 1)
      _ = await run(ping(ScriptedHealth([.success(ready), .success(ready)]), RecordingPinger(), clock: clock, interval: asked))
      #expect(clock.sleeps == [used])
    }
  }

  // MARK: Reading the health report

  @Test func theHealthReportIsReadFromTheContractsJSON() throws {
    let body = Data(#"{"version":1,"status":"degraded","modem":{"connected":false,"cause":"credentialsRejected"},"lastExchangeAgeSeconds":null,"lastPollAgeSeconds":null,"snapshotAgeSeconds":3600,"persistence":"saved"}"#.utf8)
    #expect(HealthReport(json: body) == HealthReport(status: "degraded", modemConnected: false, cause: "credentialsRejected"))
    #expect(HealthReport(json: Data(#"{"version":1,"status":"ready","modem":{"connected":true}}"#.utf8))?.isHealthy == true)
    #expect(HealthReport(json: Data(#"{"status":"ready","modem":{"connected":true},"lastPollAgeSeconds":7}"#.utf8))?.lastPollAgeSeconds == 7)
    #expect(HealthReport(json: Data(#"{"status":"ready"}"#.utf8)) == nil)
    #expect(HealthReport(json: Data("not json".utf8)) == nil)
  }

  @Test func neitherThePingerNorItsErrorsNameTheMonitorsAddress() {
    let secret = "https://monitor.example/ping/0f1e2d3c"
    let pinger = HTTPPinger(url: URL(string: secret)!)
    #expect(!String(describing: pinger).contains("0f1e2d3c"))
    #expect(!String(reflecting: pinger).contains("0f1e2d3c"))
    for error in [PingError.rejected(status: 404), .unreachable] {
      #expect(!error.description.contains("monitor.example"))
    }
  }
}

@Suite(.timeLimit(.minutes(1)))
struct PingRedirectTests {
  @Test func aRedirectingMonitorAddressSaysItWasNotFollowed() {
    #expect(PingError.rejected(status: 301).description == "The monitor's address answered with a redirect (301), which is never followed. Use the address it redirects to.")
    #expect(PingError.rejected(status: 302).description == "The monitor's address answered with a redirect (302), which is never followed.")
  }
}
