import Foundation
import InsteonProtocol
import InsteonService

/// What applying a link plan did: each step's outcome and what reading the modem's database and the device's again
/// found.
///
/// A plan that stopped partway is an outcome whose ``result`` is ``SceneMembershipOutcome/Result/incomplete``, not an error: the steps
/// before the first failure stay written, nothing was undone, and the outcome says which were made.
public struct DeviceLinkOutcome: Equatable, Sendable {

  /// What the apply came to: ``SceneMembershipOutcome/Result/applied``, ``SceneMembershipOutcome/Result/appliedUnverified``,
  /// ``SceneMembershipOutcome/Result/incomplete``, or a result the service names that this library has no case for.
  public typealias Result = SceneMembershipOutcome.Result

  /// What became of one step.
  public typealias StepOutcome = SceneMembershipOutcome.StepOutcome

  /// A record the final read found other than the steps should have left.
  public typealias Mismatch = SceneMembershipOutcome.Mismatch

  /// What reading a device's database again found, including ``SceneMembershipOutcome/Check/notRead``.
  public typealias Check = SceneMembershipOutcome.Check

  /// A device and what reading its database again found.
  public typealias DeviceCheck = SceneMembershipOutcome.DeviceCheck

  /// Why the steps stopped for a reason other than a step's own failure.
  public typealias Interruption = SceneMembershipOutcome.Interruption

  /// Whether the service read what it changed into its cache.
  public typealias CacheReload = SceneMembershipOutcome.CacheReload

  /// One step of the plan and what became of it.
  public struct Step: Equatable, Sendable {
    /// The step's place in the order, from 1.
    public let order: Int
    /// What the step writes.
    public let kind: DeviceLinkPlan.StepKind
    /// Whose database the step writes to.
    public let target: DeviceLinkPlan.Target
    /// Whether the step writes a record or removes one.
    public let effect: DeviceLinkPlan.Effect
    /// The record as the step leaves it.
    public let record: DeviceLinkPlan.Record
    /// What became of the step.
    public let outcome: StepOutcome

    /// Creates a step.
    public init(order: Int, kind: DeviceLinkPlan.StepKind, target: DeviceLinkPlan.Target, effect: DeviceLinkPlan.Effect, record: DeviceLinkPlan.Record, outcome: StepOutcome) {
      self.order = order
      self.kind = kind
      self.target = target
      self.effect = effect
      self.record = record
      self.outcome = outcome
    }
  }

  /// What the plan did with the device.
  public let action: DeviceLinkPlan.Action
  /// The device.
  public let device: InsteonAddress
  /// The plan's identifier.
  public let planId: String
  /// What the apply came to.
  public let result: Result
  /// Whether every step was made and both databases read back as planned.
  public let isComplete: Bool
  /// How many steps were made.
  public let written: Int
  /// How many steps were not made: failed, or not reached.
  public let notWritten: Int
  /// Each step with its outcome.
  public let steps: [Step]
  /// The records the final read found other than expected.
  public let mismatches: [Mismatch]
  /// Whether the modem's database was read again and compared.
  public let isModemChecked: Bool
  /// What reading the device's database again found.
  public let deviceChecks: [DeviceCheck]
  /// Why the steps stopped other than a step's own failure, or `nil`.
  public let interruption: Interruption?
  /// Whether the service's cache shows what was written.
  public let cacheReload: CacheReload
  /// The devices that reject the modem once their last record of it is gone, so the service holds no copy of their
  /// databases. Expected after such a removal.
  public let expectedUnreadable: [InsteonAddress]
  /// Whether the service saved what it learned, or `nil` for an answer this library has no case for.
  public let persistence: PersistenceOutcome?
  /// A sentence that says what to do, for an apply that isn't whole, or `nil`.
  public let message: String?

  /// Creates an outcome.
  public init(
    action: DeviceLinkPlan.Action, device: InsteonAddress, planId: String, result: Result, isComplete: Bool, written: Int, notWritten: Int, steps: [Step],
    mismatches: [Mismatch], isModemChecked: Bool, deviceChecks: [DeviceCheck], interruption: Interruption?, cacheReload: CacheReload,
    expectedUnreadable: [InsteonAddress], persistence: PersistenceOutcome?, message: String?
  ) {
    self.action = action
    self.device = device
    self.planId = planId
    self.result = result
    self.isComplete = isComplete
    self.written = written
    self.notWritten = notWritten
    self.steps = steps
    self.mismatches = mismatches
    self.isModemChecked = isModemChecked
    self.deviceChecks = deviceChecks
    self.interruption = interruption
    self.cacheReload = cacheReload
    self.expectedUnreadable = expectedUnreadable
    self.persistence = persistence
    self.message = message
  }
}
