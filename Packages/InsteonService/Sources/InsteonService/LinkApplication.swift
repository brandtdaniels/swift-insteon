import Foundation
import InsteonCore
import InsteonLinking
import InsteonProtocol

/// What applying a link plan did: each step's outcome and what reading the modem's database and the device's again
/// found.
public struct LinkApplication: Equatable, Sendable {

  /// Why the steps stopped for a reason other than a step's own failure.
  public typealias Interruption = ApplyInterruption

  /// What the apply came to.
  public typealias Outcome = ApplyOutcome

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
    Outcome(isComplete: isComplete, isInterrupted: interruption != nil, isUnverified: result.isUnverified)
  }

  /// What to tell a person when the apply isn't whole, in the words every client of the service reads, or `nil` when
  /// every step was made and both databases read back as planned.
  public var message: String? {
    ApplyMessage.message(
      for: outcome, interruption: interruption, made: result.madeSteps.count, total: result.steps.count, found: result.mismatches.count,
      readingFailure: result.readingFailure, noun: "databases")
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
    /// The service made again the links a device had lost, when it refused a command.
    case repair
  }

  /// The device whose links were written.
  public let device: InsteonAddress

  /// What started the change.
  public let source: Source

  /// What the apply came to. Anything but ``ApplyOutcome/applied`` says the device may hold only some of the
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
