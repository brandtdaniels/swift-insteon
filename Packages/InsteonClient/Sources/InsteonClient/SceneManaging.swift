import InsteonCore
import InsteonLinking
import InsteonProtocol
import InsteonService

/// The calls a screen needs to list, read and run scenes, the same on a connection to a service and
/// on a service in the same process.
public protocol SceneManaging: Sendable {

  /// The scenes from the ALL-Link databases the service holds. Nothing is sent to hardware.
  func scenes() async throws -> SceneList

  /// Reads the ALL-Link databases from the hardware, then answers the scenes.
  func refreshScenes() async throws -> SceneList

  /// Runs a scene the modem controls, once.
  ///
  /// - Parameters:
  ///   - number: The scene's ALL-Link group number, from 1 through 254.
  ///   - action: What to tell the scene.
  ///   - idempotencyKey: A token that makes a repeat of the same run return the recorded answer
  ///     and send nothing, or `nil` to make one for this call.
  func runScene(_ number: Int, action: SceneAction, idempotencyKey: String?) async throws -> SceneRunReceipt

  /// Asks what adding and removing a scene's members would write. Nothing is written and nothing is
  /// sent to hardware.
  ///
  /// - Parameters:
  ///   - scene: The scene's ALL-Link group number, from 1 through 254.
  ///   - add: The devices to add, with what each answers the scene with.
  ///   - remove: The devices to remove.
  func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan

  /// Writes a plan's ALL-Link records, once consent names the plan. A plan that stopped partway is an
  /// outcome whose result is ``SceneMembershipOutcome/Result/incomplete``, not an error.
  ///
  /// - Parameters:
  ///   - scene: The scene's ALL-Link group number, which the plan must be for.
  ///   - planId: The plan's identifier.
  ///   - consent: What the person agreed to, from ``SceneMembershipPlan/consent``.
  ///   - idempotencyKey: A token that makes a repeat of the same apply return the recorded answer and
  ///     write nothing, or `nil` to make one for this call.
  func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String?) async throws -> SceneMembershipOutcome

}

extension SceneManaging {

  /// Runs a scene the modem controls, once, with a key made for the call.
  public func runScene(_ number: Int, action: SceneAction) async throws -> SceneRunReceipt {
    try await runScene(number, action: action, idempotencyKey: nil)
  }

}

extension SceneManaging {

  /// Writes a plan's ALL-Link records, with a key made for the call.
  public func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent) async throws -> SceneMembershipOutcome {
    try await applySceneMembership(scene: scene, planId: planId, consent: consent, idempotencyKey: nil)
  }

}

extension ClientConnection: SceneManaging {}

/// A service in this process, answering the calls of ``SceneManaging`` in the client's shapes.
///
/// It maps the service's listing, with what the Insteon device catalog says each member's bytes
/// mean, and its receipt. It adds no behavior: the service decides what a scene is, whether it can
/// run and what a refusal means.
public struct ServiceScenes<Service: SceneProviding>: SceneManaging {

  private let service: Service
  private let applied = AppliedPlans()

  /// Creates the adapter.
  ///
  /// - Parameter service: The service that lists and runs scenes.
  public init(_ service: Service) {
    self.service = service
  }

  public func scenes() async throws -> SceneList {
    await list(of: await service.scenes())
  }

  public func refreshScenes() async throws -> SceneList {
    await list(of: try await service.refreshScenes())
  }

  /// A service runs each scene once and has no use for a key: a run in this process has no answer to lose.
  ///
  /// - Throws: ``ConnectionError/invalidScene`` for a number that isn't a group from 1 through 254,
  ///   before anything is sent, then the service's own errors.
  public func runScene(_ number: Int, action: SceneAction, idempotencyKey: String? = nil) async throws -> SceneRunReceipt {
    guard let group = UInt8(exactly: number), (1...254).contains(group) else { throw ConnectionError.invalidScene }
    let receipt = try await service.runScene(SceneCommand(number: group, action: action == .on ? .on : .off))
    return SceneRunReceipt(
      scene: Int(receipt.scene), action: receipt.action == .on ? .on : .off, acknowledged: receipt.acknowledged, unacknowledged: receipt.unacknowledged,
      isComplete: receipt.isComplete, responderCount: receipt.responderCount, persistence: receipt.persistence)
  }

  /// - Throws: ``ConnectionError/invalidScene`` for a number that isn't a group from 1 through 254, and
  ///   ``ConnectionError/invalidMembership`` for a device group outside 1 through 255, each before anything is
  ///   planned, then the service's own errors.
  public func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan {
    try SceneMembershipRequest.check(scene: scene)
    try SceneMembershipRequest.check(add: add, remove: remove)
    guard let number = UInt8(exactly: scene) else { throw ConnectionError.invalidScene }
    func group(_ value: Int?) -> UInt8? { value.flatMap { UInt8(exactly: $0) } }
    let additions = add.map { SceneMembershipChange.Addition(device: $0.device, onLevel: $0.onLevel, rampRate: $0.rampRate, group: group($0.group)) }
    let removals = remove.map { SceneMembershipChange.Removal(device: $0.device, group: group($0.group)) }
    guard let change = SceneMembershipChange(scene: number, additions: additions, removals: removals) else { throw ConnectionError.invalidMembership }
    let receipt = try await service.planSceneMembership(change)
    return await plan(receipt)
  }

  /// Writes a plan once. A repeat with the same key replays the answer recorded for it and writes nothing, as the
  /// service's HTTP route does; a refusal that wrote nothing is not recorded.
  ///
  /// - Throws: ``ConnectionError/idempotencyKeyReused`` for a key already used for another apply.
  public func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String? = nil) async throws -> SceneMembershipOutcome {
    try SceneMembershipRequest.check(scene: scene)
    try SceneMembershipRequest.check(planId: planId)
    guard let number = UInt8(exactly: scene) else { throw ConnectionError.invalidScene }
    let question = "\(scene)\n\(planId)\n\(consent.writeLinkRecords)\n\(consent.readFingerprint)"
    let write: @Sendable () async throws -> SceneMembershipOutcome = {
      let application = try await self.service.applySceneMembership(scene: number, planId: planId, consent: DatabaseLinkConsent(writeLinkRecords: consent.writeLinkRecords, readFingerprint: consent.readFingerprint))
      return Self.outcome(application)
    }
    guard let idempotencyKey else { return try await write() }
    return try await applied.perform(key: idempotencyKey, question: question, write)
  }

  private func plan(_ receipt: SceneMembershipPlanReceipt) async -> SceneMembershipPlan {
    let plan = receipt.plan
    var fields: [Int: [SceneMembershipPlan.DataField]] = [:]
    for (index, step) in plan.steps.enumerated() where !step.isRemoval && !step.record.isController {
      guard case let .device(address) = step.endpoint, let meaning = await service.meaning(ofMemberData: step.record.data, of: address, group: plan.scene) else { continue }
      fields[index] = meaning.bytes.map {
        SceneMembershipPlan.DataField(position: $0.position, name: $0.name, label: $0.label, value: $0.value, valueName: $0.valueName, isPerGroup: $0.isPerGroup)
      }
    }
    return SceneMembershipPlan(
      scene: Int(plan.scene), id: plan.id, expiresAt: receipt.expiresAt, isApplicable: plan.isApplicable, isEmpty: plan.isEmpty,
      steps: plan.steps.enumerated().map { index, step in
        SceneMembershipPlan.Step(
          order: index + 1, kind: SceneMembershipPlan.StepKind(step.kind.rawValue), target: Self.target(step.endpoint), effect: step.isRemoval ? .delete : .write,
          record: Self.record(step.record), updatesInPlace: step.isUpdateInPlace, risks: step.risks.map { SceneMembershipPlan.Risk($0.rawValue) }, dataFields: fields[index] ?? [])
      },
      devices: plan.devices.map { SceneMembershipPlan.Device(address: $0.address, product: $0.product, engine: $0.engine.map(Self.engineName), acceptsRemoteWrite: $0.acceptsRemoteWrite) },
      warnings: plan.warnings.map(Self.finding), refusals: plan.refusals.map(Self.finding),
      consent: plan.requiredConsent.map { SceneMembershipConsent(writeLinkRecords: $0.writeLinkRecords, readFingerprint: $0.readFingerprint) })
  }

  private static func outcome(_ application: SceneMembershipApplication) -> SceneMembershipOutcome {
    let result = application.result
    let kind: SceneMembershipOutcome.Result = switch application.outcome {
    case .applied: .applied
    case .appliedUnverified: .appliedUnverified
    case .incomplete: .incomplete
    }
    let interruption: SceneMembershipOutcome.Interruption? = switch application.interruption {
    case .canceled?: .canceled
    case let .failed(detail)?: .failed(detail)
    case nil: nil
    }
    return SceneMembershipOutcome(
      scene: Int(application.scene), planId: application.planId, result: kind, isComplete: application.isComplete,
      written: result.madeSteps.count, notWritten: result.unmadeSteps.count,
      steps: result.steps.enumerated().map { index, step in
        SceneMembershipOutcome.Step(
          order: index + 1, kind: SceneMembershipPlan.StepKind(step.step.kind.rawValue), target: target(step.step.endpoint), effect: step.step.isRemoval ? .delete : .write,
          record: record(step.step.record), outcome: SceneMembershipOutcome.StepOutcome(step.outcome.rawValue))
      },
      mismatches: result.mismatches.map {
        SceneMembershipOutcome.Mismatch(
          target: $0.device.map { .device($0) } ?? .modem, memoryAddress: $0.mismatch.memoryAddress.map(Int.init), expected: $0.mismatch.expected.map(record), found: $0.mismatch.found.map(record))
      },
      isModemChecked: result.isModemChecked,
      deviceChecks: result.deviceChecks.map { SceneMembershipOutcome.DeviceCheck(device: $0.key, check: SceneMembershipOutcome.Check($0.value.rawValue)) }.sorted { $0.device.bytes.lexicographicallyPrecedes($1.device.bytes) },
      interruption: interruption, cacheReload: application.isCacheReloaded ? .reloaded : .failed,
      expectedUnreadable: application.expectedUnreadable, persistence: application.persistence, message: application.message)
  }

  private static func target(_ endpoint: LinkEndpoint) -> SceneMembershipPlan.Target {
    switch endpoint {
    case .modem: .modem
    case let .device(address): .device(address)
    }
  }

  private static func record(_ record: LinkRecord) -> SceneMembershipPlan.Record {
    SceneMembershipPlan.Record(
      role: record.isController ? .controller : .responder, group: Int(record.group.rawValue), address: record.address, data: record.data, memoryAddress: record.memoryAddress.map(Int.init))
  }

  private static func finding(_ finding: SceneMembershipFinding) -> SceneMembershipPlan.Finding {
    SceneMembershipPlan.Finding(code: SceneMembershipPlan.Finding.Code(finding.code.rawValue), device: finding.device, detail: finding.detail)
  }

  private static func engineName(_ engine: InsteonEngine) -> String {
    switch engine {
    case .i1: "i1"
    case .i2: "i2"
    case .i2cs: "i2cs"
    }
  }

  private func list(of listing: SceneListing) async -> SceneList {
    var undescribed: Set<InsteonAddress> = []
    var scenes: [SceneList.Scene] = []
    for scene in listing.scenes {
      var members: [SceneList.Member] = []
      for member in scene.members {
        let meaning = await service.meaning(ofMemberData: member.data, of: member.address, group: scene.number)
        if meaning == nil { undescribed.insert(member.address) }
        members.append(SceneList.Member(address: member.address, data: member.data, isDescribed: meaning != nil, bytes: meaning?.bytes.map(Self.byte) ?? []))
      }
      scenes.append(SceneList.Scene(number: Int(scene.number), source: Self.source(scene.controller), isWritable: scene.isWritable, members: members, halfLinks: scene.halfLinks.map(Self.halfLink)))
    }
    return SceneList(
      scenes: scenes, looseHalfLinks: listing.looseHalfLinks.map(Self.halfLink),
      unreadable: listing.unreadable.map { SceneList.UnreadableDevice(address: $0, reason: Self.reason(listing.unreadableReason(of: $0))) },
      unlisted: listing.unlisted, isModemUnread: listing.isModemUnread,
      undescribedMembers: undescribed.sorted { $0.bytes.lexicographicallyPrecedes($1.bytes) }, isWhole: listing.isWhole)
  }

  private static func source(_ endpoint: LinkEndpoint) -> SceneList.Source {
    switch endpoint {
    case .modem: .modem
    case let .device(address): .device(address)
    }
  }

  private static func byte(_ field: LinkDataField) -> SceneList.Byte {
    SceneList.Byte(position: field.position, name: field.name, label: field.label, value: field.value, valueName: field.valueName, isPerGroup: field.isPerGroup, verification: SceneList.Verification(field.verification))
  }

  private static func halfLink(_ half: AllLinkGroupReading.HalfLink) -> SceneList.HalfLink {
    SceneList.HalfLink(
      endpoint: source(half.endpoint), group: Int(half.record.group.rawValue), address: half.record.address,
      role: half.record.flags.contains(.controller) ? .controller : .responder, data: [half.record.data1, half.record.data2, half.record.data3])
  }

  private static func reason(_ reason: BackupUnreadableReason) -> SceneList.UnreadableReason {
    SceneList.UnreadableReason(reason.rawValue)
  }
}


/// The applies a ``ServiceScenes`` made with a key, so a repeat of the same apply gets its answer and never writes again.
///
/// A key is reserved before its apply starts, so a second call with the key while the first is out waits for the first's
/// answer. A refusal the service made before it wrote anything frees the key. Any other failure leaves the key's outcome
/// unknown, and a repeat is told so instead of applying again. It keeps the most recent few keys, enough for one session.
private actor AppliedPlans {
  private enum State {
    case running([CheckedContinuation<SceneMembershipOutcome, any Error>])
    case done(SceneMembershipOutcome)
    case unknown
  }

  private var entries: [(key: String, question: String, state: State)] = []

  func perform(key: String, question: String, _ write: @Sendable () async throws -> SceneMembershipOutcome) async throws -> SceneMembershipOutcome {
    if let index = entries.firstIndex(where: { $0.key == key }) {
      guard entries[index].question == question else { throw ConnectionError.idempotencyKeyReused }
      switch entries[index].state {
      case let .done(outcome): return outcome
      case .unknown: throw ConnectionError.outcomeUnknown(sent: true)
      case .running:
        return try await withCheckedThrowingContinuation { continuation in
          if case var .running(waiting) = entries[index].state {
            waiting.append(continuation)
            entries[index].state = .running(waiting)
          }
        }
      }
    }
    entries.append((key, question, .running([])))
    if entries.count > 32, let oldest = entries.firstIndex(where: { if case .running = $0.state { false } else { true } }) { entries.remove(at: oldest) }
    do {
      let outcome = try await write()
      finish(key, .done(outcome), result: .success(outcome))
      return outcome
    } catch let refusal as ServiceControlError {
      // Refused before the first write: nothing happened, so the key is free again.
      finish(key, nil, result: .failure(refusal))
      throw refusal
    } catch {
      finish(key, .unknown, result: .failure(ConnectionError.outcomeUnknown(sent: true)))
      throw error
    }
  }

  private func finish(_ key: String, _ state: State?, result: Result<SceneMembershipOutcome, any Error>) {
    guard let index = entries.firstIndex(where: { $0.key == key }) else { return }
    if case let .running(waiting) = entries[index].state {
      for continuation in waiting { continuation.resume(with: result) }
    }
    if let state { entries[index].state = state } else { entries.remove(at: index) }
  }
}
