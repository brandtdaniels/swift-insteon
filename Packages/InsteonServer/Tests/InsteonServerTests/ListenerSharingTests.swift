import Foundation
import InsteonCore
import InsteonHubClient
import Testing
@testable import InsteonServerSupport

/// Two servers never share a port: the second one's listener fails to bind, and it stops with the
/// port-in-use failure and its exit status.
@Suite(.timeLimit(.minutes(1)))
struct ListenerSharingTests: ServingTests {
  let gatewayPassword = String(repeating: "g", count: 40)
  let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  @Test func aSecondServerOnAPortAFirstOneServesFailsWithPortInUseAndNeverShares() async throws {
    let first = try await start(try scratch(), openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    let directory = try scratch()
    let environment = ["HOME": directory.path, "INSTEON_GATEWAY_PASSWORD": gatewayPassword, "INSTEON_HUB_USERNAME": "hub-user", "INSTEON_HUB_PASSWORD": "hub-secret-pass"]
    let arguments = ["--state", directory.appendingPathComponent("state.json").path, "--port", String(first.port), "--hub", "192.168.1.20"]
    let capture = ServerLogCapture()
    var failure: ServerFailure?
    do {
      try await ServerRunner.run(arguments: arguments, environment: environment, logger: capture.logger, openModem: { _, _, snapshot, onPollSucceeded, body in
        try await ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))]).withNetwork(snapshot: snapshot, onPollSucceeded: onPollSucceeded, body)
      }, timing: ServerRunner.Timing(), hubPro: .live)
    } catch {
      failure = ServerFailure(error)
    }
    #expect(failure?.code == .portInUse)
    #expect(failure?.message == "127.0.0.1:\(first.port) is already in use. Stop the other program or choose another port with --port.")
    #expect(failure?.exitStatus == ServerFailure.unavailableStatus)
    #expect(!capture.records.contains { $0.message.hasPrefix("Serving") })
    // The first server still answers.
    let health = try await first.request("/api/v1/health", password: gatewayPassword)
    #expect(health.status == 200)
    await first.stop()
  }
}
