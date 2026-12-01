import InsteonClient
import InsteonProtocol
import InsteonService
import Testing

@Suite("ClientConnection gives linking the rules of a read", .timeLimit(.minutes(1)))
struct ClientConnectionLinkPlanTests {

  @Test func aPlanThatLosesItsPathIsAskedOnceMoreOnTheSamePath() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    let plan = try await connection.planLink(action: .add, device: lampAddress)

    #expect(plan.device == lampAddress && plan.action == .add)
    #expect(await calls.asked == ["planLink", "planLink"])
  }

  @Test func aPlanThatWasNeverSentMovesToTheNextPath() async throws {
    let local = ScriptedPath("local", calls: ScriptedCalls(label: "local", script: [.notReached]))
    let remote = ScriptedPath("remote")
    let connection = ClientConnection(paths: [local, remote])

    _ = try await connection.planLink(action: .remove, device: lampAddress)

    #expect(await remote.calls.asked == ["planLink"])
  }

  @Test func aScopeTooLowIsForbiddenAndNothingIsRepeated() async throws {
    let calls = ScriptedCalls(label: "local", script: [.forbidden])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.forbidden(path: "local")) { try await connection.planLink(action: .add, device: lampAddress) }
    #expect(await calls.asked == ["planLink"])
  }

  @Test func aPathThatCarriesNoLinkingIsUnsupported() async throws {
    let connection = ClientConnection(paths: [EventPath("local", subscriptions: [])])

    await #expect(throws: ConnectionError.unsupported(paths: ["local"])) { try await connection.planLink(action: .add, device: lampAddress) }
  }
}
