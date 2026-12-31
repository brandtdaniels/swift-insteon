import Foundation
import InsteonClient
import InsteonCore
import InsteonService
import Observation

/// A link plan, in words, for a person to read before consenting.
public struct LinkReview: Equatable, Sendable {
  /// Each write, in order.
  public let steps: [PlanStepRow]
  /// The scenes the device is in, and whether the plan takes it out.
  public let scenes: [String]
  /// What the plan notes without refusing.
  public let warnings: [PlanFindingRow]
  /// Why the plan can't be applied.
  public let refusals: [PlanFindingRow]
  /// Whether the plan can be applied with consent.
  public let canApply: Bool
  /// What the person agrees to when they confirm.
  public let consentText: String?
  /// Whether a removal was refused for the device's scenes, so it can be planned to take it out of them.
  public let offersCascade: Bool
}

/// Adding a device to the network or removing it: plan, review, consent, apply.
///
/// It calls the network and presents the answers. The service plans, decides what a refusal means and writes; the
/// screen says so in words and never applies without a person's explicit consent.
@MainActor
@Observable
public final class DeviceLinkScreen<Network: DeviceLinking & DeviceCommanding & SceneManaging> {
  /// Where the screen stands.
  public enum Phase: Equatable, Sendable {
    /// A person is naming the device.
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

  /// Whether the device is added or removed.
  public let action: DeviceLinkAction
  /// The device's address as a person types it.
  public var addressText: String
  /// Where the screen stands.
  public private(set) var phase: Phase = .editing
  /// The plan in words, while it is shown.
  public private(set) var review: LinkReview?
  /// Whether the person gave consent to the writes. Never on by default, and withdrawn when another plan is shown.
  public private(set) var consentGiven = false
  /// How the apply ended.
  public private(set) var result: EditResult?
  /// What last went wrong that didn't end the screen, or `nil`.
  public private(set) var notice: String?

  private var plan: DeviceLinkPlan?
  private var cascade = false
  private var applyKey: String?
  private let network: Network
  private let reload: @MainActor @Sendable () async -> Void

  /// The device named, or `nil` while the text isn't an address.
  private var device: InsteonAddress? { InsteonAddress(addressText.trimmingCharacters(in: .whitespaces)) }

  /// Whether there is a device to plan for.
  public var canPlan: Bool { phase == .editing && device != nil }

  /// Whether the person may confirm: a plan that can be applied is shown and consent is given.
  public var canConfirm: Bool { phase == .reviewing && review?.canApply == true && consentGiven }

  /// Creates a screen for one change.
  ///
  /// - Parameters:
  ///   - network: What the screen calls.
  ///   - action: Whether to add or remove.
  ///   - device: The device, or `nil` for a person to type its address.
  ///   - reload: Shows the lists again, after an apply that may have written.
  public init(network: Network, action: DeviceLinkAction, device: InsteonAddress?, reload: @escaping @MainActor @Sendable () async -> Void) {
    self.network = network
    self.action = action
    self.addressText = device?.description ?? ""
    self.reload = reload
  }

  /// Asks the service what the change would write. Nothing is written.
  public func plan() async {
    cascade = false
    await makePlan()
  }

  /// After a removal refused for the device's scenes, plans to take it out of them too.
  public func planWithScenes() async {
    guard phase == .reviewing, review?.offersCascade == true else { return }
    cascade = true
    await makePlan()
  }

  private func makePlan() async {
    guard phase == .editing || phase == .reviewing, let device else { return }
    phase = .planning
    notice = nil
    consentGiven = false
    do {
      let plan = try await network.planLink(action: action, device: device, cascade: cascade)
      self.plan = plan
      applyKey = UUID().uuidString
      review = Self.review(of: plan)
      phase = .reviewing
    } catch is CancellationError {
      phase = .editing
    } catch {
      notice = Self.text(for: error)
      phase = .editing
    }
  }

  /// Does what a finding offers, then plans again.
  public func perform(_ action: FindingAction) async {
    guard phase == .reviewing else { return }
    phase = .planning
    do {
      switch action {
      case let .identify(address): _ = try await network.execute(ServiceCommand(address: address, action: .identify, mayAddDevice: true))
      case .refresh: _ = try await network.refreshScenes()
      }
    } catch is CancellationError {
      phase = .reviewing
      return
    } catch {
      notice = Self.text(for: error)
      phase = .reviewing
      return
    }
    phase = .editing
    await makePlan()
  }

  /// After a plan that is gone, expired or stale, asks for a new plan for the same choices. Nothing was written.
  public func planAgain() async {
    guard phase == .finished, result?.offersPlanAgain == true else { return }
    discard()
    await makePlan()
  }

  /// After an outcome that may have written, has the service read the databases, then plans from what it found.
  public func refreshAndPlanAgain() async {
    guard phase == .finished, result?.offersRefresh == true else { return }
    phase = .planning
    do {
      _ = try await network.refreshScenes()
    } catch {
      notice = "The databases couldn't be read again. \(Self.text(for: error))"
      phase = .finished
      return
    }
    discard()
    await reload()
    await makePlan()
  }

  private func discard() {
    result = nil
    review = nil
    plan = nil
    consentGiven = false
    phase = .editing
  }

  /// Leaves the plan and returns to naming the device.
  public func backToEditing() {
    guard phase == .reviewing else { return }
    review = nil
    plan = nil
    consentGiven = false
    notice = nil
    phase = .editing
  }

  /// Records whether the person agrees to the writes. It can be given only for a plan that can be applied.
  public func setConsent(_ given: Bool) {
    consentGiven = given && phase == .reviewing && review?.canApply == true
  }

  /// Writes the plan's records, once, with the consent the plan names. It sends nothing without consent.
  ///
  /// The write runs in a task the screen owns, so closing the sheet or canceling the caller can't orphan it: it runs to
  /// its result, which is shown and reloaded whether or not anyone is looking.
  public func apply() async {
    guard canConfirm, let plan, let id = plan.id, let consent = plan.consent else { return }
    phase = .applying
    let key = applyKey
    await Task { await self.write(id, consent: consent, key: key) }.value
  }

  private func write(_ id: String, consent: DeviceLinkConsent, key: String?) async {
    do {
      result = Self.result(try await network.applyLink(planId: id, consent: consent, idempotencyKey: key))
    } catch {
      result = Self.result(of: error)
    }
    phase = .finished
    if result?.mayHaveWritten == true { await reload() }
  }

  // MARK: Words

  private static func text(for error: any Error) -> String {
    AppApplyError.text(for: error, change: "add or remove devices")
  }

  private static func review(of plan: DeviceLinkPlan) -> LinkReview {
    func rows(_ findings: [DeviceLinkPlan.Finding]) -> [PlanFindingRow] {
      findings.enumerated().map { index, finding in
        let action: FindingAction? = switch finding.code {
        // Identifying a device that refuses the modem changes nothing: it needs a link first.
        case .notIdentified where !plan.refusals.contains { $0.code == .rejectsModem }: .identify(finding.device ?? plan.device)
        case .databaseNotCached: .refresh
        default: nil
        }
        return PlanFindingRow(id: index, text: DeviceLinkText.finding(finding), action: action)
      }
    }
    let modemSteps = plan.steps.filter { $0.target == .modem }.count
    let deviceSteps = plan.steps.count - modemSteps
    let removed = plan.scenes.filter(\.isRemoved).map { String($0.number) }
    let consent = consentText(for: plan, modemSteps: modemSteps, deviceSteps: deviceSteps)
    let canApply = plan.isApplicable && plan.consent != nil && plan.id != nil && !plan.steps.isEmpty
    var unknown: [PlanFindingRow] = []
    if plan.action == .add, plan.refusals.contains(where: { $0.code == .notIdentified || $0.code == .databaseNotCached }) {
      unknown.append(PlanFindingRow(id: plan.warnings.count, text: DeviceLinkText.unknownDevice, action: nil))
    }
    return LinkReview(
      steps: plan.steps.map { PlanStepRow(id: $0.order, text: DeviceLinkText.step($0, device: plan.device), caution: DeviceLinkText.caution($0.risks)) },
      scenes: plan.scenes.map(DeviceLinkText.scene), warnings: rows(plan.warnings) + unknown, refusals: rows(plan.refusals),
      canApply: canApply, consentText: canApply ? consent : nil,
      offersCascade: plan.action == .remove && plan.refusals.contains { $0.code == .deviceInScenes })
  }

  /// What a person agrees to: how many records are written or removed, and where.
  private static func consentText(for plan: DeviceLinkPlan, modemSteps: Int, deviceSteps: Int) -> String {
    func records(_ count: Int) -> String { "\(count) \(count == 1 ? "record" : "records")" }
    var places: [String] = []
    if modemSteps > 0 { places.append("\(records(modemSteps)) in the modem") }
    if deviceSteps > 0 { places.append("\(records(deviceSteps)) in \(plan.device)") }
    var text = "\(plan.action == .remove ? "Remove" : "Write") \(places.joined(separator: " and "))."
    let removed = plan.scenes.filter(\.isRemoved).map { String($0.number) }
    if !removed.isEmpty { text += " The device is taken out of \(removed.count == 1 ? "scene" : "scenes") \(removed.joined(separator: ", "))." }
    return text + " Nothing is undone if a write fails partway."
  }

  private static func result(_ outcome: DeviceLinkOutcome) -> EditResult {
    let done = outcome.action == .remove ? "removed" : "added"
    switch outcome.result {
    case .applied:
      let reloaded = outcome.cacheReload == .reloaded
      return EditResult(
        kind: .applied, title: "The device was \(done).",
        message: reloaded ? "Every record was written and read back." : "Every record was written and read back. The lists may show the old records until they are refreshed.",
        stepLines: [], offersRefresh: !reloaded, offersPlanAgain: false)
    case .appliedUnverified:
      return EditResult(
        kind: .unverified, title: "The device was \(done), but the change isn't confirmed.",
        message: "Every record was written, but reading the databases again didn't finish. Nothing says a record is wrong. Refresh to check.",
        stepLines: [], offersRefresh: true, offersPlanAgain: false)
    case .incomplete:
      let lines = outcome.steps.map { step in
        let plain = DeviceLinkPlan.Step(order: step.order, kind: step.kind, target: step.target, effect: step.effect, record: step.record, risks: [])
        return SceneEditorText.line(step.outcome, DeviceLinkText.step(plain, device: outcome.device))
      }
      let found = outcome.mismatches.isEmpty ? "" : " Reading the databases again found \(outcome.mismatches.count) \(outcome.mismatches.count == 1 ? "record" : "records") other than expected."
      return EditResult(
        kind: .incomplete, title: "The device was only partly \(done).",
        message: "\(outcome.written) of \(outcome.written + outcome.notWritten) steps were written.\(found) Nothing was undone and no step was repeated beyond its one retry. Refresh and plan again." + (outcome.message.map { " \($0)" } ?? ""),
        stepLines: lines, offersRefresh: true, offersPlanAgain: false)
    case let .other(name):
      return EditResult(
        kind: .unknown, title: "The device may have been \(done).",
        message: "The service gave an answer this app doesn't know (\(name)), so records may have been written. Refresh to see what is there.",
        stepLines: [], offersRefresh: true, offersPlanAgain: false)
    }
  }

  private static func result(of error: any Error) -> EditResult {
    guard AppApplyError.sentNothing(error) else {
      return EditResult(
        kind: .unknown, title: "Records may have been written.",
        message: "The answer was lost, so it isn't known what was written. Refresh to see what is there.",
        stepLines: [], offersRefresh: true, offersPlanAgain: false)
    }
    return EditResult(
      kind: .refused, title: "Nothing changed.", message: text(for: error) + " Nothing was written.", stepLines: [], offersRefresh: false,
      offersPlanAgain: true)
  }
}

/// The client's plan. The service and core have link plans of their own; the app means the client's.
public typealias DeviceLinkPlan = InsteonClient.DeviceLinkPlan
