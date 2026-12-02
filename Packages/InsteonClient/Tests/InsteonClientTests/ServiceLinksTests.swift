@testable import InsteonClient
@testable import InsteonCore
import InsteonDemo
import InsteonLinking
import InsteonProtocol
import InsteonService
import Testing

/// A service that answers link calls from values a test gives it and records what it was asked.
private actor FakeLinkService: LinkManaging {
  var applyError: (any Error)?
  var application: LinkApplication?
  var holdsApply = false
  private var heldApply: CheckedContinuation<Void, Never>?
  private var heldWatcher: CheckedContinuation<Void, Never>?
  private var isHeld = false
  private(set) var applyCount = 0
  private(set) var changes: [LinkChange] = []

  func planLink(_ change: LinkChange) async throws -> LinkPlanReceipt {
    changes.append(change)
    throw ServiceControlError.databasesUnavailable
  }

  func applyLink(planId: String, consent: DatabaseLinkConsent) async throws -> LinkApplication {
    applyCount += 1
    if holdsApply {
      isHeld = true
      heldWatcher?.resume()
      heldWatcher = nil
      await withCheckedContinuation { heldApply = $0 }
    }
    if let applyError { throw applyError }
    if let application { return application }
    throw ServiceControlError.unknownPlan
  }

  func answer(with application: LinkApplication) { self.application = application }
  func failApply(with error: (any Error)?) { applyError = error }
  func holdApply() { holdsApply = true }
  func waitUntilHeld() async { if !isHeld { await withCheckedContinuation { heldWatcher = $0 } } }
  func letGo() { holdsApply = false; heldApply?.resume(); heldApply = nil }
}

private struct Lost: Error {}

/// The real service, whose answer is lost after it wrote: the apply is made, then the call fails as a lost one does.
private struct LosingLinks: LinkManaging {
  let service: InsteonService
  let loss: any Error

  func planLink(_ change: LinkChange) async throws -> LinkPlanReceipt { try await service.planLink(change) }

  func applyLink(planId: String, consent: DatabaseLinkConsent) async throws -> LinkApplication {
    _ = try await service.applyLink(planId: planId, consent: consent)
    throw loss
  }
}

@Suite("A service's linking gives the client's shapes", .timeLimit(.minutes(1)))
struct ServiceLinksTests {
  private func readyLinks() async throws -> (ServiceLinks<InsteonService>, InsteonService) {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    return (ServiceLinks(service), service)
  }

  @Test func aConnectionIsAlsoALinkingSourceSoAScreenTakesEither() {
    func accepts(_: some DeviceLinking) {}

    accepts(ClientConnection(paths: []))
    accepts(ServiceLinks(FakeLinkService()))
  }

  @Test func aRemovalPlanMapsStepsRisksAndTheConsentThatNamesIt() async throws {
    let (links, _) = try await readyLinks()

    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)

    #expect(plan.action == .remove && plan.device == DemoNetwork.lamp)
    #expect(plan.isApplicable && !plan.isEmpty)
    let id = try #require(plan.id)
    #expect(plan.consent == DeviceLinkConsent(writeLinkRecords: true, readFingerprint: id))
    #expect(plan.steps.map(\.order) == Array(1...plan.steps.count))
    #expect(plan.steps.allSatisfy { $0.effect == .delete })
    #expect(plan.steps.allSatisfy { $0.risks.contains(.removesLink) })
    #expect(plan.steps.map(\.kind).contains(.removeModemRecord) && plan.steps.map(\.kind).contains(.removeDeviceRecord))
    #expect(plan.steps.filter { $0.target == .modem }.allSatisfy { $0.record.memoryAddress == nil })
    #expect(plan.devices.map(\.address) == [DemoNetwork.lamp])
    #expect(plan.warnings.map(\.code).contains(.removesEveryLink))
  }

  @Test func anAdditionTheCatalogGivesNoLinksForIsARefusalWithNoIdAndNoConsent() async throws {
    let (links, _) = try await readyLinks()

    let plan = try await links.planLink(action: .add, device: DemoNetwork.lamp)

    #expect(plan.isEmpty && !plan.isApplicable)
    #expect(plan.id == nil && plan.consent == nil)
    #expect(plan.refusals.map(\.code) == [.noCatalogLinks])
    #expect(plan.refusals.first?.device == DemoNetwork.lamp)
  }

  @Test func aRefusalIsATypedFindingAndThePlanHasNoConsent() async throws {
    let plan = try await ServiceLinks(DemoNetwork.make()).planLink(action: .remove, device: DemoNetwork.lamp)

    #expect(!plan.isApplicable && plan.consent == nil)
    #expect(plan.refusals.contains { $0.code == .databaseNotCached })
  }

  @Test func aRemovalOfADeviceInScenesWithoutCascadeIsRefusedAndListsTheScenesByNumber() async throws {
    let (links, service) = try await readyLinks()

    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp)

    #expect(!plan.isApplicable && plan.id == nil && plan.consent == nil && plan.steps.isEmpty)
    #expect(plan.refusals.map(\.code) == [.deviceInScenes])
    #expect(plan.scenes == [
      DeviceLinkPlan.Scene(number: 20, role: .member, controlledBy: .modem, isRemoved: false),
      DeviceLinkPlan.Scene(number: 21, role: .member, controlledBy: .modem, isRemoved: false)
    ])
    let members = await service.scenes().scenes.flatMap(\.members).map(\.address)
    #expect(members.contains(DemoNetwork.lamp), "a plan writes nothing")
  }

  @Test func aCascadedRemovalIsApplicableMarksTheScenesRemovedAndWarns() async throws {
    let (links, _) = try await readyLinks()

    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)

    #expect(plan.isApplicable && plan.refusals.isEmpty)
    #expect(plan.scenes.map(\.number) == [20, 21])
    #expect(plan.scenes.allSatisfy { $0.isRemoved && $0.role == .member && $0.controlledBy == .modem })
    #expect(plan.warnings.map(\.code).contains(.removesFromScenes))
  }

  @Test func aCascadeOnAnAdditionIsInvalidAndNothingIsAskedOfTheService() async throws {
    let service = FakeLinkService()

    await #expect(throws: ConnectionError.invalidLinkRequest) { _ = try await ServiceLinks(service).planLink(action: .add, device: DemoNetwork.lamp, cascade: true) }
    #expect(await service.changes.isEmpty)
  }

  @Test func theCascadeTheCallerAsksForIsTheOneTheServiceIsAsked() async throws {
    let service = FakeLinkService()
    let links = ServiceLinks(service)

    _ = try? await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)
    _ = try? await links.planLink(action: .remove, device: DemoNetwork.lamp)
    _ = try? await links.planLink(action: .add, device: DemoNetwork.lamp)

    #expect(await service.changes.map(\.cascade) == [true, false, false])
  }

  @Test func theServicesRefusalPassesThroughAsItsOwnError() async throws {
    await #expect(throws: ServiceControlError.databasesUnavailable) { _ = try await ServiceLinks(FakeLinkService()).planLink(action: .add, device: DemoNetwork.lamp) }
  }

  @Test func anAppliedPlanIsAnAppliedOutcomeAndTheScenesShowIt() async throws {
    let (links, service) = try await readyLinks()
    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)
    let id = try #require(plan.id)

    let outcome = try await links.applyLink(planId: id, consent: try #require(plan.consent), idempotencyKey: nil)

    #expect(outcome.result == .applied && outcome.isComplete && outcome.cacheReload == .reloaded)
    #expect(outcome.action == .remove && outcome.device == DemoNetwork.lamp && outcome.planId == id)
    #expect(outcome.steps.allSatisfy { $0.outcome.isDone } && outcome.written == plan.steps.count && outcome.notWritten == 0)
    #expect(outcome.steps.map(\.kind) == plan.steps.map(\.kind))
    let members = await service.scenes().scenes.flatMap(\.members).map(\.address)
    #expect(!members.contains(DemoNetwork.lamp))
  }

  @Test func consentThatDoesNotAgreeIsRefusedByTheService() async throws {
    let (links, _) = try await readyLinks()
    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)
    let id = try #require(plan.id)

    await #expect(throws: ServiceControlError.consentRequired) {
      _ = try await links.applyLink(planId: id, consent: DeviceLinkConsent(writeLinkRecords: false, readFingerprint: id), idempotencyKey: nil)
    }
  }

  @Test func aPlanIdThatIsNotAPlainTokenAndAnUnknownPlanAreRefusedAsUnknown() async throws {
    let (links, _) = try await readyLinks()
    let other = "sha256:" + String(repeating: "1", count: 64)

    await #expect(throws: ServiceControlError.unknownPlan) { _ = try await links.applyLink(planId: "../x", consent: DeviceLinkConsent(writeLinkRecords: true, readFingerprint: other), idempotencyKey: nil) }
    await #expect(throws: ServiceControlError.unknownPlan) { _ = try await links.applyLink(planId: other, consent: DeviceLinkConsent(writeLinkRecords: true, readFingerprint: other), idempotencyKey: nil) }
  }

  @Test func aRepeatOfAnApplyWithTheSameKeyReplaysTheRecordedAnswerAndWritesNothingMore() async throws {
    let (links, _) = try await readyLinks()
    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)
    let id = try #require(plan.id)
    let consent = try #require(plan.consent)

    let first = try await links.applyLink(planId: id, consent: consent, idempotencyKey: "apply-1")
    let again = try await links.applyLink(planId: id, consent: consent, idempotencyKey: "apply-1")

    #expect(first.result == .applied)
    #expect(again == first)
  }

  @Test func anotherKeyForTheSamePlanIsRefusedAsAlreadyAppliedAndTheSameKeyForAnotherPlanAsReused() async throws {
    let (links, _) = try await readyLinks()
    let plan = try await links.planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)
    let id = try #require(plan.id)
    let consent = try #require(plan.consent)
    _ = try await links.applyLink(planId: id, consent: consent, idempotencyKey: "apply-1")

    await #expect(throws: ServiceControlError.planAlreadyApplied) { _ = try await links.applyLink(planId: id, consent: consent, idempotencyKey: "apply-2") }
    let other = "sha256:" + String(repeating: "1", count: 64)
    await #expect(throws: ConnectionError.idempotencyKeyReused) { _ = try await links.applyLink(planId: other, consent: consent, idempotencyKey: "apply-1") }
  }

  /// An application of the demo's removal whose steps ended as given, over a read that did or did not finish.
  private func application(_ outcomes: [DatabaseLinkStepOutcome], check: DatabaseLinkResult.DeviceCheck = .checked, mismatches: Int = 0, finished: Bool = true, interruption: LinkApplication.Interruption? = nil) async throws -> LinkApplication {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(LinkChange(action: .remove, device: DemoNetwork.lamp, method: .database, cascade: true)).plan
    let core = try #require(plan.databasePlan)
    let steps = zip(core.steps, outcomes).map { DatabaseLinkResult.StepResult(step: $0, outcome: $1) }
    let found = (0..<mismatches).map { _ in DatabaseMismatch(isDevice: true, memoryAddress: 0x0FFF, expected: nil, found: nil) }
    let result = DatabaseLinkResult(plan: core, steps: steps, mismatches: found, deviceCheck: check, isModemChecked: finished)
    return LinkApplication(change: plan.change, planId: plan.id ?? "", result: result, interruption: interruption, isCacheReloaded: false)
  }

  private func consent(_ application: LinkApplication) -> DeviceLinkConsent { DeviceLinkConsent(writeLinkRecords: true, readFingerprint: application.planId) }

  private func outcome(_ application: LinkApplication) async throws -> DeviceLinkOutcome {
    let service = FakeLinkService()
    await service.answer(with: application)
    return try await ServiceLinks(service).applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil)
  }

  @Test func eachOfTheThreeOutcomesAndWhatIsKnownOfAnIncompleteOneComeThrough() async throws {
    let count = try await application([]).result.plan.steps.count
    let allWritten = [DatabaseLinkStepOutcome](repeating: .written, count: count)

    let applied = try await outcome(try await application(allWritten))
    #expect(applied.result == .applied && applied.message == nil)

    let unverified = try await outcome(try await application(allWritten, check: .notRead, finished: false))
    #expect(unverified.result == .appliedUnverified && !unverified.isComplete)
    #expect(unverified.deviceChecks == [DeviceLinkOutcome.DeviceCheck(device: DemoNetwork.lamp, check: .notRead)])
    #expect(!unverified.isModemChecked)
    #expect(unverified.message?.contains("Refresh the databases and check them.") == true)

    let partial = try await outcome(try await application([.written] + [DatabaseLinkStepOutcome](repeating: .unanswered, count: count - 1), check: .unanswered, mismatches: 1, interruption: .failed("The modem stopped answering.")))
    #expect(partial.result == .incomplete && !partial.isComplete)
    #expect(partial.written == 1 && partial.notWritten == count - 1)
    #expect(partial.steps.map(\.outcome).first == .written && partial.steps.map(\.outcome).dropFirst().allSatisfy { $0 == .unanswered })
    #expect(partial.mismatches.count == 1 && partial.mismatches.first?.target == .device(DemoNetwork.lamp))
    #expect(partial.interruption == .failed("The modem stopped answering."))
    #expect(partial.cacheReload == .failed)
    #expect(partial.message?.isEmpty == false)
  }

  /// Waits, without a clock, until the adapter holds `count` applies that wait for the one running.
  private func waitForWaiters(_ count: Int, on links: ServiceLinks<FakeLinkService>) async {
    while await links.waitingApplies < count { await Task.yield() }
  }

  @Test func twoAppliesWithOneKeyAtTheSameTimeWriteOnceAndBothGetTheAnswer() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.answer(with: application)
    await service.holdApply()
    let links = ServiceLinks(service)
    let consent = consent(application)

    async let first = links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1")
    await service.waitUntilHeld()
    async let second = links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1")
    await waitForWaiters(1, on: links)
    await service.letGo()

    let (one, two) = try await (first, second)
    #expect(one == two)
    #expect(await service.applyCount == 1)
  }

  @Test func twoAppliesWithNoKeyAtTheSameTimeAreOneAttemptAndReachTheServiceOnce() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.answer(with: application)
    await service.holdApply()
    let links = ServiceLinks(service)
    let consent = consent(application)

    async let first = links.applyLink(planId: application.planId, consent: consent, idempotencyKey: nil)
    await service.waitUntilHeld()
    async let second = links.applyLink(planId: application.planId, consent: consent, idempotencyKey: nil)
    await waitForWaiters(1, on: links)
    await service.letGo()

    let (one, two) = try await (first, second)
    #expect(one == two)
    #expect(await service.applyCount == 1)
  }

  @Test func anApplyThatWasLostIsAskedAgainWithTheSameKeySoTheServiceReportsOrApplies() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.failApply(with: Lost())
    let links = ServiceLinks(service)

    for key in [nil, "apply-1"] as [String?] {
      await #expect(throws: Lost.self) { _ = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: key) }
    }
    await service.failApply(with: nil)
    await service.answer(with: application)
    let again = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: "apply-1")
    let viaNoKey = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil)

    #expect(again.result == .applied && viaNoKey.result == .applied)
    #expect(await service.applyCount == 4, "a lost apply is asked of the service again, which says whether it wrote")
  }

  @Test func anApplyCanceledBeforeItReachedTheServiceCanBeAppliedByTheNextAsk() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.failApply(with: CancellationError())
    let links = ServiceLinks(service)

    await #expect(throws: CancellationError.self) { _ = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil) }
    await service.failApply(with: nil)
    await service.answer(with: application)

    let outcome = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil)

    #expect(outcome.result == .applied)
  }

  @Test func anApplyWithNoKeyThatWasRefusedBeforeAnyWriteAsksTheServiceAgainAndAnAnsweredOneIsDone() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.failApply(with: ServiceControlError.busy)
    let links = ServiceLinks(service)

    for _ in 0..<2 {
      await #expect(throws: ServiceControlError.busy) { _ = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil) }
    }
    #expect(await service.applyCount == 2)

    await service.failApply(with: nil)
    await service.answer(with: application)
    _ = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil)
    _ = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: nil)
    #expect(await service.applyCount == 4, "an answered apply is settled, so the next ask is a new attempt")
  }

  @Test func aTypedRefusalBeforeAnyWriteIsNotRecordedSoARetryAsksTheServiceAgain() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.failApply(with: ServiceControlError.planStale)
    let links = ServiceLinks(service)

    for _ in 0..<2 {
      await #expect(throws: ServiceControlError.planStale) { _ = try await links.applyLink(planId: application.planId, consent: consent(application), idempotencyKey: "apply-1") }
    }

    #expect(await service.applyCount == 2)
  }

  // MARK: A lost apply against the real service

  @Test(arguments: [0, 1]) func aLostApplyAskedAgainIsRefusedByTheRealServiceAndNothingIsWrittenTwice(which: Int) async throws {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    let plan = try await ServiceLinks(service).planLink(action: .remove, device: DemoNetwork.lamp, cascade: true)
    let id = try #require(plan.id)
    let consent = try #require(plan.consent)
    let losing = ServiceLinks(LosingLinks(service: service, loss: which == 0 ? Lost() : CancellationError()))

    if which == 0 {
      await #expect(throws: Lost.self) { _ = try await losing.applyLink(planId: id, consent: consent, idempotencyKey: nil) }
    } else {
      await #expect(throws: CancellationError.self) { _ = try await losing.applyLink(planId: id, consent: consent, idempotencyKey: nil) }
    }
    let written = await service.scenes().scenes.flatMap(\.members).map(\.address)
    #expect(!written.contains(DemoNetwork.lamp), "the first apply wrote")

    for key in [nil, "apply-1"] as [String?] {
      await #expect(throws: ServiceControlError.planAlreadyApplied) { _ = try await losing.applyLink(planId: id, consent: consent, idempotencyKey: key) }
    }

    #expect(await service.scenes().scenes.flatMap(\.members).map(\.address) == written, "a repeat wrote nothing")
  }

  // MARK: What a waiter and a retry are told

  @Test func aWaiterOfAnApplyThatWasLostIsToldTheOutcomeIsUnknownAndItsRetryAsksTheServiceAgain() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.failApply(with: Lost())
    await service.holdApply()
    let links = ServiceLinks(service)
    let consent = consent(application)

    let first = Task { try await links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1") }
    await service.waitUntilHeld()
    let second = Task { try await links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1") }
    while await links.waitingApplies < 1 { await Task.yield() }
    await service.letGo()

    await #expect(throws: Lost.self) { _ = try await first.value }
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await second.value }
    #expect(await service.applyCount == 1)

    await service.failApply(with: ServiceControlError.planAlreadyApplied)
    await #expect(throws: ServiceControlError.planAlreadyApplied) { _ = try await links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1") }
    #expect(await service.applyCount == 2, "a retry asks the service again, which refuses")
  }

  @Test func aModemThatWentAwayIsLostInBothLayersSoAWaiterIsToldTheOutcomeIsUnknown() async throws {
    let application = try await application([.written, .written])
    let service = FakeLinkService()
    await service.failApply(with: ServiceControlError.modemUnavailable(.connecting))
    await service.holdApply()
    let links = ServiceLinks(service)
    let consent = consent(application)

    let first = Task { try await links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1") }
    await service.waitUntilHeld()
    let second = Task { try await links.applyLink(planId: application.planId, consent: consent, idempotencyKey: "apply-1") }
    while await links.waitingApplies < 1 { await Task.yield() }
    await service.letGo()

    await #expect(throws: ServiceControlError.modemUnavailable(.connecting)) { _ = try await first.value }
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await second.value }
  }
}
