import Foundation
import InsteonService
import InsteonProtocol

/// A link plan as the service writes it.
struct WireLinkPlan: Decodable {
  let action: String
  let device: String
  let planId: String?
  let expiresAt: String
  let isApplicable: Bool
  let isEmpty: Bool
  let steps: [Step]
  let devices: [WirePlan.Device]
  let linksInPlace: [WireRecord]
  let orphans: [WireRecord]
  // A service that predates scenes in a plan sends none, and its plan has no guard to list them for.
  let scenes: [Scene]?
  let warnings: [WirePlan.Finding]
  let refusals: [WirePlan.Finding]
  let consent: WirePlan.Consent?

  struct Step: Decodable {
    let order: Int
    let kind: String
    let target: String
    let effect: String
    let record: WireRecord
    let risks: [String]
  }

  struct Scene: Decodable {
    let number: Int
    let role: String
    let controlledBy: String
    let removed: Bool
  }

  /// The plan, or a bad response for anything the service's contract doesn't allow. One entry that can't be read fails
  /// the whole plan, since a partial plan would look complete.
  func plan() throws -> DeviceLinkPlan {
    guard let expiry = WireDate.read(expiresAt), let subject = InsteonAddress(device) else { throw ConnectionPathError.badResponse }
    return DeviceLinkPlan(
      action: DeviceLinkPlan.Action(action), device: subject, id: planId, expiresAt: expiry, isApplicable: isApplicable, isEmpty: isEmpty,
      steps: try steps.map {
        DeviceLinkPlan.Step(
          order: $0.order, kind: DeviceLinkPlan.StepKind($0.kind), target: try WireTarget.read($0.target), effect: try WireTarget.effect($0.effect),
          record: try $0.record.record(), risks: $0.risks.map(DeviceLinkPlan.Risk.init))
      },
      devices: try devices.map { DeviceLinkPlan.Device(address: try WireSceneList.address($0.address), product: $0.product, engine: $0.engine, acceptsRemoteWrite: $0.acceptsRemoteWrite) },
      linksInPlace: try linksInPlace.map { try $0.record() }, orphans: try orphans.map { try $0.record() },
      scenes: try (scenes ?? []).map {
        guard (1...254).contains($0.number) else { throw ConnectionPathError.badResponse }
        return DeviceLinkPlan.Scene(number: $0.number, role: DeviceLinkPlan.Scene.Role($0.role), controlledBy: DeviceLinkPlan.Scene.Controller($0.controlledBy), isRemoved: $0.removed)
      },
      warnings: try warnings.map(finding), refusals: try refusals.map(finding),
      consent: consent.map { DeviceLinkConsent(writeLinkRecords: $0.writeLinkRecords, readFingerprint: $0.readFingerprint) })
  }

  private func finding(_ wire: WirePlan.Finding) throws -> DeviceLinkPlan.Finding {
    DeviceLinkPlan.Finding(code: DeviceLinkPlan.Finding.Code(wire.code), device: try wire.device.map(WireSceneList.address), detail: wire.detail)
  }
}

/// A link plan applied, as the service writes it, in the 200 answer and in the 502 that carries the same body.
struct WireLinkApplication: Decodable {
  let action: String
  let device: String
  let planId: String
  let outcome: String
  let isComplete: Bool
  let written: Int
  let notWritten: Int
  let steps: [WireApplication.Step]
  // What the service may leave out is optional, so a missing key never turns an outcome that wrote into an unknown one.
  let mismatches: [WireApplication.Mismatch]?
  let modemChecked: Bool?
  let deviceChecks: [WireApplication.DeviceCheck]?
  let interruption: String?
  let interruptionDetail: String?
  let cacheReload: String?
  let expectedUnreadable: [String]?
  let persistence: String?
  let message: String?

  /// The outcome, or a bad response for anything the service's contract doesn't allow.
  func result() throws -> DeviceLinkOutcome {
    guard let subject = InsteonAddress(device) else { throw ConnectionPathError.badResponse }
    let result: DeviceLinkOutcome.Result
    switch outcome {
    case "applied": result = .applied
    case "appliedUnverified": result = .appliedUnverified
    case "incomplete": result = .incomplete
    default: result = .other(outcome)
    }
    let reload: DeviceLinkOutcome.CacheReload
    switch cacheReload {
    case "reloaded"?: reload = .reloaded
    case "failed"?: reload = .failed
    case let name?: reload = .other(name)
    case nil: reload = .other("missing")
    }
    let stopped: DeviceLinkOutcome.Interruption?
    switch interruption {
    case nil: stopped = nil
    case "canceled": stopped = .canceled
    case "failed": stopped = .failed(interruptionDetail)
    case let name?: stopped = .other(name)
    }
    return DeviceLinkOutcome(
      action: DeviceLinkPlan.Action(action), device: subject, planId: planId, result: result, isComplete: isComplete, written: written, notWritten: notWritten,
      steps: try steps.map {
        DeviceLinkOutcome.Step(
          order: $0.order, kind: DeviceLinkPlan.StepKind($0.kind), target: try WireTarget.read($0.target), effect: try WireTarget.effect($0.effect),
          record: try $0.record.record(), outcome: DeviceLinkOutcome.StepOutcome($0.outcome))
      },
      mismatches: try (mismatches ?? []).map {
        DeviceLinkOutcome.Mismatch(target: try WireTarget.read($0.target), memoryAddress: try $0.memoryAddress.map(WireApplication.slot), expected: try $0.expected?.record(), found: try $0.found?.record())
      },
      isModemChecked: modemChecked ?? false,
      deviceChecks: try (deviceChecks ?? []).map { DeviceLinkOutcome.DeviceCheck(device: try WireSceneList.address($0.device), check: DeviceLinkOutcome.Check($0.check)) },
      interruption: stopped, cacheReload: reload, expectedUnreadable: try (expectedUnreadable ?? []).map(WireSceneList.address),
      persistence: persistence.flatMap(PersistenceOutcome.init(wireName:)), message: message)
  }
}
