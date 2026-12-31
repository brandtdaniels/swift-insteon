import Foundation
import Testing
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonLinking
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import InsteonTestSupport

/// Planning a device's link or unlink from the ALL-Link databases a service has cached, with the
/// same planner the command line's `link --database --dry-run` uses on databases read from the
/// devices.
@Suite(.timeLimit(.minutes(1)))
struct DatabaseLinkPlannerTests {

  let modemAddress = InsteonAddress(0x11, 0x22, 0x33)

  let device: InsteonAddress = DatabaseLinkingExample.module

  let clock: TestClock = TestClock()

  // MARK: - Records

  func controller(_ group: AllLinkGroupNumber, naming address: InsteonAddress, data: [UInt8] = [0x00, 0x00, 0x00]) -> AllLinkRecord {

    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xE2), group: group, address: address, data1: data[0], data2: data[1], data3: data[2])

  }

  func responder(_ group: AllLinkGroupNumber, naming address: InsteonAddress, data: [UInt8] = [0x00, 0x00, 0x00]) -> AllLinkRecord {

    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xA2), group: group, address: address, data1: data[0], data2: data[1], data3: data[2])

  }

  func deleted(_ record: AllLinkRecord) -> AllLinkRecord {

    var record: AllLinkRecord = record
    record.flags.remove(.inUse)

    return record

  }

  // MARK: - What a service caches

  /// The device's records as a cache holds them: from the highest address down, then the end, which sits one slot below the lowest.
  func cached(_ records: [UInt16: AllLinkRecord]) -> [BackupRecord] {

    let addresses: [UInt16] = records.keys.sorted(by: >)
    var held: [BackupRecord] = addresses.map { (address: UInt16) -> BackupRecord in

      let record: AllLinkRecord = records[address]!

      return BackupRecord(
        state: record.flags.contains(.inUse) ? .inUse : .free,
        role: record.flags.contains(.controller) ? .controller : .responder,
        group: record.group.rawValue,
        address: record.address,
        data: [record.data1, record.data2, record.data3],
        memoryAddress: address
      )

    }

    held.append(BackupRecord(state: .end, role: .responder, group: 0, address: InsteonAddress(0, 0, 0), data: [0, 0, 0], memoryAddress: (addresses.last ?? 0x1007) - 8))

    return held

  }

  func modemRecords(_ records: [AllLinkRecord]) -> [BackupRecord] {

    records.map { (record: AllLinkRecord) -> BackupRecord in

      BackupRecord(state: .inUse, role: record.flags.contains(.controller) ? .controller : .responder, group: record.group.rawValue, address: record.address, data: [record.data1, record.data2, record.data3])

    }

  }

  func backup(
    device records: [BackupRecord]?,
    modem modemHeld: [BackupRecord]? = [],
    engine: BackupEngine? = .i2cs,
    unreadable: BackupUnreadable? = nil
  ) -> NetworkBackup {

    let held: BackupDevice

    if let records {

      held = BackupDevice(address: device, engine: engine, allLinkDatabase: BackupDatabase(delta: 1, records: records))

    } else {

      held = BackupDevice(address: device, engine: engine, unreadable: unreadable ?? BackupUnreadable(reason: .notCached))

    }

    return NetworkBackup(
      createdAt: Date(timeIntervalSince1970: 1_800_000_000),
      source: .service,
      modem: modemHeld.map { (records: [BackupRecord]) -> BackupModem in BackupModem(address: modemAddress, allLinkDatabase: records) },
      devices: [held]
    )

  }

  func registered(_ identity: ReportedIdentity = DatabaseLinkingExample.moduleIdentity, catalog: DeviceCatalog = DatabaseLinkingExample.catalog) async -> RegisteredDevice? {

    await DeviceRegistry(catalog: catalog, snapshot: DeviceRegistrySnapshot(identities: [device: identity])).device(device)

  }

  /// The module, holding a controller record of the modem in group 1, a free slot below it, and a
  /// responder record of another of the modem's groups, without which an i2CS module rejects the modem.
  var partlyLinked: [UInt16: AllLinkRecord] {

    [
      0x0FFF: controller(0x01, naming: modemAddress),
      0x0FF7: deleted(responder(0x09, naming: DatabaseLinkingExample.lamp)),
      0x0FEF: responder(0x05, naming: modemAddress)
    ]

  }

  /// A device whose database holds a controller record of the modem in group 1 and a responder
  /// record of another of its groups, with the end below them.
  var barelyLinked: [UInt16: AllLinkRecord] {

    [0x0FFF: controller(0x01, naming: modemAddress), 0x0FF7: responder(0x05, naming: modemAddress)]

  }

  func plan(_ direction: DatabaseLinkDirection, _ backup: NetworkBackup, registered: RegisteredDevice?, modemLinkData: ModemLinkData? = nil) throws -> DatabaseLinkPlan {

    try DatabaseLinkPlanner.plan(direction, device: device, from: backup, registered: registered, modemLinkData: modemLinkData)

  }

  func refusal(_ backup: NetworkBackup, direction: DatabaseLinkDirection = .link, registered: RegisteredDevice?) -> DatabaseLinkRefusal? {

    do {

      _ = try plan(direction, backup, registered: registered)

      return nil

    } catch let refusal as DatabaseLinkRefusal {

      return refusal

    } catch {

      return nil

    }

  }

  // MARK: - The same plan as the one read from the devices

  @Test func linkPlanFromTheCacheIsTheCoordinatorsPlanFromTheSameDatabases() async throws {

    let modem: InMemoryModem = InMemoryModem()

    await modem.setEngine(.i2cs, of: device)
    await modem.setIdentity(SetButtonPressed(sender: device, role: .responder, category: 0x02, subcategory: 0x6F, firmwareVersion: 0x41))
    await modem.setDatabase(partlyLinked, of: device)

    let read: DatabaseLinkPlan = try await DeviceNetwork(modem: modem, catalog: DatabaseLinkingExample.catalog, clock: clock).linking.planDatabaseLink(device)
    let fromCache: DatabaseLinkPlan = try plan(.link, backup(device: cached(partlyLinked)), registered: await registered())

    #expect(fromCache.direction == .link)
    #expect(fromCache.modem == read.modem)
    #expect(fromCache.engine == .i2cs)
    #expect(fromCache.steps.map(\.kind) == [.addDeviceRecord, .addModemRecord, .addModemRecord])
    #expect(fromCache.steps.map(\.kind) == read.steps.map(\.kind))
    #expect(fromCache.steps.map(\.written) == read.steps.map(\.written))
    #expect(fromCache.steps.map { $0.record.memoryAddress } == read.steps.map { $0.record.memoryAddress })
    #expect(fromCache.linksInPlace == read.linksInPlace)

  }

  @Test func unlinkPlanFromTheCacheIsTheCoordinatorsPlanFromTheSameDatabases() async throws {

    let records: [UInt16: AllLinkRecord] = [
      0x0FFF: responder(0x00, naming: modemAddress, data: [0xFF, 0x1C, 0x01]),
      0x0FF7: controller(0x01, naming: modemAddress),
      0x0FEF: responder(0x77, naming: InsteonAddress(0x99, 0x88, 0x77))
    ]
    let modemHeld: [AllLinkRecord] = [controller(0x00, naming: device), responder(0x01, naming: device), controller(0x05, naming: DatabaseLinkingExample.lamp)]
    let modem: InMemoryModem = InMemoryModem()

    await modem.setEngine(.i2cs, of: device)
    await modem.setIdentity(SetButtonPressed(sender: device, role: .responder, category: 0x02, subcategory: 0x6F, firmwareVersion: 0x41))
    await modem.setDatabase(records, of: device)
    await modem.setModemRecords(modemHeld)

    let read: DatabaseLinkPlan = try await DeviceNetwork(modem: modem, catalog: DatabaseLinkingExample.catalog, clock: clock).linking.planDatabaseUnlink(device)
    let fromCache: DatabaseLinkPlan = try plan(.unlink, backup(device: cached(records), modem: modemRecords(modemHeld)), registered: await registered())

    #expect(fromCache.direction == .unlink)
    #expect(fromCache.steps.map(\.kind) == [.removeModemRecord, .removeModemRecord, .removeDeviceRecord, .removeDeviceRecord])
    #expect(fromCache.deviceSteps.map(\.record.memoryAddress) == [0x0FF7, 0x0FFF])
    #expect(fromCache.steps.map(\.kind) == read.steps.map(\.kind))
    #expect(fromCache.steps.map(\.written) == read.steps.map(\.written))
    #expect(fromCache.orphans == read.orphans)
    #expect(fromCache.orphans.count == 1)
    #expect(fromCache.rejectsModemOnceUnlinked)

  }

  @Test func theSameCacheGivesTheSameFingerprintAndAnotherRecordGivesAnother() async throws {

    let first: DatabaseLinkPlan = try plan(.link, backup(device: cached(partlyLinked)), registered: await registered())
    let again: DatabaseLinkPlan = try plan(.link, backup(device: cached(partlyLinked)), registered: await registered())
    var changed: [UInt16: AllLinkRecord] = partlyLinked
    changed[0x0FF7] = deleted(responder(0x0A, naming: DatabaseLinkingExample.lamp))
    let other: DatabaseLinkPlan = try plan(.link, backup(device: cached(changed)), registered: await registered())

    #expect(first.fingerprint == again.fingerprint)
    #expect(first.fingerprint != other.fingerprint)
    #expect(first.fingerprint.hasPrefix("sha256:"))

  }

  @Test func plansNothingForALinkAlreadyInPlace() async throws {

    let records: [UInt16: AllLinkRecord] = [
      0x0FFF: controller(0x01, naming: modemAddress),
      0x0FF7: responder(0x00, naming: modemAddress, data: [0x80, 0x1F, 0x01])
    ]
    let modemHeld: [AllLinkRecord] = [controller(0x00, naming: device), responder(0x01, naming: device)]
    let linked: DatabaseLinkPlan = try plan(.link, backup(device: cached(records), modem: modemRecords(modemHeld)), registered: await registered())

    #expect(linked.isEmpty)
    #expect(linked.linksInPlace.count == 4)

  }

  @Test func unlinkingADeviceTheCatalogDoesNotDescribeStillNamesEveryLinkItHolds() async throws {

    let records: [UInt16: AllLinkRecord] = [0x0FFF: controller(0x01, naming: modemAddress)]
    let removal: DatabaseLinkPlan = try plan(.unlink, backup(device: cached(records), modem: modemRecords([controller(0x01, naming: modemAddress)])), registered: nil)

    #expect(removal.steps.map(\.kind) == [.removeDeviceRecord])
    #expect(removal.info == nil)

  }

  // MARK: - Refusals

  @Test func refusesADeviceWhoseIdentityTheServiceDoesNotHold() async throws {

    #expect(refusal(backup(device: cached(partlyLinked)), registered: nil) == .notIdentified(device))

  }

  @Test func refusesAnIdentityTheCatalogDoesNotDescribe() async throws {

    let stranger: ReportedIdentity = ReportedIdentity(category: 0x7F, subcategory: 0x7F, firmwareVersion: 0x01)
    let unknown: RegisteredDevice? = await registered(stranger)

    #expect(refusal(backup(device: cached(partlyLinked)), registered: unknown) == .notInCatalog(device))

  }

  @Test func refusesADeviceWhoseCatalogGivesNoLinksToAHub() async throws {

    let legless: RegisteredDevice? = await registered(DatabaseLinkingExample.legless)

    #expect(refusal(backup(device: cached(partlyLinked)), registered: legless) == .noCatalogLinks(device))

  }

  @Test func refusesLinkDataTheCatalogLeavesUndescribedOrWithoutAValue() async throws {

    let plain: RegisteredDevice? = await registered(DatabaseLinkingExample.plain)
    let speedy: RegisteredDevice? = await registered(DatabaseLinkingExample.speedy)

    #expect(refusal(backup(device: cached(partlyLinked)), registered: plain) == .undescribedLinkData(device, group: 0x01))
    #expect(refusal(backup(device: cached(partlyLinked)), registered: speedy) == .unknownLinkDataByte(device, name: "speed"))

  }

  @Test func refusesWhenTheModemsOrTheDevicesDatabaseIsNotCached() async throws {

    #expect(refusal(backup(device: cached(partlyLinked), modem: nil), registered: await registered()) == .databaseNotCached(nil))
    #expect(refusal(backup(device: nil), registered: await registered()) == .databaseNotCached(device))
    #expect(refusal(backup(device: nil, unreadable: BackupUnreadable(reason: .noAnswer)), direction: .unlink, registered: await registered()) == .databaseNotCached(device))

  }

  @Test func refusesADeviceThatRejectedTheModemOrWhoseRecordsWereDamaged() async throws {

    #expect(refusal(backup(device: nil, unreadable: BackupUnreadable(reason: .rejectedModem)), registered: await registered()) == .rejectsModem(device))
    #expect(refusal(backup(device: nil, unreadable: BackupUnreadable(reason: .damagedRecords)), registered: await registered()) == .damagedCopy(device))

  }

  @Test func refusesAnI2CSDeviceWhoseCachedDatabaseHoldsNoRecordOfTheModem() async throws {

    let strangers: [UInt16: AllLinkRecord] = [0x0FFF: controller(0x01, naming: DatabaseLinkingExample.lamp)]

    #expect(refusal(backup(device: cached(strangers)), registered: await registered()) == .rejectsModem(device))

  }

  /// An i2CS device takes a modem's commands only through its responder record of it. A record
  /// that reports to the modem is not enough.
  @Test func refusesAnI2CSDeviceThatHoldsOnlyAControllerRecordOfTheModem() async throws {

    let reportsOnly: [UInt16: AllLinkRecord] = [0x0FFF: controller(0x01, naming: modemAddress)]

    #expect(refusal(backup(device: cached(reportsOnly)), registered: await registered()) == .rejectsModem(device))

  }

  @Test func unlinkingAnI2CSDeviceThatHoldsNoRecordOfTheModemRemovesOnlyTheModemsRecords() async throws {

    let strangers: [UInt16: AllLinkRecord] = [0x0FFF: controller(0x01, naming: DatabaseLinkingExample.lamp)]
    let removal: DatabaseLinkPlan = try plan(.unlink, backup(device: cached(strangers), modem: modemRecords([controller(0x00, naming: device)])), registered: await registered())
    let nothing: DatabaseLinkPlan = try plan(.unlink, backup(device: cached(strangers)), registered: await registered())

    #expect(removal.steps.map(\.kind) == [.removeModemRecord])
    #expect(!removal.rejectsModemOnceUnlinked)
    #expect(nothing.isEmpty)

  }

  @Test func unlinkingADeviceThatRejectedTheModemPlansTheModemsRecordsAlone() async throws {

    let rejected: BackupUnreadable = BackupUnreadable(reason: .rejectedModem)
    let removal: DatabaseLinkPlan = try plan(.unlink, backup(device: nil, modem: modemRecords([controller(0x00, naming: device), responder(0x01, naming: device)]), unreadable: rejected), registered: await registered())
    let nothing: DatabaseLinkPlan = try plan(.unlink, backup(device: nil, unreadable: rejected), registered: await registered())

    #expect(removal.steps.map(\.kind) == [.removeModemRecord, .removeModemRecord])
    #expect(removal.engine == .i2cs)
    #expect(nothing.isEmpty)

  }

  @Test func unlinkingAnI2DeviceNeedsTheCatalogToConfirmItsEngineAsLinkingDoes() async throws {

    let records: [UInt16: AllLinkRecord] = [0x0FFF: controller(0x01, naming: modemAddress)]

    #expect(refusal(backup(device: cached(records), engine: .i2), direction: .unlink, registered: nil) == .unsupportedEngine(device, .i2))
    let older: RegisteredDevice? = await registered(DatabaseLinkingExample.older)

    #expect(throws: Never.self) { _ = try plan(.unlink, backup(device: cached(records), engine: .i2), registered: older) }

  }

  @Test func refusesACopyTheModemNeverReadWithoutNamingADevice() async throws {

    let unread: NetworkBackup = NetworkBackup(
      createdAt: Date(timeIntervalSince1970: 1_800_000_000),
      source: .service,
      modem: BackupModem(address: modemAddress, unreadable: BackupUnreadable(reason: .notCached)),
      devices: [BackupDevice(address: device, engine: .i2cs, allLinkDatabase: BackupDatabase(delta: 1, records: cached(partlyLinked)))]
    )

    #expect(refusal(unread, registered: await registered()) == .databaseNotCached(nil))
    #expect(refusal(unread, direction: .unlink, registered: await registered()) == .databaseNotCached(nil))

  }

  @Test func carriesTheCountOfDamagedRecordsTheCopyReportsAndSaysSoWhenItReportsNone() async throws {

    let several: BackupUnreadable = BackupUnreadable(reason: .damagedRecords, detail: "3 of 12 records failed their checksum")
    let unknown: BackupUnreadable = BackupUnreadable(reason: .damagedRecords)

    #expect(refusal(backup(device: nil, unreadable: several), registered: await registered()) == .damagedRecords(device, count: 3))
    #expect(refusal(backup(device: nil, unreadable: unknown), registered: await registered()) == .damagedCopy(device))
    #expect(DatabaseLinkRefusal.damagedCopy(device).description.contains("checksum"))

  }

  @Test func refusesAnEngineThatTakesNoDatabaseWritesOrTheCatalogDoesNotConfirm() async throws {

    #expect(refusal(backup(device: cached(partlyLinked), engine: .i1), registered: await registered()) == .unsupportedEngine(device, .i1))
    #expect(refusal(backup(device: cached(partlyLinked), engine: nil), registered: await registered()) == .unsupportedEngine(device, nil))
    // The module's catalog entry doesn't say it runs i2.
    #expect(refusal(backup(device: cached(partlyLinked), engine: .i2), registered: await registered()) == .unsupportedEngine(device, .i2))

    let older: RegisteredDevice? = await registered(DatabaseLinkingExample.older)

    #expect(throws: Never.self) { _ = try plan(.link, backup(device: cached(partlyLinked), engine: .i2), registered: older) }

  }

  @Test func refusesADatabaseThatEndsWithoutItsEndRecord() async throws {

    var records: [BackupRecord] = cached(partlyLinked)
    records.removeLast()

    #expect(refusal(backup(device: records), registered: await registered()) == .noEndOfDatabase(device))

  }

  @Test func refusesADatabaseNotLaidOutAsAWriteAssumes() async throws {

    var records: [BackupRecord] = cached(partlyLinked)
    records.swapAt(0, 1)

    #expect(refusal(backup(device: records), registered: await registered()) == .unexpectedDatabaseLayout(device))

    var unplaced: [BackupRecord] = cached(partlyLinked)
    unplaced[1].memoryAddress = nil

    #expect(refusal(backup(device: unplaced), registered: await registered()) == .unexpectedDatabaseLayout(device))

  }

  @Test func refusesADatabaseWithNoRoomForTheRecordsTheLinkNeeds() async throws {

    // The end is in the lowest slot, so the records have nowhere to go.
    let lowest: UInt16 = 0x0307 + 8
    var full: [UInt16: AllLinkRecord] = [:]
    var address: UInt16 = 0x0FFF

    while address >= lowest {

      full[address] = address == 0x0FFF ? controller(0x01, naming: modemAddress) : responder(0x40, naming: DatabaseLinkingExample.lamp)
      if address == 0x0FF7 { full[address] = responder(0x05, naming: modemAddress) }
      address -= 8

    }

    var records: [BackupRecord] = cached(full)
    records[records.count - 1].memoryAddress = 0x0307

    guard case let .databaseFull(refused, needed, available)? = refusal(backup(device: records), registered: await registered()) else {

      Issue.record("The plan wasn't refused for want of room.")

      return

    }

    #expect(refused == device)
    #expect(needed == 1)
    #expect(available == 0)

  }

  @Test func neverPlansAWriteOverARecordInUse() async throws {

    let held: [BackupRecord] = cached(partlyLinked)
    let overwrites: DatabaseLinkStep = DatabaseLinkStep(kind: .addDeviceRecord, written: responder(0x00, naming: modemAddress), memoryAddress: 0x0FFF)
    let free: DatabaseLinkStep = DatabaseLinkStep(kind: .addDeviceRecord, written: responder(0x00, naming: modemAddress), memoryAddress: 0x0FF7)

    #expect(DatabaseLinkPlanner.overwrittenSlot(of: [free], in: held) == nil)
    #expect(DatabaseLinkPlanner.overwrittenSlot(of: [free, overwrites], in: held) == 0x0FFF)

  }

  // MARK: - Every reason at once

  func refusals(_ backup: NetworkBackup, direction: DatabaseLinkDirection = .link, registered: RegisteredDevice?) -> [DatabaseLinkRefusal] {

    DatabaseLinkPlanner.refusals(direction, device: device, from: backup, registered: registered, modemLinkData: nil)

  }

  /// A copy that names the modem and holds none of its records.
  func unreadModem(device records: [BackupRecord]) -> NetworkBackup {

    NetworkBackup(
      createdAt: Date(timeIntervalSince1970: 1_800_000_000),
      source: .service,
      modem: BackupModem(address: modemAddress, unreadable: BackupUnreadable(reason: .notCached)),
      devices: [BackupDevice(address: device, engine: .i2cs, allLinkDatabase: BackupDatabase(delta: 1, records: records))]
    )

  }

  @Test func givesNoReasonForAPlanThatCanBeMade() async throws {

    #expect(refusals(backup(device: cached(partlyLinked)), registered: await registered()).isEmpty)

  }

  @Test func namesBothCopiesThatAreMissingAndTheDeviceThatIsNotIdentified() async throws {

    #expect(refusals(backup(device: nil, modem: nil), registered: nil) == [.databaseNotCached(nil), .notIdentified(device), .databaseNotCached(device)])

  }

  @Test func namesTheEngineWithTheCopyThatIsMissing() async throws {

    #expect(refusals(backup(device: nil, engine: .i1), registered: await registered()) == [.unsupportedEngine(device, .i1), .databaseNotCached(device)])

  }

  @Test func namesWhatTheCatalogLacksWithWhatTheDeviceLacks() async throws {

    let strangers: [UInt16: AllLinkRecord] = [0x0FFF: controller(0x01, naming: DatabaseLinkingExample.lamp)]
    let legless: RegisteredDevice? = await registered(DatabaseLinkingExample.legless)

    #expect(refusals(unreadModem(device: cached(strangers)), registered: legless) == [.databaseNotCached(nil), .rejectsModem(device), .noCatalogLinks(device)])

  }

  @Test func namesTheEngineTheLayoutAndTheUndescribedDataTogether() async throws {

    var records: [BackupRecord] = cached(partlyLinked)
    records.swapAt(0, 1)

    #expect(refusals(backup(device: records, engine: .i1), registered: await registered(DatabaseLinkingExample.legless)) == [.unsupportedEngine(device, .i1), .unexpectedDatabaseLayout(device), .noCatalogLinks(device)])
    #expect(refusals(unreadModem(device: cached(partlyLinked)), registered: await registered(DatabaseLinkingExample.plain)) == [.databaseNotCached(nil), .undescribedLinkData(device, group: 0x01)])

  }

  @Test func doesNotRefuseTheEngineOfAnUnidentifiedDeviceThatOnlyTheCatalogCouldConfirm() async throws {

    #expect(refusals(backup(device: cached(partlyLinked), engine: nil), registered: nil) == [.notIdentified(device)])
    #expect(refusals(backup(device: cached(partlyLinked), engine: .i2), registered: nil) == [.notIdentified(device)])
    #expect(refusals(backup(device: nil, engine: .i2), registered: nil) == [.notIdentified(device), .databaseNotCached(device)])

  }

  @Test func namesWhatTheCatalogCannotFillWithARefusedEngine() async throws {

    #expect(refusals(backup(device: cached(partlyLinked), engine: .i1), registered: await registered(DatabaseLinkingExample.plain)) == [.unsupportedEngine(device, .i1), .undescribedLinkData(device, group: 0x01)])

  }

  @Test func throwsTheFirstOfTheReasons() async throws {

    #expect(refusal(backup(device: nil, modem: nil), registered: nil) == .databaseNotCached(nil))

  }

  @Test func refusalsHaveWordsForAPerson() {

    let device: InsteonAddress = self.device

    #expect(DatabaseLinkRefusal.databaseNotCached(nil).description.contains("modem"))
    #expect(DatabaseLinkRefusal.databaseNotCached(device).description.contains("\(device)"))
    #expect(DatabaseLinkRefusal.unexpectedDatabaseLayout(device).description.contains("laid out"))
    #expect(DatabaseLinkRefusal.wouldOverwriteRecord(device, memoryAddress: 0x0FFF).description.contains("0x0FFF"))

  }

}
