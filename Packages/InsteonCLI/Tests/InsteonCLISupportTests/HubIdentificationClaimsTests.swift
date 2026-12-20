import Foundation
import InsteonCLISupport
import InsteonConfiguration
import Testing

struct HubIdentificationClaimsTests {

  private struct Hub: Equatable, Sendable {
    let host: String
    let port: Int
  }

  private let served = Hub(host: "192.168.1.20", port: 25105)
  private let free = Hub(host: "192.168.1.21", port: 25105)

  private func cache() -> (environment: [String: String], remove: () -> Void) {

    let home = FileManager.default.temporaryDirectory.appendingPathComponent("hub-claims-\(UUID().uuidString)", isDirectory: true)

    return (["XDG_CACHE_HOME": home.path], { try? FileManager.default.removeItem(at: home) })

  }

  @Test func leavesOutAHubTheServerHoldsAndSaysWhy() throws {

    let cache = cache()
    defer { cache.remove() }

    let server = try #require(try ModemClaim.take(.hub(host: served.host, port: served.port), holder: .server, environment: cache.environment, warn: { _ in }))
    defer { server.release() }

    var notes: [String] = []
    let claims = HubIdentificationClaims.take([served, free], address: { ($0.host, $0.port) }, environment: cache.environment, note: { notes.append($0) })
    defer { claims.release() }

    #expect(claims.hubs == [free])
    #expect(notes == ["Not identifying the Hub at 192.168.1.20:25105: " + ModemClaimError.held(by: .server).description])

  }

  @Test func holdsEachHubItAsksUntilReleased() throws {

    let cache = cache()
    defer { cache.remove() }

    let claims = HubIdentificationClaims.take([free], address: { ($0.host, $0.port) }, environment: cache.environment, note: { _ in })

    #expect(throws: ModemClaimError.held(by: .command)) {
      try ModemClaim.take(.hub(host: free.host, port: free.port), holder: .server, environment: cache.environment, warn: { _ in })
    }

    claims.release()

    let server = try #require(try ModemClaim.take(.hub(host: free.host, port: free.port), holder: .server, environment: cache.environment, warn: { _ in }))
    server.release()

  }

  @Test func asksEveryHubUnguardedWithOneWarningWhenThereIsNoPlaceForAClaim() {

    var notes: [String] = []
    let claims = HubIdentificationClaims.take([served, free], address: { ($0.host, $0.port) }, environment: [:], note: { notes.append($0) })

    #expect(claims.hubs == [served, free])
    #expect(notes == [ModemClaim.noPlaceNote])

  }

}
