import Foundation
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
      warnings: try warnings.map(finding), refusals: try refusals.map(finding),
      consent: consent.map { DeviceLinkConsent(writeLinkRecords: $0.writeLinkRecords, readFingerprint: $0.readFingerprint) })
  }

  private func finding(_ wire: WirePlan.Finding) throws -> DeviceLinkPlan.Finding {
    DeviceLinkPlan.Finding(code: DeviceLinkPlan.Finding.Code(wire.code), device: try wire.device.map(WireSceneList.address), detail: wire.detail)
  }
}
