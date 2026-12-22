import Foundation
import InsteonHubPro
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import InsteonTestSupport
import Testing
@testable import InsteonCore

/// What moving a backup's devices to a new modem takes, planned from the backup alone.
@Suite(.timeLimit(.minutes(1)))
struct TransferPlannerTests {

  typealias Example = BackupExample

  static let old = Example.oldModem
  static let new = Example.newModem

  static func target(_ records: [BackupRecord]? = []) -> TransferTarget {

    TransferTarget(address: new, records: records)

  }

  static func plan(_ backup: NetworkBackup, _ records: [BackupRecord]? = [], _ choice: ExistingLinksChoice = .refuse) throws -> TransferPlan {

    try TransferPlanner.plan(from: backup, to: target(records), existingLinks: choice)

  }

  /// A device whose one responder record at 0x0FFF names the old modem, as the old modem's
  /// controller record for the device says.
  static func linked(_ address: InsteonAddress, engine: BackupEngine? = .i2) -> BackupDevice {

    Example.device(address, engine: engine)

  }

  // MARK: - The controller swap

  @Test func rewritesAResponderRecordNamingTheOldModemToNameTheNewOne() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)], modemRecords: [Example.record(.controller, group: 1, Example.lamp, data: [0x01, 0x02, 0x03])]))
    let device = try #require(plan.devices.first)
    let rewrite = try #require(device.steps.first { $0.action == .rewriteRecord })

    #expect(rewrite.effect == .link)
    #expect(rewrite.target == Example.lamp)
    #expect(rewrite.record == Example.record(.responder, group: 1, Self.new, data: [0xFF, 0x1F, 0x01], memory: 0x0FFF))
    #expect(rewrite.replaces == Example.record(.responder, group: 1, Self.old, data: [0xFF, 0x1F, 0x01], memory: 0x0FFF))

  }

  @Test func addsTheOldModemsControllerRecordToTheNewModem() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)], modemRecords: [Example.record(.controller, group: 1, Example.lamp, data: [0x01, 0x02, 0x03])]))
    let add = try #require(plan.modemSteps.first)

    #expect(plan.modemSteps.count == 1)
    #expect(add.action == .addModemRecord)
    #expect(add.effect == .link)
    #expect(add.target == Self.new)
    #expect(add.record == Example.record(.controller, group: 1, Example.lamp, data: [0x01, 0x02, 0x03]))

  }

  @Test func swapsADevicesControllerRecordAndAddsTheModemsResponderRecord() throws {

    // The device controls group 3 and the old modem responds to it.
    let device: BackupDevice = Example.device(Example.sensor, records: [Example.record(.controller, group: 3, Self.old, data: [0x00, 0x00, 0x03], memory: 0x0FFF), Example.end(0x0FF7)])
    let plan = try Self.plan(Example.backup([device], modemRecords: [Example.record(.responder, group: 3, Example.sensor, data: [0x00, 0x00, 0x03])]))
    let rewrite = try #require(plan.devices.first?.steps.first { $0.action == .rewriteRecord })

    #expect(rewrite.record == Example.record(.controller, group: 3, Self.new, data: [0x00, 0x00, 0x03], memory: 0x0FFF))
    #expect(plan.modemSteps.map(\.record) == [Example.record(.responder, group: 3, Example.sensor, data: [0x00, 0x00, 0x03])])

  }

  @Test func rewritesEveryRecordNamingTheOldModemInTheOrderOfTheirMemoryAddresses() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 2, Self.old, memory: 0x0FEF),
      Example.record(.responder, group: 1, Self.old, memory: 0x0FFF),
      Example.end(0x0FE7)
    ]
    let modem: [BackupRecord] = [Example.record(.controller, group: 1, Example.lamp), Example.record(.controller, group: 2, Example.lamp)]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)], modemRecords: modem))

    #expect(plan.devices.first?.steps.compactMap(\.record?.memoryAddress) == [0x0FEF, 0x0FFF])

  }

  @Test func leavesALinkBetweenTwoDevicesAlone() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 1, Self.old, memory: 0x0FFF),
      Example.record(.responder, group: 5, Example.plug, memory: 0x0FF7),
      Example.end(0x0FEF)
    ]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records), Self.linked(Example.plug)]))
    let lamp = try #require(plan.devices.first { $0.address == Example.lamp })

    #expect(lamp.steps.compactMap(\.replaces?.address) == [Self.old])
    #expect(plan.steps.allSatisfy { $0.record?.address != Example.plug || $0.target == Self.new })

  }

  @Test func ignoresFreeAndEndRecordsThatNameTheOldModem() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 1, Self.old, state: .free, memory: 0x0FFF),
      Example.record(.responder, group: 1, Self.old, state: .end, memory: 0x0FF7)
    ]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)], modemRecords: []))

    #expect(plan.steps.isEmpty)
    #expect(plan.unchangedDevices == [Example.lamp])

  }

  @Test func addsEachLinkToTheNewModemOnce() throws {

    let modem: [BackupRecord] = [Example.record(.controller, group: 1, Example.lamp), Example.record(.controller, group: 1, Example.lamp)]
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)], modemRecords: modem))

    #expect(plan.modemSteps.count == 1)
    #expect(plan.modemFindings.map(\.kind) == [.duplicateModemRecord])

  }

  // MARK: - Every device, by engine

  @Test(arguments: [
    (BackupEngine.i1, ManualTransferReason.noRemoteWrites),
    (BackupEngine.i2cs, ManualTransferReason.rejectsUntilLinked)
  ]) func relinksAnI1OrI2CSDeviceByHand(engine: BackupEngine, reason: ManualTransferReason) throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp, engine: engine)]))

    #expect(plan.devices.isEmpty)
    #expect(plan.steps.isEmpty)
    #expect(plan.manual.map(\.reason) == [reason])
    #expect(plan.manual.first?.linksToRestore == [Example.record(.controller, group: 1, Example.lamp)])

  }

  @Test func relinksADeviceWhoseEngineTheBackupDoesNotSayByHand() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp, engine: nil)]))

    #expect(plan.manual.map(\.reason) == [.engineUnknown])

  }

  @Test func rewritesAnI2DeviceFromAfar() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp, engine: .i2)]))

    #expect(plan.devices.map(\.address) == [Example.lamp])
    #expect(plan.manual.isEmpty)

  }

  @Test(arguments: [BackupEngine.i1, .i2cs])
  func needsNothingFromADeviceWithNoLinkToTheOldModemWhatEverItsEngine(engine: BackupEngine) throws {

    let device: BackupDevice = Example.device(Example.lamp, engine: engine, records: [Example.record(.responder, group: 1, Example.plug, memory: 0x0FFF), Example.end(0x0FF7)])
    let plan = try Self.plan(Example.backup([device], modemRecords: []))

    #expect(plan.unchangedDevices == [Example.lamp])
    #expect(plan.manual.isEmpty)

  }

  // MARK: - Devices that can't be read

  @Test func relinksADeviceWithNoDatabaseByHandAndListsTheLinksTheOldModemHeld() throws {

    let modem: [BackupRecord] = [Example.record(.controller, group: 1, Example.sensor), Example.record(.responder, group: 2, Example.sensor)]
    let plan = try Self.plan(Example.backup([Example.unreadable(Example.sensor)], modemRecords: modem))
    let manual = try #require(plan.manual.first)

    #expect(manual.reason == .noDatabase)
    #expect(manual.linksToRestore == modem)
    #expect(plan.steps.isEmpty)

  }

  @Test func relinksADeviceWhoseDatabaseIsPartialByHand() throws {

    let partial: BackupDevice = Example.device(Example.lamp, records: [Example.record(.responder, group: 1, Self.old, memory: 0x0FFF)])
    let plan = try Self.plan(Example.backup([partial]))

    #expect(plan.manual.map(\.reason) == [.incompleteDatabase])
    #expect(plan.devices.isEmpty)

  }

  @Test func relinksADeviceWhoseRecordsHaveNoMemoryAddressByHand() throws {

    let records: [BackupRecord] = [Example.record(.responder, group: 1, Self.old), Example.end(0x0FF7)]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)]))

    #expect(plan.manual.map(\.reason) == [.incompleteDatabase])

  }

  @Test func listsManualDevicesInAddressOrderWithTheStepsToTake() throws {

    let plan = try Self.plan(Example.backup([Example.unreadable(Example.plug), Example.unreadable(Example.sensor), Example.unreadable(Example.lamp)]))

    #expect(plan.manual.map(\.address) == [Example.sensor, Example.lamp, Example.plug])
    #expect(plan.manual.map(\.order) == [1, 2, 3])
    #expect(plan.manual.first?.steps.count == 3)
    #expect(plan.manual.first?.steps.first?.contains("SET button") == true)
    #expect(plan.manual.first?.steps[1].contains("\(Example.sensor)") == true)

  }

  @Test func relinksEveryDeviceByHandWhenTheBackupHoldsNoModemDatabase() throws {

    let backup: NetworkBackup = NetworkBackup(createdAt: Example.createdAt, source: .hubPro, modem: BackupModem(address: Self.old, unreadable: BackupUnreadable(reason: .unavailableFromSource)), devices: [Self.linked(Example.lamp), Example.unreadable(Example.plug)])
    let plan = try Self.plan(backup)

    #expect(plan.manual.map(\.reason) == [.noModemDatabase, .noModemDatabase])
    #expect(plan.steps.isEmpty)
    #expect(plan.warnings.contains { $0.contains("Hub Pro's device list") })

  }

  @Test func relinksEveryDeviceByHandWhenTheBackupNamesNoModem() throws {

    let backup: NetworkBackup = NetworkBackup(createdAt: Example.createdAt, source: .modem, modem: nil, devices: [Self.linked(Example.lamp)])
    let plan = try Self.plan(backup)

    #expect(plan.oldModem == nil)
    #expect(plan.manual.map(\.reason) == [.noModemDatabase])

  }

  // MARK: - Links that are already dead, duplicates and orphans

  @Test func leavesARecordAloneWhenTheOldModemHoldsNoMatchingOne() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)], modemRecords: []))
    let device = try #require(plan.devices.first)

    #expect(device.steps.isEmpty)
    #expect(device.findings.map(\.kind) == [.noMatchingModemRecord])
    #expect(plan.modemSteps.isEmpty)

  }

  @Test func doesNotCopyAModemRecordTheDeviceHasNoMatchFor() throws {

    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: [Example.end(0x0FFF)])], modemRecords: [Example.record(.controller, group: 4, Example.lamp)]))

    #expect(plan.modemSteps.isEmpty)
    #expect(plan.modemFindings.map(\.kind) == [.noMatchingDeviceRecord])

  }

  @Test func rewritesEveryRecordOfALinkTheDeviceHoldsMoreThanOnceEachWithItsOwnData() throws {

    // Two controller records of group 1 name the old modem, with other data bytes. Neither is
    // left naming the old modem, and each keeps its slot and data, so the device does toward
    // the new modem what it did toward the old one.
    let records: [BackupRecord] = [
      Example.record(.controller, group: 1, Self.old, data: [0x03, 0x1C, 0x01], memory: 0x0FFF),
      Example.record(.controller, group: 1, Self.old, data: [0x00, 0x00, 0x01], memory: 0x0FF7),
      Example.end(0x0FEF)
    ]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)], modemRecords: [Example.record(.responder, group: 1, Example.lamp, data: [0x01, 0x0E, 0x3B])]))
    let device = try #require(plan.devices.first)
    let rewrites = device.steps.filter { $0.action == .rewriteRecord }

    #expect(rewrites.map(\.replaces) == [records[1], records[0]])
    #expect(rewrites.map(\.record) == [
      Example.record(.controller, group: 1, Self.new, data: [0x00, 0x00, 0x01], memory: 0x0FF7),
      Example.record(.controller, group: 1, Self.new, data: [0x03, 0x1C, 0x01], memory: 0x0FFF)
    ])
    #expect(device.findings.isEmpty)
    #expect(plan.modemSteps.map(\.record) == [Example.record(.responder, group: 1, Example.lamp, data: [0x01, 0x0E, 0x3B])])
    #expect(plan.modemFindings.isEmpty)

  }

  @Test func leavesARecordNamingTheOldModemAloneWhenTheDeviceHoldsTheSameLinkWithTheNewModem() throws {

    let records: [BackupRecord] = [
      Example.record(.controller, group: 1, Self.new, data: [0x00, 0x00, 0x01], memory: 0x0FFF),
      Example.record(.controller, group: 1, Self.old, data: [0x03, 0x1C, 0x01], memory: 0x0FF7),
      Example.record(.responder, group: 1, Self.old, memory: 0x0FEF),
      Example.end(0x0FE7)
    ]
    let modem: [BackupRecord] = [Example.record(.responder, group: 1, Example.lamp, data: [0x01, 0x0E, 0x3B]), Example.record(.controller, group: 1, Example.lamp)]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)], modemRecords: modem))
    let device = try #require(plan.devices.first)

    // The responder record, which the new modem isn't named by yet, is still rewritten.
    #expect(device.steps.filter { $0.action == .rewriteRecord }.compactMap(\.record?.memoryAddress) == [0x0FEF])
    #expect(device.findings.map(\.kind) == [.linkHeldWithNewModem])
    #expect(device.findings.first?.record == records[1])
    #expect(device.findings.first?.summary.contains("0x0FF7") == true)
    // The old modem's half of that link is still added, so the new modem holds both halves of
    // the link the device already names it in.
    #expect(plan.modemSteps.map(\.record) == [modem[1], modem[0]])
    #expect(plan.modemFindings.isEmpty)

  }

  @Test func onlyChecksADeviceWhoseEveryLinkIsHeldWithTheNewModem() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 1, Self.new, memory: 0x0FFF),
      Example.record(.responder, group: 1, Self.old, memory: 0x0FF7),
      Example.end(0x0FEF)
    ]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)]))
    let device = try #require(plan.devices.first)

    #expect(device.steps.map(\.action) == [.readDatabase])
    #expect(device.findings.map(\.kind) == [.linkHeldWithNewModem])
    #expect(device.findings.map(\.heldRecord) == [records[0]])
    #expect(plan.unchangedDevices.isEmpty)

  }

  @Test func saysWhenALinkHeldWithTheNewModemHasOtherData() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 1, Self.new, data: [0xFF, 0x1C, 0x01], memory: 0x0FFF),
      Example.record(.responder, group: 1, Self.old, data: [0x80, 0x1C, 0x01], memory: 0x0FF7),
      Example.end(0x0FEF)
    ]
    let finding = try #require(try Self.plan(Example.backup([Example.device(Example.lamp, records: records)])).devices.first?.findings.first)

    #expect(finding.kind == .linkHeldWithNewModem)
    #expect(finding.summary.contains("with data FF 1C 01 rather than 80 1C 01"))

  }

  @Test func doesNotCountAFreeRecordNamingTheNewModemAsTheLinkHeld() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 1, Self.new, state: .free, memory: 0x0FFF),
      Example.record(.responder, group: 1, Self.old, memory: 0x0FF7),
      Example.end(0x0FEF)
    ]
    let plan = try Self.plan(Example.backup([Example.device(Example.lamp, records: records)]))
    let device = try #require(plan.devices.first)

    #expect(device.steps.filter { $0.action == .rewriteRecord }.compactMap(\.record?.memoryAddress) == [0x0FF7])
    #expect(device.findings.isEmpty)

  }

  // MARK: - A move there and back

  /// A dimmer as the 2026-12-01 bench run found it, with invented addresses: the first modem
  /// controls its group 0 and responds to its group 1, and a second modem, linked to it before,
  /// responds to its group 1 too.
  enum MoveBack {

    static let first = Example.oldModem
    static let second = Example.newModem
    static let dimmer = Example.lamp
    static let keypad = Example.plug

    static let records: [BackupRecord] = [
      Example.record(.controller, group: 1, second, data: [0x00, 0x00, 0x01], memory: 0x0FFF),
      Example.record(.responder, group: 1, keypad, memory: 0x0FF7),
      Example.record(.responder, group: 1, keypad, state: .free, memory: 0x0FEF),
      Example.record(.controller, group: 1, first, data: [0x03, 0x1C, 0x01], memory: 0x0FE7),
      Example.record(.responder, group: 0, first, data: [0x00, 0x00, 0x00], memory: 0x0FDF),
      Example.end(0x0FD7)
    ]

    static let firstModem: [BackupRecord] = [
      Example.record(.controller, group: 0, dimmer, data: [0x01, 0x0E, 0x3B]),
      Example.record(.responder, group: 1, dimmer, data: [0x01, 0x0E, 0x3B])
    ]

    static let secondModem: [BackupRecord] = [
      Example.record(.responder, group: 1, dimmer, data: [0x01, 0x0E, 0x3B])
    ]

    static func backup(modem: InsteonAddress, modemRecords: [BackupRecord], records: [BackupRecord]) -> NetworkBackup {

      NetworkBackup(createdAt: Example.createdAt, source: .modem, modem: BackupModem(address: modem, allLinkDatabase: modemRecords), devices: [Example.device(dimmer, records: records)])

    }

    /// The records as they are after every rewrite of the plan.
    static func rewritten(_ records: [BackupRecord], by plan: TransferPlan) -> [BackupRecord] {

      records.map { (record: BackupRecord) -> BackupRecord in plan.steps.first { $0.action == .rewriteRecord && $0.replaces == record }?.record ?? record }

    }

    /// The modem's records after the plan's adds.
    static func added(_ records: [BackupRecord], by plan: TransferPlan) -> [BackupRecord] {

      records + plan.modemSteps.filter { $0.action == .addModemRecord }.compactMap(\.record)

    }

  }

  @Test func movesADeviceToASecondModemItIsAlreadyLinkedWithRewritingOnlyWhatTheSecondLacks() throws {

    let plan = try TransferPlanner.plan(
      from: MoveBack.backup(modem: MoveBack.first, modemRecords: MoveBack.firstModem, records: MoveBack.records),
      to: TransferTarget(address: MoveBack.second, records: MoveBack.secondModem),
      existingLinks: .merge
    )
    let device = try #require(plan.devices.first)

    #expect(device.steps.filter { $0.action == .rewriteRecord }.compactMap(\.record?.memoryAddress) == [0x0FDF])
    #expect(device.findings.map(\.kind) == [.linkHeldWithNewModem])
    #expect(device.findings.first?.record.memoryAddress == 0x0FE7)
    #expect(plan.modemSteps.map(\.record) == [MoveBack.firstModem[0]])
    #expect(plan.modemFindings.map(\.kind) == [.alreadyInPlace])

  }

  @Test func movingADeviceThereAndBackLeavesItsRecordsAsTheyWere() throws {

    let there = try TransferPlanner.plan(
      from: MoveBack.backup(modem: MoveBack.first, modemRecords: MoveBack.firstModem, records: MoveBack.records),
      to: TransferTarget(address: MoveBack.second, records: MoveBack.secondModem),
      existingLinks: .merge
    )
    let moved: [BackupRecord] = MoveBack.rewritten(MoveBack.records, by: there)
    let back = try TransferPlanner.plan(
      from: MoveBack.backup(modem: MoveBack.second, modemRecords: MoveBack.added(MoveBack.secondModem, by: there), records: moved),
      to: TransferTarget(address: MoveBack.first, records: MoveBack.firstModem),
      existingLinks: .merge
    )

    #expect(MoveBack.rewritten(moved, by: back) == MoveBack.records)
    #expect(back.modemSteps.isEmpty)

  }

  @Test func movesADeviceBackWhoseEarlierMoveLeftItTwoRecordsOfOneLinkWithNeitherLeftNamingTheModemItLeaves() throws {

    // What a move made before this rule leaves: the record at 0x0FE7 rewritten to name the
    // second modem beside the one at 0x0FFF that already did.
    let earlier: [BackupRecord] = MoveBack.records.map { (record: BackupRecord) -> BackupRecord in
      record.address == MoveBack.first ? BackupRecord(state: record.state, role: record.role, group: record.group, address: MoveBack.second, data: record.data, memoryAddress: record.memoryAddress) : record
    }
    let back = try TransferPlanner.plan(
      from: MoveBack.backup(modem: MoveBack.second, modemRecords: MoveBack.secondModem + [MoveBack.firstModem[0]], records: earlier),
      to: TransferTarget(address: MoveBack.first, records: MoveBack.firstModem),
      existingLinks: .merge
    )
    let after: [BackupRecord] = MoveBack.rewritten(earlier, by: back)

    #expect(back.devices.first?.steps.filter { $0.action == .rewriteRecord }.compactMap(\.record?.memoryAddress) == [0x0FDF, 0x0FE7, 0x0FFF])
    #expect(!after.contains { $0.isInUse && $0.address == MoveBack.second })

  }

  /// An i2CS device linked to two modems, with a scene link the first modem alone holds.
  enum HeldByBoth {

    static let device = Example.lamp

    static let records: [BackupRecord] = [
      Example.record(.responder, group: 0, Example.oldModem, data: [0xFF, 0x1C, 0x01], memory: 0x0FFF),
      Example.record(.controller, group: 1, Example.oldModem, data: [0x03, 0x1C, 0x01], memory: 0x0FF7),
      Example.record(.responder, group: 5, Example.oldModem, data: [0xFF, 0x1C, 0x01], memory: 0x0FEF),
      Example.record(.responder, group: 0, Example.newModem, data: [0xFF, 0x1C, 0x01], memory: 0x0FE7),
      Example.record(.controller, group: 1, Example.newModem, data: [0x03, 0x1C, 0x01], memory: 0x0FDF),
      Example.end(0x0FD7)
    ]

    static let held: [BackupRecord] = [Example.record(.controller, group: 0, device), Example.record(.responder, group: 1, device)]

    static func backup(modem: InsteonAddress, modemRecords: [BackupRecord], records: [BackupRecord]) -> NetworkBackup {

      NetworkBackup(createdAt: Example.createdAt, source: .modem, modem: BackupModem(address: modem, allLinkDatabase: modemRecords), devices: [Example.device(device, engine: .i2cs, records: records)])

    }

  }

  @Test func rewritesAnI2CSDeviceFromAfarWhenItIsAlreadyLinkedToTheNewModem() throws {

    let scene: BackupRecord = Example.record(.controller, group: 5, HeldByBoth.device)
    let plan = try TransferPlanner.plan(
      from: HeldByBoth.backup(modem: Self.old, modemRecords: HeldByBoth.held + [scene], records: HeldByBoth.records),
      to: TransferTarget(address: Self.new, records: HeldByBoth.held),
      existingLinks: .merge
    )
    let device = try #require(plan.devices.first)

    #expect(plan.manual.isEmpty)
    #expect(device.engine == .i2cs)
    #expect(device.steps.filter { $0.action == .rewriteRecord }.compactMap(\.record?.memoryAddress) == [0x0FEF])
    #expect(device.findings.map(\.kind) == [.linkHeldWithNewModem, .linkHeldWithNewModem])
    #expect(plan.modemSteps.map(\.record) == [scene])

  }

  @Test func movingAnI2CSDeviceThereAndBackLeavesItsRecordsAsTheyWere() throws {

    let firstModem: [BackupRecord] = HeldByBoth.held + [Example.record(.controller, group: 5, HeldByBoth.device)]
    let there = try TransferPlanner.plan(
      from: HeldByBoth.backup(modem: Self.old, modemRecords: firstModem, records: HeldByBoth.records),
      to: TransferTarget(address: Self.new, records: HeldByBoth.held),
      existingLinks: .merge
    )
    let moved: [BackupRecord] = MoveBack.rewritten(HeldByBoth.records, by: there)
    let back = try TransferPlanner.plan(
      from: HeldByBoth.backup(modem: Self.new, modemRecords: MoveBack.added(HeldByBoth.held, by: there), records: moved),
      to: TransferTarget(address: Self.old, records: firstModem),
      existingLinks: .merge
    )

    #expect(moved != HeldByBoth.records)
    #expect(MoveBack.rewritten(moved, by: back) == HeldByBoth.records)
    #expect(back.modemSteps.isEmpty)

  }

  // An i2CS device takes a modem's writes only while it holds a responder record of it.
  @Test func relinksAnI2CSDeviceByHandWhenItOnlyControlsTheNewModem() throws {

    let records: [BackupRecord] = HeldByBoth.records.filter { !($0.role == .responder && $0.address == Self.new) }
    let plan = try TransferPlanner.plan(from: HeldByBoth.backup(modem: Self.old, modemRecords: HeldByBoth.held, records: records), to: TransferTarget(address: Self.new, records: []))

    #expect(records.contains { $0.isInUse && $0.role == .controller && $0.address == Self.new })
    #expect(plan.devices.isEmpty)
    #expect(plan.manual.map(\.reason) == [.rejectsUntilLinked])

  }

  // Nothing is written to it, so it doesn't matter that it would refuse; nor is it read.
  @Test func givesTheNewModemItsHalfWhenAnI2CSDeviceItDoesNotControlNeedsNoWrite() throws {

    let records: [BackupRecord] = HeldByBoth.records.filter { $0.role == .controller || !$0.isInUse }
    let half: BackupRecord = Example.record(.responder, group: 1, HeldByBoth.device)
    let plan = try TransferPlanner.plan(from: HeldByBoth.backup(modem: Self.old, modemRecords: [half], records: records), to: TransferTarget(address: Self.new, records: []))
    let device = try #require(plan.devices.first)

    #expect(plan.manual.isEmpty)
    #expect(plan.modemSteps.map(\.record) == [half])
    #expect(device.steps.isEmpty)
    #expect(device.findings.map(\.kind) == [.linkHeldWithNewModem])

  }

  @Test func relinksAnI2CSDeviceByHandWhenItsOnlyRecordNamingTheNewModemIsFree() throws {

    let records: [BackupRecord] = [
      Example.record(.responder, group: 0, Self.old, memory: 0x0FFF),
      Example.record(.responder, group: 0, Self.new, state: .free, memory: 0x0FF7),
      Example.end(0x0FEF)
    ]
    let plan = try TransferPlanner.plan(from: HeldByBoth.backup(modem: Self.old, modemRecords: HeldByBoth.held, records: records), to: TransferTarget(address: Self.new, records: []))

    #expect(plan.devices.isEmpty)
    #expect(plan.manual.map(\.reason) == [.rejectsUntilLinked])

  }

  @Test func doesNotCopyARecordForAnAddressThatIsNotADeviceInTheBackup() throws {

    let stranger: InsteonAddress = InsteonAddress(0xAB, 0xCD, 0xEF)
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)], modemRecords: [Example.record(.controller, group: 1, Example.lamp), Example.record(.controller, group: 1, stranger)]))

    #expect(plan.modemSteps.map(\.record?.address) == [Example.lamp])
    #expect(plan.modemFindings.map(\.kind) == [.recordForUnknownDevice])
    #expect(plan.modemFindings.first?.record.address == stranger)

  }

  @Test func neverTargetsAnAddressThatIsNeitherTheNewModemNorADeviceInTheBackup() throws {

    let stranger: InsteonAddress = InsteonAddress(0xAB, 0xCD, 0xEF)
    let backup: NetworkBackup = Example.backup([Self.linked(Example.lamp), Self.linked(Example.plug, engine: .i1), Example.unreadable(Example.sensor)], modemRecords: [Example.record(.controller, group: 1, stranger), Example.record(.controller, group: 1, Example.lamp)])
    let plan = try Self.plan(backup)
    let allowed: Set<InsteonAddress> = Set(backup.devices.map(\.address)).union([Self.new])

    #expect(!plan.steps.isEmpty)
    #expect(plan.steps.allSatisfy { allowed.contains($0.target) })

  }

  // MARK: - Steps and their effects

  @Test func readsADeviceBeforeAndAfterItsRewrites() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]))
    let steps = try #require(plan.devices.first?.steps)

    #expect(steps.map(\.action) == [.readDatabase, .rewriteRecord, .readBack])
    #expect(steps.map(\.effect) == [.readOnly, .link, .readOnly])
    #expect(steps.first?.summary.contains("rewrites or relies on") == true)

  }

  @Test func numbersTheStepsFromOneWithTheNewModemsFirst() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp), Self.linked(Example.plug)]))

    #expect(plan.steps.map(\.number) == Array(1...plan.steps.count))
    #expect(plan.steps.prefix(plan.modemSteps.count).allSatisfy { $0.target == Self.new })
    #expect(plan.devices.map(\.address) == [Example.lamp, Example.plug])

  }

  @Test func countsStepsByEffect() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]))

    #expect(plan.stepCounts == [.readOnly: 2, .link: 2])

  }

  // MARK: - Links the new modem already holds

  @Test func refusesWhenTheNewModemHoldsLinks() throws {

    let held: [BackupRecord] = [Example.record(.controller, group: 1, Example.outlet), Example.record(.controller, group: 2, Example.outlet)]

    #expect(throws: TransferPlanError.existingLinks(count: 2)) { try Self.plan(Example.backup([Self.linked(Example.lamp)]), held) }

  }

  @Test func countsOnlyRecordsInUseAsLinks() throws {

    let held: [BackupRecord] = [Example.record(.controller, group: 1, Example.outlet, state: .free), Example.record(.controller, group: 2, Example.outlet, state: .end)]
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]), held)

    #expect(plan.existingLinks == .none)
    #expect(plan.existingLinkCount == 0)

  }

  @Test func mergesKeepingTheNewModemsLinksAndWarning() throws {

    let held: [BackupRecord] = [Example.record(.controller, group: 1, Example.outlet)]
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]), held, .merge)

    #expect(plan.existingLinks == .merge)
    #expect(plan.existingLinkCount == 1)
    #expect(plan.warnings.count == 1)
    #expect(plan.warnings.first?.contains("Merging keeps them") == true)
    #expect(plan.modemSteps.filter { $0.effect == .destructive }.isEmpty)
    #expect(plan.modemSteps.map(\.action) == [.addModemRecord])

  }

  @Test func skipsALinkTheNewModemAlreadyHoldsAndSaysSo() throws {

    let held: [BackupRecord] = [Example.record(.controller, group: 1, Example.lamp)]
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]), held, .merge)

    #expect(plan.modemSteps.isEmpty)
    #expect(plan.modemFindings.map(\.kind) == [.alreadyInPlace])
    #expect(plan.devices.first?.steps.contains { $0.action == .rewriteRecord } == true)

  }

  @Test func keepsTheNewModemsRecordWhenItsDataDiffers() throws {

    let held: [BackupRecord] = [Example.record(.controller, group: 1, Example.lamp, data: [0x09, 0x09, 0x09])]
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]), held, .merge)

    #expect(plan.modemSteps.isEmpty)
    #expect(plan.modemFindings.map(\.kind) == [.conflictingModemRecord])
    #expect(plan.modemFindings.first?.summary.contains("09 09 09") == true)

  }

  @Test func replacesTheNewModemsDatabaseWithDestructiveStepsAndItsOwnWarning() throws {

    let held: [BackupRecord] = [Example.record(.controller, group: 2, Example.outlet), Example.record(.controller, group: 1, Example.outlet)]
    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]), held, .replaceDatabase)

    #expect(plan.existingLinks == .replaceDatabase)
    #expect(plan.warnings.first?.contains("destructive") == true)
    #expect(plan.modemSteps.map(\.action) == [.removeModemRecord, .removeModemRecord, .addModemRecord])
    #expect(plan.modemSteps.map(\.effect) == [.destructive, .destructive, .link])
    #expect(plan.modemSteps.compactMap(\.record?.group).prefix(2) == [1, 2])
    #expect(plan.stepCounts[.destructive] == 2)

  }

  @Test func choosingMergeOnAnEmptyNewModemChangesNothing() throws {

    let empty = try Self.plan(Example.backup([Self.linked(Example.lamp)]), [], .merge)
    let plain = try Self.plan(Example.backup([Self.linked(Example.lamp)]), [], .refuse)

    #expect(try empty.json() == (try plain.json()))
    #expect(empty.warnings.isEmpty)

  }

  @Test func assumesAnEmptyNewModemAndSaysWhenItsDatabaseWasNotRead() throws {

    let plan = try Self.plan(Example.backup([Self.linked(Example.lamp)]), nil)

    #expect(plan.existingLinks == .unread)
    #expect(plan.existingLinkCount == nil)
    #expect(plan.warnings.first?.contains("wasn't read") == true)
    #expect(!plan.modemSteps.isEmpty)

  }

  // MARK: - Refusing a plan

  @Test func refusesTheModemTheBackupWasTakenFrom() {

    #expect(throws: TransferPlanError.sameModem) {

      _ = try TransferPlanner.plan(from: Example.backup([Self.linked(Example.lamp)]), to: TransferTarget(address: Self.old, records: []))

    }

  }

  @Test func refusesANewModemThatIsADeviceInTheBackup() {

    #expect(throws: TransferPlanError.targetIsInBackup) {

      _ = try TransferPlanner.plan(from: Example.backup([Self.linked(Example.lamp)]), to: TransferTarget(address: Example.lamp, records: []))

    }

  }

  // MARK: - Determinism

  @Test func makesTheSamePlanBytesForTheSameInputs() throws {

    let backup: NetworkBackup = Example.backup([Self.linked(Example.lamp), Self.linked(Example.plug, engine: .i1), Example.unreadable(Example.sensor)])

    #expect(try Self.plan(backup).json() == (try Self.plan(backup).json()))

  }

  @Test func makesTheSamePlanWhateverOrderTheBackupListsDevicesAndRecords() throws {

    let lampRecords: [BackupRecord] = [Example.record(.responder, group: 2, Self.old, memory: 0x0FEF), Example.record(.responder, group: 1, Self.old, memory: 0x0FFF), Example.end(0x0FE7)]
    let modem: [BackupRecord] = [Example.record(.controller, group: 1, Example.lamp), Example.record(.controller, group: 2, Example.lamp), Example.record(.controller, group: 1, Example.plug)]
    let one: NetworkBackup = Example.backup([Example.device(Example.lamp, records: lampRecords), Self.linked(Example.plug)], modemRecords: modem)
    let other: NetworkBackup = Example.backup([Self.linked(Example.plug), Example.device(Example.lamp, records: lampRecords)], modemRecords: modem.reversed())

    var first: TransferPlan = try Self.plan(one)
    let second: TransferPlan = try Self.plan(other)

    // The backups differ in the order they list, so their checksums differ; nothing else may.
    #expect(first.backupChecksum != second.backupChecksum)

    first.backupChecksum = second.backupChecksum

    #expect(try first.json() == (try second.json()))

  }

  @Test func holdsNoTimeSoARunLaterMakesTheSameBytes() throws {

    let early: NetworkBackup = NetworkBackup(createdAt: Date(timeIntervalSince1970: 1), source: .modem, modem: BackupModem(address: Self.old, allLinkDatabase: []), devices: [])
    let late: NetworkBackup = NetworkBackup(createdAt: Date(timeIntervalSince1970: 2), source: .modem, modem: BackupModem(address: Self.old, allLinkDatabase: []), devices: [])
    let text: String = String(decoding: try Self.plan(early).json(), as: UTF8.self)

    #expect(!text.contains("1970"))
    #expect(try Self.plan(early).json().count > 0)
    #expect(try Self.plan(early).backupChecksum != Self.plan(late).backupChecksum)

  }

  @Test func holdsNoDashCharactersInItsText() throws {

    let backup: NetworkBackup = Example.backup([Self.linked(Example.lamp), Self.linked(Example.plug, engine: .i1)])
    let text: String = String(decoding: try Self.plan(backup, [Example.record(.controller, group: 1, Example.outlet)], .replaceDatabase).json(), as: UTF8.self)

    #expect(!text.contains("\u{2014}"))
    #expect(!text.contains("\u{2013}"))

  }

  // MARK: - Reading the new modem

  @Test func readsTheNewModemsAddressAndRecordsWithReadsOnly() async throws {

    let (modem, writes) = await Self.readOnlyModem()

    await modem.setModemRecords([AllLinkRecord(flags: [.inUse, .usedBefore, .controller], group: 1, address: Example.outlet, data1: 0x01)])

    let network = DeviceNetwork(modem: modem, catalog: nil, clock: TestClock())
    let target = try await TransferTarget.read(from: network)

    #expect(target.address == Example.oldModem)
    #expect(target.records == [Example.record(.controller, group: 1, Example.outlet, data: [0x01, 0x00, 0x00])])
    #expect(writes.all == [])

  }

  @Test func readsAHubProsModemAddressAndAsksForReadsOnly() async throws {

    let http = HubProNetworkTests.unit()
    let network = HubProNetwork(transport: HubProTransport(host: HubProUnit.host, httpClient: http), catalog: ControlExample.catalog, clock: TestClock(), now: { Date(timeIntervalSince1970: 1_000) })
    let target = try #require(await TransferTarget.read(hubPro: network))

    #expect(target.address == InsteonAddress(0xAA, 0xBB, 0xCC))
    #expect(target.records == nil)
    #expect(await http.sent.allSatisfy { $0.hasPrefix("GET ") })

  }

  /// A modem that records anything sent to it that isn't a read of its own database.
  static func readOnlyModem() async -> (InMemoryModem, WriteWatch) {

    let modem = InMemoryModem()
    let writes = WriteWatch()

    await modem.setBeforeOperation { (operation: InMemoryModem.Operation) async throws -> Void in

      switch operation {
      case .readModemDatabase:
        break
      case .send, .standardRequest, .extendedRequest, .sendAllLinkCommand:
        writes.add("\(operation)")
      }

    }

    return (modem, writes)

  }

}
