import InsteonCore
import InsteonLinking
import InsteonProtocol
import InsteonService

/// The calls a screen needs to plan and apply adding a device to the network or removing it, the same on a
/// connection to a service and on a service in the same process.
///
/// The client holds no linking logic: the service plans from the ALL-Link databases it has cached and the Insteon
/// device catalog, decides what is refused, and writes only with consent that names the plan.
public protocol DeviceLinking: Sendable {

  /// Asks what adding a device to the network or removing it would write. Nothing is written and nothing is sent to
  /// hardware.
  ///
  /// - Parameters:
  ///   - action: Whether to link the device or remove its links.
  ///   - device: The device's address.
  ///   - cascade: Whether a removal also takes the device out of the scenes the modem controls, in the same plan and under
  ///     the same consent. Without it, a removal of a device that is in scenes is refused with
  ///     ``DeviceLinkPlan/Finding/Code/deviceInScenes`` and the plan lists the scenes. It is `false` unless asked for, and
  ///     a cascade for an addition is ``ConnectionError/invalidLinkRequest``.
  func planLink(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool) async throws -> DeviceLinkPlan

  /// Writes a plan's ALL-Link records, once consent names the plan. A plan that stopped partway is an outcome whose
  /// result is ``SceneMembershipOutcome/Result/incomplete``, not an error.
  ///
  /// - Parameters:
  ///   - planId: The plan's identifier, from ``DeviceLinkPlan/id``.
  ///   - consent: What the person agreed to, from ``DeviceLinkPlan/consent``.
  ///   - idempotencyKey: A token of the caller's own, or `nil` to use the key of this attempt. A repeat with the key of an
  ///     apply that was answered returns that answer. A repeat after a lost answer asks the service again with the same
  ///     key, and the service replays the answer it recorded or refuses a plan it closed as `planAlreadyApplied`; it
  ///     never writes twice. A caller's key is kept nowhere by the client: asking again is the caller's to do with the
  ///     same key. With `nil`, one key is made for a plan and its consent and kept while the answer is lost, so asking
  ///     again carries the same key. Once an answer settles the attempt, asking again is another attempt, which the
  ///     service refuses as already applied.
  func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String?) async throws -> DeviceLinkOutcome

}

extension DeviceLinking {

  /// Asks what adding a device to the network or removing it would write, without a cascade: a removal of a device that is in
  /// scenes is refused and lists them.
  public func planLink(action: DeviceLinkAction, device: InsteonAddress) async throws -> DeviceLinkPlan {
    try await planLink(action: action, device: device, cascade: false)
  }

  /// Writes a plan's ALL-Link records, with the key of this apply.
  public func applyLink(planId: String, consent: DeviceLinkConsent) async throws -> DeviceLinkOutcome {
    try await applyLink(planId: planId, consent: consent, idempotencyKey: nil)
  }

}

extension ClientConnection: DeviceLinking {}

/// A service in this process, answering the calls of ``DeviceLinking`` in the client's shapes.
///
/// It maps the service's plan and its application. It adds no behavior: the service decides what a plan is, whether
/// it can be applied and what a refusal means.
public struct ServiceLinks<Service: LinkManaging>: DeviceLinking {

  private let service: Service
  private let applied = AppliedPlans<DeviceLinkOutcome>(remembersUnknown: false, isLost: AttemptKeys.isLost)
  private let attempts = AttemptKeys()

  /// Creates the adapter.
  ///
  /// - Parameter service: The service that plans and applies links.
  public init(_ service: Service) {
    self.service = service
  }

  public func planLink(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool) async throws -> DeviceLinkPlan {
    try action.checkCascade(cascade)
    let change = LinkChange(action: action == .add ? .add : .remove, device: device, method: .database, cascade: cascade)
    return Self.plan(try await service.planLink(change))
  }

  /// Writes a plan. The service closes a plan once any step was tried, so asking again for a plan that was applied,
  /// with any key, is refused as `ServiceControlError.planAlreadyApplied` and writes nothing: a repeat is never written
  /// twice.
  ///
  /// - A repeat with the key of an apply that was answered returns that answer.
  /// - A call that arrives while another call with its key is running waits and shares its answer. If that call failed
  ///   after it may have written, or the modem went away, the waiter is told ``ConnectionError/outcomeUnknown(sent:)``.
  /// - An apply that failed after it may have written, or was canceled, is not recorded, with a key of the caller's or
  ///   with none. Asking again, with the same key, asks the service again, which refuses a plan it closed and applies
  ///   one it never wrote for.
  /// - A refusal that wrote nothing is not recorded either.
  ///
  /// - Throws: ``ConnectionError/idempotencyKeyReused`` for a key already used for another apply, and
  ///   `ServiceControlError.unknownPlan` for a plan identifier that was never issued, before anything is asked.
  public func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String? = nil) async throws -> DeviceLinkOutcome {
    try SceneMembershipRequest.check(planId: planId)
    let question = "\(planId)\n\(consent.writeLinkRecords)\n\(consent.readFingerprint)"
    let write: @Sendable () async throws -> DeviceLinkOutcome = {
      let application = try await self.service.applyLink(planId: planId, consent: DatabaseLinkConsent(writeLinkRecords: consent.writeLinkRecords, readFingerprint: consent.readFingerprint))
      return Self.outcome(application)
    }
    return try await attempts.run(attempt: question, idempotencyKey: idempotencyKey) { key in try await self.applied.perform(key: key, question: question, write) }
  }

  /// How many applies wait for another apply of the same key that is running.
  var waitingApplies: Int { get async { await applied.waiting } }

  private static func plan(_ receipt: LinkPlanReceipt) -> DeviceLinkPlan {
    let plan = receipt.plan
    return DeviceLinkPlan(
      action: DeviceLinkPlan.Action(plan.change.action.rawValue), device: plan.change.device, id: plan.id, expiresAt: receipt.expiresAt, isApplicable: plan.isApplicable, isEmpty: plan.isEmpty,
      steps: plan.steps.enumerated().map { index, step in
        DeviceLinkPlan.Step(
          order: index + 1, kind: DeviceLinkPlan.StepKind(step.kind.rawValue), target: target(step.target), effect: step.isRemoval ? .delete : .write, record: record(step.record),
          risks: step.risks.map { DeviceLinkPlan.Risk($0.rawValue) })
      },
      devices: plan.devices.map { DeviceLinkPlan.Device(address: $0.address, product: $0.product, engine: $0.engine.map(engineName), acceptsRemoteWrite: $0.acceptsRemoteWrite) },
      linksInPlace: plan.linksInPlace.map(record), orphans: plan.orphans.map(record), scenes: plan.scenes.map(scene), warnings: plan.warnings.map(finding), refusals: plan.refusals.map(finding),
      consent: plan.requiredConsent.map { DeviceLinkConsent(writeLinkRecords: $0.writeLinkRecords, readFingerprint: $0.readFingerprint) })
  }

  private static func outcome(_ application: LinkApplication) -> DeviceLinkOutcome {
    let result = application.result
    let device = application.change.device
    let kind: DeviceLinkOutcome.Result = switch application.outcome {
    case .applied: .applied
    case .appliedUnverified: .appliedUnverified
    case .incomplete: .incomplete
    }
    let interruption: DeviceLinkOutcome.Interruption? = switch application.interruption {
    case .canceled?: .canceled
    case let .failed(detail)?: .failed(detail)
    case nil: nil
    }
    return DeviceLinkOutcome(
      action: DeviceLinkPlan.Action(application.change.action.rawValue), device: device, planId: application.planId, result: kind, isComplete: application.isComplete,
      written: result.madeSteps.count, notWritten: result.unmadeSteps.count,
      steps: result.steps.enumerated().map { index, step in
        DeviceLinkOutcome.Step(
          order: index + 1, kind: DeviceLinkPlan.StepKind(step.step.kind.rawValue), target: step.step.isDeviceStep ? .device(device) : .modem,
          effect: isRemoval(step.step.kind) ? .delete : .write, record: record(step.step.record), outcome: DeviceLinkOutcome.StepOutcome(step.outcome.rawValue))
      },
      mismatches: result.mismatches.map {
        DeviceLinkOutcome.Mismatch(target: $0.isDevice ? .device(device) : .modem, memoryAddress: $0.memoryAddress.map(Int.init), expected: $0.expected.map(record), found: $0.found.map(record))
      },
      isModemChecked: result.isModemChecked, deviceChecks: [DeviceLinkOutcome.DeviceCheck(device: device, check: DeviceLinkOutcome.Check(result.deviceCheck.rawValue))],
      interruption: interruption, cacheReload: application.isCacheReloaded ? .reloaded : .failed, expectedUnreadable: application.expectedUnreadable,
      persistence: application.persistence, message: application.message)
  }

  private static func isRemoval(_ kind: DatabaseLinkStep.Kind) -> Bool {
    switch kind {
    case .removeDeviceRecord, .removeOrphanRecord, .removeModemRecord: true
    case .addDeviceRecord, .markEndOfDatabase, .addModemRecord: false
    }
  }

  private static func target(_ endpoint: LinkEndpoint) -> DeviceLinkPlan.Target {
    switch endpoint {
    case .modem: .modem
    case let .device(address): .device(address)
    }
  }

  private static func record(_ record: LinkRecord) -> DeviceLinkPlan.Record {
    DeviceLinkPlan.Record(
      role: record.isController ? .controller : .responder, group: Int(record.group.rawValue), address: record.address, data: record.data, memoryAddress: record.memoryAddress.map(Int.init))
  }

  private static func scene(_ scene: LinkPlanScene) -> DeviceLinkPlan.Scene {
    DeviceLinkPlan.Scene(
      number: Int(scene.number), role: DeviceLinkPlan.Scene.Role(scene.role.rawValue), controlledBy: DeviceLinkPlan.Scene.Controller(scene.controlledBy.rawValue), isRemoved: scene.isRemoved)
  }

  private static func finding(_ finding: LinkPlanFinding) -> DeviceLinkPlan.Finding {
    DeviceLinkPlan.Finding(code: DeviceLinkPlan.Finding.Code(finding.code.rawValue), device: finding.device, detail: finding.detail)
  }

  private static func engineName(_ engine: InsteonEngine) -> String {
    switch engine {
    case .i1: "i1"
    case .i2: "i2"
    case .i2cs: "i2cs"
    }
  }
}
