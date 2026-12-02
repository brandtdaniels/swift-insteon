import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonCore
import InsteonHubClient
import Testing
@testable import InsteonServerSupport

/// A server asked to stop, as SIGTERM does, cancels the reads in flight and ends in bounded time with a
/// clean exit. Every wait is on a signal: a message sent to the modem, a log record, or a clock the test
/// releases. Nothing waits on real time.
@Suite(.timeLimit(.minutes(1)))
struct ServerShutdownTests: ServingTests {
  let gatewayPassword = String(repeating: "g", count: 40)
  let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  /// Waits until the server has sent the modem a request for the device, which the modem never answers.
  private func waitForRequestToDevice(_ connection: ScriptingConnection) async {
    for await bytes in connection.sent where bytes.count > 1 && bytes[1] == 0x62 { return }
  }

  @Test func aStopRequestCancelsARefreshWaitingOnADeviceAndTheServerEndsCleanly() async throws {
    let connection = ScriptedModem.connection()
    let trigger = ShutdownTrigger()
    let server = try await start(try scratch(), shutdown: trigger, openModem: { _, catalog, snapshot, _, body in try await ScriptedModem.open(connection, catalog: catalog, snapshot: snapshot, body: body) })
    _ = await server.code("modem_connected")
    let refresh = Task { try await server.request("/api/v1/scenes/refresh", method: "POST", password: gatewayPassword).json["code"] as? String }
    await waitForRequestToDevice(connection)

    trigger.request()

    // The refresh answers as canceled, and the server's run ends without an error.
    #expect(try await refresh.value == "canceled")
    _ = try await server.task.value
    #expect(server.capture.records.contains { $0.message.hasPrefix("Stopping") })
    // The canceled refresh is logged as the failed request it is; nothing else is an error.
    #expect(!server.capture.records.contains { $0.level >= .error && $0.message != "request" })
    await server.stop()
  }

  @Test func aConnectionThatStaysOpenIsClosedWhenTheTimeAllowedRunsOut() async throws {
    let trigger = ShutdownTrigger()
    let server = try await start(try scratch(), shutdown: trigger, openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    _ = await server.code("hub_unreachable")
    // An event stream stays open until its client leaves, so the listener alone would never finish stopping.
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/api/v1/events")!)
    request.setValue("Basic " + Data(("insteon:" + gatewayPassword).utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    let (bytes, response) = try await session.bytes(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    _ = bytes

    trigger.request()
    _ = await server.record { $0.message.hasPrefix("Stopping") }
    trigger.letGraceRunOut()

    _ = try await server.task.value
    #expect(server.capture.records.contains { $0.level == .warning && $0.message.contains("didn't close") })
    await server.stop()
  }
}
