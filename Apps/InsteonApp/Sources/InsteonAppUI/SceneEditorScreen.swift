import Foundation
import InsteonClient
import InsteonCore
import InsteonService
import Observation

/// A device the editor offers to add to the scene.
public struct EditorDevice: Identifiable, Equatable, Sendable {
  /// The device's address, which names the row.
  public let id: InsteonAddress
  /// The device's product and address.
  public let title: String
}

/// A member of the scene, shown with whether the editor will remove it.
public struct EditorMemberRow: Identifiable, Equatable, Sendable {
  /// The member's address, which names the row.
  public let id: InsteonAddress
  /// The member's product and address.
  public let title: String
  /// What the member does when the scene runs.
  public let detail: String
  /// Whether the change removes this member.
  public var isRemoved: Bool
}

/// A device chosen to join the scene, with the level it goes to.
public struct EditorAdditionRow: Identifiable, Equatable, Sendable {
  /// The device's address, which names the row.
  public let id: InsteonAddress
  /// The device's product and address.
  public let title: String
  /// The on-level, from 0 through 100 percent.
  public var onLevelPercent: Int
}

/// What a person can do about a finding.
public enum FindingAction: Equatable, Sendable {
  /// Ask the device to say what it is, then plan again.
  case identify(InsteonAddress)
  /// Have the service read the ALL-Link databases, then plan again.
  case refresh
}

/// One finding of a plan, in words.
public struct PlanFindingRow: Identifiable, Equatable, Sendable {
  /// Where the finding is in its list.
  public let id: Int
  /// What it says.
  public let text: String
  /// What a person can do about it, or `nil`.
  public let action: FindingAction?
}

/// One write of a plan, in words.
public struct PlanStepRow: Identifiable, Equatable, Sendable {
  /// The step's place in the order, from 1.
  public let id: Int
  /// What is written and to which device.
  public let text: String
  /// What can go wrong with the step, or `nil`.
  public let caution: String?
}

/// A plan, in words, for a person to read before consenting.
public struct PlanReview: Equatable, Sendable {
  /// Each write, in order.
  public let steps: [PlanStepRow]
  /// What the plan notes without refusing.
  public let warnings: [PlanFindingRow]
  /// Why the plan can't be applied.
  public let refusals: [PlanFindingRow]
  /// Whether the plan can be applied with consent.
  public let canApply: Bool
  /// What the person agrees to when they confirm: how many records are written, and where.
  public let consentText: String?
}

/// How an apply ended, in words for a person.
public struct EditResult: Equatable, Sendable {
  /// What kind of ending it was.
  public enum Kind: Equatable, Sendable {
    /// Every record was written and read back.
    case applied
    /// Every record was written, and reading back did not finish.
    case unverified
    /// A step failed or was not reached.
    case incomplete
    /// The service refused before anything was written.
    case refused
    /// The answer was lost, so records may have been written.
    case unknown
  }

  /// What kind of ending it was.
  public let kind: Kind
  /// A short headline.
  public let title: String
  /// What the person should know.
  public let message: String
  /// For an incomplete apply, each step and what became of it.
  public let stepLines: [String]
  /// Whether to offer a refresh of the scenes and a new plan.
  public let offersRefresh: Bool
  /// Whether to offer a new plan for the same choices: the plan is gone, expired or stale, and nothing was written.
  public let offersPlanAgain: Bool

  /// Whether the apply may have written records, so the scenes list is read again.
  public var mayHaveWritten: Bool {
    switch kind {
    case .refused: false
    case .applied, .unverified, .incomplete, .unknown: true
    }
  }
}

/// The scene editor: choose devices to add and members to remove, review the plan in words, consent, apply.
///
/// It calls the network and presents the answers. The service plans, decides what a refusal means and writes; the
/// editor says so in words and never applies without a person's explicit consent.
@MainActor
@Observable
public final class SceneEditorScreen<Network: SceneManaging & DeviceQuerying & DeviceCommanding> {
  /// Where the editor stands.
  public enum Phase: Equatable, Sendable {
    /// The devices are being read.
    case loading
    /// The network can't change scenes, with the reason.
    case unavailable(String)
    /// A person is choosing.
    case editing
    /// A plan is being made.
    case planning
    /// A plan is shown and waits for consent.
    case reviewing
    /// The plan is being written.
    case applying
    /// The apply ended; ``result`` says how.
    case finished

    /// Whether the sheet must stay open: a plan is being made or the records are being written.
    public var blocksDismissal: Bool { self == .planning || self == .applying }
  }

  /// Where the editor stands.
  public private(set) var phase: Phase = .loading
  /// The scene's members, each with whether it will be removed.
  public private(set) var members: [EditorMemberRow]
  /// The devices chosen to join, in the order chosen.
  public private(set) var additions: [EditorAdditionRow] = []
  /// The devices that could join: not members and not chosen.
  public var candidates: [EditorDevice] { allDevices.filter { device in !memberIDs.contains(device.id) && !additions.contains { $0.id == device.id } } }
  /// The plan in words, while it is shown.
  public private(set) var review: PlanReview?
  /// Whether the person gave consent to the writes. Never on by default, and withdrawn when another plan is shown.
  public private(set) var consentGiven = false
  /// How the apply ended.
  public private(set) var result: EditResult?
  /// What last went wrong that didn't end the editor, or `nil`.
  public private(set) var notice: String?
  /// Whether the members shown may be out of date: the scenes couldn't be read again after a refresh was asked for.
  public private(set) var membersAreStale = false

  private var allDevices: [EditorDevice] = []
  private var names: [InsteonAddress: String] = [:]
  private var memberIDs: Set<InsteonAddress> { Set(members.map(\.id)) }
  private var plan: SceneMembershipPlan?
  private var applyKey: String?
  private var applying: Task<Void, Never>?
  private let network: Network
  private let scene: Int
  private let reload: @MainActor @Sendable () async -> Void
  private let refresh: @MainActor @Sendable () async -> String?

  /// Whether the sheet must stay open: a plan is being made or the records are being written.
  public var blocksDismissal: Bool { phase.blocksDismissal }

  /// Whether there is a change to plan.
  public var canPlan: Bool { phase == .editing && (!additions.isEmpty || members.contains { $0.isRemoved }) }

  /// Whether the person may confirm: a plan that can be applied is shown and consent is given.
  public var canConfirm: Bool { phase == .reviewing && review?.canApply == true && consentGiven }

  /// Creates an editor for one scene.
  ///
  /// - Parameters:
  ///   - network: What the editor calls.
  ///   - scene: The scene's ALL-Link group number.
  ///   - members: The scene's members as the scenes list shows them.
  ///   - unavailableReason: Why the network can't change scenes, or `nil`.
  ///   - reload: Shows the scenes list again, after an apply that may have written.
  ///   - refresh: Has the service read the ALL-Link databases from the hardware, and answers why it couldn't, or `nil`.
  public init(
    network: Network, scene: Int, members: [SceneList.Member], unavailableReason: String?,
    reload: @escaping @MainActor @Sendable () async -> Void, refresh: @escaping @MainActor @Sendable () async -> String?
  ) {
    self.network = network
    self.scene = scene
    self.members = members.map { EditorMemberRow(id: $0.address, title: $0.address.description, detail: Self.detail($0), isRemoved: false) }
    self.reload = reload
    self.refresh = refresh
    if let unavailableReason { phase = .unavailable(unavailableReason) }
  }

  /// Reads the devices the editor can offer. It does nothing on a network that can't change scenes.
  public func load() async {
    guard phase == .loading else { return }
    do {
      let devices = try await network.devices()
      names = Dictionary(devices.map { ($0.address, SceneEditorText.title($0.address, product: $0.productName)) }, uniquingKeysWith: { first, _ in first })
      allDevices = devices.map { EditorDevice(id: $0.address, title: names[$0.address] ?? $0.address.description) }
      members = members.map { EditorMemberRow(id: $0.id, title: names[$0.id] ?? $0.title, detail: $0.detail, isRemoved: $0.isRemoved) }
    } catch is CancellationError {
      return
    } catch {
      notice = Self.text(for: error)
    }
    phase = .editing
  }

  // MARK: Choosing

  /// Chooses a device to join the scene, at full level.
  public func add(_ address: InsteonAddress) {
    guard phase == .editing, !memberIDs.contains(address), !additions.contains(where: { $0.id == address }) else { return }
    additions.append(EditorAdditionRow(id: address, title: names[address] ?? address.description, onLevelPercent: 100))
  }

  /// Sets the level a chosen device goes to, held to 0 through 100 percent.
  public func setLevel(of address: InsteonAddress, percent: Int) {
    guard phase == .editing, let index = additions.firstIndex(where: { $0.id == address }) else { return }
    additions[index].onLevelPercent = Swift.min(Swift.max(percent, 0), 100)
  }

  /// Takes back the choice of a device.
  public func dropAddition(_ address: InsteonAddress) {
    guard phase == .editing else { return }
    additions.removeAll { $0.id == address }
  }

  /// Marks a member for removal, or takes the mark back.
  public func toggleRemoval(of address: InsteonAddress) {
    guard phase == .editing, let index = members.firstIndex(where: { $0.id == address }) else { return }
    members[index].isRemoved.toggle()
  }

  // MARK: Planning

  /// Asks the service what the change would write. Nothing is written.
  public func plan() async {
    guard phase == .editing || phase == .reviewing else { return }
    phase = .planning
    notice = nil
    consentGiven = false
    do {
      let plan = try await network.planSceneMembership(
        scene: scene, add: additions.map { SceneMembershipAddition(device: $0.id, onLevelPercent: $0.onLevelPercent) },
        remove: members.filter(\.isRemoved).map { SceneMembershipRemoval(device: $0.id) })
      self.plan = plan
      applyKey = UUID().uuidString
      review = makeReview(plan)
      phase = .reviewing
    } catch is CancellationError {
      phase = .editing
    } catch ServiceControlError.databasesUnavailable {
      phase = .unavailable(Self.unavailableText)
    } catch {
      notice = Self.text(for: error)
      phase = .editing
    }
  }

  /// Does what a finding offers, then plans again.
  public func perform(_ action: FindingAction) async {
    guard phase == .reviewing else { return }
    switch action {
    case let .identify(address):
      phase = .planning
      do {
        _ = try await network.execute(ServiceCommand(address: address, action: .identify))
      } catch is CancellationError {
        phase = .reviewing
        return
      } catch {
        notice = Self.text(for: error)
        phase = .reviewing
        return
      }
    case .refresh:
      phase = .planning
      if let failure = await refresh() {
        notice = "The scenes couldn't be read again. \(failure)"
        phase = .reviewing
        return
      }
    }
    phase = .editing
    await plan()
  }

  /// After a plan that is gone, expired or stale, asks for a new plan for the same choices. Nothing was written.
  public func planAgain() async {
    guard phase == .finished, result?.offersPlanAgain == true else { return }
    result = nil
    review = nil
    plan = nil
    consentGiven = false
    phase = .editing
    await self.plan()
  }

  /// Leaves the plan and returns to choosing, keeping the choices.
  public func backToEditing() {
    guard phase == .reviewing else { return }
    review = nil
    plan = nil
    consentGiven = false
    notice = nil
    phase = .editing
  }

  // MARK: Consent and apply

  /// Records whether the person agrees to the writes. It can be given only for a plan that can be applied.
  public func setConsent(_ given: Bool) {
    consentGiven = given && phase == .reviewing && review?.canApply == true
  }

  /// Writes the plan's records, once, with the consent the plan names. It sends nothing without consent.
  ///
  /// The write runs in a task the screen owns, so closing the sheet or canceling the caller can't orphan it: it runs to
  /// its result, which is shown and reloaded whether or not anyone is looking.
  public func apply() async {
    guard canConfirm, let plan, let consent = plan.consent else { return }
    phase = .applying
    let key = applyKey
    let task = Task { await self.write(plan, consent: consent, key: key) }
    applying = task
    await task.value
    applying = nil
  }

  private func write(_ plan: SceneMembershipPlan, consent: SceneMembershipConsent, key: String?) async {
    do {
      let outcome = try await network.applySceneMembership(scene: scene, planId: plan.id, consent: consent, idempotencyKey: key)
      result = makeResult(outcome, plan: plan)
    } catch {
      result = Self.result(of: error, scene: scene)
    }
    phase = .finished
    if result?.mayHaveWritten == true { await reload() }
  }

  /// Has the service read the databases, then returns to choosing from what it found. When the read fails, the editor
  /// says so and marks the members it shows as possibly out of date, and it claims no refresh.
  public func refreshAndEditAgain() async {
    guard phase == .finished else { return }
    var failure = await refresh()
    if failure == nil {
      do {
        let list = try await network.scenes()
        // A scene whose last member is gone is not listed, so no such scene means no members.
        let found = list.scenes.first(where: { $0.number == scene })?.members ?? []
        members = found.map { EditorMemberRow(id: $0.address, title: names[$0.address] ?? $0.address.description, detail: Self.detail($0), isRemoved: false) }
      } catch {
        failure = Self.text(for: error)
      }
    }
    additions = []
    review = nil
    plan = nil
    result = nil
    consentGiven = false
    membersAreStale = failure != nil
    notice = failure.map { "The scenes couldn't be read again, so the members below may be out of date. \($0)" }
    phase = .editing
  }

  // MARK: Words

  private static var unavailableText: String { "This network doesn't give out its ALL-Link databases." }

  private static func detail(_ member: SceneList.Member) -> String {
    let shown = member.bytes.filter { !$0.isPerGroup }
    guard member.isDescribed, !shown.isEmpty else { return "Data \(member.data.map { String(format: "0x%02X", $0) }.joined(separator: " "))." }
    return shown.map { "\($0.label ?? $0.name): \($0.valueName ?? String(format: "0x%02X", $0.value))." }.joined(separator: " ")
  }

  private func name(_ address: InsteonAddress, product: String? = nil) -> String {
    names[address] ?? SceneEditorText.title(address, product: product)
  }

  private func makeReview(_ plan: SceneMembershipPlan) -> PlanReview {
    let products = Dictionary(plan.devices.compactMap { device in device.product.map { (device.address, $0) } }, uniquingKeysWith: { first, _ in first })
    let name: (InsteonAddress) -> String = { self.names[$0] ?? SceneEditorText.title($0, product: products[$0]) }
    func rows(_ findings: [SceneMembershipPlan.Finding], offering: Bool) -> [PlanFindingRow] {
      findings.enumerated().map { index, finding in
        let action: FindingAction? = offering ? Self.action(for: finding) : nil
        return PlanFindingRow(id: index, text: SceneEditorText.finding(finding.code, detail: finding.detail, device: finding.device.map(name)), action: action)
      }
    }
    let modemSteps = plan.steps.filter { $0.target == .modem }.count
    let deviceSteps = plan.steps.count - modemSteps
    var written: [InsteonAddress] = []
    for step in plan.steps { if case let .device(address) = step.target, !written.contains(address) { written.append(address) } }
    let consentText: String? = plan.steps.isEmpty ? nil : Self.consentText(
      modemSteps: modemSteps, deviceSteps: deviceSteps, devices: written.map(name))
    return PlanReview(
      steps: plan.steps.map { PlanStepRow(id: $0.order, text: SceneEditorText.step(kind: $0.kind, target: $0.target, record: $0.record, fields: $0.dataFields, scene: plan.scene, name: name), caution: SceneEditorText.caution($0.risks)) },
      warnings: rows(plan.warnings, offering: false), refusals: rows(plan.refusals, offering: true),
      canApply: plan.isApplicable && plan.consent != nil && !plan.steps.isEmpty, consentText: consentText)
  }

  /// What a person agrees to: how many records are written, in the modem and in which devices.
  private static func consentText(modemSteps: Int, deviceSteps: Int, devices: [String]) -> String {
    func records(_ count: Int) -> String { "\(count) \(count == 1 ? "record" : "records")" }
    let tail = " Nothing is undone if a write fails partway."
    let named = devices.joined(separator: ", ")
    let inDevices = deviceSteps == 1 ? "a device (\(named))" : "devices (\(named))"
    switch (modemSteps, deviceSteps) {
    case (_, 0): return "Write \(records(modemSteps)) in the modem." + tail
    case (0, _): return "Write \(records(deviceSteps)) in \(inDevices)." + tail
    default: return "Write \(records(modemSteps + deviceSteps)): \(modemSteps) in the modem and \(deviceSteps) in \(inDevices)." + tail
    }
  }

  private static func action(for finding: SceneMembershipPlan.Finding) -> FindingAction? {
    switch finding.code {
    case .notIdentified: finding.device.map { .identify($0) }
    case .databaseNotCached: .refresh
    default: nil
    }
  }

  private func makeResult(_ outcome: SceneMembershipOutcome, plan: SceneMembershipPlan) -> EditResult {
    let products = Dictionary(plan.devices.compactMap { device in device.product.map { (device.address, $0) } }, uniquingKeysWith: { first, _ in first })
    let name: (InsteonAddress) -> String = { self.names[$0] ?? SceneEditorText.title($0, product: products[$0]) }
    let scene = outcome.scene
    switch outcome.result {
    case .applied:
      let reloaded = outcome.cacheReload == .reloaded
      return EditResult(
        kind: .applied, title: "Scene \(scene) changed.",
        message: reloaded ? "Every record was written and read back." : "Every record was written and read back. The scenes list may show the old records until the scenes are refreshed.",
        stepLines: [], offersRefresh: !reloaded, offersPlanAgain: false)
    case .appliedUnverified:
      return EditResult(
        kind: .unverified, title: "Scene \(scene) was changed, but the change isn't confirmed.",
        message: "Every record was written, but reading the databases again didn't finish. Nothing says a record is wrong. Refresh the scenes to check.",
        stepLines: [], offersRefresh: true, offersPlanAgain: false)
    case let .other(name):
      return EditResult(
        kind: .unknown, title: "Scene \(scene) may have been changed.",
        message: "The service gave an answer this app doesn't know (\(name)), so records may have been written. Refresh the scenes to see what is there.", stepLines: [], offersRefresh: true, offersPlanAgain: false)
    case .incomplete:
      let fields = Dictionary(plan.steps.map { ($0.order, $0.dataFields) }, uniquingKeysWith: { first, _ in first })
      let lines = outcome.steps.map {
        SceneEditorText.line($0.outcome, SceneEditorText.step(kind: $0.kind, target: $0.target, record: $0.record, fields: fields[$0.order] ?? [], scene: scene, name: name))
      }
      let made = outcome.steps.filter { $0.outcome.isDone }.count
      let found = outcome.mismatches.isEmpty ? "" : " Reading the databases again found \(outcome.mismatches.count) \(outcome.mismatches.count == 1 ? "record" : "records") other than expected."
      return EditResult(
        kind: .incomplete, title: "Scene \(scene) was only partly changed.",
        message: "\(made) of \(outcome.steps.count) steps were written.\(found) Nothing was undone and no step was repeated beyond its one retry. Refresh the scenes and plan again.",
        stepLines: lines, offersRefresh: true, offersPlanAgain: false)
    }
  }

  private static func unknownResult(scene: Int, stopped: Bool = false) -> EditResult {
    EditResult(
      kind: .unknown, title: "Scene \(scene) may have been changed.",
      message: stopped
        ? "The apply was stopped before it answered, so its outcome is unknown. Records may have been written. Refresh the scenes to see what is there."
        : "The answer was lost, so records may have been written. Refresh the scenes to see what is there.",
      stepLines: [], offersRefresh: true, offersPlanAgain: false)
  }

  private static func result(of error: any Error, scene: Int) -> EditResult {
    guard sentNothing(error) else { return unknownResult(scene: scene, stopped: error is CancellationError) }
    let gone: Bool = switch error as? ServiceControlError {
    case .planExpired?, .unknownPlan?, .planStale?, .planAlreadyApplied?: true
    default: false
    }
    return EditResult(kind: .refused, title: "Scene \(scene) wasn't changed.", message: text(for: error) + " Nothing was written.", stepLines: [], offersRefresh: false, offersPlanAgain: gone)
  }

  /// Whether an error from an apply says nothing was written: the service's own refusals, which are all made before the
  /// first write, a typed error of a request that never left, and an answer that carries `sent: false`. An error with no
  /// sent flag, such as a lost connection or an unreachable path, says nothing about what the service did.
  private static func sentNothing(_ error: any Error) -> Bool {
    switch error {
    case is ServiceControlError: true
    case let error as ConnectionError:
      switch error {
      case .invalidScene, .invalidMembership, .invalidBody, .invalidLinkRequest, .invalidSetting, .invalidNotificationRule, .idempotencyKeyReused: true
      case let .rejected(_, sent): !sent
      case let .outcomeUnknown(sent): !sent
      case .noPathReached, .unauthorized, .interrupted, .forbidden, .badResponse, .unsupported, .modemUnavailable: false
      }
    default: false
    }
  }

  /// What an error from a call says, in words.
  private static func text(for error: any Error) -> String {
    guard let error = error as? ConnectionError else { return AppErrorText.message(for: error) }
    switch error {
    case .noPathReached: return "The service couldn't be reached."
    case .unauthorized: return "The service refused this device's credential. Pair this device again."
    case .forbidden: return "This device isn't allowed to change scenes. It needs the admin credential."
    case .unsupported: return "This connection can't change scenes."
    case .interrupted, .badResponse: return "The connection was lost."
    case .modemUnavailable: return "The service can't reach its modem right now."
    case .invalidScene: return "That isn't a scene the service can change."
    case .invalidMembership: return "The service refused that change to the scene's members."
    case .invalidBody: return "The service couldn't read the request."
    case .invalidLinkRequest: return "The service doesn't take that link request."
    case .invalidSetting: return "The service doesn't take that setting change."
    case .invalidNotificationRule: return "That isn't a notice the service can acknowledge."
    case .idempotencyKeyReused: return "The service already used that request's key for a different request."
    case .outcomeUnknown: return "The service couldn't finish the request."
    case let .rejected(code, _): return "The service refused the request (\(code))."
    }
  }
}
