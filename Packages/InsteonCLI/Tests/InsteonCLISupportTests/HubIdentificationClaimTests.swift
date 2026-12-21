import Foundation
import InsteonCLISupport
import InsteonConfiguration
import Testing

@Suite(.timeLimit(.minutes(1)))
struct HubIdentificationClaimTests {

  private let served = ModemTarget.hub(host: "192.168.1.20", port: 25105)
  private let free = ModemTarget.hub(host: "192.168.1.21", port: 25105)

  private func cache() -> (environment: [String: String], remove: @Sendable () -> Void) {

    let home = FileManager.default.temporaryDirectory.appendingPathComponent("hub-claim-\(UUID().uuidString)", isDirectory: true)

    return (["XDG_CACHE_HOME": home.path], { try? FileManager.default.removeItem(at: home) })

  }

  private func serverTakes(_ target: ModemTarget, _ environment: [String: String]) throws -> ModemClaim? {

    try ModemClaim.take(target, holder: .server, environment: environment, warn: { _ in })

  }

  @Test func leavesOutAHubTheServerHoldsAndSaysWhy() async throws {

    let cache = cache()
    defer { cache.remove() }

    let server = try #require(try serverTakes(served, cache.environment))
    defer { server.release() }

    let notes = Notes()
    let claim = HubIdentificationClaim(environment: cache.environment, note: notes.add)

    #expect(await claim.take(host: "192.168.1.20", port: 25105) == false)
    #expect(notes.all == ["Not identifying the Hub at 192.168.1.20:25105: " + ModemClaimError.held(by: .server).description])

  }

  @Test func holdsOnlyTheHubBeingAsked() async throws {

    let cache = cache()
    defer { cache.remove() }

    let claim = HubIdentificationClaim(environment: cache.environment, note: { _ in })

    #expect(await claim.take(host: "192.168.1.21", port: 25105))
    #expect(throws: ModemClaimError.held(by: .command)) { try serverTakes(free, cache.environment) }

    // Taking the next Hub lets go of the one before.
    #expect(await claim.take(host: "192.168.1.20", port: 25105))
    try #require(try serverTakes(free, cache.environment)).release()
    #expect(throws: ModemClaimError.held(by: .command)) { try serverTakes(served, cache.environment) }

    await claim.release()
    try #require(try serverTakes(served, cache.environment)).release()

  }

  @Test func asksEveryHubUnguardedWithOneWarningWhenThereIsNoPlaceForAClaim() async {

    let notes = Notes()
    let claim = HubIdentificationClaim(environment: [:], note: notes.add)

    #expect(await claim.take(host: "192.168.1.20", port: 25105))
    #expect(await claim.take(host: "192.168.1.21", port: 25105))
    #expect(notes.all == [ModemClaim.noPlaceNote])

  }

}

/// The lines a holder noted, from any task.
private final class Notes: @unchecked Sendable {

  private let lock = NSLock()

  private var lines: [String] = []

  var all: [String] { lock.withLock { lines } }

  func add(_ line: String) { lock.withLock { lines.append(line) } }

}
