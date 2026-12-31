import Foundation
import InsteonCore
import InsteonDeviceCatalog
import InsteonLinking
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// Planning a device's link or unlink in the service: from the cached ALL-Link databases and the
/// catalog, sending nothing, and keeping the plan in memory for five minutes on the injected clock.
@Suite(.timeLimit(.minutes(1)))
struct LinkPlanServiceTests {
  let modemAddress = InsteonAddress(0x11, 0x22, 0x33)
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let stranger = InsteonAddress(0x4D, 0x5E, 0x6F)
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

  private func controller(_ group: UInt8, naming address: InsteonAddress) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xE2), group: AllLinkGroupNumber(rawValue: group), address: address, data1: 0, data2: 0, data3: 0)
  }

  private func responder(_ group: UInt8, naming address: InsteonAddress, data: [UInt8] = [0xFF, 0x1C, 0x01]) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xA2), group: AllLinkGroupNumber(rawValue: group), address: address, data1: data[0], data2: data[1], data3: data[2])
  }

  /// A modem and a lamp that hold a record of each other for group 3 only: the lamp's database has no free slot.
  private func modem(linked: Bool = false) async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setModemRecords(linked ? [controller(0, naming: lamp), responder(1, naming: lamp), controller(3, naming: lamp)] : [controller(3, naming: lamp)])
    var records: [UInt16: AllLinkRecord] = [0x0FFF: responder(3, naming: modemAddress, data: [0xFF, 0x1F, 0x01])]
    if linked {
      records[0x0FF7] = responder(0, naming: modemAddress)
      records[0x0FEF] = controller(1, naming: modemAddress)
    } else {
      records[0x0FF7] = controller(1, naming: modemAddress)
    }
    await modem.setDatabase(records, of: lamp)
    return modem
  }

  private func service(_ modem: InMemoryModem, clock: WallClock) -> InsteonService {
    let network = DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: identity]), devices: [lamp: NetworkDeviceState(engine: .i2cs)]), now: { clock.now })
    return InsteonService(network: network, now: { clock.now })
  }

  private func add(_ device: InsteonAddress) -> LinkChange { LinkChange(action: .add, device: device, method: .database) }
  private func remove(_ device: InsteonAddress, cascade: Bool = false) -> LinkChange { LinkChange(action: .remove, device: device, method: .database, cascade: cascade) }

  @Test func identifiesAnAddressItHasNeverHeardOfSoThatDeviceCanThenBePlanned() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let modem = await modem()
    // Neither the modem's records nor the service's cache names the lamp.
    await modem.setModemRecords([])
    await modem.setIdentity(SetButtonPressed(sender: lamp, role: .responder, category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45))
    let network = DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(), now: { clock.now })
    let service = InsteonService(network: network, now: { clock.now })

    await #expect(throws: ServiceControlError.unknownDevice) { try await service.execute(ServiceCommand(address: lamp, action: .status)) }
    await #expect(throws: ServiceControlError.unknownDevice) { try await service.execute(ServiceCommand(address: lamp, action: .identify)) }
    _ = try await service.execute(ServiceCommand(address: lamp, action: .identify, mayAddDevice: true))
    _ = try await service.refreshScenes()
    let receipt = try await service.planLink(add(lamp))

    #expect(try await service.devices().map(\.address).contains(lamp))
    #expect(!receipt.plan.refusals.map(\.code).contains(.notIdentified))
    #expect(!receipt.plan.refusals.map(\.code).contains(.databaseNotCached))
  }

  @Test func listsNoDeviceForAnAddressThatDoesNotAnswerItsIdentification() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let modem = await modem()
    await modem.setModemRecords([])
    let silent = stranger
    await modem.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.destination == silent { throw ModemError.deviceTimedOut(silent) }
    }
    let network = DeviceNetwork(modem: modem, catalog: Self.catalog, snapshot: NetworkSnapshot(), now: { clock.now })
    let service = InsteonService(network: network, now: { clock.now })

    await #expect(throws: (any Error).self) { try await service.execute(ServiceCommand(address: silent, action: .identify, mayAddDevice: true)) }

    #expect(try await service.devices().isEmpty)
    #expect(await service.health().unansweredDevices == 0)
  }

  @Test func plansAnAddFromTheCachedDatabasesAndTheCatalogAndSendsNothing() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let modem = await modem()
    let service = service(modem, clock: clock)
    _ = try await service.refreshScenes()
    let reads = (await modem.modemDatabaseReads, await modem.databaseReads[lamp])
    let sent = await modem.writes.count

    let receipt = try await service.planLink(add(lamp))

    #expect(receipt.plan.isApplicable)
    #expect(receipt.plan.change == add(lamp))
    // The lamp's cached database holds no free slot, so the end moves down one slot first.
    #expect(receipt.plan.steps.map(\.kind) == [.markEndOfDatabase, .addDeviceRecord, .addModemRecord, .addModemRecord])
    #expect(receipt.plan.steps.map(\.target) == [.device(lamp), .device(lamp), .modem, .modem])
    #expect(receipt.plan.steps[1].record.data == [0xFF, 0x1C, 0x01])
    #expect(receipt.plan.steps[0].risks == [.movesEndOfDatabase])
    #expect(receipt.plan.devices.map(\.address) == [lamp])
    #expect(receipt.plan.devices.first?.acceptsRemoteWrite == true)
    #expect(receipt.plan.id?.hasPrefix("sha256:") == true)
    #expect(receipt.plan.requiredConsent == DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: receipt.plan.id!))
    #expect(receipt.plan.refusals.isEmpty)
    #expect(await modem.modemDatabaseReads == reads.0)
    #expect(await modem.databaseReads[lamp] == reads.1)
    #expect(await modem.writes.count == sent)
    #expect(await modem.linkingSteps.isEmpty)
    #expect(await modem.modemDeletions == 0)
    #expect(await modem.extendedRequests.isEmpty)
  }

  @Test func plansARemoveWithEveryLinkItWouldRemoveAsARiskAndTheModemsRecordsFirst() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let service = service(await modem(linked: true), clock: clock)
    _ = try await service.refreshScenes()

    // The lamp is in scene 3, so the removal cascades.
    let receipt = try await service.planLink(remove(lamp, cascade: true))

    // Every record of a link between the device and the modem goes, the group 3 scene's among them.
    let kinds = receipt.plan.steps.map(\.kind)
    #expect(kinds.prefix(while: { $0 == .removeModemRecord }).count == 3)
    #expect(kinds.suffix(3) == [.removeDeviceRecord, .removeDeviceRecord, .removeDeviceRecord])
    #expect(receipt.plan.steps.allSatisfy { $0.risks.contains(.removesLink) })
    // An i2CS device rejects the modem once its last record of it is gone.
    #expect(receipt.plan.steps.last?.risks.contains(.rejectsModemOnceUnlinked) == true)
    #expect(receipt.plan.steps.dropLast().allSatisfy { !$0.risks.contains(.rejectsModemOnceUnlinked) })
    #expect(receipt.plan.warnings.map(\.code).contains(.removesEveryLink))
    #expect(receipt.plan.steps.allSatisfy { $0.isRemoval })
    #expect(receipt.plan.isApplicable)
  }

  @Test func refusesADeviceWhoseDatabaseWasNeverReadAndKeepsNoPlan() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let service = service(await modem(), clock: clock)

    let receipt = try await service.planLink(add(lamp))

    // Nothing was read, so both copies are missing, and a finding about the modem names no device.
    #expect(receipt.plan.refusals.map(\.code) == [.databaseNotCached, .databaseNotCached])
    #expect(receipt.plan.refusals.map(\.device) == [nil, lamp])
    #expect(!receipt.plan.isApplicable)
    #expect(receipt.plan.id == nil)
    #expect(receipt.plan.requiredConsent == nil)
    #expect(receipt.plan.steps.isEmpty)
  }

  @Test func saysWhyAReadLeftADeviceUnreadInsteadOfNotCached() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let modem = await modem()
    // An i2CS device that isn't linked to the modem turns it away.
    await modem.setUnlinked(lamp)
    let unlinked = service(modem, clock: clock)
    _ = try await unlinked.refreshScenes()

    let receipt = try await unlinked.planLink(add(lamp))

    #expect(receipt.plan.refusals.map(\.code) == [.rejectsModem])
    #expect(receipt.plan.refusals.first?.device == lamp)
    #expect(receipt.plan.id == nil)

    let silent = await self.modem()
    let echoing = lamp
    await silent.setBeforeOperation { operation in
      if case let .standardRequest(message) = operation, message.destination == echoing { throw ModemStoppedEchoing(device: echoing, command: .sendMessage) }
    }
    let quiet = service(silent, clock: clock)
    _ = try await quiet.refreshScenes()

    #expect(try await quiet.planLink(add(lamp)).plan.refusals.map(\.code) == [.databaseNotCached])
  }

  @Test func refusesAnAddressTheServiceHasNoIdentityFor() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let service = service(await modem(), clock: clock)
    _ = try await service.refreshScenes()

    let receipt = try await service.planLink(add(stranger))

    #expect(receipt.plan.refusals.map(\.code) == [.notIdentified, .databaseNotCached])
    #expect(receipt.plan.devices.map(\.address) == [stranger])
    #expect(receipt.plan.devices.first?.acceptsRemoteWrite == false)
  }

  @Test func saysAnEmptyPlanIsAlreadyLinkedOrNotLinkedAndKeepsNoPlanForIt() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let linked = service(await modem(linked: true), clock: clock)
    _ = try await linked.refreshScenes()

    let again = try await linked.planLink(add(lamp))

    #expect(again.plan.isEmpty)
    #expect(again.plan.warnings.map(\.code) == [.alreadyLinked])
    #expect(!again.plan.isApplicable)
    #expect(again.plan.requiredConsent == nil)
    #expect(again.plan.linksInPlace.count == 4)
    // A plan with no steps has no identifier, so nothing names it to apply.
    #expect(again.plan.id == nil)

    let unlinked = service(await modem(), clock: clock)
    _ = try await unlinked.refreshScenes()
    // The lamp holds no record of a link the catalog gives, but a plan to remove finds the records of the modem it has.
    let gone = try await unlinked.planLink(remove(lamp, cascade: true))

    #expect(gone.plan.steps.map(\.kind) == [.removeModemRecord, .removeDeviceRecord, .removeDeviceRecord])
  }

  @Test func removingADeviceThatHoldsNoRecordOfTheModemGivesAnEmptyPlanWithTheWarningNotLinked() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let modem = InMemoryModem()
    // The lamp's database holds a record of another device only, and the modem holds none for the lamp.
    await modem.setModemRecords([controller(3, naming: stranger)])
    await modem.setDatabase([0x0FFF: controller(1, naming: stranger)], of: lamp)
    let service = service(modem, clock: clock)
    _ = try await service.refreshScenes()

    let receipt = try await service.planLink(remove(lamp))

    #expect(receipt.plan.refusals.isEmpty)
    #expect(receipt.plan.isEmpty)
    #expect(receipt.plan.warnings.map(\.code) == [.notLinked])
    #expect(receipt.plan.id == nil)
    #expect(!receipt.plan.isApplicable)
  }

  @Test func expiresThePlanFiveMinutesAfterItWasMadeByTheInjectedClock() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let service = service(await modem(), clock: clock)
    _ = try await service.refreshScenes()

    let receipt = try await service.planLink(add(lamp))
    let id = try #require(receipt.plan.id)

    #expect(receipt.expiresAt == clock.now.addingTimeInterval(300))
    #expect(await service.openLinkPlan(id) == receipt.plan)
    clock.advance(by: 299)
    #expect(await service.openLinkPlan(id) == receipt.plan)
    clock.advance(by: 1)
    #expect(await service.openLinkPlan(id) == nil)
  }

  @Test func planningTheSamePlanAgainRestartsItsFiveMinutes() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let service = service(await modem(), clock: clock)
    _ = try await service.refreshScenes()
    let first = try await service.planLink(add(lamp))
    clock.advance(by: 200)

    let second = try await service.planLink(add(lamp))
    clock.advance(by: 200)

    #expect(second.plan.id == first.plan.id)
    #expect(second.expiresAt == first.expiresAt.addingTimeInterval(200))
    #expect(await service.openLinkPlan(first.plan.id ?? "") != nil)
  }

  @Test func doesNotTakeTheAdmissionGateSoItNeverMakesAnOperationRefuse() async throws {
    let clock = WallClock("2026-11-30T10:00:00Z")
    let service = service(await modem(), clock: clock)
    _ = try await service.refreshScenes()

    _ = try await service.planLink(add(lamp))

    _ = try await service.refreshScenes()
  }
}
