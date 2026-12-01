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

  @Test func theCascadeAskedForIsThePathsAndDefaultsToNone() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try await connection.planLink(action: .remove, device: lampAddress, cascade: true)
    _ = try await connection.planLink(action: .remove, device: lampAddress)

    #expect(await calls.cascades == [true, false])
  }

  @Test func aCascadeOnAnAdditionIsInvalidBeforeAnyPathIsAsked() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.invalidLinkRequest) { try await connection.planLink(action: .add, device: lampAddress, cascade: true) }
    #expect(await calls.asked.isEmpty)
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

@Suite("ClientConnection gives a link apply the rules of a write", .timeLimit(.minutes(1)))
struct ClientConnectionLinkApplyTests {
  private let consent = DeviceLinkConsent(writeLinkRecords: true, readFingerprint: "sha256:x")

  @Test func anApplyThatMayHaveBeenSentIsNeverRepeatedOnAnyPath() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let remote = ScriptedPath("remote")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls), remote])

    await #expect(throws: ConnectionError.interrupted(path: "local")) { try await connection.applyLink(planId: "p", consent: consent) }
    #expect(await calls.asked == ["applyLink"])
    #expect(await remote.calls.asked.isEmpty)
    #expect(await connection.currentPath == nil)
  }

  @Test func anApplyThatWasNeverSentMovesToTheNextPath() async throws {
    let local = ScriptedPath("local", calls: ScriptedCalls(label: "local", script: [.notReached]))
    let remote = ScriptedPath("remote")
    let connection = ClientConnection(paths: [local, remote])

    _ = try await connection.applyLink(planId: "p", consent: consent)

    #expect(await remote.calls.asked == ["applyLink"])
  }

  @Test func aCallerKeyIsPassedThrough() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try await connection.applyLink(planId: "p", consent: consent, idempotencyKey: "mine-1")

    #expect(await calls.linkKeys == ["mine-1"])
  }

  @Test func aKeyIsMadeOncePerApplyAndAskingAgainAfterALostAnswerCarriesTheSameKey() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.interrupted(path: "local")) { try await connection.applyLink(planId: "p", consent: consent) }
    _ = try await connection.applyLink(planId: "p", consent: consent)

    let keys = await calls.linkKeys
    #expect(keys.count == 2 && !keys[0].isEmpty && keys[0] == keys[1], "the same apply is asked again with the same key")
  }

  @Test func anApplyCanceledAfterItWasSentKeepsItsKeySoAskingAgainReplaysIt() async throws {
    let calls = ScriptedCalls(label: "local", script: [.canceled])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: CancellationError.self) { try await connection.applyLink(planId: "p", consent: consent) }
    _ = try await connection.applyLink(planId: "p", consent: consent)

    let keys = await calls.linkKeys
    #expect(keys.count == 2 && keys[0] == keys[1])
  }

  @Test func aKeyIsNeverReusedForAnotherPlanOrAnotherConsent() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted, .interrupted, .interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try? await connection.applyLink(planId: "p", consent: consent)
    _ = try? await connection.applyLink(planId: "q", consent: consent)
    _ = try? await connection.applyLink(planId: "p", consent: DeviceLinkConsent(writeLinkRecords: true, readFingerprint: "sha256:y"))

    let keys = await calls.linkKeys
    #expect(Set(keys).count == 3)
  }

  @Test func anApplyThatGotAnAnswerIsDoneSoTheNextOneOnTheSamePlanMakesItsOwnKey() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try await connection.applyLink(planId: "p", consent: consent)
    _ = try await connection.applyLink(planId: "p", consent: consent)

    let keys = await calls.linkKeys
    #expect(keys.count == 2 && keys[0] != keys[1])
  }

  @Test func aScopeTooLowIsForbiddenAndNothingIsRepeated() async throws {
    let calls = ScriptedCalls(label: "local", script: [.forbidden])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.forbidden(path: "local")) { try await connection.applyLink(planId: "p", consent: consent) }
    #expect(await calls.asked == ["applyLink"])
  }

  @Test func aPathThatCarriesNoLinkingIsUnsupported() async throws {
    let connection = ClientConnection(paths: [EventPath("local", subscriptions: [])])

    await #expect(throws: ConnectionError.unsupported(paths: ["local"])) { try await connection.applyLink(planId: "p", consent: consent) }
  }
}
