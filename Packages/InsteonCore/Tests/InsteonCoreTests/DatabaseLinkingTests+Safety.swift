import Foundation
import Testing
@testable import InsteonCore
import InsteonLinking
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import InsteonTestSupport

/// What applying a link plan does before the first write, between writes and after the last: the checks a client with
/// no terminal depends on, because it can't look at what happened.
extension DatabaseLinkingTests {

  /// A modem whose module holds one record of the modem, so its end is the next slot down and a link needs a new end below it.
  func fullModule() async -> InMemoryModem {

    let modem: InMemoryModem = await modem()

    await modem.setDatabase([0x0FFF: controller(0x01, naming: modemAddress)], of: device)

    return modem

  }

  /// The consent that names a plan, as a client with no terminal gives it.
  func consent(for plan: DatabaseLinkPlan) -> DatabaseLinkConsent {

    DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: plan.fingerprint)

  }

  // MARK: - Before consent is spent

  @Test func refusesAPlanWhoseStepsDontFitTheirDatabasesBeforeJudgingConsentOrSendingAnything() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let log: OperationLog = await OperationLog.logging(modem)

    // A device's step with no slot, and a modem's step with one.
    var deviceWithoutSlot: DatabaseLinkPlan = plan
    deviceWithoutSlot.steps[0].record.memoryAddress = nil

    var modemWithSlot: DatabaseLinkPlan = plan
    modemWithSlot.steps[1].record.memoryAddress = 0x0FEF

    for changed in [deviceWithoutSlot, modemWithSlot] {

      // The consent names the changed plan, and then names nothing: the layout is refused first either way.
      for consent in [DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: changed.fingerprint), DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: "")] {

        let error: DatabaseLinkRefusal? = await #expect(throws: DatabaseLinkRefusal.self) {

          try await linking.apply(changed, consent: consent)

        }

        #expect(error == .unexpectedDatabaseLayout(device))

      }

      let error: DatabaseLinkRefusal? = await #expect(throws: DatabaseLinkRefusal.self) {

        try await linking.apply(changed)

      }

      #expect(error == .unexpectedDatabaseLayout(device))

    }

    #expect(log.all.isEmpty)
    #expect(await modem.writes.isEmpty)

  }

  // MARK: - Records a copy of a database can't know

  @Test func comparesRecordsByTheLinkTheyHoldNotByFlagBitsACopyOfADatabaseCantKnow() async throws {

    let modem: InMemoryModem = await linked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    var plan: DatabaseLinkPlan = try await linking.planDatabaseUnlink(device)

    // The plan was made from a copy that rebuilt each record's flags: product bit 5 is clear in the copy and set on the devices.
    for index in plan.deviceRecords.indices where plan.deviceRecords[index].record.flags.contains(.inUse) {

      plan.deviceRecords[index].record.flags = AllLinkRecordFlags(rawValue: plan.deviceRecords[index].record.flags.rawValue & ~0x20)

    }

    for index in plan.allModemRecords.indices {

      plan.allModemRecords[index].flags = AllLinkRecordFlags(rawValue: plan.allModemRecords[index].flags.rawValue & ~0x20)

    }

    let result: DatabaseLinkResult = try await linking.apply(plan)

    #expect(result.steps.map { $0.outcome } == [.written, .written, .written, .written])
    #expect(result.mismatches.isEmpty)
    #expect(result.isComplete)

  }

  @Test func stillRefusesARecordThatHoldsAnotherLinkOrOtherDataBytes() async throws {

    let modem: InMemoryModem = await linked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseUnlink(device)

    // One data byte of a record the plan read differs.
    await modem.setDatabase([
      0x0FFF: controller(0x01, naming: modemAddress),
      0x0FF7: responder(0x00, naming: modemAddress, data: [0xFF, 0x1C, 0x02]),
      0x0FEF: responder(0x05, naming: DatabaseLinkingExample.stranger)
    ], of: device)

    let error: DatabaseLinkRefusal? = await #expect(throws: DatabaseLinkRefusal.self) {

      try await linking.apply(plan)

    }

    #expect(error == .changedSincePlanned(device))
    #expect(await modem.modemRecords.count == 3)

  }

  // MARK: - Every slot read again before it is written

  @Test func readsTheSlotBelowTheEndBeforeWritingANewEndThereAndStopsWhenItHoldsARecordInUse() async throws {

    let modem: InMemoryModem = await fullModule()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    #expect(plan.deviceSteps.map { $0.kind } == [.markEndOfDatabase, .addDeviceRecord])

    // Below the end the plan read, something else wrote a record in use. The database as far as the end is as planned.
    let theirs: AllLinkRecord = responder(0x05, naming: DatabaseLinkingExample.stranger)

    await modem.setDatabase([0x0FFF: controller(0x01, naming: modemAddress), 0x0FEF: theirs], of: device)

    let error: DatabaseLinkRefusal? = await #expect(throws: DatabaseLinkRefusal.self) {

      try await linking.apply(plan)

    }

    #expect(error == .changedSincePlanned(device))
    #expect(await modem.writes.isEmpty)
    #expect(await modem.modemRecords.isEmpty)
    #expect(await modem.record(of: device, at: 0x0FEF) == theirs)

  }

  @Test func readsTheSlotOfTheEndAStepRelyOnsAndSaysHowManyStepsWereMadeWhenItChanged() async throws {

    let modem: InMemoryModem = await fullModule()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let device: InsteonAddress = self.device
    let theirs: AllLinkRecord = responder(0x05, naming: DatabaseLinkingExample.stranger)
    let ctl: AllLinkRecord = controller(0x01, naming: modemAddress)

    #expect(plan.steps.map { $0.kind } == [.markEndOfDatabase, .addDeviceRecord, .addModemRecord, .addModemRecord])

    // While the new end is written, something else writes the slot of the old end, where the next step goes.
    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .extendedRequest = operation, await modem.writes.isEmpty {

        await modem.setDatabase([0x0FFF: ctl, 0x0FF7: theirs], of: device)

      }

    }

    let error: DatabaseLinkInterrupted? = await #expect(throws: DatabaseLinkInterrupted.self) {

      try await linking.apply(plan, consent: consent(for: plan))

    }

    #expect(error?.result.steps.map { $0.outcome } == [.written, .notReached, .notReached, .notReached])
    #expect(error?.cause as? DatabaseLinkSlotChanged == DatabaseLinkSlotChanged(device: device, made: 1, total: 4))
    #expect(await modem.record(of: device, at: 0x0FF7) == theirs)
    #expect(await modem.modemRecords.isEmpty)

    // The text says what was made and never that nothing was written.
    let text: String = error?.cause.localizedDescription ?? ""

    #expect(text.contains("after 1 of 4 steps were made"))
    #expect(!text.contains("Nothing was written"))
    #expect(error?.result.cacheReload?.isReloaded == true)

  }

  // MARK: - A failure before the first write

  @Test func throwsTheDevicesTimeoutPlainWhenItDoesntAnswerTheReadOfTheFirstSlotAndWritesNothing() async throws {

    let memory: InMemoryModem = await partlyLinked()
    let damaging: DamagingModem = DamagingModem(memory)
    let linking: DeviceLinkingCoordinator = DeviceNetwork(modem: damaging, catalog: DatabaseLinkingExample.catalog, clock: clock).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    await damaging.setFailingReads([ModemError.deviceTimedOut(device)], at: 0x0FF7, of: device)

    await #expect(throws: ModemError.deviceTimedOut(device)) {

      try await linking.apply(plan)

    }

    #expect(await memory.writes.isEmpty)
    #expect(await memory.modemRecords.isEmpty)

    // Nothing was tried, so the plan is as usable as it was.
    let result: DatabaseLinkResult = try await linking.apply(plan)

    #expect(result.isComplete)

  }

  @Test func throwsAModemErrorPlainWhenItFailsTheReadOfTheFirstSlot() async throws {

    let memory: InMemoryModem = await partlyLinked()
    let damaging: DamagingModem = DamagingModem(memory)
    let linking: DeviceLinkingCoordinator = DeviceNetwork(modem: damaging, catalog: DatabaseLinkingExample.catalog, clock: clock).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    await damaging.setFailingReads([ModemError.connectionClosed], at: 0x0FF7, of: device)

    await #expect(throws: ModemError.connectionClosed) {

      try await linking.apply(plan)

    }

    #expect(await memory.writes.isEmpty)
    #expect(await memory.modemRecords.isEmpty)

  }

  @Test func throwsCancellationPlainWhenTheRequestIsCanceledBeforeTheFirstStepAndWritesNothing() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    await modem.setHonorsCancellation(false)

    let applying = Task { () async throws -> DatabaseLinkResult in

      withUnsafeCurrentTask { (task: UnsafeCurrentTask?) -> Void in task?.cancel() }

      return try await linking.apply(plan)

    }
    let outcome: Result<DatabaseLinkResult, any Error> = await applying.result

    #expect(throws: CancellationError.self) { try outcome.get() }
    #expect(await modem.writes.isEmpty)
    #expect(await modem.modemRecords.isEmpty)

  }

  @Test func recordsAReadOfALaterSlotThatFailsAsTheCauseAndLeavesTheStepNotReached() async throws {

    let memory: InMemoryModem = await fullModule()
    let damaging: DamagingModem = DamagingModem(memory)
    let linking: DeviceLinkingCoordinator = DeviceNetwork(modem: damaging, catalog: DatabaseLinkingExample.catalog, clock: clock).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    // The new end is written; the read of the slot of the old end, where the next record goes, fails.
    await damaging.setFailingReads([ModemError.connectionClosed], at: 0x0FF7, of: device)

    let error: DatabaseLinkInterrupted? = await #expect(throws: DatabaseLinkInterrupted.self) {

      try await linking.apply(plan)

    }

    #expect(error?.result.steps.map { $0.outcome } == [.written, .notReached, .notReached, .notReached])
    #expect(error?.cause as? ModemError == .connectionClosed)
    #expect(await memory.writes.count == 1)

  }

  // MARK: - Reading again after the writes

  @Test func readsBothDatabasesAgainAfterACancelWhenAnythingWasWritten() async throws {

    let memory: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(memory).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let box: TaskBox = TaskBox()
    let first: Counter = Counter()

    // The modem carries out what it is asked even when canceled, so the first write is made and then the task is canceled.
    await memory.setHonorsCancellation(false)
    await memory.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .extendedRequest = operation, await first.next() == 1 {

        await box.cancel()

      }

    }

    let running = Task { () async throws -> DatabaseLinkResult in try await linking.apply(plan, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: plan.fingerprint)) }

    await box.set(running)

    let error: DatabaseLinkInterrupted? = await #expect(throws: DatabaseLinkInterrupted.self) {

      try await running.value

    }

    #expect(error?.cause is CancellationError)
    #expect(error?.result.steps.map { $0.outcome } == [.written, .notReached, .notReached])
    // A step was written, so the reading ran to its end though the request was canceled.
    #expect(error?.result.isModemChecked == true)
    #expect(error?.result.deviceCheck == .checked)
    #expect(error?.result.mismatches == [])
    #expect(error?.result.cacheReload?.isReloaded == true)

  }

  @Test func keepsWhatReadingAgainFoundWhenALaterReadFailsAndSaysTheWritesAreUnverified() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let reads: Counter = Counter()

    // The modem's records are read before the writes (first) and again after them (second), which fails; the reading of
    // the cache afterward goes through.
    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .readModemDatabase = operation, await reads.next() == 2 {

        throw ModemError.connectionClosed

      }

    }

    // Every step was made, so a read that fails afterward is not an interruption: the result says what was gathered.
    let result: DatabaseLinkResult = try await linking.apply(plan)

    #expect(result.steps.map { $0.outcome } == [.written, .written, .written])
    // The device's database was read and compared before the modem's read failed, and that is kept.
    #expect(result.deviceCheck == .checked)
    #expect(result.isModemChecked == false)
    #expect(result.mismatches == [])
    #expect(result.isComplete == false)
    #expect(result.isUnverified == true)
    // The result says why the reading did not finish.
    #expect(result.readingFailure == "the connection to the modem closed")

  }

  @Test func throwsCancellationWhenTheRequestIsCanceledDuringTheFinalReadEvenThoughEveryStepWasMade() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let reads: Counter = Counter()

    // The final reading of the modem's database fails with the cancellation the request was given.
    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .readModemDatabase = operation, await reads.next() == 2 {

        throw CancellationError()

      }

    }

    let error: DatabaseLinkInterrupted? = await #expect(throws: DatabaseLinkInterrupted.self) {

      try await linking.apply(plan)

    }

    #expect(error?.cause is CancellationError)
    #expect(error?.result.steps.map { $0.outcome } == [.written, .written, .written])
    #expect(error?.result.isModemChecked == false)

  }

  @Test func keepsARealFailureWhenTheRequestWasCanceledAfterItBecauseOnlyACancellationIsACancellation() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let reads: Counter = Counter()
    let box: TaskBox = TaskBox()

    // The final reading fails for a real reason, and the request is canceled as it does.
    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .readModemDatabase = operation, await reads.next() == 2 {

        await box.cancel()

        throw ModemError.connectionClosed

      }

    }

    let running = Task { () async throws -> DatabaseLinkResult in try await linking.apply(plan) }

    await box.set(running)

    let result: DatabaseLinkResult = try await running.value

    #expect(result.isUnverified)
    #expect(result.readingFailure == "the connection to the modem closed")

  }

  @Test func saysTheDeviceWasNotReadAgainWhenTheReadFailedForAReasonThatIsNotTheDevices() async throws {

    let memory: InMemoryModem = await partlyLinked()
    let damaging: DamagingModem = DamagingModem(memory)
    let linking: DeviceLinkingCoordinator = DeviceNetwork(modem: damaging, catalog: DatabaseLinkingExample.catalog, clock: clock).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    // The device's database is read before the steps, and the final read fails because the connection closed.
    await damaging.setFailingDatabaseReads([nil, ModemError.connectionClosed], of: device)

    let result: DatabaseLinkResult = try await linking.apply(plan)

    #expect(result.deviceCheck == .notRead)
    #expect(result.isUnverified)
    #expect(!result.isComplete)
    #expect(result.readingFailure == "the connection to the modem closed")

  }

  @Test func neverPutsTheTextOfAnErrorItDoesNotKnowInTheReadingFailure() async throws {

    struct Odd: Error, CustomStringConvertible { var description: String { "1A.2B.3C secret" } }

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let reads: Counter = Counter()

    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .readModemDatabase = operation, await reads.next() == 2 {

        throw Odd()

      }

    }

    let result: DatabaseLinkResult = try await linking.apply(plan)

    #expect(result.readingFailure == "an error this package doesn't describe")

  }

  @Test func forgetsTheModemsCopyTooWhenTheDevicesDatabaseDoesntReadWholeBeforeTheSteps() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let network: DeviceNetwork = network(modem)
    let linking: DeviceLinkingCoordinator = network.linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    _ = try await network.cache.modemRecords()

    // A record of the device's database arrives with a failed checksum, so the device's database can't be trusted.
    await modem.setDamaged(true, record: 0x0FFF, of: device)

    let error: DatabaseLinkRefusal? = await #expect(throws: DatabaseLinkRefusal.self) {

      try await linking.apply(plan)

    }

    guard case .damagedRecords? = error else {

      Issue.record("expected damagedRecords, got \(String(describing: error))")

      return

    }

    let reads: Int = await modem.modemDatabaseReads

    _ = try await network.cache.modemRecords()

    #expect(await modem.modemDatabaseReads == reads + 1)

  }

  @Test func stillThrowsTheCauseWhenAStepFailedAndTheReadingAfterwardFailedToo() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      if case .send = operation {

        throw ModemError.timedOut(.manageAllLinkRecord)

      }

      if case .readModemDatabase = operation, await modem.writes.count == 1 {

        throw ModemError.connectionClosed

      }

    }

    let error: DatabaseLinkInterrupted? = await #expect(throws: DatabaseLinkInterrupted.self) {

      try await linking.apply(plan)

    }

    #expect(error?.cause as? ModemError == .timedOut(.manageAllLinkRecord))
    #expect(error?.result.isUnverified == false)

  }

  @Test func forgetsOnlyTheModemsCopyWhenOnlyTheModemChangedSinceThePlan() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let network: DeviceNetwork = network(modem)
    let linking: DeviceLinkingCoordinator = network.linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    _ = try await network.allLinkDatabase(of: device)
    _ = try await network.cache.modemRecords()

    await modem.setModemRecords([controller(0x07, naming: DatabaseLinkingExample.lamp)])

    await #expect(throws: DatabaseLinkRefusal.self) {

      try await linking.apply(plan)

    }

    let afterDeviceReads: Int = await modem.databaseReads[device] ?? 0
    let afterModemReads: Int = await modem.modemDatabaseReads

    _ = try await network.allLinkDatabase(of: device)

    // The device's copy is kept: it was as the plan read it.
    #expect(await modem.databaseReads[device] == afterDeviceReads)

    _ = try await network.cache.modemRecords()

    // The modem's copy was forgotten, so the modem is read again.
    #expect(await modem.modemDatabaseReads == afterModemReads + 1)

  }

  @Test func forgetsOnlyTheDevicesCopyWhenOnlyTheDeviceChangedSinceThePlan() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let network: DeviceNetwork = network(modem)
    let linking: DeviceLinkingCoordinator = network.linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    _ = try await network.allLinkDatabase(of: device)
    _ = try await network.cache.modemRecords()

    await modem.setDatabase([0x0FFF: controller(0x01, naming: modemAddress)], of: device)

    await #expect(throws: DatabaseLinkRefusal.self) {

      try await linking.apply(plan)

    }

    let deviceReads: Int = await modem.databaseReads[device] ?? 0
    let modemReads: Int = await modem.modemDatabaseReads

    _ = try await network.cache.modemRecords()

    // The modem's copy is kept.
    #expect(await modem.modemDatabaseReads == modemReads)

    _ = try await network.allLinkDatabase(of: device)

    // The device's copy was forgotten.
    #expect(await modem.databaseReads[device] == deviceReads + 1)

  }

  // MARK: - Which devices changed, and the cache

  @Test func saysWhichDeviceChangedAndThatTheCacheWasReadAgain() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseLink(device)
    let result: DatabaseLinkResult = try await linking.apply(plan, consent: consent(for: plan))

    #expect(result.changedDevices == [device])
    #expect(result.cacheReload == DatabaseLinkCacheReload(isModemReloaded: true))
    #expect(result.cacheReload?.isReloaded == true)

  }

  @Test func readsNothingIntoTheCacheForAPlanThatWritesNothing() async throws {

    let modem: InMemoryModem = await partlyLinked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let first: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    _ = try await linking.apply(first)

    let second: DatabaseLinkPlan = try await linking.planDatabaseLink(device)

    #expect(second.isEmpty)

    let result: DatabaseLinkResult = try await linking.apply(second, consent: consent(for: second))

    #expect(result.isComplete)
    #expect(result.changedDevices.isEmpty)
    #expect(result.cacheReload == nil)

  }

  @Test func listsADeviceThatRejectsTheModemOnceItsLastRecordIsGoneAsExpectedUnreadable() async throws {

    let modem: InMemoryModem = await linked()
    let linking: DeviceLinkingCoordinator = network(modem).linking
    let plan: DatabaseLinkPlan = try await linking.planDatabaseUnlink(device)

    await modem.setUnlinked(device, afterWrites: 2)

    let result: DatabaseLinkResult = try await linking.apply(plan, consent: consent(for: plan))

    #expect(result.cacheReload?.expectedUnreadable == [device])
    #expect(result.cacheReload?.unreadDevices == [])
    #expect(result.cacheReload?.isReloaded == true)

  }

}

/// Counts the times a hook runs.
private actor Counter {

  private var count: Int = 0

  func next() -> Int {

    count += 1

    return count

  }

}

/// Holds the task a hook cancels, since the task is made after the hook.
private actor TaskBox {

  private var task: Task<DatabaseLinkResult, any Error>?

  private var canceledEarly: Bool = false

  func set(_ task: Task<DatabaseLinkResult, any Error>) {

    self.task = task

    if canceledEarly {

      task.cancel()

    }

  }

  func cancel() {

    canceledEarly = true
    task?.cancel()

  }

}
