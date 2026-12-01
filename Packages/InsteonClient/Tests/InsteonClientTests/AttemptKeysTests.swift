@testable import InsteonClient
import InsteonService
import Testing

private struct Lost: Error {}

private actor Gate {
  private var isOpen = false
  private var waiter: CheckedContinuation<Void, Never>?
  func wait() async { if isOpen { return }; await withCheckedContinuation { waiter = $0 } }
  func release() { isOpen = true; waiter?.resume(); waiter = nil }
}

private actor Keys {
  private(set) var seen: [String] = []
  func add(_ key: String) { seen.append(key) }
}

@Suite("An apply attempt keeps one idempotency key while its answer is lost", .timeLimit(.minutes(1)))
struct AttemptKeysTests {

  @Test func aFailureThatMayHaveFollowedAWriteIsLostAndARefusalThatWroteNothingIsNot() {
    let lost: [any Error] = [
      Lost(), CancellationError(), ConnectionError.interrupted(path: "p"), ConnectionError.outcomeUnknown(sent: true), ConnectionError.badResponse(path: "p"),
      ConnectionError.rejected(code: "modemRejected", sent: true), ConnectionError.modemUnavailable(cause: nil), ServiceControlError.modemUnavailable(.connecting)
    ]
    let settled: [any Error] = [
      ServiceControlError.busy, ServiceControlError.planStale, ServiceControlError.consentRequired, ServiceControlError.deviceNotAnswering,
      ConnectionError.rejected(code: "invalidCommand", sent: false), ConnectionError.outcomeUnknown(sent: false), ConnectionError.forbidden(path: "p"),
      ConnectionError.unauthorized(paths: ["p"]), ConnectionError.idempotencyKeyReused, ConnectionError.invalidBody, ConnectionError.noPathReached([])
    ]
    for error in lost { #expect(AttemptKeys.isLost(error), "\(error)") }
    for error in settled { #expect(!AttemptKeys.isLost(error), "\(error)") }
  }

  @Test func aLostAttemptAsksAgainWithTheSameKeyAndAnAnsweredOneIsFreed() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()

    await #expect(throws: Lost.self) { try await attempts.run(attempt: "a") { key in await keys.add(key); throw Lost() } }
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.count == 3 && seen[0] == seen[1] && seen[1] != seen[2], "the answer freed the key")
  }

  @Test func aRefusalThatWroteNothingFreesTheKey() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()

    await #expect(throws: ServiceControlError.busy) { try await attempts.run(attempt: "a") { key in await keys.add(key); throw ServiceControlError.busy } }
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.count == 2 && seen[0] != seen[1])
  }

  @Test func aCallerKeyIsPassedThroughAndNothingIsKept() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()

    await #expect(throws: Lost.self) { try await attempts.run(attempt: "a", idempotencyKey: "mine") { key in await keys.add(key); throw Lost() } }
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.first == "mine" && seen.count == 2 && seen[1] != "mine")
  }

  @Test func aLostAttemptIsNeverEvictedByOtherAttempts() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()
    await #expect(throws: Lost.self) { try await attempts.run(attempt: "first") { key in await keys.add(key); throw Lost() } }
    for index in 0..<100 {
      _ = try? await attempts.run(attempt: "other-\(index)") { _ in throw Lost() } as Int
    }

    _ = try await attempts.run(attempt: "first") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.count == 2 && seen[0] == seen[1])
  }

  @Test func oneCallerSettlingNeverFreesTheKeyAnotherCallerOfTheAttemptStillHolds() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()
    let started = Gate()
    let gate = Gate()
    let held = Task { try await attempts.run(attempt: "a") { key in await keys.add(key); await started.release(); await gate.wait(); return 1 } }
    await started.wait()

    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }
    await gate.release()
    _ = try await held.value
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.count == 4)
    #expect(seen[0] == seen[1] && seen[1] == seen[2], "callers of one attempt share its key while one still holds it")
    #expect(seen[3] != seen[0], "once no caller holds an answered attempt, the next ask is another attempt")
  }

  @Test func anAnswerFromOneCallerSettlesTheAttemptEvenWhenAnotherCallerLostItsAnswer() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()
    let started = Gate()
    let gate = Gate()
    let held = Task { try await attempts.run(attempt: "a") { key in await keys.add(key); await started.release(); await gate.wait(); throw Lost() } as Int }
    await started.wait()

    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }
    await gate.release()
    _ = try? await held.value
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.count == 3 && seen[0] == seen[1] && seen[2] != seen[0], "the answer settled the attempt, so its key is freed")
  }

  @Test func aCallerThatLostItsAnswerBeforeAnotherGotOneDoesNotKeepAStaleKey() async throws {
    let attempts = AttemptKeys()
    let keys = Keys()
    let started = Gate()
    let gate = Gate()
    let held = Task { try await attempts.run(attempt: "a") { key in await keys.add(key); await started.release(); await gate.wait(); return 1 } }
    await started.wait()

    await #expect(throws: Lost.self) { try await attempts.run(attempt: "a") { key in await keys.add(key); throw Lost() } }
    await gate.release()
    _ = try await held.value
    _ = try await attempts.run(attempt: "a") { key in await keys.add(key); return 1 }

    let seen = await keys.seen
    #expect(seen.count == 3 && seen[2] != seen[0])
  }
}
