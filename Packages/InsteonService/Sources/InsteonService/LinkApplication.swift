import Foundation
import InsteonCore
import InsteonLinking
import InsteonProtocol

/// What applying a link plan did: each step's outcome and what reading the modem's database and the device's again
/// found.
public struct LinkApplication: Equatable, Sendable {

  /// Why the steps stopped for a reason other than a step's own failure.
  public enum Interruption: Equatable, Sendable {
    /// The request was canceled between steps or during one, so the steps after it were not made.
    case canceled
    /// The modem or the connection failed, or a slot changed, with a description that carries no address or credential.
    case failed(String)
  }

  /// What the apply came to.
  public enum Outcome: Equatable, Sendable {
    /// Every step was made and both databases read back as planned.
    case applied
    /// Every step was made and no record was found other than expected, but reading the databases again didn't
    /// finish, so what was written isn't confirmed.
    case appliedUnverified
    /// A step failed or wasn't reached, or a record was found other than expected.
    case incomplete
  }

  /// What the client asked for: the device and whether to add or remove it.
  public let change: LinkChange

  /// The plan's identifier, which the apply request named.
  public let planId: String

  /// Each step with its outcome, and the records not as expected afterward.
  public let result: DatabaseLinkResult

  /// Why the steps stopped, or `nil` when every step was tried.
  public let interruption: Interruption?

  /// The independent outcome of saving the learned network state.
  public let persistence: PersistenceOutcome

  /// Whether the service read the modem's database and the device's into its cache afterward. `false` says the cache
  /// doesn't show what was written until the databases are refreshed.
  public let isCacheReloaded: Bool

  /// The devices that reject the modem once their last responder record of it is removed, as an i2CS device does, so the service
  /// holds no copy of their databases. Expected after such a removal: it doesn't make ``isCacheReloaded`` false.
  public let expectedUnreadable: [InsteonAddress]

  /// Whether every step was made and every database read back as expected.
  public var isComplete: Bool { interruption == nil && result.isComplete }

  /// What the apply came to: complete, made but not confirmed, or incomplete.
  public var outcome: Outcome {
    if isComplete { return .applied }
    return interruption == nil && result.isUnverified ? .appliedUnverified : .incomplete
  }

  /// What to tell a person when the apply isn't whole, in the words every client of the service reads, or `nil` when
  /// every step was made and both databases read back as planned.
  public var message: String? {
    let made = result.madeSteps.count
    let total = result.steps.count
    switch outcome {
    case .applied:
      return nil
    case .appliedUnverified:
      let why = result.readingFailure.map { " (\($0))" } ?? ""
      return "Every step was made, but reading the databases again did not finish\(why), so what was written is not confirmed. Nothing says a record is wrong. Refresh the databases and check them."
    case .incomplete:
      let stop: String?
      switch interruption {
      case let .failed(detail)?: stop = detail
      default: stop = nil
      }
      return ApplyMessage.incomplete(made: made, total: total, found: result.mismatches.count, isCanceled: interruption == .canceled, stopReason: stop, readingFailure: result.readingFailure, noun: "databases")
    }
  }

  /// Creates an application.
  public init(change: LinkChange, planId: String, result: DatabaseLinkResult, interruption: Interruption? = nil, persistence: PersistenceOutcome = .notConfigured, isCacheReloaded: Bool = true, expectedUnreadable: [InsteonAddress] = []) {
    self.change = change
    self.planId = planId
    self.result = result
    self.interruption = interruption
    self.persistence = persistence
    self.isCacheReloaded = isCacheReloaded
    self.expectedUnreadable = expectedUnreadable
  }
}

/// A device whose links changed, as the `linkChanged` event reports it.
public struct LinkChanged: Equatable, Sendable {

  /// What started the change.
  public enum Source: Equatable, Sendable {
    /// A client's request to apply a link plan.
    case api
  }

  /// The device whose links were written.
  public let device: InsteonAddress

  /// What started the change.
  public let source: Source

  /// What the apply came to. Anything but ``LinkApplication/Outcome/applied`` says the device may hold only some of the
  /// planned records, or that what was written isn't confirmed, so a client reads the databases again.
  public let outcome: LinkApplication.Outcome

  /// How many steps were made.
  public let stepsMade: Int

  /// How many steps were not made: failed, or not reached.
  public let stepsNotMade: Int

  /// Whether every step of the plan was made and both databases read back as expected.
  public var isComplete: Bool { outcome == .applied }

  /// When the service handled the change.
  public let firedAt: Date

  /// Creates a change.
  public init(device: InsteonAddress, source: Source, outcome: LinkApplication.Outcome, stepsMade: Int, stepsNotMade: Int, firedAt: Date) {
    self.device = device
    self.source = source
    self.outcome = outcome
    self.stepsMade = stepsMade
    self.stepsNotMade = stepsNotMade
    self.firedAt = firedAt
  }
}

/// The words for an incomplete apply, shared by the scene and link applies so they cannot drift apart.
enum ApplyMessage {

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
  static func incomplete(made: Int, total: Int, found: Int, isCanceled: Bool, stopReason: String?, readingFailure: String?, noun: String) -> String {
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
