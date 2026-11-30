import Foundation
import InsteonClient
import InsteonDemo
import InsteonService
import Testing

@testable import InsteonAppUI

/// The scene editor's acceptance tests, through the calls the editor makes and without a view.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SceneEditorScreenTests {

  private typealias Fixtures = EditorFixtures

  /// Counts what the editor asks the scenes list to do.
  private final class Hooks: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    /// What the refresh says when it fails, or `nil` when it works.
    var refreshFailure: String?
    func note(_ name: String) { lock.lock(); log.append(name); lock.unlock() }
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return log }
  }

  /// An editor over scene 3, whose members are the lamp and the ceiling light.
  private func editor(_ network: ScriptedEditorNetwork = ScriptedEditorNetwork(), unavailable: String? = nil) async -> (SceneEditorScreen<ScriptedEditorNetwork>, Hooks) {
    let hooks = Hooks()
    let screen = SceneEditorScreen(
      network: network, scene: 3, members: SceneFixtures.evening.members, unavailableReason: unavailable,
      reload: { hooks.note("reload") }, refresh: { hooks.note("refresh"); return hooks.refreshFailure })
    await screen.load()
    return (screen, hooks)
  }

  // MARK: Choosing

  @Test func loadingListsTheMembersAndOffersTheDevicesThatAreNotMembers() async {
    let (screen, _) = await editor()

    #expect(screen.phase == .editing)
    #expect(screen.members.map(\.id) == [Fixtures.lamp, Fixtures.ceiling])
    #expect(screen.candidates.map(\.id) == [Fixtures.keypad, Fixtures.outlet])
    #expect(screen.candidates.map(\.title) == ["7A.8B.9C", "Example Relay (7E.00.12)"])
    #expect(screen.members[0].title == "Example Dimmer (1A.2B.3C)")
    #expect(!screen.canPlan)
  }

  @Test func aDeviceListThatCannotBeReadSaysSoAndOffersNothing() async {
    let network = ScriptedEditorNetwork()
    let hooks = Hooks()
    let screen = SceneEditorScreen(network: FailingDevices(), scene: 3, members: [], unavailableReason: nil, reload: { hooks.note("reload") }, refresh: { nil })

    await screen.load()

    #expect(screen.candidates.isEmpty)
    #expect(screen.notice != nil)
    _ = network
  }

  @Test func addingADeviceStartsAtFullAndTheLevelIsHeldToZeroThroughOneHundredPercent() async {
    let (screen, _) = await editor()

    screen.add(Fixtures.outlet)
    #expect(screen.additions.map(\.id) == [Fixtures.outlet])
    #expect(screen.additions[0].onLevelPercent == 100)
    #expect(!screen.candidates.map(\.id).contains(Fixtures.outlet))
    #expect(screen.canPlan)

    screen.setLevel(of: Fixtures.outlet, percent: 140)
    #expect(screen.additions[0].onLevelPercent == 100)
    screen.setLevel(of: Fixtures.outlet, percent: -3)
    #expect(screen.additions[0].onLevelPercent == 0)
    screen.setLevel(of: Fixtures.outlet, percent: 40)
    #expect(screen.additions[0].onLevelPercent == 40)

    screen.dropAddition(Fixtures.outlet)
    #expect(screen.additions.isEmpty && screen.candidates.map(\.id).contains(Fixtures.outlet) && !screen.canPlan)
  }

  @Test func aMemberIsMarkedForRemovalAndUnmarked() async {
    let (screen, _) = await editor()

    screen.toggleRemoval(of: Fixtures.lamp)
    #expect(screen.members.first { $0.id == Fixtures.lamp }?.isRemoved == true)
    #expect(screen.canPlan)

    screen.toggleRemoval(of: Fixtures.lamp)
    #expect(screen.members.allSatisfy { !$0.isRemoved } && !screen.canPlan)
  }

  @Test func theChoicesCannotChangeWhileAPlanIsShownOrWritten() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.applied)))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    screen.setLevel(of: Fixtures.outlet, percent: 40)
    await screen.plan()

    screen.setLevel(of: Fixtures.outlet, percent: 90)
    screen.dropAddition(Fixtures.outlet)
    screen.add(Fixtures.keypad)
    screen.toggleRemoval(of: Fixtures.lamp)
    #expect(screen.additions.map(\.id) == [Fixtures.outlet] && screen.additions[0].onLevelPercent == 40)
    #expect(screen.members.allSatisfy { !$0.isRemoved })

    screen.setConsent(true)
    await screen.apply()
    screen.setLevel(of: Fixtures.outlet, percent: 90)
    screen.dropAddition(Fixtures.outlet)
    #expect(screen.additions.map(\.id) == [Fixtures.outlet] && screen.additions[0].onLevelPercent == 40)
  }

  // MARK: Planning

  @Test func planningAsksForTheAdditionsAsBytesAndTheRemovalsAndShowsTheReview() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    screen.setLevel(of: Fixtures.outlet, percent: 50)
    screen.toggleRemoval(of: Fixtures.lamp)

    await screen.plan()

    let asked = await network.plans
    #expect(asked.count == 1 && asked[0].scene == 3)
    #expect(asked[0].add == [SceneMembershipAddition(device: Fixtures.outlet, onLevelPercent: 50)])
    #expect(asked[0].add.first?.onLevel == 128)
    #expect(asked[0].remove == [SceneMembershipRemoval(device: Fixtures.lamp)])
    #expect(screen.phase == .reviewing)
    #expect(screen.review?.canApply == true)
  }

  @Test func eachStepIsSaidInPlainWordsWithWhatIsWrittenAndToWhichDevice() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)

    await screen.plan()

    let steps = try #require(screen.review?.steps)
    #expect(steps.map(\.text) == [
      "Write a record in Example Relay (7E.00.12) so it answers scene 3 with On-level 0x80, rampRate 0.5 s.",
      "Write a record in the modem so it controls Example Relay (7E.00.12) in scene 3.",
      "Delete the modem's record for Example Dimmer (1A.2B.3C) in scene 3.",
      "Clear the record in Example Dimmer (1A.2B.3C) for scene 3."
    ])
    #expect(steps[3].caution == "The device stops answering the modem after this, so the change can't be read back.")
    #expect(steps[0].caution == nil)
  }

  @Test func aWarningIsShownAsAWarningAndTheStepsStayApplicable() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)

    await screen.plan()

    let review = try #require(screen.review)
    #expect(review.warnings.map(\.text) == ["The Insteon device catalog says nothing about Data 3 of the device's responder record, so 0x00 is written for it. What the device keeps there is unverified."])
    #expect(review.refusals.isEmpty && review.canApply)
  }

  @Test func aStepWhoseBytesTheCatalogDoesNotNameShowsThemInHexUnderAPlainHeadingAndClaimsNoLayout() async throws {
    let plain = SceneMembershipPlan(
      scene: 3, id: Fixtures.id, expiresAt: Date(timeIntervalSince1970: 0), isApplicable: true, isEmpty: false,
      steps: [Fixtures.step(1, .addDeviceRecord, .device(Fixtures.outlet), record: Fixtures.record(.responder, Fixtures.modem, data: [0x12, 0x34, 0x56], slot: 0x0FEF))],
      devices: [], warnings: [SceneMembershipPlan.Finding(code: .unverifiedLinkData, device: Fixtures.outlet, detail: nil)], refusals: [],
      consent: SceneMembershipConsent(writeLinkRecords: true, readFingerprint: Fixtures.id))
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(plain))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)

    await screen.plan()

    let review = try #require(screen.review)
    #expect(review.steps[0].text == "Write a record in Example Relay (7E.00.12) so it answers scene 3. Settings bytes written: 0x12 0x34 0x56.")
    #expect(!review.steps[0].text.contains("%"))
    #expect(review.warnings[0].text == "The device catalog says nothing about some bytes of Example Relay (7E.00.12)'s record, and what the device keeps there is unverified.")
  }

  @Test func aRefusalIsSaidInWordsAndThePlanCannotBeApplied() async throws {
    let table: [(SceneMembershipPlan.Finding.Code, String)] = [
      (.databaseFull, "has no room"), (.unsupportedEngine, "can't take"), (.duplicateEntry, "twice"), (.addedAndRemoved, "both added and removed"),
      (.unknownGroup, "doesn't have"), (.unexpectedDatabaseLayout, "isn't laid out"), (.groupCannotRespond, "doesn't answer"), (.rejectsModem, "rejects"),
      (.notInCatalog, "doesn't describe"), (.undescribedLinkData, "doesn't say what"), (.damagedRecords, "damaged"), (.noEndOfDatabase, "end marker"),
      (.other("later"), "later")
    ]
    for (code, fragment) in table {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.refused(code, device: Fixtures.outlet)))
      let (screen, _) = await editor(network)
      screen.add(Fixtures.outlet)

      await screen.plan()

      let review = try #require(screen.review)
      #expect(!review.canApply, "\(code)")
      #expect(review.refusals.first?.text.contains(fragment) == true, "\(code): \(review.refusals.first?.text ?? "")")
      #expect(review.refusals.first?.action == nil)
    }
  }

  // MARK: Fixing a refusal

  @Test func aDeviceThatIsNotIdentifiedOffersIdentifyWhichSendsTheCommandAndPlansAgain() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.refused(.notIdentified, device: Fixtures.keypad)))
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.keypad)
    await screen.plan()
    let finding = try #require(screen.review?.refusals.first)
    #expect(finding.action == .identify(Fixtures.keypad))
    #expect(finding.text.contains("hasn't said what it is"))

    await screen.perform(try #require(finding.action))

    #expect(await network.commands == [ServiceCommand(address: Fixtures.keypad, action: .identify)])
    #expect(await network.plans.count == 2)
    #expect(screen.review?.canApply == true)
    #expect(!screen.consentGiven)
  }

  @Test func anIdentifyThatFailsSaysSoAndDoesNotPlanAgain() async throws {
    let network = ScriptedEditorNetwork()
    await network.setCommandFailure(ServiceControlError.busy)
    await network.queuePlan(.success(Fixtures.refused(.notIdentified, device: Fixtures.keypad)))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.keypad)
    await screen.plan()

    await screen.perform(.identify(Fixtures.keypad))

    #expect(await network.plans.count == 1)
    #expect(screen.notice == "The service is busy with another request. Try again.")
  }

  @Test func aDatabaseThatIsNotCachedOffersARefreshThatReadsTheNetworkAndPlansAgain() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.refused(.databaseNotCached, device: nil)))
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    let finding = try #require(screen.review?.refusals.first)
    #expect(finding.action == .refresh)

    await screen.perform(.refresh)

    #expect(hooks.calls == ["refresh"])
    #expect(await network.plans.count == 2)
    #expect(screen.review?.canApply == true)
  }

  // MARK: Consent

  @Test func consentIsNeverGivenByDefaultAndApplyingWithoutItSendsNothing() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()

    #expect(!screen.consentGiven)
    #expect(!screen.canConfirm)
    await screen.apply()

    #expect(await network.applies.isEmpty)
    #expect(screen.phase == .reviewing)
  }

  @Test func theConsentTextNamesWhatWillBeWrittenAndToWhom() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()

    let text = try #require(screen.review?.consentText)

    #expect(text == "Write 4 records: 2 in the modem and 2 in devices (Example Relay (7E.00.12), Example Dimmer (1A.2B.3C)). Nothing is undone if a write fails partway.")
  }

  @Test func theConsentTextReadsRightForAPlanOfOnlyModemStepsOrOnlyDeviceStepsOrNone() async throws {
    func review(_ steps: [SceneMembershipPlan.Step]) async -> (SceneEditorScreen<ScriptedEditorNetwork>, PlanReview?) {
      let plan = SceneMembershipPlan(
        scene: 3, id: Fixtures.id, expiresAt: Date(timeIntervalSince1970: 0), isApplicable: true, isEmpty: steps.isEmpty, steps: steps, devices: [],
        warnings: [], refusals: [], consent: SceneMembershipConsent(writeLinkRecords: true, readFingerprint: Fixtures.id))
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(plan))
      let (screen, _) = await editor(network)
      screen.add(Fixtures.outlet)
      await screen.plan()
      return (screen, screen.review)
    }
    let modemOnly = Array(Fixtures.applicable.steps[1...2])
    let oneDevice = [Fixtures.applicable.steps[0]]

    #expect(await review(modemOnly).1?.consentText == "Write 2 records in the modem. Nothing is undone if a write fails partway.")
    #expect(await review(oneDevice).1?.consentText == "Write 1 record in a device (Example Relay (7E.00.12)). Nothing is undone if a write fails partway.")

    let (screen, none) = await review([])
    #expect(none?.consentText == nil && none?.canApply == false)
    screen.setConsent(true)
    #expect(!screen.consentGiven && !screen.canConfirm)
    await screen.apply()
    #expect(screen.phase == .reviewing)
  }

  @Test func givingConsentSendsThePlansOwnConsentWithOneKeyAndNothingElse() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.applied)))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()

    screen.setConsent(true)
    #expect(screen.canConfirm)
    await screen.apply()

    let applies = await network.applies
    #expect(applies.count == 1)
    #expect(applies[0].planId == Fixtures.id)
    #expect(applies[0].consent == SceneMembershipConsent(writeLinkRecords: true, readFingerprint: Fixtures.id))
    #expect(applies[0].key?.isEmpty == false)
  }

  @Test func consentIsWithdrawnWhenAnotherPlanIsShown() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    await screen.plan()

    #expect(!screen.consentGiven)
  }

  @Test func aPlanThatCannotBeAppliedCannotBeConsentedTo() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.refused(.databaseFull, device: Fixtures.outlet)))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()

    screen.setConsent(true)

    #expect(!screen.consentGiven && !screen.canConfirm)
    await screen.apply()
    #expect(await network.applies.isEmpty)
  }

  @Test func goingBackToEditingKeepsTheChoicesAndDropsThePlan() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    screen.backToEditing()

    #expect(screen.phase == .editing && screen.review == nil && !screen.consentGiven)
    #expect(screen.additions.map(\.id) == [Fixtures.outlet])
  }

  // MARK: Results

  @Test func anAppliedPlanSaysSoAndReloadsTheScenes() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.applied)))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.phase == .finished)
    #expect(screen.result?.kind == .applied)
    #expect(screen.result?.title == "Scene 3 changed.")
    #expect(hooks.calls == ["reload"])
    #expect(screen.result?.offersRefresh == false)
  }

  @Test func anAppliedButUnverifiedPlanSaysTheRecordsWereWrittenAndAreNotConfirmed() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.appliedUnverified)))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.result?.kind == .unverified)
    #expect(screen.result?.title == "Scene 3 was changed, but the change isn't confirmed.")
    #expect(screen.result?.message.contains("Refresh the scenes to check") == true)
    #expect(screen.result?.offersRefresh == true)
    #expect(hooks.calls == ["reload"])
  }

  @Test func anIncompletePlanSaysExactlyWhichStepsWereWrittenAndOffersRefreshAndPlanAgain() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.incomplete, steps: [.written, .written, .unanswered, .notReached])))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    let result = try #require(screen.result)
    #expect(result.kind == .incomplete)
    #expect(result.title == "Scene 3 was only partly changed.")
    #expect(result.stepLines == [
      "Written: Write a record in Example Relay (7E.00.12) so it answers scene 3 with On-level 0x80, rampRate 0.5 s.",
      "Written: Write a record in the modem so it controls Example Relay (7E.00.12) in scene 3.",
      "No answer, so it isn't known whether it was written: Delete the modem's record for Example Dimmer (1A.2B.3C) in scene 3.",
      "Not written: Clear the record in Example Dimmer (1A.2B.3C) for scene 3."
    ])
    #expect(result.message.contains("2 of 4 steps were written"))
    #expect(result.offersRefresh)
    #expect(hooks.calls == ["reload"])
  }

  @Test func refreshingAfterAnIncompleteResultReadsTheNetworkAndReturnsToEditingFromAFreshState() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.incomplete, steps: [.written, .unanswered, .notReached, .notReached])))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()

    await screen.refreshAndEditAgain()

    #expect(hooks.calls == ["reload", "refresh"])
    #expect(screen.phase == .editing && screen.result == nil && screen.review == nil && !screen.consentGiven)
  }

  @Test func refreshingBeforeAnApplyHasEndedDoesNothing() async {
    let (screen, hooks) = await editor()

    await screen.refreshAndEditAgain()

    #expect(hooks.calls.isEmpty)
  }

  @Test func aRefreshThatFailsIsShownTheOldMembersAreMarkedStaleAndNoRefreshIsClaimed() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.incomplete, steps: [.written, .unanswered, .notReached, .notReached])))
    let (screen, hooks) = await editor(network)
    hooks.refreshFailure = "The service couldn't be reached."
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()

    await screen.refreshAndEditAgain()

    #expect(screen.phase == .editing)
    #expect(screen.membersAreStale)
    #expect(screen.notice == "The scenes couldn't be read again, so the members below may be out of date. The service couldn't be reached.")
    #expect(screen.members.map(\.id) == [Fixtures.lamp, Fixtures.ceiling])
    #expect(await network.calls.filter { $0 == "scenes" }.isEmpty)
  }

  @Test func aScenesReadThatFailsAfterTheRefreshAlsoLeavesTheMembersStale() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.incomplete, steps: [.written, .unanswered, .notReached, .notReached])))
    await network.setScenes(.failure(ServiceControlError.busy))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()

    await screen.refreshAndEditAgain()

    #expect(hooks.calls == ["reload", "refresh"])
    #expect(screen.membersAreStale)
    #expect(screen.notice == "The scenes couldn't be read again, so the members below may be out of date. The service is busy with another request. Try again.")
  }

  @Test func aRefreshThatWorksUpdatesTheMembersAndClearsTheStaleMark() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.incomplete, steps: [.written, .unanswered, .notReached, .notReached])))
    let changed = SceneList.Scene(number: 3, source: .modem, isWritable: true, members: [SceneFixtures.described], halfLinks: [])
    await network.setScenes(.success(SceneFixtures.whole([changed])))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()

    await screen.refreshAndEditAgain()

    #expect(!screen.membersAreStale && screen.notice == nil)
    #expect(screen.members.map(\.id) == [Fixtures.lamp])
    #expect(screen.phase == .editing)
  }

  @Test func aSceneWhoseLastMemberWasRemovedShowsNoMembersAfterTheRefreshAndStillTakesAdditions() async throws {
    let network = AppNetwork(.demo)
    _ = try await network.refreshScenes()
    let scene = try #require(try await network.scenes().scenes.first { $0.number == 20 })
    let screen = SceneEditorScreen(
      network: network, scene: 20, members: scene.members, unavailableReason: nil, reload: {},
      refresh: { do { _ = try await network.refreshScenes(); return nil } catch { return "failed" } })
    await screen.load()
    screen.toggleRemoval(of: DemoNetwork.lamp)
    screen.toggleRemoval(of: DemoNetwork.ceiling)
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()
    #expect(screen.result?.kind == .applied)

    await screen.refreshAndEditAgain()

    #expect(screen.members.isEmpty)
    #expect(screen.notice == nil && !screen.membersAreStale)
    #expect(screen.phase == .editing)
    screen.add(DemoNetwork.lamp)
    #expect(screen.additions.map(\.id) == [DemoNetwork.lamp])
  }

  @Test func aRefreshOfferedByAFindingThatFailsStaysOnTheReviewAndDoesNotPlanAgain() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.refused(.databaseNotCached, device: nil)))
    let (screen, hooks) = await editor(network)
    hooks.refreshFailure = "The service couldn't be reached."
    screen.add(Fixtures.outlet)
    await screen.plan()

    await screen.perform(.refresh)

    #expect(screen.phase == .reviewing)
    #expect(screen.notice == "The scenes couldn't be read again. The service couldn't be reached.")
    #expect(await network.plans.count == 1)
  }

  @Test func aCacheThatCouldNotBeReloadedIsMentionedAndOffersRefresh() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.applied, reload: .failed)))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.result?.kind == .applied)
    #expect(screen.result?.message.contains("scenes list may show the old records") == true)
    #expect(screen.result?.offersRefresh == true)
  }

  // MARK: Refusals and lost answers

  @Test func aRefusalBeforeAnythingWasWrittenSaysNothingWasWritten() async throws {
    let table: [(any Error, String)] = [
      (ServiceControlError.planStale, "A database differs from what the plan was made from. Refresh the scenes and plan again."),
      (ServiceControlError.planExpired, "That plan is gone. Plan again."),
      (ServiceControlError.busy, "The service is busy with another request. Try again."),
      (ServiceControlError.modemUnavailable(.hubUnreachable), "The service can't reach its modem right now.")
    ]
    for (error, words) in table {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.applicable))
      await network.setApply(.failure(error))
      let (screen, hooks) = await editor(network)
      screen.add(Fixtures.outlet)
      await screen.plan()
      screen.setConsent(true)

      await screen.apply()

      #expect(screen.result?.kind == .refused, "\(error)")
      #expect(screen.result?.message == words + " Nothing was written.", "\(error)")
      #expect(hooks.calls.isEmpty)
    }
  }

  @Test func aPlanThatIsGoneOrStaleOffersToPlanAgainKeepingTheChoices() async throws {
    let errors: [ServiceControlError] = [.planExpired, .unknownPlan, .planStale, .planAlreadyApplied]
    for error in errors {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.applicable))
      await network.queuePlan(.success(Fixtures.applicable))
      await network.setApply(.failure(error))
      let (screen, hooks) = await editor(network)
      screen.add(Fixtures.outlet)
      screen.setLevel(of: Fixtures.outlet, percent: 30)
      screen.toggleRemoval(of: Fixtures.lamp)
      await screen.plan()
      screen.setConsent(true)
      await screen.apply()
      #expect(screen.result?.offersPlanAgain == true, "\(error)")

      await screen.planAgain()

      let asked = await network.plans
      #expect(asked.count == 2, "\(error)")
      #expect(asked[1].add == asked[0].add && asked[1].remove == asked[0].remove, "\(error)")
      #expect(screen.phase == .reviewing && screen.result == nil && !screen.consentGiven, "\(error)")
      #expect(hooks.calls.isEmpty)
    }
  }

  @Test func otherRefusalsDoNotOfferToPlanAgain() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.failure(ServiceControlError.busy))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()

    #expect(screen.result?.offersPlanAgain == false)
    await screen.planAgain()
    #expect(await network.plans.count == 1)
  }

  @Test func eachRefusalOfAPlanBeforeAnythingIsWrittenHasItsOwnWordsAndSaysNothingWasWritten() async throws {
    let table: [(ServiceControlError, String)] = [
      (.unknownPlan, "That plan is gone. Plan again."), (.planExpired, "That plan is gone. Plan again."),
      (.planAlreadyApplied, "That plan was used. Plan again."), (.planNotApplicable, "That plan can't be applied."),
      (.planStale, "A database differs from what the plan was made from. Refresh the scenes and plan again."),
      (.consentRequired, "Writing records needs consent that names the plan."), (.consentMismatch, "Writing records needs consent that names the plan."),
      (.deviceNotAnswering, "A device didn't answer. Try again."), (.busy, "The service is busy with another request. Try again."),
      (.databasesUnavailable, "This network doesn't give out its ALL-Link databases."), (.modemUnavailable(.connecting), "The service can't reach its modem right now.")
    ]
    for (error, words) in table {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.applicable))
      await network.setApply(.failure(error))
      let (screen, hooks) = await editor(network)
      screen.add(Fixtures.outlet)
      await screen.plan()
      screen.setConsent(true)

      await screen.apply()

      #expect(screen.result?.kind == .refused, "\(error)")
      #expect(screen.result?.message == words + " Nothing was written.", "\(error)")
      #expect(hooks.calls.isEmpty, "\(error)")
    }
  }

  @Test func onlyAnErrorThatCarriesNoSentFlagOrSaysSentIsReadAsPossiblyWritten() async throws {
    let mayHaveWritten: [any Error] = [
      ConnectionError.interrupted(path: "lan"), ConnectionError.badResponse(path: "lan"), ConnectionError.outcomeUnknown(sent: true),
      ConnectionError.rejected(code: "modemRejected", sent: true), ConnectionError.noPathReached([]), ConnectionError.unsupported(paths: ["lan"]),
      ConnectionError.unauthorized(paths: ["lan"]), ConnectionError.forbidden(path: "lan"), ConnectionError.modemUnavailable(cause: nil), CancellationError()
    ]
    for error in mayHaveWritten {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.applicable))
      await network.setApply(.failure(error))
      let (screen, hooks) = await editor(network)
      screen.add(Fixtures.outlet)
      await screen.plan()
      screen.setConsent(true)

      await screen.apply()

      #expect(screen.result?.kind == .unknown, "\(error)")
      #expect(screen.result?.message.contains("may have been written") == true, "\(error)")
      #expect(screen.result?.offersRefresh == true && screen.result?.mayHaveWritten == true, "\(error)")
      #expect(hooks.calls == ["reload"], "\(error)")
    }
  }

  @Test func aRefusalThatCarriesSentFalseAndTheTypedPreWriteErrorsSayNothingWasWritten() async throws {
    let refusals: [any Error] = [
      ConnectionError.rejected(code: "modemRejected", sent: false), ConnectionError.outcomeUnknown(sent: false), ConnectionError.invalidScene,
      ConnectionError.invalidMembership, ConnectionError.invalidBody, ConnectionError.idempotencyKeyReused
    ]
    for error in refusals {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.applicable))
      await network.setApply(.failure(error))
      let (screen, hooks) = await editor(network)
      screen.add(Fixtures.outlet)
      await screen.plan()
      screen.setConsent(true)

      await screen.apply()

      #expect(screen.result?.kind == .refused, "\(error)")
      #expect(screen.result?.message.hasSuffix("Nothing was written.") == true, "\(error)")
      #expect(hooks.calls.isEmpty, "\(error)")
    }
  }

  @Test func anApplyWhoseAnswerWasLostMayHaveWrittenSoItOffersRefreshAndReloads() async throws {
    for error in [ConnectionError.interrupted(path: "lan"), .outcomeUnknown(sent: true), .badResponse(path: "lan")] {
      let network = ScriptedEditorNetwork()
      await network.queuePlan(.success(Fixtures.applicable))
      await network.setApply(.failure(error))
      let (screen, hooks) = await editor(network)
      screen.add(Fixtures.outlet)
      await screen.plan()
      screen.setConsent(true)

      await screen.apply()

      #expect(screen.result?.kind == .unknown, "\(error)")
      #expect(screen.result?.message.contains("may have been written") == true)
      #expect(screen.result?.offersRefresh == true)
      #expect(hooks.calls == ["reload"])
    }
  }

  @Test func anApplyKeepsRunningToItsResultWhenTheTaskThatAskedForItIsCanceled() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.success(Fixtures.outcome(.applied)))
    await network.holdNextApply()
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    let caller = Task { await screen.apply() }
    await network.waitForHeldApply()
    #expect(screen.phase == .applying && screen.blocksDismissal)
    caller.cancel()
    await network.releaseApply()
    await caller.value

    #expect(screen.phase == .finished)
    #expect(screen.result?.kind == .applied)
    #expect(hooks.calls == ["reload"])
    #expect(!screen.blocksDismissal)
  }

  @Test func anApplyThatIsCutShortSaysItsOutcomeIsUnknownAndReloadsTheList() async throws {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.success(Fixtures.applicable))
    await network.setApply(.failure(CancellationError()))
    let (screen, hooks) = await editor(network)
    screen.add(Fixtures.outlet)
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.result?.kind == .unknown)
    #expect(screen.result?.message == "The apply was stopped before it answered, so its outcome is unknown. Records may have been written. Refresh the scenes to see what is there.")
    #expect(hooks.calls == ["reload"])
  }

  @Test func theSheetCannotBeDismissedWhilePlanningOrApplyingOnly() async {
    let network = ScriptedEditorNetwork()
    let (screen, _) = await editor(network)
    #expect(!screen.blocksDismissal)
    #expect(SceneEditorScreen<ScriptedEditorNetwork>.Phase.planning.blocksDismissal)
    #expect(SceneEditorScreen<ScriptedEditorNetwork>.Phase.applying.blocksDismissal)
    #expect(!SceneEditorScreen<ScriptedEditorNetwork>.Phase.reviewing.blocksDismissal)
    #expect(!SceneEditorScreen<ScriptedEditorNetwork>.Phase.finished.blocksDismissal)
  }

  @Test func aPlanThatFailsKeepsTheChoicesAndSaysWhy() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.failure(ServiceControlError.unknownScene))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)

    await screen.plan()

    #expect(screen.phase == .editing)
    #expect(screen.notice == "The service holds no such scene.")
    #expect(screen.additions.map(\.id) == [Fixtures.outlet])
  }

  // MARK: Unavailable

  @Test func aNetworkThatGivesOutNoDatabasesShowsTheEditorAsUnavailableWithTheReasonAndSendsNothing() async {
    let network = ScriptedEditorNetwork()
    let (screen, _) = await editor(network, unavailable: "This network doesn't give out its ALL-Link databases.")

    #expect(screen.phase == .unavailable("This network doesn't give out its ALL-Link databases."))
    #expect(await network.calls.isEmpty)
    #expect(!screen.canPlan)
  }

  @Test func aPlanTheServiceRefusesForWantOfDatabasesMakesTheEditorUnavailable() async {
    let network = ScriptedEditorNetwork()
    await network.queuePlan(.failure(ServiceControlError.databasesUnavailable))
    let (screen, _) = await editor(network)
    screen.add(Fixtures.outlet)

    await screen.plan()

    #expect(screen.phase == .unavailable("This network doesn't give out its ALL-Link databases."))
  }

  // MARK: Over the demo network

  @Test func theDemoNetworkAddsADeviceToASceneAndTheScenesListShowsIt() async throws {
    let network = AppNetwork(.demo)
    _ = try await network.refreshScenes()
    let list = try await network.scenes()
    let scene = try #require(list.scenes.first { $0.number == 20 })
    let hooks = Hooks()
    let screen = SceneEditorScreen(network: network, scene: 20, members: scene.members, unavailableReason: nil, reload: { hooks.note("reload") }, refresh: { nil })
    await screen.load()

    screen.add(DemoNetwork.outlet)
    screen.setLevel(of: DemoNetwork.outlet, percent: 50)
    await screen.plan()
    #expect(screen.review?.canApply == true)
    screen.setConsent(true)
    await screen.apply()

    #expect(screen.result?.kind == .applied)
    #expect(hooks.calls == ["reload"])
    let members = try await network.scenes().scenes.first { $0.number == 20 }?.members
    #expect(members?.map(\.address).contains(DemoNetwork.outlet) == true)
    #expect(members?.first { $0.address == DemoNetwork.outlet }?.data.first == 128)
  }
}

/// A network whose device list can't be read.
private struct FailingDevices: SceneManaging, DeviceQuerying, DeviceCommanding {
  func devices() async throws -> [ServiceDevice] { throw ServiceControlError.busy }
  func execute(_ command: ServiceCommand) async throws -> CommandReceipt { throw ServiceControlError.busy }
  func scenes() async throws -> SceneList { throw ServiceControlError.busy }
  func refreshScenes() async throws -> SceneList { throw ServiceControlError.busy }
  func runScene(_ number: Int, action: SceneAction, idempotencyKey: String?) async throws -> SceneRunReceipt { throw ServiceControlError.busy }
  func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan { throw ServiceControlError.busy }
  func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String?) async throws -> SceneMembershipOutcome { throw ServiceControlError.busy }
}

/// What the scenes screen says about changing a scene's members.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SceneEditAvailabilityTests {
  @Test func aSceneTheModemStartsCanBeEditedEvenWhenEmpty() async {
    let screen = ScenesScreen(network: ScriptedScenes(listed: SceneFixtures.whole([SceneFixtures.evening, SceneFixtures.empty])))
    await screen.load()

    #expect(screen.rows.map(\.canEdit) == [true, true])
    #expect(screen.rows.allSatisfy { $0.editNote == nil })
  }

  @Test func aSceneADeviceStartsCannotBeEditedAndSaysWhy() async {
    let screen = ScenesScreen(network: ScriptedScenes(listed: SceneFixtures.whole([SceneFixtures.fromKeypad])))
    await screen.load()

    #expect(screen.rows[0].canEdit == false)
    #expect(screen.rows[0].editNote == "A device starts this scene, so its members can't be changed from here.")
  }

  @Test func aNetworkThatGivesOutNoDatabasesShowsEveryEditAsUnavailableWithTheReason() async {
    let list = SceneFixtures.partial(
      [SceneFixtures.evening], unreadable: [SceneList.UnreadableDevice(address: SceneFixtures.lamp, reason: .unavailableFromSource)], isModemUnread: true)
    let screen = ScenesScreen(network: ScriptedScenes(listed: list))
    await screen.load()

    #expect(screen.rows[0].canEdit == false)
    #expect(screen.rows[0].editNote == "This network doesn't give out its ALL-Link databases, so scenes can't be changed here.")
  }

  @Test func anEditorIsMadeOverTheRowsMembersAndOnlyForARowThatCanBeEdited() async {
    let screen = ScenesScreen(network: ScriptedEditorNetwork())
    await screen.load()
    let other = ScenesScreen(network: ScriptedEditorNetwork())

    let editor = screen.editor(for: screen.rows[0])

    #expect(editor?.members.map(\.id) == [SceneFixtures.lamp, SceneFixtures.ceiling])
    #expect(other.rows.isEmpty)
  }
}
