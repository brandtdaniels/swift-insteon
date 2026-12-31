import Foundation
import InsteonClient
import InsteonDemo
import InsteonProtocol
import InsteonService
import Testing

@testable import InsteonAppUI

/// A network for the link screen's tests: plans and outcomes a test queues, and a record of every call.
private actor ScriptedLinks: DeviceLinking, DeviceCommanding, SceneManaging {
  private(set) var plans: [(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool)] = []
  private(set) var applies: [(planId: String, key: String?)] = []
  private(set) var calls: [String] = []
  private var planResults: [DeviceLinkPlan] = []
  private var applyResult: Result<DeviceLinkOutcome, any Error> = .failure(ServiceControlError.unknownPlan)

  func queue(_ plan: DeviceLinkPlan) { planResults.append(plan) }
  func setApply(_ result: Result<DeviceLinkOutcome, any Error>) { applyResult = result }

  func planLink(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool) async throws -> DeviceLinkPlan {
    plans.append((action, device, cascade))
    guard !planResults.isEmpty else { throw ServiceControlError.unknownDevice }
    return planResults.removeFirst()
  }

  func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String?) async throws -> DeviceLinkOutcome {
    applies.append((planId, idempotencyKey))
    return try applyResult.get()
  }

  func execute(_ command: ServiceCommand) async throws -> CommandReceipt {
    calls.append("execute")
    return CommandReceipt(address: command.address, outcome: .acknowledged, status: nil)
  }

  func scenes() async throws -> SceneList { throw ServiceControlError.databasesUnavailable }
  func refreshScenes() async throws -> SceneList { calls.append("refreshScenes"); return SceneFixtures.whole() }
  func runScene(_ number: Int, action: SceneAction, idempotencyKey: String?) async throws -> SceneRunReceipt { throw ServiceControlError.unknownScene }
  func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan {
    throw ServiceControlError.unknownScene
  }
  func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String?) async throws -> SceneMembershipOutcome {
    throw ServiceControlError.unknownScene
  }
}

/// The link screen's acceptance tests, through the calls the screen makes and without a view.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DeviceLinkScreenTests {

  private static let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  private static func plan(
    action: DeviceLinkPlan.Action = .remove, applicable: Bool = true, scenes: [DeviceLinkPlan.Scene] = [], refusals: [DeviceLinkPlan.Finding] = []
  ) -> DeviceLinkPlan {
    let record = DeviceLinkPlan.Record(role: .controller, group: 3, address: device, data: [0, 0, 0], memoryAddress: nil)
    return DeviceLinkPlan(
      action: action, device: device, id: "plan-1", expiresAt: .distantFuture, isApplicable: applicable, isEmpty: false,
      steps: [DeviceLinkPlan.Step(order: 1, kind: .removeModemRecord, target: .modem, effect: .delete, record: record, risks: [])],
      devices: [], linksInPlace: [], orphans: [], scenes: scenes, warnings: [], refusals: refusals,
      consent: applicable ? DeviceLinkConsent(writeLinkRecords: true, readFingerprint: "plan-1") : nil)
  }

  private static func outcome(_ result: DeviceLinkOutcome.Result) -> DeviceLinkOutcome {
    DeviceLinkOutcome(
      action: .remove, device: device, planId: "plan-1", result: result, isComplete: result == .applied, written: 1, notWritten: 0, steps: [],
      mismatches: [], isModemChecked: true, deviceChecks: [], interruption: nil, cacheReload: .reloaded, expectedUnreadable: [], persistence: nil, message: nil)
  }

  private func screen(_ network: ScriptedLinks, action: DeviceLinkAction = .remove) -> DeviceLinkScreen<ScriptedLinks> {
    DeviceLinkScreen(network: network, action: action, device: Self.device, reload: {})
  }

  @Test func planningNeedsAnAddressAndWritesNothing() async {
    let network = ScriptedLinks()
    let screen = DeviceLinkScreen(network: network, action: .add, device: nil, reload: {})

    screen.addressText = "not an address"
    #expect(!screen.canPlan)

    screen.addressText = "1A.2B.3C"
    await network.queue(Self.plan(action: .add))
    await screen.plan()

    #expect(screen.phase == .reviewing)
    #expect(await network.plans.map(\.device) == [Self.device])
    #expect(await network.applies.isEmpty)
    #expect(!screen.consentGiven && !screen.canConfirm)
  }

  @Test func nothingIsAppliedWithoutConsent() async {
    let network = ScriptedLinks()
    let screen = screen(network)
    await network.queue(Self.plan())
    await screen.plan()

    await screen.apply()

    #expect(await network.applies.isEmpty)
    #expect(screen.phase == .reviewing)
  }

  @Test func aRemovalOfADeviceInScenesOffersToTakeItOutAndPlansAgainOnlyWhenAsked() async {
    let network = ScriptedLinks()
    let screen = screen(network)
    let scene = DeviceLinkPlan.Scene(number: 3, role: .member, controlledBy: .modem, isRemoved: false)
    await network.queue(Self.plan(applicable: false, scenes: [scene], refusals: [DeviceLinkPlan.Finding(code: .deviceInScenes, device: Self.device, detail: nil)]))
    await screen.plan()

    #expect(screen.review?.offersCascade == true)
    #expect(screen.review?.canApply == false)
    #expect(screen.review?.scenes == ["Scene 3: the device is a member, controlled by the modem."])

    let removed = DeviceLinkPlan.Scene(number: 3, role: .member, controlledBy: .modem, isRemoved: true)
    await network.queue(Self.plan(scenes: [removed]))
    await screen.planWithScenes()

    #expect(await network.plans.map(\.cascade) == [false, true])
    #expect(screen.review?.scenes == ["Scene 3: the device is a member, controlled by the modem. It is taken out."])
    #expect(screen.review?.canApply == true)
  }

  @Test(arguments: [
    (DeviceLinkOutcome.Result.applied, EditResult.Kind.applied), (.appliedUnverified, .unverified), (.incomplete, .incomplete),
  ])
  func eachOutcomeIsSaidApart(_ result: DeviceLinkOutcome.Result, _ kind: EditResult.Kind) async {
    let network = ScriptedLinks()
    let screen = screen(network)
    await network.queue(Self.plan())
    await network.setApply(.success(Self.outcome(result)))
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.phase == .finished)
    #expect(screen.result?.kind == kind)
    #expect(await network.applies.map(\.planId) == ["plan-1"])
    #expect(await network.applies.first?.key != nil)
  }

  @Test func aLostAnswerSaysRecordsMayHaveBeenWrittenAndSendsNothingAgain() async {
    let network = ScriptedLinks()
    let screen = screen(network)
    await network.queue(Self.plan())
    await network.setApply(.failure(ConnectionError.outcomeUnknown(sent: true)))
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.result?.kind == .unknown)
    #expect(screen.result?.offersPlanAgain == false)
    #expect(await network.applies.count == 1)
  }

  @Test func aStalePlanWroteNothingAndCanBePlannedAgain() async {
    let network = ScriptedLinks()
    let screen = screen(network)
    await network.queue(Self.plan())
    await network.queue(Self.plan())
    await network.setApply(.failure(ServiceControlError.planStale))
    await screen.plan()
    screen.setConsent(true)
    await screen.apply()

    #expect(screen.result?.kind == .refused)
    #expect(screen.result?.offersPlanAgain == true)

    await screen.planAgain()

    #expect(screen.phase == .reviewing)
    #expect(!screen.consentGiven)
  }

  @Test func anApplyRefusedWithNothingWrittenCanBePlannedAgain() async {
    let network = ScriptedLinks()
    let screen = screen(network)
    await network.queue(Self.plan())
    await network.setApply(.failure(ServiceControlError.busy))
    await screen.plan()
    screen.setConsent(true)

    await screen.apply()

    #expect(screen.result?.kind == .refused)
    #expect(screen.result?.offersPlanAgain == true)
  }

  @Test func consentNamesOnlyWhatIsRemoved() async {
    let network = ScriptedLinks()
    let screen = screen(network)
    await network.queue(Self.plan())

    await screen.plan()

    #expect(screen.review?.consentText == "Remove 1 record in the modem. Nothing is undone if a write fails partway.")
    #expect(screen.review?.steps.map(\.text) == ["Delete the modem's record for 1A.2B.3C for group 3 as controller."])
  }

  @Test func anAdditionRefusedForAnUnheardDeviceSaysHowToGetItIn() async {
    let network = ScriptedLinks()
    let screen = screen(network, action: .add)
    await network.queue(Self.plan(action: .add, applicable: false, refusals: [DeviceLinkPlan.Finding(code: .notIdentified, device: Self.device, detail: nil)]))

    await screen.plan()

    #expect(screen.review?.warnings.map(\.text) == [DeviceLinkText.unknownDevice])
  }

  @Test func offersNoIdentificationForADeviceThatRefusesTheModem() async {
    let network = ScriptedLinks()
    let screen = screen(network, action: .add)
    await network.queue(Self.plan(action: .add, applicable: false, refusals: [
      DeviceLinkPlan.Finding(code: .notIdentified, device: Self.device, detail: nil),
      DeviceLinkPlan.Finding(code: .rejectsModem, device: Self.device, detail: nil)
    ]))

    await screen.plan()

    #expect(screen.review?.refusals.allSatisfy { $0.action == nil } == true)
  }

  @Test func theDemoNetworkPlansARemoval() async {
    let network = AppNetwork(.demo)
    let address = (try? await network.devices())?.first?.address
    let screen = DeviceLinkScreen(network: network, action: .remove, device: address, reload: {})

    await screen.plan()

    #expect(screen.phase == .reviewing)
    #expect(screen.notice == nil)
    #expect(screen.review != nil)
  }
}
