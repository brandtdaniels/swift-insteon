import InsteonClient
import InsteonCore
import InsteonDemo
import InsteonLinking
import InsteonProtocol
import InsteonService
import Testing

private let modem = InsteonAddress(0x11, 0x22, 0x33)
private let keypad = InsteonAddress(0x4D, 0x5E, 0x6F)
private let unlistedSensor = InsteonAddress(0x0A, 0x0B, 0x0C)

/// A service that answers its scenes from values a test gives it and records what it was asked.
private actor FakeSceneService: SceneProviding {
  var listing: SceneListing
  var meanings: [InsteonAddress: LinkDataMeaning]
  var receipt: SceneReceipt
  var failure: ServiceControlError?
  var application: SceneMembershipApplication?
  var applyError: (any Error)?
  var holdsApply = false
  private var heldApply: CheckedContinuation<Void, Never>?
  private var heldWatcher: CheckedContinuation<Void, Never>?
  private var isHeld = false
  private(set) var applyCount = 0
  private(set) var calls: [String] = []
  private(set) var commands: [SceneCommand] = []

  init(listing: SceneListing, meanings: [InsteonAddress: LinkDataMeaning] = [:], receipt: SceneReceipt = SceneReceipt(scene: 3, action: .on, acknowledged: [], unacknowledged: [], isComplete: true, responderCount: 0), failure: ServiceControlError? = nil) {
    self.listing = listing
    self.meanings = meanings
    self.receipt = receipt
    self.failure = failure
  }

  func scenes() async -> SceneListing {
    calls.append("scenes")
    return listing
  }

  func unusedSceneNumber() async -> UInt8? { nil }
  func sceneDevices(_ number: UInt8) async -> SceneDevices { SceneDevices() }
  func refreshScenes(device: InsteonAddress?) async throws -> SceneListing {
    calls.append("refreshScenes")
    if let failure { throw failure }
    return listing
  }

  func runScene(_ command: SceneCommand) async throws -> SceneReceipt {
    calls.append("runScene")
    commands.append(command)
    if let failure { throw failure }
    return receipt
  }

  func planSceneMembership(_ change: SceneMembershipChange) async throws -> SceneMembershipPlanReceipt {
    calls.append("planSceneMembership")
    throw failure ?? ServiceControlError.unknownScene
  }

  func applySceneMembership(scene: UInt8, planId: String, consent: DatabaseLinkConsent) async throws -> SceneMembershipApplication {
    calls.append("applySceneMembership")
    applyCount += 1
    if holdsApply {
      isHeld = true
      heldWatcher?.resume()
      heldWatcher = nil
      await withCheckedContinuation { heldApply = $0 }
    }
    if let applyError { throw applyError }
    if let application { return application }
    throw failure ?? ServiceControlError.unknownPlan
  }

  func meaning(ofMemberData data: [UInt8], of device: InsteonAddress, group: UInt8) async -> LinkDataMeaning? { meanings[device] }

  func answer(with application: SceneMembershipApplication) { self.application = application }
  func failApply(with error: any Error) { applyError = error }
  func holdApply() { holdsApply = true }
  func waitUntilHeld() async { if !isHeld { await withCheckedContinuation { heldWatcher = $0 } } }
  func letGo() { holdsApply = false; heldApply?.resume(); heldApply = nil }
}

private let onLevel = LinkDataMeaning(bytes: [
  LinkDataField(position: 1, name: "onLevel", label: "On-level", value: 0xFF, valueName: "On", verification: "observed"),
  LinkDataField(position: 3, name: "group", value: 0x01, isPerGroup: true, verification: "inferred")
])

private let halfLink = AllLinkGroupReading.HalfLink(endpoint: .device(lampAddress), record: AllLinkRecord(flags: [.inUse], group: 4, address: modem, data1: 0xFF, data2: 0x1F, data3: 0x01))

private let listing = SceneListing(
  scenes: [
    SceneListing.Scene(number: 3, controller: .modem, members: [SceneListing.Member(address: lampAddress, data: [0xFF, 0x1F, 0x01]), SceneListing.Member(address: keypad, data: [0, 0, 0])], halfLinks: [halfLink]),
    SceneListing.Scene(number: 2, controller: .device(keypad), members: [])
  ],
  looseHalfLinks: [halfLink], unreadable: [unlistedSensor], unreadableReasons: [unlistedSensor: .noAnswer], unlisted: [keypad], isModemUnread: true)

@Suite("A service's scenes give the client's shapes", .timeLimit(.minutes(1)))
struct ServiceScenesTests {

  @Test func theListingMapsSceneBySceneWithTheMembersBytesNamedByTheCatalog() async throws {
    let scenes = ServiceScenes(FakeSceneService(listing: listing, meanings: [lampAddress: onLevel]))

    let list = try await scenes.scenes()

    #expect(list.scenes.map(\.number) == [3, 2])
    #expect(list.scenes.map(\.source) == [.modem, .device(keypad)])
    #expect(list.scenes.map(\.isWritable) == [true, false])
    let lamp = try #require(list.scenes.first?.members.first)
    #expect(lamp.address == lampAddress)
    #expect(lamp.data == [0xFF, 0x1F, 0x01])
    #expect(lamp.isDescribed)
    #expect(lamp.bytes == [
      SceneList.Byte(position: 1, name: "onLevel", label: "On-level", value: 0xFF, valueName: "On", isPerGroup: false, verification: .observed),
      SceneList.Byte(position: 3, name: "group", label: nil, value: 0x01, valueName: nil, isPerGroup: true, verification: .inferred)
    ])
  }

  @Test func aMemberTheCatalogDoesNotDescribeHasNoBytesAndIsListedOnce() async throws {
    let scenes = ServiceScenes(FakeSceneService(listing: listing, meanings: [lampAddress: onLevel]))

    let list = try await scenes.scenes()

    let member = try #require(list.scenes.first?.members.last)
    #expect(member.address == keypad && !member.isDescribed && member.bytes.isEmpty && member.data == [0, 0, 0])
    #expect(list.undescribedMembers == [keypad])
  }

  @Test func whatWasNotReadAndHalfLinksComeThroughSoTheListIsNotWhole() async throws {
    let list = try await ServiceScenes(FakeSceneService(listing: listing)).scenes()

    #expect(!list.isWhole)
    #expect(list.isModemUnread)
    #expect(list.unreadable == [SceneList.UnreadableDevice(address: unlistedSensor, reason: .noAnswer)])
    #expect(list.unlisted == [keypad])
    let expected = SceneList.HalfLink(endpoint: .device(lampAddress), group: 4, address: modem, role: .responder, data: [0xFF, 0x1F, 0x01])
    #expect(list.looseHalfLinks == [expected])
    #expect(list.scenes.first?.halfLinks == [expected])
  }

  @Test func everyReasonTheCoreHasMapsToTheSameNamedReason() async throws {
    let pairs: [(BackupUnreadableReason, SceneList.UnreadableReason)] = [
      (.noAnswer, .noAnswer), (.rejectedModem, .rejectedModem), (.damagedRecords, .damagedRecords), (.notCached, .notCached),
      (.unavailableFromSource, .unavailableFromSource), (.modemStoppedEchoing, .modemStoppedEchoing),
      (.hubStoppedAnswering, .hubStoppedAnswering), (.failed, .failed), (.incomplete, .incomplete)
    ]
    for (core, client) in pairs {
      let one = SceneListing(scenes: [], unreadable: [lampAddress], unreadableReasons: [lampAddress: core])

      let list = try await ServiceScenes(FakeSceneService(listing: one)).scenes()

      #expect(list.unreadable.map(\.reason) == [client], "\(core)")
    }
  }

  @Test func aWholeEmptyListingIsAWholeEmptyList() async throws {
    let list = try await ServiceScenes(FakeSceneService(listing: SceneListing(scenes: []))).scenes()

    #expect(list.scenes.isEmpty && list.isWhole && !list.isModemUnread)
  }

  @Test func aRefreshReadsTheHardwareAndMapsTheSameWay() async throws {
    let service = FakeSceneService(listing: listing)

    let list = try await ServiceScenes(service).refreshScenes()

    #expect(await service.calls == ["refreshScenes"])
    #expect(list.scenes.map(\.number) == [3, 2])
  }

  @Test func aRunSendsTheNumberAndActionOnceAndMapsTheReceipt() async throws {
    let receipt = SceneReceipt(scene: 3, action: .off, acknowledged: [lampAddress], unacknowledged: [keypad], isComplete: false, responderCount: 2, persistence: .failed)
    let service = FakeSceneService(listing: listing, receipt: receipt)

    let answer = try await ServiceScenes(service).runScene(3, action: .off, idempotencyKey: "ignored")

    #expect(await service.commands == [SceneCommand(number: 3, action: .off)])
    #expect(answer == SceneRunReceipt(scene: 3, action: .off, acknowledged: [lampAddress], unacknowledged: [keypad], isComplete: false, responderCount: 2, persistence: .failed))
  }

  @Test func aNumberThatIsNotAGroupIsInvalidSceneAndNothingIsSent() async throws {
    let service = FakeSceneService(listing: listing)

    for number in [0, -1, 255, 256, 1000] {
      await #expect(throws: ConnectionError.invalidScene, "\(number)") { _ = try await ServiceScenes(service).runScene(number, action: .on, idempotencyKey: nil) }
    }
    #expect(await service.calls.isEmpty)
  }

  @Test func theServicesRefusalsPassThroughAsTheirOwnErrors() async throws {
    let service = FakeSceneService(listing: listing, failure: .busy)

    await #expect(throws: ServiceControlError.busy) { _ = try await ServiceScenes(service).refreshScenes() }
    await #expect(throws: ServiceControlError.busy) { _ = try await ServiceScenes(service).runScene(3, action: .on, idempotencyKey: nil) }
  }

  @Test func aConnectionIsAlsoAScenesSourceSoAScreenTakesEither() {
    func accepts(_: some SceneManaging) {}

    accepts(ClientConnection(paths: []))
    accepts(ServiceScenes(FakeSceneService(listing: listing)))
  }
}

@Suite("A service's scenes plan and apply a membership in the client's shapes", .timeLimit(.minutes(1)))
struct ServiceScenesMembershipTests {
  private func readyScenes() async throws -> ServiceScenes<InsteonService> {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    return ServiceScenes(service)
  }

  @Test func aPlanMapsStepsDevicesAndTheConsentThatNamesIt() async throws {
    let scenes = try await readyScenes()

    let plan = try await scenes.planSceneMembership(scene: 20, add: [SceneMembershipAddition(device: DemoNetwork.outlet, onLevelPercent: 50)], remove: [])

    #expect(plan.scene == 20 && plan.isApplicable)
    #expect(plan.steps.map(\.kind).contains(.addDeviceRecord) && plan.steps.map(\.kind).contains(.addModemRecord))
    #expect(plan.steps.map(\.order) == Array(1...plan.steps.count))
    let written = try #require(plan.steps.first { $0.kind == .addDeviceRecord })
    #expect(written.target == .device(DemoNetwork.outlet) && written.effect == .write && written.record.role == .responder)
    #expect(written.record.data.first == 128)
    #expect(written.dataFields.map(\.name) == ["onLevel", "rampRate", "group"])
    #expect(written.dataFields.map(\.value) == [128, 28, 1])
    #expect(written.dataFields.map(\.isPerGroup) == [false, false, true])
    #expect(plan.steps.first { $0.kind == .addModemRecord }?.dataFields.isEmpty == true)
    #expect(plan.devices.map(\.address) == [DemoNetwork.outlet])
    #expect(plan.devices.first?.acceptsRemoteWrite == true)
    #expect(plan.consent == SceneMembershipConsent(writeLinkRecords: true, readFingerprint: plan.id))
  }

  @Test func aRefusalIsATypedFindingAndThePlanHasNoConsent() async throws {
    let plan = try await ServiceScenes(DemoNetwork.make()).planSceneMembership(scene: 20, add: [SceneMembershipAddition(device: DemoNetwork.outlet)], remove: [])

    #expect(!plan.isApplicable && plan.consent == nil)
    #expect(plan.refusals.map(\.code).contains(.databaseNotCached))
  }

  @Test func anAppliedPlanIsAnAppliedOutcomeAndTheScenesShowIt() async throws {
    let scenes = try await readyScenes()
    let plan = try await scenes.planSceneMembership(scene: 20, add: [], remove: [SceneMembershipRemoval(device: DemoNetwork.lamp)])

    let outcome = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: try #require(plan.consent), idempotencyKey: nil)

    #expect(outcome.result == .applied && outcome.isComplete && outcome.cacheReload == .reloaded)
    #expect(outcome.steps.allSatisfy { $0.outcome.isDone } && outcome.written == plan.steps.count)
    #expect(try await scenes.scenes().scenes.first { $0.number == 20 }?.members.map(\.address) == [DemoNetwork.ceiling])
  }

  @Test func consentThatDoesNotAgreeIsRefusedByTheService() async throws {
    let scenes = try await readyScenes()
    let plan = try await scenes.planSceneMembership(scene: 20, add: [], remove: [SceneMembershipRemoval(device: DemoNetwork.lamp)])

    await #expect(throws: ServiceControlError.consentRequired) {
      _ = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: SceneMembershipConsent(writeLinkRecords: false, readFingerprint: plan.id), idempotencyKey: nil)
    }
  }

  @Test func aNumberThatIsNotAGroupIsInvalidSceneAndAnUnknownPlanIsRefused() async throws {
    let scenes = try await readyScenes()
    let add = [SceneMembershipAddition(device: DemoNetwork.outlet)]

    for number in [0, 255, 300] {
      await #expect(throws: ConnectionError.invalidScene, "\(number)") { _ = try await scenes.planSceneMembership(scene: number, add: add, remove: []) }
    }
    await #expect(throws: ServiceControlError.unknownPlan) {
      _ = try await scenes.applySceneMembership(scene: 20, planId: "sha256:" + String(repeating: "0", count: 64), consent: SceneMembershipConsent(writeLinkRecords: true, readFingerprint: "sha256:" + String(repeating: "0", count: 64)), idempotencyKey: nil)
    }
  }

  @Test func aGroupOutsideOneThrough255IsInvalidMembership() async throws {
    let scenes = try await readyScenes()

    await #expect(throws: ConnectionError.invalidMembership) {
      _ = try await scenes.planSceneMembership(scene: 20, add: [SceneMembershipAddition(device: DemoNetwork.outlet, group: 0)], remove: [])
    }
  }

  @Test func anEmptyChangeAndAPlanIdThatIsNotAPlainTokenAreRefusedBeforeTheServiceIsAsked() async throws {
    let scenes = try await readyScenes()

    await #expect(throws: ConnectionError.invalidMembership) { _ = try await scenes.planSceneMembership(scene: 20, add: [], remove: []) }
    for id in ["", "a/b", "a?b", "..", "a b"] {
      await #expect(throws: ServiceControlError.unknownPlan, "\(id)") {
        _ = try await scenes.applySceneMembership(scene: 20, planId: id, consent: SceneMembershipConsent(writeLinkRecords: true, readFingerprint: "x"), idempotencyKey: nil)
      }
    }
  }

  @Test func planningTheSameChangeTwiceGivesTheSamePlanId() async throws {
    let scenes = try await readyScenes()
    let add = [SceneMembershipAddition(device: DemoNetwork.outlet, onLevelPercent: 50)]

    let first = try await scenes.planSceneMembership(scene: 20, add: add, remove: [])
    let second = try await scenes.planSceneMembership(scene: 20, add: add, remove: [])

    #expect(first.id == second.id)
  }

  @Test func aRepeatOfAnApplyWithTheSameKeyReplaysTheRecordedAnswerAndWritesNothingMore() async throws {
    let scenes = try await readyScenes()
    let plan = try await scenes.planSceneMembership(scene: 20, add: [], remove: [SceneMembershipRemoval(device: DemoNetwork.lamp)])
    let consent = try #require(plan.consent)

    let first = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: consent, idempotencyKey: "apply-1")
    let again = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: consent, idempotencyKey: "apply-1")

    #expect(first.result == .applied)
    #expect(again == first)
    #expect(try await scenes.scenes().scenes.first { $0.number == 20 }?.members.map(\.address) == [DemoNetwork.ceiling])
  }

  @Test func anotherKeyForTheSamePlanIsRefusedAsAlreadyAppliedAndTheSameKeyForAnotherPlanAsReused() async throws {
    let scenes = try await readyScenes()
    let plan = try await scenes.planSceneMembership(scene: 20, add: [], remove: [SceneMembershipRemoval(device: DemoNetwork.lamp)])
    let consent = try #require(plan.consent)
    _ = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: consent, idempotencyKey: "apply-1")

    await #expect(throws: ServiceControlError.planAlreadyApplied) { _ = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: consent, idempotencyKey: "apply-2") }
    await #expect(throws: ServiceControlError.planAlreadyApplied) { _ = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: consent, idempotencyKey: nil) }
    let other = "sha256:" + String(repeating: "1", count: 64)
    await #expect(throws: ConnectionError.idempotencyKeyReused) { _ = try await scenes.applySceneMembership(scene: 20, planId: other, consent: consent, idempotencyKey: "apply-1") }
  }

  @Test func aRefusalThatWroteNothingIsNotRecordedSoTheKeyCanBeUsedAgain() async throws {
    let scenes = try await readyScenes()
    let plan = try await scenes.planSceneMembership(scene: 20, add: [], remove: [SceneMembershipRemoval(device: DemoNetwork.lamp)])
    let consent = try #require(plan.consent)

    await #expect(throws: ServiceControlError.consentRequired) {
      _ = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: SceneMembershipConsent(writeLinkRecords: false, readFingerprint: plan.id), idempotencyKey: "apply-1")
    }
    let outcome = try await scenes.applySceneMembership(scene: 20, planId: plan.id, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .applied)
  }

  /// An application of the demo's plan whose steps ended as given, over a read that did or did not finish.
  private func application(_ outcomes: [DatabaseLinkStepOutcome], mismatches: Int = 0, finished: Bool = true) async throws -> SceneMembershipApplication {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    let change = try #require(SceneMembershipChange(scene: 20, additions: [], removals: [.init(device: DemoNetwork.lamp)]))
    let plan = try await service.planSceneMembership(change).plan
    let steps = zip(plan.steps, outcomes).map { SceneMembershipResult.StepResult(step: $0, outcome: $1) }
    let found = (0..<mismatches).map { _ in SceneMembershipResult.Mismatch(device: DemoNetwork.lamp, mismatch: DatabaseMismatch(isDevice: true, memoryAddress: 0x0FFF, expected: nil, found: nil)) }
    let result = SceneMembershipResult(plan: plan, steps: steps, mismatches: found, deviceChecks: [DemoNetwork.lamp: .checked], isModemChecked: finished)
    return SceneMembershipApplication(scene: 20, planId: plan.id, result: result)
  }

  private func outcome(_ application: SceneMembershipApplication) async throws -> SceneMembershipOutcome {
    let service = FakeSceneService(listing: listing)
    await service.answer(with: application)
    return try await ServiceScenes(service).applySceneMembership(scene: 20, planId: application.planId, consent: SceneMembershipConsent(writeLinkRecords: true, readFingerprint: application.planId), idempotencyKey: nil)
  }

  @Test func theInProcessMessagesAreTheWordsTheServicesJSONCarries() async throws {
    let applied = try await outcome(try await application([.written, .written]))
    #expect(applied.result == .applied && applied.message == nil)

    let unverified = try await outcome(try await application([.written, .written], finished: false))
    #expect(unverified.result == .appliedUnverified)
    #expect(unverified.message == "Every step was made, but reading the databases again did not finish, so what was written is not confirmed. Nothing says a record is wrong. Refresh the scenes and check them.")

    let partial = try await outcome(try await application([.written, .unanswered]))
    #expect(partial.result == .incomplete)
    #expect(partial.message == "1 of 2 steps were made and 1 were not (failed or not reached). `steps` says which, and `mismatches` says what was found. Nothing was undone and no step was repeated beyond its one retry. Refresh the scenes and plan again.")

    let mismatched = try await outcome(try await application([.written, .written], mismatches: 1))
    #expect(mismatched.message == "Every step was made, but reading the databases again found 1 record other than the steps should have left. `steps` says which, and `mismatches` says what was found. Nothing was undone and no step was repeated beyond its one retry. Refresh the scenes and plan again.")
  }

  private struct Lost: Error {}

  private func consent(_ application: SceneMembershipApplication) -> SceneMembershipConsent {
    SceneMembershipConsent(writeLinkRecords: true, readFingerprint: application.planId)
  }

  @Test func twoAppliesWithOneKeyAtTheSameTimeWriteOnceAndBothGetTheAnswer() async throws {
    let application = try await application([.written, .written])
    let service = FakeSceneService(listing: listing)
    await service.answer(with: application)
    await service.holdApply()
    let scenes = ServiceScenes(service)
    let consent = consent(application)

    async let first = scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent, idempotencyKey: "apply-1")
    await service.waitUntilHeld()
    async let second = scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent, idempotencyKey: "apply-1")
    for _ in 0..<50 { await Task.yield() }
    await service.letGo()

    let (one, two) = try await (first, second)
    #expect(one == two && one.result == .applied)
    #expect(await service.applyCount == 1)
  }

  @Test func anApplyThatFailsAfterItMayHaveWrittenIsRecordedAsUnknownAndARetryDoesNotApplyAgain() async throws {
    let application = try await application([.written, .written])
    let service = FakeSceneService(listing: listing)
    await service.failApply(with: Lost())
    let scenes = ServiceScenes(service)

    await #expect(throws: Lost.self) { _ = try await scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent(application), idempotencyKey: "apply-1") }
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent(application), idempotencyKey: "apply-1") }

    #expect(await service.applyCount == 1)
  }

  @Test func aCanceledApplyIsAlsoAnUnknownOutcomeForItsKey() async throws {
    let application = try await application([.written, .written])
    let service = FakeSceneService(listing: listing)
    await service.failApply(with: CancellationError())
    let scenes = ServiceScenes(service)

    await #expect(throws: CancellationError.self) { _ = try await scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent(application), idempotencyKey: "apply-1") }
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent(application), idempotencyKey: "apply-1") }
  }

  @Test func aTypedRefusalBeforeAnyWriteIsNotRecordedSoARetryAsksTheServiceAgain() async throws {
    let application = try await application([.written, .written])
    let service = FakeSceneService(listing: listing)
    await service.failApply(with: ServiceControlError.planStale)
    let scenes = ServiceScenes(service)

    for _ in 0..<2 {
      await #expect(throws: ServiceControlError.planStale) { _ = try await scenes.applySceneMembership(scene: 20, planId: application.planId, consent: consent(application), idempotencyKey: "apply-1") }
    }

    #expect(await service.applyCount == 2)
  }
}
