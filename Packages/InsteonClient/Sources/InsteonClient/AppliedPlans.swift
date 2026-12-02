import Foundation
import InsteonService

/// The applies an in-process adapter made with a key, so a repeat of the same apply gets its answer and never writes again.
///
/// A key is reserved before its apply starts, so a second call with the key while the first is out waits for the first's
/// answer. A refusal the service made before it wrote anything frees the key. Any other failure leaves the key's outcome
/// unknown, and a repeat is told so instead of applying again. It keeps the most recent few keys, enough for one session.
actor AppliedPlans<Outcome: Sendable> {
  private enum State {
    case running([CheckedContinuation<Outcome, any Error>])
    case done(Outcome)
    case unknown
  }

  /// Whether an apply that failed after it may have written is remembered as unknown, so a repeat of its key is told so
  /// and never applies. An adapter whose service keeps its own record of what it applied sets it `false`: the key is
  /// freed, and a repeat asks the service, which reports or applies.
  private let remembersUnknown: Bool

  /// Whether a failure may have followed a write. One that may not is a refusal: it frees the key and its waiters are
  /// told the same refusal. Any other failure is lost: its waiters are told the outcome is unknown.
  private let isLost: @Sendable (any Error) -> Bool

  init(remembersUnknown: Bool = true, isLost: @escaping @Sendable (any Error) -> Bool = { !($0 is ServiceControlError) }) {
    self.remembersUnknown = remembersUnknown
    self.isLost = isLost
  }

  private var entries: [(key: String, question: String, state: State)] = []

  /// How many calls wait for an apply that is running.
  var waiting: Int {
    entries.reduce(0) { count, entry in
      if case let .running(waiters) = entry.state { count + waiters.count } else { count }
    }
  }

  func perform(key: String, question: String, _ write: @Sendable () async throws -> Outcome) async throws -> Outcome {
    if let index = entries.firstIndex(where: { $0.key == key }) {
      guard entries[index].question == question else { throw ConnectionError.idempotencyKeyReused }
      switch entries[index].state {
      case let .done(outcome): return outcome
      case .unknown: throw ConnectionError.outcomeUnknown(sent: true)
      case .running:
        return try await withCheckedThrowingContinuation { continuation in
          if case var .running(waiting) = entries[index].state {
            waiting.append(continuation)
            entries[index].state = .running(waiting)
          }
        }
      }
    }
    entries.append((key, question, .running([])))
    if entries.count > 32, let oldest = entries.firstIndex(where: { if case .running = $0.state { false } else { true } }) { entries.remove(at: oldest) }
    do {
      let outcome = try await write()
      finish(key, .done(outcome), result: .success(outcome))
      return outcome
    } catch {
      guard isLost(error) else {
        // Refused before the first write: nothing happened, so the key is free again.
        finish(key, nil, result: .failure(error))
        throw error
      }
      finish(key, remembersUnknown ? .unknown : nil, result: .failure(ConnectionError.outcomeUnknown(sent: true)))
      throw error
    }
  }

  private func finish(_ key: String, _ state: State?, result: Result<Outcome, any Error>) {
    guard let index = entries.firstIndex(where: { $0.key == key }) else { return }
    if case let .running(waiting) = entries[index].state {
      for continuation in waiting { continuation.resume(with: result) }
    }
    if let state { entries[index].state = state } else { entries.remove(at: index) }
  }
}
