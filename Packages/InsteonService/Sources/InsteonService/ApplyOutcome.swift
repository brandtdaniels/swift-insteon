import Foundation

/// What applying a plan of ALL-Link writes came to. A link apply and a scene apply share it, so the
/// rule that tells the three outcomes apart is stated once.
public enum ApplyOutcome: Equatable, Sendable {
  /// Every step was made and every database read back as planned.
  case applied
  /// Every step was made and no record was found other than expected, but reading the databases again didn't
  /// finish, so what was written isn't confirmed.
  case appliedUnverified
  /// A step failed or wasn't reached, or a record was found other than expected.
  case incomplete

  /// - Parameters:
  ///   - isComplete: Whether every step was made and every database read back as expected.
  ///   - isInterrupted: Whether something other than a step's own failure stopped the steps.
  ///   - isUnverified: Whether every step was made and only the reading afterward fell short.
  init(isComplete: Bool, isInterrupted: Bool, isUnverified: Bool) {
    if isComplete && !isInterrupted { self = .applied } else if !isInterrupted && isUnverified { self = .appliedUnverified } else { self = .incomplete }
  }
}

/// Why an apply's steps stopped for a reason other than a step's own failure.
public enum ApplyInterruption: Equatable, Sendable {
  /// The request was canceled between steps or during one, so the steps after it were not made.
  case canceled
  /// The modem or the connection failed, or a slot changed, with a description that carries no address or credential.
  case failed(String)
}

/// The words for an apply that isn't whole, shared by the scene and link applies so they can't drift apart.
enum ApplyMessage {

  /// What to tell a person about an apply, or `nil` when it was whole.
  ///
  /// - Parameters:
  ///   - outcome: What the apply came to.
  ///   - interruption: Why the steps stopped, if something other than a step did it.
  ///   - made: How many steps were made.
  ///   - total: How many steps the plan has.
  ///   - found: How many records the reading afterward found other than expected.
  ///   - readingFailure: Why the reading afterward failed, if it did.
  ///   - noun: What a client refreshes: `scenes` or `databases`.
  static func message(for outcome: ApplyOutcome, interruption: ApplyInterruption?, made: Int, total: Int, found: Int, readingFailure: String?, noun: String) -> String? {
    switch outcome {
    case .applied:
      return nil
    case .appliedUnverified:
      let why = readingFailure.map { " (\($0))" } ?? ""
      return "Every step was made, but reading the databases again did not finish\(why), so what was written is not confirmed. Nothing says a record is wrong. Refresh the \(noun) and check them."
    case .incomplete:
      let stopReason: String?
      if case let .failed(detail)? = interruption { stopReason = detail } else { stopReason = nil }
      return incomplete(made: made, total: total, found: found, isCanceled: interruption == .canceled, stopReason: stopReason, readingFailure: readingFailure, noun: noun)
    }
  }

  /// What to tell a person about an apply that wasn't whole.
  ///
  /// - Parameters:
  ///   - made: How many steps were made.
  ///   - total: How many steps the plan has.
  ///   - found: How many records the reading afterward found other than expected.
  ///   - isCanceled: Whether the request was canceled.
  ///   - stopReason: What stopped the steps when it wasn't a cancellation, naming no address.
  ///   - readingFailure: Why the reading afterward failed, if it did.
  ///   - noun: What a client refreshes: `scenes` or `databases`.
  private static func incomplete(made: Int, total: Int, found: Int, isCanceled: Bool, stopReason: String?, readingFailure: String?, noun: String) -> String {
    let seen = found == 1 ? "1 record" : "\(found) records"
    if made == total, found == 0 {
      // Every step was made and nothing was found wrong because the reading never finished: say so, not that it found 0.
      if isCanceled {
        return "Every step was made, but the request was canceled before reading the databases again finished, so what was written is not confirmed. Nothing was undone. Refresh the \(noun) to see what they hold."
      }
      let why = stopReason.map { " (\($0))" } ?? readingFailure.map { " (\($0))" } ?? ""
      return "Every step was made, but reading the databases again did not finish\(why), so what was written is not confirmed. Nothing says a record is wrong. Refresh the \(noun) and check them."
    }
    let first = made == total
      ? "Every step was made, but reading the databases again found \(seen) other than the steps should have left."
      : "\(made) of \(total) steps were made and \(total - made) were not (failed or not reached)\(found > 0 ? ", and reading the databases again found \(seen) other than expected" : "")."
    return first + " `steps` says which, and `mismatches` says what was found. Nothing was undone and no step was repeated beyond its one retry. Refresh the \(noun) and plan again."
  }

}
