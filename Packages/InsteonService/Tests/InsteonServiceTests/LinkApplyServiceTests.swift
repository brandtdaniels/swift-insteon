import Foundation
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonLinking
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// Applying a link plan in the service: consent that names the plan, the admission gate, a re-read of the databases
/// from the hardware, a read of every slot before it is written, the cache and the `linkChanged` event afterward, and
/// a plan that is used once as soon as a step was tried. Every device and product is made up, and the modem is in memory.
@Suite(.timeLimit(.minutes(1)))
struct LinkApplyServiceTests {
  let modemAddress = InsteonAddress(0x11, 0x22, 0x33)
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let identity = ReportedIdentity(category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45)

  /// A made-up catalog: one dimmer whose links to a Hub are the modem controlling group 0 and responding to group 1.
  private static let catalog: DeviceCatalog = {
    let load = GroupType(
      name: "load",
      label: "Load",
      kind: .dimmer,
      linkData: GroupType.LinkData(responder: [
        LinkDataByte(position: 1, name: "onLevel", summary: "The on-level.", defaultValue: 0xFF),
        LinkDataByte(position: 2, name: "rampRate", summary: "The ramp rate.", defaultValue: 0x1C),
        LinkDataByte(position: 3, name: "button", summary: "The device's own group.", isPerGroup: true)
      ])
    )
    let profile = DeviceProfile(
      model: "9001",
      name: "Example Dimmer",
      identities: [DeviceIdentity(category: 0x01, subcategory: 0x7D)],
      engines: [DeviceEngine(engine: .i2cs, category: 0x01, subcategory: 0x7D)],
      commandSets: [CommandSetEntry(commandSet: "madeUpDimmer", category: 0x01, subcategory: 0x7D)],
      groups: [.init(number: 1, name: "Load", role: .both, type: "load")],
      lifecycle: DeviceLifecycle(fromHub: DeviceLifecycle.HubLinking(legs: [
        DeviceLifecycle.HubLinking.Leg(modemRole: .controller, modemGroup: 0x00, deviceGroup: 0x01),
        DeviceLifecycle.HubLinking.Leg(modemRole: .responder, modemGroup: 0x01, deviceGroup: 0x01)
      ]))
    )
    return DeviceCatalog(profiles: [profile], commandSets: [CommandSet(id: "madeUpDimmer", name: "Made-Up Dimmer", summary: "A made-up command set.", groupTypes: [load])])
  }()

  private func controller(_ group: UInt8, naming address: InsteonAddress, flags: UInt8 = 0xE2) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: flags), group: AllLinkGroupNumber(rawValue: group), address: address, data1: 0, data2: 0, data3: 0)
  }

  private func responder(_ group: UInt8, naming address: InsteonAddress, data: [UInt8] = [0xFF, 0x1C, 0x01], flags: UInt8 = 0xA2) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: flags), group: AllLinkGroupNumber(rawValue: group), address: address, data1: data[0], data2: data[1], data3: data[2])
  }

  /// A modem and a lamp, an i2CS device whose engine the modem is asked for, that hold a record of each other for group 3 only. The lamp holds a record of the modem, which an i2CS
  /// device needs to take a write, and its database has no free slot, so adding it moves the end first.
  private func modem() async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setEngine(.i2cs, of: lamp)
    await modem.setModemRecords([controller(3, naming: lamp)])
    await modem.setDatabase([0x0FFF: responder(3, naming: modemAddress, data: [0xFF, 0x1F, 0x01]), 0x0FF7: controller(1, naming: modemAddress)], of: lamp)
    return modem
  }

  /// A lamp linked as the catalog says, with a record of the modem for group 1 as well.
  private func linkedModem() async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setEngine(.i2cs, of: lamp)
    await modem.setModemRecords([controller(0, naming: lamp), responder(1, naming: lamp)])
    await modem.setDatabase([0x0FFF: responder(0, naming: modemAddress), 0x0FF7: controller(1, naming: modemAddress)], of: lamp)
    return modem
  }

  private func service(_ modem: any LinkingModem, clock: WallClock) -> InsteonService {
    let network = DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: identity])), now: { clock.now })
    return InsteonService(network: network, now: { clock.now })
  }

  private func add(_ device: InsteonAddress) -> LinkChange { LinkChange(action: .add, device: device, method: .database) }
  private func remove(_ device: InsteonAddress) -> LinkChange { LinkChange(action: .remove, device: device, method: .database) }

  private func consent(_ plan: LinkPlan) -> DatabaseLinkConsent {
    DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: plan.id ?? "")
  }

  /// A service that has read the databases, and a plan that adds the lamp (or `change`).
  private func planned(_ change: LinkChange? = nil, modem: (any LinkingModem)? = nil, clock: WallClock = WallClock("2026-11-30T10:00:00Z")) async throws -> (service: InsteonService, modem: InMemoryModem, plan: LinkPlan, clock: WallClock) {
    let memory = await self.modem()
    let service = service(modem ?? memory, clock: clock)
    _ = try await service.refreshScenes()
    let receipt = try await service.planLink(change ?? add(lamp))
    return (service, memory, receipt.plan, clock)
  }

  /// A three-byte address as the service prints one, which no description of why steps stopped carries.
  private static func hasAddress(_ text: String) -> Bool {
    text.range(of: #"[0-9A-Fa-f]{2}\.[0-9A-Fa-f]{2}\.[0-9A-Fa-f]{2}"#, options: .regularExpression) != nil
  }

  // MARK: Applying

  @Test func writesEachStepOfThePlanInOrderAndReadsBothDatabasesBack() async throws {
    let (service, modem, plan, _) = try await planned()
    #expect(plan.steps.map(\.kind) == [.markEndOfDatabase, .addDeviceRecord, .addModemRecord, .addModemRecord])

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .applied)
    #expect(application.isComplete)
    #expect(application.interruption == nil)
    #expect(application.result.steps.map(\.outcome) == [.written, .written, .written, .written])
    #expect(application.result.mismatches.isEmpty)
    #expect(application.result.isModemChecked)
    #expect(application.result.deviceCheck == .checked)
    #expect(await modem.record(of: lamp, at: 0x0FEF) == responder(0, naming: modemAddress))
    #expect(await modem.modemRecords.contains(controller(0, naming: lamp)))
    #expect(await modem.modemRecords.contains { !$0.flags.contains(.controller) && $0.group == 1 && $0.address == lamp })
    // The records of group 3 stay as they were.
    #expect(await modem.modemRecords.contains(controller(3, naming: lamp)))
    #expect(await modem.record(of: lamp, at: 0x0FFF) == responder(3, naming: modemAddress, data: [0xFF, 0x1F, 0x01]))
  }

  @Test func readsBothDatabasesFromTheDevicesBeforeItWritesAndSendsNoCommandToTheDevice() async throws {
    let (service, modem, plan, _) = try await planned()
    let lampReads = await modem.databaseReads[lamp] ?? 0
    let modemReads = await modem.modemDatabaseReads
    // Refreshing the databases asked the lamp for its engine, which is a command sent before the apply.
    let stepsBefore = await modem.linkingSteps.count

    _ = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(await modem.databaseReads[lamp] ?? 0 > lampReads)
    #expect(await modem.modemDatabaseReads > modemReads)
    #expect(Set(await modem.writes.map(\.device)) == [lamp])
    #expect(await modem.groupCommands.isEmpty)
    #expect(await modem.linkingSteps.count == stepsBefore)
  }

  @Test func comparesTheCacheToTheHardwareByTheLinkEachRecordHoldsNotByFlagBitsTheCacheCannotKnow() async throws {
    let memory = InMemoryModem()
    await memory.setEngine(.i2cs, of: lamp)
    // The records carry flag bits a copy of a database rebuilds differently: the product bit is clear on the devices.
    await memory.setModemRecords([controller(3, naming: lamp, flags: 0xC2)])
    await memory.setDatabase([0x0FFF: responder(3, naming: modemAddress, data: [0xFF, 0x1F, 0x01], flags: 0x82), 0x0FF7: controller(1, naming: modemAddress, flags: 0xC2)], of: lamp)
    let (service, _, plan, _) = try await planned(modem: memory)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .applied)
    #expect(application.result.mismatches.isEmpty)
  }

  @Test func readsTheDatabasesItChangedIntoTheCacheAtOnce() async throws {
    let (service, _, plan, _) = try await planned()
    #expect(await service.scenes().scenes.first { $0.number == 0 } == nil)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.isCacheReloaded)
    #expect(application.result.cacheReload?.isReloaded == true)
    // A plan from the cache says the lamp is linked as the catalog says.
    let again = try await service.planLink(add(lamp)).plan
    #expect(again.isEmpty)
    #expect(again.warnings.map(\.code) == [.alreadyLinked])
  }

  @Test func publishesALinkChangedEventThatSaysWhichDeviceAndHowManyStepsWereMade() async throws {
    let (service, _, plan, clock) = try await planned()
    let events = await service.events()

    _ = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    var reader = events.makeAsyncIterator()
    guard case let .linkChanged(changed)? = try await reader.next() else { Issue.record("expected a linkChanged event"); return }
    #expect(changed.device == lamp)
    #expect(changed.source == .api)
    #expect(changed.outcome == .applied)
    #expect(changed.stepsMade == 4)
    #expect(changed.stepsNotMade == 0)
    #expect(changed.firedAt == clock.now)
  }

  @Test func publishesNothingWhenNothingWasWritten() async throws {
    let (service, modem, plan, _) = try await planned()
    let events = await service.events()
    await modem.setModemRecords(await modem.modemRecords + [controller(9, naming: InsteonAddress(0x7A, 0x8B, 0x9C))])

    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    // The next thing published is the status read's completion, not a change.
    _ = try await service.execute(ServiceCommand(address: lamp, action: .status))
    var reader = events.makeAsyncIterator()
    guard case .commandCompleted? = try await reader.next() else { Issue.record("expected the command's event first"); return }
  }

  @Test func removesALinkWithTheModemsRecordsFirstAndTheDevicesLast() async throws {
    let memory = await linkedModem()
    let service = service(memory, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(remove(lamp)).plan
    #expect(plan.steps.map(\.kind) == [.removeModemRecord, .removeModemRecord, .removeDeviceRecord, .removeDeviceRecord])

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .applied)
    #expect(await memory.modemRecords.isEmpty)
  }

  // MARK: Consent and the plan's life

  @Test func writesNothingWithoutConsentThatAgrees() async throws {
    let (service, modem, plan, _) = try await planned()
    let id = plan.id ?? ""

    await #expect(throws: ServiceControlError.consentRequired) { try await service.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: id)) }
    await #expect(throws: ServiceControlError.consentRequired) { try await service.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: "")) }

    #expect(await modem.writes.isEmpty)
    #expect(await modem.modemRecords.count == 1)
  }

  @Test func writesNothingWhenTheConsentNamesAnotherPlanAndKeepsThePlanForTheRightConsent() async throws {
    let (service, modem, plan, _) = try await planned()
    let other = DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: "sha256:" + String(repeating: "0", count: 64))

    await #expect(throws: ServiceControlError.consentMismatch) { try await service.applyLink(planId: plan.id ?? "", consent: other) }

    #expect(await modem.writes.isEmpty)
    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).isComplete)
  }

  @Test func judgesConsentBeforeAnythingAboutThePlanSoAnExpiredOrUsedOrUnknownPlanIsNeverToldToARequestThatDidNotAgree() async throws {
    let (service, _, plan, clock) = try await planned()
    let id = plan.id ?? ""
    let unknown = "sha256:" + String(repeating: "c", count: 64)
    let refusals = [DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: id), DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: "")]

    // Used.
    _ = try await service.applyLink(planId: id, consent: consent(plan))
    for refusal in refusals {
      await #expect(throws: ServiceControlError.consentRequired) { try await service.applyLink(planId: id, consent: refusal) }
    }
    // Unknown.
    for refusal in refusals {
      await #expect(throws: ServiceControlError.consentRequired) { try await service.applyLink(planId: unknown, consent: refusal) }
    }
    // Expired.
    let (other, _, otherPlan, otherClock) = try await planned()
    otherClock.advance(by: 301)
    for refusal in [DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: otherPlan.id ?? ""), DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: "")] {
      await #expect(throws: ServiceControlError.consentRequired) { try await other.applyLink(planId: otherPlan.id ?? "", consent: refusal) }
    }
    _ = clock
  }

  @Test func judgesWhetherTheConsentNamesThePlanInTheRequestBeforeLookingAtThePlanOrTheModem() async throws {
    let (service, _, plan, clock) = try await planned()
    let id = plan.id ?? ""
    let other = DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: "sha256:" + String(repeating: "0", count: 64))
    let unknown = "sha256:" + String(repeating: "c", count: 64)

    // Another plan's fingerprint is a mismatch whether the plan is open, unknown or expired.
    await #expect(throws: ServiceControlError.consentMismatch) { try await service.applyLink(planId: id, consent: other) }
    await #expect(throws: ServiceControlError.consentMismatch) { try await service.applyLink(planId: unknown, consent: other) }
    clock.advance(by: 301)
    await #expect(throws: ServiceControlError.consentMismatch) { try await service.applyLink(planId: id, consent: other) }
    await #expect(throws: ServiceControlError.planExpired) { try await service.applyLink(planId: id, consent: consent(plan)) }
  }

  @Test func tellsARequestThatDidNotAgreeNothingAboutTheModemEither() async throws {
    let modem = await modem()
    let away = InsteonService(
      network: DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: identity]))),
      opener: AwayOpener()
    )
    let id = "sha256:" + String(repeating: "a", count: 64)

    await #expect(throws: ServiceControlError.consentRequired) { try await away.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: id)) }
    await #expect(throws: ServiceControlError.consentMismatch) { try await away.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: "sha256:" + String(repeating: "b", count: 64))) }
  }

  @Test func forgetsItsCopyOfTheDatabasesWhenAPlanGoesStaleSoThePlanIsNotMadeAgainFromThem() async throws {
    let (service, modem, plan, _) = try await planned()
    await modem.setModemRecords(await modem.modemRecords + [controller(9, naming: InsteonAddress(0x7A, 0x8B, 0x9C))])

    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    let again = try await service.planLink(add(lamp)).plan
    #expect(again.id != plan.id)
    #expect(!again.isApplicable)
  }

  @Test func saysWhyTheFinalReadFailedInTheMessageWithoutAnAddress() async throws {
    let (_, _, plan, _) = try await planned()
    var result = DatabaseLinkResult(plan: plan.databasePlan!, steps: plan.databasePlan!.steps.map { DatabaseLinkResult.StepResult(step: $0, outcome: .written) }, mismatches: [], deviceCheck: .checked, isModemChecked: false)
    result.readingFailure = "the connection to the modem closed"
    let application = LinkApplication(change: plan.change, planId: plan.id ?? "", result: result)

    #expect(application.outcome == .appliedUnverified)
    #expect(application.message?.contains("the connection to the modem closed") == true)
    #expect(!Self.hasAddress(application.message ?? ""))
  }

  @Test func saysTheReadNeverFinishedWhenAnApplyWasCanceledOrStoppedAfterEveryStepWasMade() async throws {
    let (_, _, plan, _) = try await planned()
    let core = try #require(plan.databasePlan)
    var result = DatabaseLinkResult(plan: core, steps: core.steps.map { DatabaseLinkResult.StepResult(step: $0, outcome: .written) }, mismatches: [], deviceCheck: .notRead, isModemChecked: false)
    result.readingFailure = "the connection to the modem closed"

    let canceled = LinkApplication(change: plan.change, planId: plan.id ?? "", result: result, interruption: .canceled).message ?? ""
    let failed = LinkApplication(change: plan.change, planId: plan.id ?? "", result: result, interruption: .failed("A slot that step 3 writes changed")).message ?? ""

    #expect(canceled.contains("the request was canceled before reading the databases again finished"))
    // A cancel is said once, not again as the reason a read failed, and the person is not told to check what a cancel left as if it were a read.
    #expect(!canceled.contains("(the request was canceled)"))
    #expect(!canceled.contains("(the connection to the modem closed)"))
    #expect(canceled.contains("not confirmed"))
    // The real cause of the stop is named, not the reason a later read failed.
    #expect(failed.contains("A slot that step 3 writes changed"))
    #expect(!failed.contains("(the connection to the modem closed)"))
    #expect(failed.contains("not confirmed"))
    #expect(!canceled.contains("0 records") && !failed.contains("0 records"))
  }

  @Test func callsAnApplyWhoseFinalReadOfTheModemFailedAppliedUnverifiedNotIncomplete() async throws {
    let (service, modem, plan, _) = try await planned()
    let reads = Counter()
    // The modem's database is read before the writes (first) and for the comparison afterward (second), which fails.
    await modem.setBeforeOperation { operation in
      if case .readModemDatabase = operation, await reads.next() == 2 { throw ModemError.connectionClosed }
    }

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .appliedUnverified)
    #expect(application.interruption == nil)
    #expect(application.result.steps.map(\.outcome) == [.written, .written, .written, .written])
    #expect(application.result.isModemChecked == false)
  }

  @Test func refusesAPlanItNeverMade() async throws {
    let (service, modem, plan, _) = try await planned()
    let unknown = "sha256:" + String(repeating: "b", count: 64)

    await #expect(throws: ServiceControlError.unknownPlan) { try await service.applyLink(planId: unknown, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: unknown)) }

    #expect(await modem.writes.isEmpty)
    _ = plan
  }

  @Test func refusesAPlanOlderThanFiveMinutesByTheInjectedClock() async throws {
    let (service, modem, plan, clock) = try await planned()
    clock.advance(by: 301)

    await #expect(throws: ServiceControlError.planExpired) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await modem.writes.isEmpty)
  }

  @Test func appliesAPlanOneSecondBeforeItExpires() async throws {
    let (service, _, plan, clock) = try await planned()
    clock.advance(by: 299)

    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).isComplete)
  }

  @Test func usesAPlanOnce() async throws {
    let (service, modem, plan, _) = try await planned()
    _ = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))
    let writes = await modem.writes.count

    await #expect(throws: ServiceControlError.planAlreadyApplied) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await modem.writes.count == writes)
  }

  @Test func spendsAPlanThatWroteSomethingAndFailedSoARetryNeverWritesTheSameStepsTwice() async throws {
    let (service, modem, plan, _) = try await planned()
    await modem.setForgetful(lamp)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))
    let writes = await modem.writes.count

    #expect(application.outcome == .incomplete)
    await #expect(throws: ServiceControlError.planAlreadyApplied) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
    #expect(await modem.writes.count == writes)
  }

  // MARK: A database that changed

  @Test func writesNothingWhenTheModemsDatabaseChangedSinceThePlanAndClosesThePlanAsStaleNotSpent() async throws {
    let (service, modem, plan, _) = try await planned()
    await modem.setModemRecords(await modem.modemRecords + [controller(9, naming: InsteonAddress(0x7A, 0x8B, 0x9C))])

    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await modem.writes.isEmpty)
    #expect(await modem.modemRecords.count == 2)
    // The plan wrote nothing and is stale for good: asking again says so, not that it was applied.
    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
  }

  @Test func writesNothingWhenTheDevicesDatabaseChangedSinceThePlanAndReadsItFromTheHardwareNotTheCache() async throws {
    let (service, modem, plan, _) = try await planned()
    // Someone links the lamp to another group at its SET button; the cache never saw it.
    await modem.setDatabase([0x0FFF: responder(3, naming: modemAddress, data: [0xFF, 0x1F, 0x01]), 0x0FF7: controller(1, naming: modemAddress), 0x0FEF: responder(8, naming: modemAddress)], of: lamp)

    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await modem.writes.isEmpty)
    #expect(await modem.record(of: lamp, at: 0x0FEF) == responder(8, naming: modemAddress))
    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
  }

  @Test func answersStaleWhenTheSlotBelowTheEndHoldsARecordNobodyReadAndNothingWasWritten() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    let theirs = responder(8, naming: modemAddress)
    // The slot below the end is written by someone else after the comparison read and before the step's own read of it.
    await damaging.setAfterRead { [lamp] read in
      if case .database(lamp) = read { await memory.setDatabase([0x0FFF: responder(3, naming: self.modemAddress, data: [0xFF, 0x1F, 0x01]), 0x0FF7: controller(1, naming: self.modemAddress), 0x0FE7: theirs], of: lamp) }
    }

    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await memory.writes.isEmpty)
    #expect(await memory.record(of: lamp, at: 0x0FE7) == theirs)
    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
  }

  @Test func refusesAPlanWhoseStepsDontFitTheirDatabasesBeforeAnythingIsSentAndLeavesItOpen() async throws {
    let (service, modem, plan, _) = try await planned()
    var changed = plan
    var core = try #require(plan.databasePlan)
    // A device's step with no slot of the device's database.
    core.steps[0].record.memoryAddress = nil
    changed.databasePlan = core
    await service.keepLinkPlan(changed, expiresAt: WallClock("2026-11-30T10:05:00Z").now)
    let reads = (await modem.modemDatabaseReads, await modem.databaseReads[lamp])

    await #expect(throws: ServiceControlError.planNotApplicable) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await modem.writes.isEmpty)
    #expect(await modem.modemDatabaseReads == reads.0)
    #expect(await modem.databaseReads[lamp] == reads.1)
    // Nothing was sent, so the plan is still held, and says the same again.
    await #expect(throws: ServiceControlError.planNotApplicable) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
  }

  // MARK: The admission gate

  @Test func refusesWhileAnotherOperationHoldsTheGateAndKeepsThePlan() async throws {
    let (service, modem, plan, _) = try await planned()
    let pause = Pause()
    await modem.setBeforeOperation { operation in
      if case .readModemDatabase = operation { await pause.wait() }
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { _ = try await service.refreshScenes() }
      await pause.waitUntilPaused()
      await #expect(throws: ServiceControlError.busy) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
      await pause.release()
      try await group.waitForAll()
    }
    await modem.setBeforeOperation(nil)
    #expect(await modem.writes.isEmpty)

    // Nothing was tried, so the plan is still open. The refresh read the same databases, so it applies.
    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).isComplete)
  }

  @Test func judgesConsentBeforeTheGateSoARequestThatNeverAgreedIsNotToldTheServiceIsBusy() async throws {
    let (service, modem, plan, _) = try await planned()
    let pause = Pause()
    await modem.setBeforeOperation { operation in
      if case .readModemDatabase = operation { await pause.wait() }
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { _ = try await service.refreshScenes() }
      await pause.waitUntilPaused()
      await #expect(throws: ServiceControlError.consentRequired) { try await service.applyLink(planId: plan.id ?? "", consent: DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: plan.id ?? "")) }
      await #expect(throws: ServiceControlError.busy) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
      await pause.release()
      try await group.waitForAll()
    }
  }

  @Test func holdsTheGateWhileItWritesSoNothingElseRunsBesideIt() async throws {
    let (service, modem, plan, _) = try await planned()
    let pause = Pause()
    let hasPaused = Flag()
    await modem.setBeforeOperation { operation in
      if case .extendedRequest = operation, await hasPaused.raise() { await pause.wait() }
    }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { _ = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
      await pause.waitUntilPaused()
      await #expect(throws: ServiceControlError.busy) { try await service.refreshScenes() }
      await #expect(throws: ServiceControlError.busy) { try await service.execute(ServiceCommand(address: lamp, action: .on)) }
      await #expect(throws: ServiceControlError.busy) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
      await pause.release()
      try await group.waitForAll()
    }
    // The gate is free again.
    _ = try await service.refreshScenes()
  }

  @Test func refusesBeforeAnythingIsSentWhileTheModemIsAway() async throws {
    let modem = await modem()
    let away = InsteonService(
      network: DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: identity]))),
      opener: AwayOpener()
    )
    let id = "sha256:" + String(repeating: "a", count: 64)

    await #expect(throws: ServiceControlError.modemUnavailable(.connecting)) { try await away.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: id)) }
    #expect(await modem.writes.isEmpty)
    #expect(await modem.modemDatabaseReads == 0)
  }

  // MARK: A failure before the first write

  @Test func writesNothingAndKeepsThePlanWhenTheDeviceDoesNotAnswerTheReadOfItsFirstSlot() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    let events = await service.events()
    await damaging.setFailingReads([ModemError.deviceTimedOut(lamp)], at: 0x0FE7, of: lamp)

    await #expect(throws: ModemError.deviceTimedOut(lamp)) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await memory.writes.isEmpty)
    // Nothing was written, so the plan is still open and the same consent applies it, and the only event is the change.
    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))
    #expect(application.isComplete)
    var reader = events.makeAsyncIterator()
    guard case let .linkChanged(changed)? = try await reader.next() else { Issue.record("expected one linkChanged event"); return }
    #expect(changed.outcome == .applied)
  }

  @Test func keepsThePlanWhenADeviceFailsTheReadOfItsDatabaseBeforeAnythingIsWrittenAndAnswersTheRetry() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    await damaging.setFailingDatabaseReads([ModemError.deviceTimedOut(lamp)], of: lamp)

    await #expect(throws: ModemError.deviceTimedOut(lamp)) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await memory.writes.isEmpty)
    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).isComplete)
  }

  @Test func writesNothingAndKeepsThePlanWhenTheModemFailsBeforeTheFirstStep() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    await damaging.setFailingReads([ModemError.connectionClosed], at: 0x0FE7, of: lamp)

    await #expect(throws: ModemError.connectionClosed) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await memory.writes.isEmpty)
    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).isComplete)
  }

  @Test func writesNothingAndKeepsThePlanWhenTheRequestIsCanceledBeforeTheFirstStep() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    let box = TaskBox()
    // Canceled once the lamp's database has been read for the comparison, before the first step.
    await damaging.setAfterRead { read in
      if case .database = read { await box.cancel() }
    }
    let running = Task { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
    await box.set(running)

    await #expect(throws: CancellationError.self) { try await running.value }
    await damaging.setAfterRead(nil)

    #expect(await memory.writes.isEmpty)
    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).isComplete)
  }

  // MARK: Three outcomes

  @Test func callsACompleteApplyApplied() async throws {
    let (service, _, plan, _) = try await planned()

    #expect(try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)).outcome == .applied)
  }

  @Test func callsAnApplyWhoseStepsWereAllMadeButWhoseFinalReadDidNotFinishUnverifiedAndNotIncomplete() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    let events = await service.events()
    // The lamp answers the read before the writes and not the final one.
    await damaging.setFailingDatabaseReads([nil, ModemError.deviceTimedOut(lamp)], of: lamp)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.result.steps.map(\.outcome) == [.written, .written, .written, .written])
    #expect(application.outcome == .appliedUnverified)
    #expect(!application.isComplete)
    #expect(application.message?.contains("not confirmed") == true)
    var reader = events.makeAsyncIterator()
    guard case let .linkChanged(changed)? = try await reader.next() else { Issue.record("expected a linkChanged event"); return }
    #expect(changed.outcome == .appliedUnverified)
    #expect(changed.stepsMade == 4)
  }

  @Test func callsAnApplyIncompleteWhenAStepWasNotMadeAndSaysWhatWasAndWasNotWritten() async throws {
    let (service, modem, plan, _) = try await planned()
    // The lamp acknowledges its writes and keeps none.
    await modem.setForgetful(lamp)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .incomplete)
    // Marking the end writes a record the slot already holds, so it reads back as written even from a device that keeps nothing.
    #expect(application.result.steps.map(\.outcome) == [.written, .notWritten, .notReached, .notReached])
    #expect(application.result.madeSteps.map(\.kind) == [.markEndOfDatabase])
    #expect(application.result.unmadeSteps.map(\.kind) == [.addDeviceRecord, .addModemRecord, .addModemRecord])
    #expect(await modem.modemRecords.contains(controller(0, naming: lamp)) == false)
  }

  // MARK: A failure after the first write

  @Test func saysHowManyStepsWereWrittenAndNeverThatNothingWasWhenASlotChangedMidRun() async throws {
    let (service, modem, plan, _) = try await planned()
    let theirs = responder(8, naming: modemAddress)
    let first = responder(3, naming: modemAddress, data: [0xFF, 0x1F, 0x01])
    let second = controller(1, naming: modemAddress)
    let flag = Flag()
    // While the new end is written, someone writes the slot of the old end, where the next step goes.
    await modem.setBeforeOperation { [lamp] operation in
      if case .extendedRequest = operation, await flag.raise() {
        await modem.setBeforeOperation(nil)
        await modem.setDatabase([0x0FFF: first, 0x0FF7: second, 0x0FEF: theirs], of: lamp)
      }
    }

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    guard case let .failed(detail)? = application.interruption else { Issue.record("expected a failed interruption, got \(String(describing: application.interruption))"); return }
    #expect(application.outcome == .incomplete)
    #expect(application.result.madeSteps.count == 1)
    #expect(detail.contains("after 1 of 4 steps were made"))
    #expect(detail.contains("step 2"))
    #expect(!detail.contains("Nothing was written"))
    #expect(!Self.hasAddress(detail))
    #expect(await modem.record(of: lamp, at: 0x0FEF) == theirs)
    // A step was made, so the plan is spent.
    await #expect(throws: ServiceControlError.planAlreadyApplied) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
  }

  @Test func describesAModemFailureByTheStepAndWithoutAnAddress() async throws {
    let (service, modem, plan, _) = try await planned()
    await modem.setBeforeOperation { operation in
      if case let .send(command) = operation, case .manageAllLinkRecord = command { throw ModemError.connectionClosed }
    }

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    guard case let .failed(detail)? = application.interruption else { Issue.record("expected a failed interruption"); return }
    #expect(detail.contains("Step 3 stopped after 2 of 4 steps were made because the connection to the modem closed"))
    #expect(!Self.hasAddress(detail))
    #expect(application.outcome == .incomplete)
  }

  @Test func readsTheDatabasesItChangedIntoTheCacheEvenWhenTheRequestIsCanceledBetweenSteps() async throws {
    let memory = await modem()
    let damaging = DamagingModem(memory)
    let service = service(damaging, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(add(lamp)).plan
    let box = TaskBox()
    let reads = Counter()
    // Canceled after the second read of a record: the first step read its slot and was read back, so the end is written.
    await damaging.setAfterRead { read in
      if case .record = read, await reads.next() == 2 { await box.cancel() }
    }
    let running = Task { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
    await box.set(running)

    let application = try await running.value
    await damaging.setAfterRead(nil)

    #expect(application.interruption == .canceled)
    #expect(application.result.steps.map(\.outcome).first == .written)
    #expect(application.result.steps.map(\.outcome).contains(.notReached))
    // A step was written, so the databases were read again to say what they hold, though the request was canceled.
    #expect(application.result.isModemChecked)
    #expect(application.isCacheReloaded)
    await #expect(throws: ServiceControlError.planAlreadyApplied) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
  }

  @Test func reportsThatTheCacheWasNotReloadedWhenTheModemFailsTheReadAfterTheWrites() async throws {
    let (service, modem, plan, _) = try await planned()
    let reads = Counter()
    // The modem's database is read before the writes, after them for the comparison, and then into the cache.
    await modem.setBeforeOperation { operation in
      if case .readModemDatabase = operation, await reads.next() == 3 { throw ModemError.connectionClosed }
    }

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.isComplete)
    #expect(application.isCacheReloaded == false)
  }

  @Test func removesTheModemsRecordsOfADeviceThatRejectsTheModemWithoutReadingTheDevice() async throws {
    let memory = await linkedModem()
    // The device dropped the modem: it rejects every request, and the modem still holds records of it.
    await memory.setUnlinked(lamp)
    let service = service(memory, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(remove(lamp)).plan
    #expect(plan.isApplicable)
    #expect(plan.steps.allSatisfy { $0.target == .modem })
    let deviceReads = await memory.databaseReads[lamp] ?? 0

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .applied)
    #expect(application.result.steps.map(\.outcome) == [.written, .written])
    #expect(await memory.modemRecords.isEmpty)
    // The plan wrote nothing to the device and had read nothing of it, so the apply asked it nothing before the steps.
    #expect(await memory.writes.isEmpty)
    #expect(await memory.databaseReads[lamp] ?? 0 >= deviceReads)
  }

  @Test func listsADeviceThatRejectsTheModemAfterItsLastRecordIsRemovedAsExpectedAndStillSaysTheCacheWasReloaded() async throws {
    let memory = await linkedModem()
    let service = service(memory, clock: WallClock("2026-11-30T10:00:00Z"))
    _ = try await service.refreshScenes()
    let plan = try await service.planLink(remove(lamp)).plan
    #expect(plan.steps.last?.risks.contains(.rejectsModemOnceUnlinked) == true)
    await memory.setUnlinked(lamp, afterWrites: 2)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.isComplete)
    #expect(application.isCacheReloaded)
    #expect(application.expectedUnreadable == [lamp])
  }
}

/// Counts calls, from 1.
private actor Counter {
  private var count = 0
  func next() -> Int {
    count += 1
    return count
  }
}

/// A flag that is raised once: the first caller gets `true`.
private actor Flag {
  private var raised = false
  func raise() -> Bool {
    defer { raised = true }
    return !raised
  }
}

/// Holds the task a hook cancels, since the task is made after the hook.
private actor TaskBox {
  private var task: Task<LinkApplication, any Error>?
  private var canceledEarly = false
  func set(_ task: Task<LinkApplication, any Error>) {
    self.task = task
    if canceledEarly { task.cancel() }
  }
  func cancel() {
    canceledEarly = true
    task?.cancel()
  }
}

/// An opener that is never asked, since the service in the test isn't run.
private struct AwayOpener: ServedNetworkOpening {
  func withServedNetwork(snapshot: NetworkSnapshot, onPollSucceeded: @escaping @Sendable () async -> Void, _ body: @escaping @Sendable (any ServedNetwork) async throws -> Void) async throws { throw ModemError.connectionClosed }
}
