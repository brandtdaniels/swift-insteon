import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonClient
import InsteonNetworking
import InsteonProtocol
import InsteonService
import Testing

private let healthy = json(#"{"version":1,"status":"ready","modem":{"connected":true,"cause":null}}"#)
private let applied = json(#"{"address":"1A.2B.3C","alsoChanged":[],"before":"off","button":null,"key":"glow","outcome":"applied","persistence":"saved","reported":"on","requested":"on","version":1}"#)
private let listing = json(#"{"address":"1A.2B.3C","productName":null,"settings":[],"version":1}"#)

/// Counts the writes a fake service has seen, so the first is lost and the later ones answer.
private final class Puts: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  func next() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
}

/// The real path under a real connection: the write's answer is lost after it was sent.
@Suite("A connection over the real path loses a settings write", .timeLimit(.minutes(1)))
struct ConnectionSettingsOverServicePathTests {

  private func connection(_ puts: Puts) -> (ClientConnection, FakeHTTPClient) {
    let http = FakeHTTPClient { request in
      switch (request.httpMethod, request.url?.path) {
      case ("GET", "/api/v1/health"): return healthy
      case ("GET", _): return listing
      default:
        if puts.next() == 1 { throw Unplugged() }
        return applied
      }
    }
    return (ClientConnection(paths: [ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: "tok-invented", http: http)]), http)
  }

  private func keys(_ http: FakeHTTPClient) async -> [String] {
    await http.requests.filter { $0.httpMethod == "PUT" }.compactMap { $0.value(forHTTPHeaderField: "Idempotency-Key") }
  }

  @Test func aLostWriteIsAnUnknownOutcomeThatSaysItWasSentAndTheConnectionKeepsItsPath() async throws {
    let (c, _) = connection(Puts())

    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await c.setDeviceSetting(of: InsteonAddress(0x1A, 0x2B, 0x3C), key: "glow", value: "on") }

    #expect(await c.currentPath == "lan", "the path is not dropped: the request is known to have been sent")
  }

  @Test func aBlindRetryCarriesTheSameKey() async throws {
    let address = InsteonAddress(0x1A, 0x2B, 0x3C)
    let (c, http) = connection(Puts())
    _ = try? await c.setDeviceSetting(of: address, key: "glow", value: "on")

    _ = try await c.setDeviceSetting(of: address, key: "glow", value: "on")

    let sent = await keys(http)
    #expect(sent.count == 2 && sent[0] == sent[1], "a blind retry replays")
  }

  @Test func aReadOfTheDevicesSettingsFreesTheLostKeySoTheSameWriteIsNew() async throws {
    let address = InsteonAddress(0x1A, 0x2B, 0x3C)
    let (c, http) = connection(Puts())
    _ = try? await c.setDeviceSetting(of: address, key: "glow", value: "on")

    _ = try await c.deviceSettings(of: address)
    _ = try await c.setDeviceSetting(of: address, key: "glow", value: "on")

    let sent = await keys(http)
    #expect(sent.count == 2 && sent[0] != sent[1], "after a read the same write is a new attempt")
  }
}
