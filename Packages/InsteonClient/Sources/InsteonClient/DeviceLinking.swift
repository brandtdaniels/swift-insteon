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
  /// hardware. The plan is for writing the ALL-Link records of the device and the modem directly, which an apply does and a plan does not.
  ///
  /// - Parameters:
  ///   - action: Whether to link the device or remove its links.
  ///   - device: The device's address.
  func planLink(action: DeviceLinkAction, device: InsteonAddress) async throws -> DeviceLinkPlan

  /// Writes a plan's ALL-Link records, once consent names the plan. A plan that stopped partway is an outcome whose
  /// result is ``SceneMembershipOutcome/Result/incomplete``, not an error.
  ///
  /// - Parameters:
  ///   - planId: The plan's identifier, from ``DeviceLinkPlan/id``.
  ///   - consent: What the person agreed to, from ``DeviceLinkPlan/consent``.
  ///   - idempotencyKey: A token that makes a repeat of the same apply return the recorded answer and write nothing,
  ///     or `nil` to use the key of this apply: one key is made for a plan and its consent, kept while the answer is lost, so
  ///     asking again with `nil` carries the same key and the service never writes twice for one attempt.
  func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String?) async throws -> DeviceLinkOutcome

}

extension DeviceLinking {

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
  private let applied = AppliedPlans<DeviceLinkOutcome>()
  private let attempts = AttemptKeys()

  /// Creates the adapter.
  ///
  /// - Parameter service: The service that plans and applies links.
  public init(_ service: Service) {
    self.service = service
  }

  public func planLink(action: DeviceLinkAction, device: InsteonAddress) async throws -> DeviceLinkPlan {
    let change = LinkChange(action: action == .add ? .add : .remove, device: device, method: .database)
    return Self.plan(try await service.planLink(change))
  }

  /// Writes a plan once. A repeat with the same key replays the answer recorded for it and writes nothing, as the
  /// service's HTTP route does; a refusal that wrote nothing is not recorded.
  ///
  /// - Throws: ``ConnectionError/idempotencyKeyReused`` for a key already used for another apply, and
  ///   ``ServiceControlError/unknownPlan`` for a plan identifier that was never issued, before anything is asked.
  public func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String? = nil) async throws -> DeviceLinkOutcome {
    try SceneMembershipRequest.check(planId: planId)
    let question = "\(planId)\n\(consent.writeLinkRecords)\n\(consent.readFingerprint)"
    let write: @Sendable () async throws -> DeviceLinkOutcome = {
      let application = try await self.service.applyLink(planId: planId, consent: DatabaseLinkConsent(writeLinkRecords: consent.writeLinkRecords, readFingerprint: consent.readFingerprint))
      return Self.outcome(application)
    }
    // With no key, one is made for the attempt and kept while the answer is lost, as a connection does.
    guard let idempotencyKey else {
      let key = await attempts.key(for: question)
      do {
        let outcome = try await applied.perform(key: key, question: question, write)
        await attempts.settle(question)
        return outcome
      } catch {
        if !AttemptKeys.isLost(error) { await attempts.settle(question) }
        throw error
      }
    }
    return try await applied.perform(key: idempotencyKey, question: question, write)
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
      linksInPlace: plan.linksInPlace.map(record), orphans: plan.orphans.map(record), warnings: plan.warnings.map(finding), refusals: plan.refusals.map(finding),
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
