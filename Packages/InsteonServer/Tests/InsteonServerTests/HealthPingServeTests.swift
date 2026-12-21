import Foundation
import InsteonCore
import InsteonHubClient
import InsteonPluginKit
import Testing
@testable import InsteonServerSupport

/// Counts the pings a health ping sends, in place of an outside monitor.
final class CountingPinger: PingSending, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var pings: Int { lock.withLock { count } }
  func ping() async throws { lock.withLock { count += 1 } }
}

final class HealthPingReportLog: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [HealthPingReport] = []
  var all: [HealthPingReport] { lock.withLock { items } }
  func add(_ report: HealthPingReport) { lock.withLock { items.append(report) } }
}

/// The health ping reading the real server's health route with a read client's token.
@Suite(.timeLimit(.minutes(2)))
struct HealthPingServeTests: ServingTests {
  let gatewayPassword = String(repeating: "g", count: 40)
  let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  private func check(_ server: RunningServer, token: String) async throws -> (pings: Int, reports: [HealthPingReport]) {
    let pinger = CountingPinger()
    let reports = HealthPingReportLog()
    let ping = HealthPing(source: ServiceHealthSource(service: server.plugin(token: token)), pinger: pinger, interval: .seconds(300), report: reports.add)
    try await ping.check()
    return (pinger.pings, reports.all)
  }

  @Test func aServerConnectedToItsHubIsPinged() async throws {
    let server = try await start(try scratch(), openModem: opener(ScriptedHubOpener([.connect(HubLink())])))
    _ = await server.code("modem_connected")
    let token = try await server.token(named: "Health ping", scope: "read", password: gatewayPassword)
    let result = try await check(server, token: token)
    #expect(result.pings == 1)
    #expect(result.reports == [.pinged])
    await server.stop()
  }

  @Test func aServerWhoseHubIsAwayIsNotPingedAndSaysWhy() async throws {
    let server = try await start(try scratch(), openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    _ = await server.code("hub_unreachable")
    let token = try await server.token(named: "Health ping", scope: "read", password: gatewayPassword)
    let result = try await check(server, token: token)
    #expect(result.pings == 0)
    #expect(result.reports.count == 1)
    guard case let .withheld(_, cause) = result.reports.first else {
      Issue.record("expected the ping to be withheld, got \(result.reports)")
      return
    }
    #expect(cause == "hubUnreachable")
    await server.stop()
  }

  @Test func aRevokedTokenStopsTheHealthPing() async throws {
    let server = try await start(try scratch(), openModem: opener(ScriptedHubOpener([.connect(HubLink())])))
    _ = await server.code("modem_connected")
    let pinger = CountingPinger()
    let ping = HealthPing(source: ServiceHealthSource(service: server.plugin(token: "not-a-token")), pinger: pinger, interval: .seconds(300))
    await #expect(throws: PluginError.self) { try await ping.check() }
    #expect(pinger.pings == 0)
    await server.stop()
  }
}
