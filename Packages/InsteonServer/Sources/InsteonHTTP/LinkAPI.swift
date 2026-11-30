import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonLinking
import InsteonProtocol
import InsteonService
import Logging

/// Planning the addition and removal of devices. It needs the `admin` scope, which the authentication
/// middleware has already enforced, and the request marker. The service reads only what it has cached,
/// so nothing is sent to hardware and nothing is written.
struct LinkAPI<Service: LinkManaging>: Sendable {
  let service: Service
  let logger: Logger

  /// Plans adding a device to the network or removing it.
  func plan(_ request: Request) async throws -> Response {
    guard HTTPBody.mediaType(request) == "application/json" else { throw HTTPInputError.unsupportedMedia }
    try HTTPBody.requireMarker(request)
    let change = try LinkPlanBody.change(from: try await HTTPBody.read(request))
    let receipt: LinkPlanReceipt
    do {
      receipt = try await service.planLink(change)
    } catch {
      // A plan only reads the cache, so a failure is classified as a read: nothing was sent.
      throw CommandFailure(action: .status, underlying: error)
    }
    // No address is logged: the counts say what the plan came to.
    logger.debug("link plan made", metadata: [
      "action": "\(change.action.rawValue)", "steps": "\(receipt.plan.steps.count)", "refusals": "\(receipt.plan.refusals.count)", "isApplicable": "\(receipt.plan.isApplicable)"
    ])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return Response(status: .ok, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(bytes: try encoder.encode(LinkPlanDTO(receipt)))))
  }
}

/// A link request that is not an action, a device and a method, with nothing else.
enum LinkInputError: Error { case invalidLinkRequest }

/// The body of a link plan request: `action` (`add` or `remove`), `device` and `method` (`database`), and nothing else.
enum LinkPlanBody {
  static func change(from data: Data) throws -> LinkChange {
    guard
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      Set(object.keys) == ["action", "device", "method"],
      let action = (object["action"] as? String).flatMap(LinkChange.Action.init(rawValue:)),
      let method = (object["method"] as? String).flatMap(LinkChange.Method.init(rawValue:)),
      let text = object["device"] as? String
    else { throw LinkInputError.invalidLinkRequest }
    guard let device = InsteonAddress(text) else { throw HTTPInputError.invalidAddress }
    return LinkChange(action: action, device: device, method: method)
  }
}

/// A link plan as it goes on the wire.
struct LinkPlanDTO: Encodable {
  let version = 1
  let action: String
  let method: String
  let device: String
  /// A hash of the steps and the records they were made from, which names the plan until it expires, or null for
  /// a plan with a refusal or no steps.
  let planId: String?
  let expiresAt: String
  /// Whether the plan has steps and no refusal.
  let isApplicable: Bool
  let isEmpty: Bool
  let steps: [StepDTO]
  let devices: [DeviceDTO]
  let linksInPlace: [SceneMembershipPlanDTO.RecordDTO]
  let orphans: [SceneMembershipPlanDTO.RecordDTO]
  let warnings: [FindingDTO]
  let refusals: [FindingDTO]
  /// The consent the apply step will need, or null when the plan can't be applied.
  let consent: SceneMembershipPlanDTO.ConsentDTO?

  struct StepDTO: Encodable {
    let order: Int
    let kind: String
    /// `modem`, or the address of the device the step writes to.
    let target: String
    /// `write` for a record the step adds, `delete` for one it removes.
    let effect: String
    let record: SceneMembershipPlanDTO.RecordDTO
    let risks: [String]

    init(_ step: LinkPlanStep, order: Int) {
      self.order = order
      kind = step.kind.rawValue
      target = SceneWire.name(step.target)
      effect = step.isRemoval ? "delete" : "write"
      record = SceneMembershipPlanDTO.RecordDTO(step.record)
      risks = step.risks.map(\.rawValue)
    }
  }

  struct DeviceDTO: Encodable {
    let address: String
    let product: String?
    let engine: String?
    let acceptsRemoteWrite: Bool

    init(_ device: LinkPlanDevice) {
      address = device.address.description
      product = device.product
      engine = device.engine.map { (engine: InsteonEngine) -> String in
        switch engine {
        case .i1: "i1"
        case .i2: "i2"
        case .i2cs: "i2cs"
        }
      }
      acceptsRemoteWrite = device.acceptsRemoteWrite
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(address, forKey: .address)
      try container.encode(product, forKey: .product)
      try container.encode(engine, forKey: .engine)
      try container.encode(acceptsRemoteWrite, forKey: .acceptsRemoteWrite)
    }

    private enum CodingKeys: String, CodingKey { case address, product, engine, acceptsRemoteWrite }
  }

  struct FindingDTO: Encodable {
    let code: String
    /// The device it is about, or null for the modem.
    let device: String?
    let detail: String?

    init(_ finding: LinkPlanFinding) {
      code = finding.code.rawValue
      device = finding.device?.description
      detail = finding.detail
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(code, forKey: .code)
      try container.encode(device, forKey: .device)
      try container.encode(detail, forKey: .detail)
    }

    private enum CodingKeys: String, CodingKey { case code, device, detail }
  }

  init(_ receipt: LinkPlanReceipt) {
    let plan = receipt.plan
    action = plan.change.action.rawValue
    method = plan.change.method.rawValue
    device = plan.change.device.description
    planId = plan.id
    expiresAt = ISO8601DateFormatter().string(from: receipt.expiresAt)
    isApplicable = plan.isApplicable
    isEmpty = plan.isEmpty
    steps = plan.steps.enumerated().map { StepDTO($1, order: $0 + 1) }
    devices = plan.devices.map(DeviceDTO.init)
    linksInPlace = plan.linksInPlace.map(SceneMembershipPlanDTO.RecordDTO.init)
    orphans = plan.orphans.map(SceneMembershipPlanDTO.RecordDTO.init)
    warnings = plan.warnings.map(FindingDTO.init)
    refusals = plan.refusals.map(FindingDTO.init)
    consent = plan.requiredConsent.map { SceneMembershipPlanDTO.ConsentDTO(writeLinkRecords: $0.writeLinkRecords, readFingerprint: $0.readFingerprint) }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(action, forKey: .action)
    try container.encode(method, forKey: .method)
    try container.encode(device, forKey: .device)
    try container.encode(planId, forKey: .planId)
    try container.encode(expiresAt, forKey: .expiresAt)
    try container.encode(isApplicable, forKey: .isApplicable)
    try container.encode(isEmpty, forKey: .isEmpty)
    try container.encode(steps, forKey: .steps)
    try container.encode(devices, forKey: .devices)
    try container.encode(linksInPlace, forKey: .linksInPlace)
    try container.encode(orphans, forKey: .orphans)
    try container.encode(warnings, forKey: .warnings)
    try container.encode(refusals, forKey: .refusals)
    try container.encode(consent, forKey: .consent)
  }

  private enum CodingKeys: String, CodingKey { case version, action, method, device, planId, expiresAt, isApplicable, isEmpty, steps, devices, linksInPlace, orphans, warnings, refusals, consent }
}
