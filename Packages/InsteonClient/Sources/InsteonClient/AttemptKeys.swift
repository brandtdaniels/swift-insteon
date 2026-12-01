import Foundation
import InsteonService

/// The idempotency key of each apply attempt that has no answer yet, so asking again for the same plan and consent
/// carries the same key and never a key made for another plan.
///
/// A key is made on the first ask. It is kept while the answer is lost and forgotten once the attempt is settled by an
/// answer or by a refusal that wrote nothing. It keeps the most recent few attempts, enough for one session.
actor AttemptKeys {
  private var entries: [(attempt: String, key: String)] = []

  /// The key of an attempt, made on the first ask.
  func key(for attempt: String) -> String {
    if let entry = entries.first(where: { $0.attempt == attempt }) { return entry.key }
    let key = UUID().uuidString
    entries.append((attempt, key))
    if entries.count > 16 { entries.removeFirst() }
    return key
  }

  /// Forgets an attempt that is settled, so the next ask for the same plan is another attempt.
  func settle(_ attempt: String) {
    entries.removeAll { $0.attempt == attempt }
  }

  /// Whether an apply that threw may have been sent, so asking again must carry the same key.
  static func isLost(_ error: any Error) -> Bool {
    switch error {
    case ConnectionError.interrupted, ConnectionError.outcomeUnknown(sent: true), ConnectionError.badResponse, is CancellationError: true
    // A refusal the service or the connection named wrote nothing. Anything else, such as a failure of the service in
    // this process, may have followed a write.
    case is ServiceControlError, is ConnectionError: false
    default: true
    }
  }
}
