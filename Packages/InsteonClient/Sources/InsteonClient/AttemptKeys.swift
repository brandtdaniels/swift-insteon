import Foundation
import InsteonService

/// The idempotency key of each apply or write attempt, so asking again for the same plan and consent after a lost answer carries
/// the same key, and a key made for one plan is never used for another.
///
/// A key is made on the first ask and kept while the answer is lost: the call may have reached the service, so the next
/// ask must reach it with the same key and let it replay or report. An answer, or a refusal that wrote nothing, settles
/// the attempt and frees the key once no caller of the attempt is still waiting. Callers of one attempt at the same
/// time share its key, so the service answers all of them once. Once an answer has settled an attempt and no caller holds
/// it, asking again is another attempt, which the service refuses as already applied.
///
/// An attempt whose answer was lost is kept until it is asked again, up to a large cap; past the cap the oldest attempt
/// no caller holds is forgotten.
actor AttemptKeys {
  private struct Entry {
    let attempt: String
    let key: String
    var holders: Int
    var isLost: Bool
    var isSettled: Bool
    /// The tick at which the answer was last lost.
    var lostAt = 0
  }

  private var tick = 0

  private var entries: [Entry] = []
  private static let capacity = 1024

  /// Makes the key of an attempt if it has none, asks with it, and settles or keeps it by how the ask ended.
  ///
  /// - Parameters:
  ///   - attempt: What names the attempt: the plan and the consent.
  ///   - idempotencyKey: A caller's own key, which is passed through and kept nowhere, or `nil` to use the attempt's.
  ///   - body: The ask, given the key to carry.
  nonisolated func run<Result: Sendable>(attempt: String, idempotencyKey: String? = nil, _ body: @Sendable (String) async throws -> Result) async throws -> Result {
    if let idempotencyKey { return try await body(idempotencyKey) }
    let key = await begin(attempt)
    do {
      let result = try await body(key)
      await end(attempt, isLost: false)
      return result
    } catch {
      await end(attempt, isLost: Self.isLost(error))
      throw error
    }
  }

  /// The point in the order of lost answers a read starts at. A read that began at a mark has seen only what was lost
  /// before it.
  func mark() -> Int { tick }

  /// Frees the keys kept for lost answers of the attempts that start with a prefix, once no caller holds them, and only
  /// those lost at or before `mark`. A caller that read what the device holds has seen the truth as of its read, so the
  /// same write asked next is a new attempt; an answer lost while the read was in flight may have landed after the device
  /// was asked, so its key is kept.
  ///
  /// A write lost before the read began is safe to free: the service holds its one admission gate for a write, so a read
  /// at the service cannot run until the write has finished or never started, and the read has seen what that write did.
  func forget(attemptsStartingWith prefix: String, lostThrough mark: Int) {
    entries.removeAll { $0.holders == 0 && $0.isLost && $0.lostAt <= mark && $0.attempt.hasPrefix(prefix) }
  }

  private func begin(_ attempt: String) -> String {
    if let index = entries.firstIndex(where: { $0.attempt == attempt }) {
      // An attempt kept for a lost answer starts a new round when it is asked again.
      if entries[index].holders == 0 { entries[index].isLost = false; entries[index].isSettled = false }
      entries[index].holders += 1
      return entries[index].key
    }
    let key = UUID().uuidString
    entries.append(Entry(attempt: attempt, key: key, holders: 1, isLost: false, isSettled: false))
    if entries.count > Self.capacity, let oldest = entries.firstIndex(where: { $0.holders == 0 }) { entries.remove(at: oldest) }
    return key
  }

  private func end(_ attempt: String, isLost: Bool) {
    guard let index = entries.firstIndex(where: { $0.attempt == attempt }) else { return }
    entries[index].holders -= 1
    // An answer settles the attempt, whether it came before or after another caller lost its own: the service holds the
    // answer under the key, so there is nothing left to ask again.
    if !isLost {
      entries[index].isSettled = true
      entries[index].isLost = false
    } else if !entries[index].isSettled {
      entries[index].isLost = true
      tick += 1
      entries[index].lostAt = tick
    }
    if entries[index].holders == 0, !entries[index].isLost { entries.remove(at: index) }
  }

  /// Whether an ask that threw may have been followed by a write, so asking again must carry the same key.
  ///
  /// A refusal the service or the connection named wrote nothing, except one that says it was sent, and a modem that
  /// went away may have done so after steps were made.
  static func isLost(_ error: any Error) -> Bool {
    switch error {
    case ConnectionError.interrupted, ConnectionError.outcomeUnknown(sent: true), ConnectionError.badResponse, ConnectionError.rejected(_, sent: true), ConnectionError.modemUnavailable,
      ServiceControlError.modemUnavailable, is CancellationError:
      true
    // A device that reported another value is an answer: the attempt is settled and its key recorded by the service.
    case is ServiceControlError, is ConnectionError, is DeviceSettingNotChanged: false
    default: true
    }
  }
}
