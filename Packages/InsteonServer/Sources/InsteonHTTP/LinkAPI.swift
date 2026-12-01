import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonLinking
import InsteonProtocol
import InsteonService
import Logging

/// Planning the addition and removal of devices, and applying a plan. Both need the `admin` scope, which the
/// authentication middleware has already enforced, and the request marker. A plan is made from what the service has
/// cached, so nothing is sent to hardware and nothing is written; applying one writes.
struct LinkAPI<Service: LinkManaging>: Sendable {
  let service: Service
  let logger: Logger
  let idempotency: IdempotencyStore
  let now: @Sendable () -> Date

  init(service: Service, logger: Logger, idempotency: IdempotencyStore = IdempotencyStore(), now: @escaping @Sendable () -> Date = { Date() }) {
    self.service = service
    self.logger = logger
    self.idempotency = idempotency
    self.now = now
  }

  /// Writes a plan's ALL-Link records. It needs consent in the body that agrees to the writes and names the plan;
  /// consent is never implied by the scope. With an `Idempotency-Key`, a repeat of the same apply returns the
  /// recorded answer and writes nothing, and only an answer that may have written is recorded.
  func apply(_ request: Request, planId: String?, requestID: String) async throws -> Response {
    guard HTTPBody.mediaType(request) == "application/json" else { throw HTTPInputError.unsupportedMedia }
    try HTTPBody.requireMarker(request)
    // The consent has the same body as a scene membership plan's.
    let body = try SceneMembershipApplyBody(try await HTTPBody.read(request))
    let key = try IdempotencyKey(header: request.headers[values: .idempotencyKey])
    // The consent is judged before the plan is looked up, so a request that never agreed to the writes learns nothing about the plans the service holds.
    guard let consent = body.consent else { throw ServiceControlError.consentRequired }
    guard let planId, SceneMembershipApplyBody.isPlanID(planId) else { throw ServiceControlError.unknownPlan }
    guard let key else { return try Self.response(await perform(planId: planId, consent: consent, requestID: requestID)) }
    let fingerprint = Self.fingerprint(planId: planId, consent: consent)
    let (outcome, replayed) = try await idempotency.perform(scope: .gateway, key: key.value, fingerprint: fingerprint) { await perform(planId: planId, consent: consent, requestID: requestID) }
    var response = try Self.response(outcome, replayed: replayed)
    if replayed { response.headers[.idempotentReplay] = "true" }
    return response
  }

  private func perform(planId: String, consent: DatabaseLinkConsent, requestID: String) async -> IdempotentOutcome {
    let start = now()
    do {
      let application = try await service.applyLink(planId: planId, consent: consent)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      // No address is logged: the counts say what the apply came to.
      let metadata: Logger.Metadata = [
        "action": "\(application.change.action.rawValue)", "steps": "\(application.result.steps.count)", "written": "\(application.result.madeSteps.count)", "notWritten": "\(application.result.unmadeSteps.count)",
        "mismatches": "\(application.result.mismatches.count)", "seconds": "\(now().timeIntervalSince(start))"
      ]
      switch application.outcome {
      case .applied:
        logger.info("link applied", metadata: metadata)
      case .appliedUnverified:
        logger.warning("link applied without confirmation", metadata: metadata)
      case .incomplete:
        // It wrote something and did not finish, so a person needs to see it: no address, only the counts.
        logger.warning("link apply incomplete", metadata: metadata.merging(["interruption": "\(Self.name(of: application.interruption))"]) { $1 })
      }
      if !application.isCacheReloaded {
        logger.warning("link apply left the cache stale")
      }
      // An apply that stopped partway, or read back differently, is recorded like a success: it wrote, so a repeat must not.
      return .response(application.outcome == .incomplete ? .badGateway : .ok, try encoder.encode(LinkApplicationDTO(application, requestID: requestID)))
    } catch {
      // Any failure the service throws came before the first write, so it is classified as a read.
      let failure = HTTPFailure(CommandFailure(action: .status, underlying: error))
      logger.debug("link apply refused", metadata: ["code": "\(failure.code.rawValue)", "seconds": "\(now().timeIntervalSince(start))"])
      return .failure(failure)
    }
  }

  /// What stopped an apply, without the description a modem error carries.
  private static func name(of interruption: LinkApplication.Interruption?) -> String {
    switch interruption {
    case .canceled?: "canceled"
    case .failed?: "failed"
    case nil: "none"
    }
  }

  /// Names an apply by the plan and the consent it carries, not by how the request spelled it.
  private static func fingerprint(planId: String, consent: DatabaseLinkConsent) -> String {
    SecureDigest.of("POST\n/api/v1/links/plans/\(planId)/apply\n\(consent.writeLinkRecords)\n\(consent.readFingerprint)").map { String(format: "%02x", $0) }.joined()
  }

  private static func response(_ outcome: IdempotentOutcome, replayed: Bool = false) throws -> Response {
    switch outcome {
    case let .response(status, body): Response(status: status, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(bytes: body)))
    case let .failure(failure): throw OutcomeFailure(failure: failure, replayed: replayed)
    }
  }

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

/// The body of a link plan request: `action` (`add` or `remove`), `device` and `method` (`database`), an optional boolean
/// `cascade` (only `false` on an addition), and nothing else.
enum LinkPlanBody {
  /// The fields, decoded strictly: a type that does not match is an error on every platform, and `cascade: null` is not absent.
  private struct Fields: Decodable {
    let action: String
    let device: String
    let method: String
    let cascade: Bool?

    private struct Key: CodingKey {
      let stringValue: String
      let intValue: Int? = nil
      init?(stringValue: String) { self.stringValue = stringValue }
      init?(intValue: Int) { nil }
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: Key.self)
      let keys = Set(container.allKeys.map(\.stringValue))
      guard keys.isSuperset(of: ["action", "device", "method"]), keys.isSubset(of: ["action", "device", "method", "cascade"]) else { throw LinkInputError.invalidLinkRequest }
      action = try container.decode(String.self, forKey: Key(stringValue: "action")!)
      device = try container.decode(String.self, forKey: Key(stringValue: "device")!)
      method = try container.decode(String.self, forKey: Key(stringValue: "method")!)
      // Present means a boolean: null, a number and a string do not decode.
      cascade = keys.contains("cascade") ? try container.decode(Bool.self, forKey: Key(stringValue: "cascade")!) : nil
    }
  }

  static func change(from data: Data) throws -> LinkChange {
    let fields: Fields
    do { fields = try JSONDecoder().decode(Fields.self, from: data) } catch { throw LinkInputError.invalidLinkRequest }
    guard let action = LinkChange.Action(rawValue: fields.action), let method = LinkChange.Method(rawValue: fields.method) else { throw LinkInputError.invalidLinkRequest }
    // An addition removes nothing to cascade to: false is a no-op and true is a mistake.
    if action == .add, fields.cascade == true { throw LinkInputError.invalidLinkRequest }
    guard let device = InsteonAddress(fields.device) else { throw HTTPInputError.invalidAddress }
    return LinkChange(action: action, device: device, method: method, cascade: fields.cascade ?? false)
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
  /// For a removal, the scenes the device is in, by number: no address.
  let scenes: [SceneDTO]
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

  struct SceneDTO: Encodable {
    let number: Int
    /// `member` answers the scene, `source` starts it.
    let role: String
    /// `modem` or `device`.
    let controlledBy: String
    /// Whether the plan takes the device out of the scene.
    let removed: Bool

    init(_ scene: LinkPlanScene) {
      number = Int(scene.number)
      role = scene.role.rawValue
      controlledBy = scene.controlledBy.rawValue
      removed = scene.isRemoved
    }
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
    scenes = plan.scenes.map(SceneDTO.init)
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
    try container.encode(scenes, forKey: .scenes)
    try container.encode(warnings, forKey: .warnings)
    try container.encode(refusals, forKey: .refusals)
    try container.encode(consent, forKey: .consent)
  }

  private enum CodingKeys: String, CodingKey { case version, action, method, device, planId, expiresAt, isApplicable, isEmpty, steps, devices, linksInPlace, orphans, scenes, warnings, refusals, consent }
}

/// A link plan applied, as it goes on the wire: each step's outcome, and what reading both databases again found.
/// An apply that stopped partway or read back differently also carries the typed failure of every error body, so a
/// client that branches on `code` finds `outcomeUnknown` and still sees which records were written.
struct LinkApplicationDTO: Encodable {
  let version = 1
  let action: String
  let device: String
  let planId: String
  /// `applied` when every step was made and both databases read back as planned, `appliedUnverified` when every step
  /// was made and the final read did not finish, else `incomplete`.
  let outcome: String
  let isComplete: Bool
  /// How many steps were made, and how many were not (failed or not reached).
  let written: Int
  let notWritten: Int
  let steps: [StepDTO]
  let mismatches: [MismatchDTO]
  /// Whether the modem's database was read again and compared.
  let modemChecked: Bool
  let deviceChecks: [DeviceCheckDTO]
  /// `canceled` or `failed` when the steps stopped for a reason other than a step's own failure.
  let interruption: String?
  let interruptionDetail: String?
  /// `reloaded` when the service read the databases the steps touched into its cache, else `failed`.
  let cacheReload: String
  /// Devices that reject the modem once their last record of it is removed, as an i2CS device does.
  let expectedUnreadable: [String]
  let persistence: String
  let code: String?
  let message: String?
  let sent: Bool?
  let requestId: String?

  struct StepDTO: Encodable {
    let order: Int
    let kind: String
    let target: String
    let effect: String
    let record: SceneMembershipPlanDTO.RecordDTO
    /// `written`, `writtenOnRetry`, `unverifiable`, `notWritten`, `rejected`, `unanswered` or `notReached`.
    let outcome: String

    init(_ result: DatabaseLinkResult.StepResult, order: Int, device: InsteonAddress) {
      self.order = order
      kind = result.step.kind.rawValue
      target = result.step.isDeviceStep ? device.description : "modem"
      switch result.step.kind {
      case .removeDeviceRecord, .removeOrphanRecord, .removeModemRecord: effect = "delete"
      case .addDeviceRecord, .markEndOfDatabase, .addModemRecord: effect = "write"
      }
      record = SceneMembershipPlanDTO.RecordDTO(result.step.record)
      outcome = result.outcome.rawValue
    }
  }

  struct MismatchDTO: Encodable {
    let target: String
    let memoryAddress: String?
    let expected: SceneMembershipPlanDTO.RecordDTO?
    let found: SceneMembershipPlanDTO.RecordDTO?

    init(_ mismatch: DatabaseMismatch, device: InsteonAddress) {
      target = mismatch.isDevice ? device.description : "modem"
      memoryAddress = mismatch.memoryAddress.map { String(format: "0x%04X", $0) }
      expected = mismatch.expected.map(SceneMembershipPlanDTO.RecordDTO.init)
      found = mismatch.found.map(SceneMembershipPlanDTO.RecordDTO.init)
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(target, forKey: .target)
      try container.encode(memoryAddress, forKey: .memoryAddress)
      try container.encode(expected, forKey: .expected)
      try container.encode(found, forKey: .found)
    }

    private enum CodingKeys: String, CodingKey { case target, memoryAddress, expected, found }
  }

  struct DeviceCheckDTO: Encodable {
    let device: String
    /// `checked`, `rejectsModemAfterUnlinking`, `unanswered` or `notRead`.
    let check: String
  }

  init(_ application: LinkApplication, requestID: String) {
    let result = application.result
    let device = result.plan.device
    action = application.change.action.rawValue
    self.device = device.description
    planId = application.planId
    isComplete = application.isComplete
    switch application.outcome {
    case .applied: outcome = "applied"
    case .appliedUnverified: outcome = "appliedUnverified"
    case .incomplete: outcome = "incomplete"
    }
    written = result.madeSteps.count
    notWritten = result.unmadeSteps.count
    steps = result.steps.enumerated().map { StepDTO($1, order: $0 + 1, device: device) }
    mismatches = result.mismatches.map { MismatchDTO($0, device: device) }
    modemChecked = result.isModemChecked
    deviceChecks = [DeviceCheckDTO(device: device.description, check: result.deviceCheck.rawValue)]
    switch application.interruption {
    case .canceled?: interruption = "canceled"; interruptionDetail = nil
    case let .failed(detail)?: interruption = "failed"; interruptionDetail = detail
    case nil: interruption = nil; interruptionDetail = nil
    }
    cacheReload = application.isCacheReloaded ? "reloaded" : "failed"
    expectedUnreadable = application.expectedUnreadable.map(\.description)
    persistence = PersistenceName(application.persistence).rawValue
    message = application.message
    switch application.outcome {
    case .applied, .appliedUnverified:
      code = nil; sent = nil; requestId = nil
    case .incomplete:
      code = APIErrorCode.outcomeUnknown.rawValue
      sent = true
      requestId = requestID
    }
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(action, forKey: .action)
    try container.encode(device, forKey: .device)
    try container.encode(planId, forKey: .planId)
    try container.encode(outcome, forKey: .outcome)
    try container.encode(isComplete, forKey: .isComplete)
    try container.encode(written, forKey: .written)
    try container.encode(notWritten, forKey: .notWritten)
    try container.encode(steps, forKey: .steps)
    try container.encode(mismatches, forKey: .mismatches)
    try container.encode(modemChecked, forKey: .modemChecked)
    try container.encode(deviceChecks, forKey: .deviceChecks)
    try container.encode(interruption, forKey: .interruption)
    try container.encode(interruptionDetail, forKey: .interruptionDetail)
    try container.encode(cacheReload, forKey: .cacheReload)
    try container.encode(expectedUnreadable, forKey: .expectedUnreadable)
    try container.encode(persistence, forKey: .persistence)
    try container.encodeIfPresent(code, forKey: .code)
    try container.encodeIfPresent(message, forKey: .message)
    try container.encodeIfPresent(sent, forKey: .sent)
    try container.encodeIfPresent(requestId, forKey: .requestId)
  }

  private enum CodingKeys: String, CodingKey { case version, action, device, planId, outcome, isComplete, written, notWritten, steps, mismatches, modemChecked, deviceChecks, interruption, interruptionDetail, cacheReload, expectedUnreadable, persistence, code, message, sent, requestId }
}
