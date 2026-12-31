import Foundation
import InsteonProtocol
import InsteonService

/// A membership plan as the service writes it.
struct WirePlan: Decodable {
  let scene: Int
  let planId: String
  let expiresAt: String
  let isApplicable: Bool
  let isEmpty: Bool
  let steps: [WireStep]
  let devices: [Device]
  let warnings: [Finding]
  let refusals: [Finding]
  let consent: Consent?

  struct Consent: Decodable {
    let writeLinkRecords: Bool
    let readFingerprint: String
  }

  struct Device: Decodable {
    let address: String
    let product: String?
    let engine: String?
    let acceptsRemoteWrite: Bool
  }

  struct Finding: Decodable {
    let code: String
    let device: String?
    let detail: String?
  }

  /// The plan, or a bad response for anything the service's contract doesn't allow. One entry that can't be read fails
  /// the whole plan, since a partial plan would look complete.
  func plan() throws -> SceneMembershipPlan {
    guard let expiry = WireDate.read(expiresAt) else { throw ConnectionPathError.badResponse }
    return SceneMembershipPlan(
      scene: scene, id: planId, expiresAt: expiry, isApplicable: isApplicable, isEmpty: isEmpty,
      steps: try steps.map { try $0.step() },
      devices: try devices.map { SceneMembershipPlan.Device(address: try WireSceneList.address($0.address), product: $0.product, engine: $0.engine, acceptsRemoteWrite: $0.acceptsRemoteWrite) },
      warnings: try warnings.map(finding), refusals: try refusals.map(finding),
      consent: consent.map { SceneMembershipConsent(writeLinkRecords: $0.writeLinkRecords, readFingerprint: $0.readFingerprint) })
  }

  private func finding(_ wire: Finding) throws -> SceneMembershipPlan.Finding {
    SceneMembershipPlan.Finding(code: SceneMembershipPlan.Finding.Code(wire.code), device: try wire.device.map(WireSceneList.address), detail: wire.detail)
  }
}

/// A step of a plan, as the service writes it in a plan.
struct WireStep: Decodable {
  let order: Int
  let kind: String
  let target: String
  let effect: String
  let record: WireRecord
  let updateInPlace: Bool
  let risks: [String]
  let dataFields: [Field]?

  struct Field: Decodable {
    let position: Int
    let name: String
    let label: String?
    let value: UInt8
    let valueName: String?
    let perGroup: Bool
  }

  func step() throws -> SceneMembershipPlan.Step {
    SceneMembershipPlan.Step(
      order: order, kind: SceneMembershipPlan.StepKind(kind), target: try WireTarget.read(target), effect: try WireTarget.effect(effect),
      record: try record.record(), updatesInPlace: updateInPlace, risks: risks.map(SceneMembershipPlan.Risk.init),
      dataFields: (dataFields ?? []).map { SceneMembershipPlan.DataField(position: $0.position, name: $0.name, label: $0.label, value: $0.value, valueName: $0.valueName, isPerGroup: $0.perGroup) })
  }
}

/// A record of a plan's step or a mismatch.
struct WireRecord: Decodable {
  let role: String
  let group: Int
  let address: String
  let data: [UInt8]
  let memoryAddress: String?

  func record() throws -> SceneMembershipPlan.Record {
    let role: SceneMembershipPlan.Record.Role
    switch self.role {
    case "controller": role = .controller
    case "responder": role = .responder
    default: throw ConnectionPathError.badResponse
    }
    var slot: Int?
    if let memoryAddress {
      guard memoryAddress.hasPrefix("0x"), let value = Int(memoryAddress.dropFirst(2), radix: 16) else { throw ConnectionPathError.badResponse }
      slot = value
    }
    return SceneMembershipPlan.Record(role: role, group: group, address: try WireSceneList.address(address), data: data, memoryAddress: slot)
  }
}

enum WireTarget {
  /// `modem`, or a device's address.
  static func read(_ text: String) throws -> SceneMembershipPlan.Target {
    text == "modem" ? .modem : .device(try WireSceneList.address(text))
  }

  static func effect(_ text: String) throws -> SceneMembershipPlan.Effect {
    switch text {
    case "write": .write
    case "delete": .delete
    default: throw ConnectionPathError.badResponse
    }
  }
}

enum WireDate {
  private static let plain = Date.ISO8601FormatStyle()
  private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

  /// An ISO 8601 date, with or without fractional seconds.
  static func read(_ text: String) -> Date? {
    (try? Date(text, strategy: plain)) ?? (try? Date(text, strategy: fractional))
  }
}

// The names an apply's answer uses, read in one place for scenes and links, whose outcomes share these types,
// so the three outcomes can't be told apart one way for one and another way for the other.
extension SceneMembershipOutcome.Result {
  init(wireName: String) {
    switch wireName {
    case "applied": self = .applied
    case "appliedUnverified": self = .appliedUnverified
    case "incomplete": self = .incomplete
    default: self = .other(wireName)
    }
  }
}

extension SceneMembershipOutcome.CacheReload {
  init(wireName: String?) {
    switch wireName {
    case "reloaded"?: self = .reloaded
    case "failed"?: self = .failed
    case let name?: self = .other(name)
    case nil: self = .other("missing")
    }
  }
}

extension SceneMembershipOutcome.Interruption {
  /// `nil` when the answer names no interruption.
  init?(wireName: String?, detail: String?) {
    switch wireName {
    case nil: return nil
    case "canceled"?: self = .canceled
    case "failed"?: self = .failed(detail)
    case let name?: self = .other(name)
    }
  }
}

/// A plan applied, as the service writes it, in the 200 answer and in the 502 that carries the same body.
struct WireApplication: Decodable {
  let scene: Int
  let planId: String
  let outcome: String
  let isComplete: Bool
  let written: Int
  let notWritten: Int
  let steps: [Step]
  // What the service may leave out is optional, so a missing key never turns an outcome that wrote into an unknown one.
  let mismatches: [Mismatch]?
  let modemChecked: Bool?
  let deviceChecks: [DeviceCheck]?
  let interruption: String?
  let interruptionDetail: String?
  let cacheReload: String?
  let expectedUnreadable: [String]?
  let persistence: String?
  let message: String?

  struct Step: Decodable {
    let order: Int
    let kind: String
    let target: String
    let effect: String
    let record: WireRecord
    let outcome: String
  }

  struct Mismatch: Decodable {
    let target: String
    let memoryAddress: String?
    let expected: WireRecord?
    let found: WireRecord?
  }

  struct DeviceCheck: Decodable {
    let device: String
    let check: String
  }

  /// Whether a body is an apply's answer rather than an error's: only an apply carries an `outcome`.
  static func isApplication(_ body: Data) -> Bool {
    guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return false }
    return object["outcome"] is String
  }

  /// The outcome, or a bad response for anything the service's contract doesn't allow.
  func result() throws -> SceneMembershipOutcome {
    return SceneMembershipOutcome(
      scene: scene, planId: planId, result: SceneMembershipOutcome.Result(wireName: outcome), isComplete: isComplete, written: written, notWritten: notWritten,
      steps: try steps.map {
        SceneMembershipOutcome.Step(
          order: $0.order, kind: SceneMembershipPlan.StepKind($0.kind), target: try WireTarget.read($0.target), effect: try WireTarget.effect($0.effect),
          record: try $0.record.record(), outcome: SceneMembershipOutcome.StepOutcome($0.outcome))
      },
      mismatches: try Self.mismatches(mismatches),
      isModemChecked: modemChecked ?? false,
      deviceChecks: try Self.deviceChecks(deviceChecks),
      interruption: SceneMembershipOutcome.Interruption(wireName: interruption, detail: interruptionDetail), cacheReload: SceneMembershipOutcome.CacheReload(wireName: cacheReload), expectedUnreadable: try (expectedUnreadable ?? []).map(WireSceneList.address), persistence: persistence.flatMap(PersistenceOutcome.init(wireName:)), message: message)
  }

  /// The mismatches of a scene or link apply's answer, none when the service leaves them out.
  static func mismatches(_ wire: [Mismatch]?) throws -> [SceneMembershipOutcome.Mismatch] {
    try (wire ?? []).map {
      SceneMembershipOutcome.Mismatch(
        target: try WireTarget.read($0.target), memoryAddress: try $0.memoryAddress.map(slot), expected: try $0.expected?.record(), found: try $0.found?.record())
    }
  }

  /// The device checks of a scene or link apply's answer, none when the service leaves them out.
  static func deviceChecks(_ wire: [DeviceCheck]?) throws -> [SceneMembershipOutcome.DeviceCheck] {
    try (wire ?? []).map { SceneMembershipOutcome.DeviceCheck(device: try WireSceneList.address($0.device), check: SceneMembershipOutcome.Check($0.check)) }
  }

  static func slot(_ text: String) throws -> Int {
    guard text.hasPrefix("0x"), let value = Int(text.dropFirst(2), radix: 16) else { throw ConnectionPathError.badResponse }
    return value
  }
}
