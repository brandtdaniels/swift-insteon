import Foundation
@testable import InsteonCore
import InsteonDeviceCatalog
import InsteonLinking
import InsteonLinkingTestSupport
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonService

/// Removing a device that is still in scenes: the plan refuses and lists the scenes, unless the request
/// asks to cascade, and then the same plan, the same fingerprint and the same apply take the device out
/// of the scenes the modem controls and unlink it. Every device and product is made up, and the modem is
/// in memory.
@Suite(.timeLimit(.minutes(1)))
struct LinkRemovalScenesTests {
  let modemAddress = InsteonAddress(0x11, 0x22, 0x33)
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let porch = InsteonAddress(0x4D, 0x5E, 0x6F)
  let identity = ReportedIdentity(category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45)

  /// A made-up catalog: one dimmer whose links to a Hub are the modem controlling `controllerGroup` and responding to
  /// group 1.
  private static func catalog(controllerGroup: UInt8 = 0x00) -> DeviceCatalog {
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
        DeviceLifecycle.HubLinking.Leg(modemRole: .controller, modemGroup: AllLinkGroupNumber(rawValue: controllerGroup), deviceGroup: 0x01),
        DeviceLifecycle.HubLinking.Leg(modemRole: .responder, modemGroup: 0x01, deviceGroup: 0x01)
      ]))
    )
    return DeviceCatalog(profiles: [profile], commandSets: [CommandSet(id: "madeUpDimmer", name: "Made-Up Dimmer", summary: "A made-up command set.", groupTypes: [load])])
  }

  private func controller(_ group: UInt8, naming address: InsteonAddress) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xE2), group: AllLinkGroupNumber(rawValue: group), address: address, data1: 0, data2: 0, data3: 0)
  }

  private func responder(_ group: UInt8, naming address: InsteonAddress, data: [UInt8] = [0xFF, 0x1F, 0x01]) -> AllLinkRecord {
    AllLinkRecord(flags: AllLinkRecordFlags(rawValue: 0xA2), group: AllLinkGroupNumber(rawValue: group), address: address, data1: data[0], data2: data[1], data3: data[2])
  }

  /// A lamp linked as the catalog says (the modem controls `linkGroup`, the lamp's group 1 reaches the modem) that is a member
  /// of each scene the modem controls in `scenes`, and, when `controlledBy` is not empty, a member of each group the porch
  /// controls. A lamp that controls the groups in `controls` has the porch answering them.
  private func modem(linkGroup: UInt8 = 0, scenes: [UInt8] = [], controlledBy: [UInt8] = [], controls: [UInt8] = []) async -> InMemoryModem {
    let modem = InMemoryModem()
    await modem.setEngine(.i2cs, of: lamp)
    await modem.setEngine(.i2cs, of: porch)
    // The modem knows the porch too, so the lamp's records of the porch are not orphans.
    await modem.setModemRecords([controller(linkGroup, naming: lamp), responder(1, naming: lamp), controller(0, naming: porch)] + scenes.map { controller($0, naming: lamp) })
    var lampRecords: [UInt16: AllLinkRecord] = [0x0FFF: responder(linkGroup, naming: modemAddress), 0x0FF7: controller(1, naming: modemAddress)]
    var next: UInt16 = 0x0FEF
    for scene in scenes {
      lampRecords[next] = responder(scene, naming: modemAddress)
      next -= 8
    }
    for group in controlledBy {
      lampRecords[next] = responder(group, naming: porch)
      next -= 8
    }
    for group in controls {
      lampRecords[next] = controller(group, naming: porch)
      next -= 8
    }
    await modem.setDatabase(lampRecords, of: lamp)
    // The porch answers the modem's group 0, so the modem's record of it has its other half.
    var porchRecords: [UInt16: AllLinkRecord] = [0x0FFF: responder(0, naming: modemAddress)]
    var porchSlot: UInt16 = 0x0FF7
    for group in controlledBy {
      porchRecords[porchSlot] = controller(group, naming: lamp)
      porchSlot -= 8
    }
    for group in controls {
      porchRecords[porchSlot] = responder(group, naming: lamp)
      porchSlot -= 8
    }
    await modem.setDatabase(porchRecords, of: porch)
    return modem
  }

  private func service(_ modem: any LinkingModem, clock: WallClock = WallClock("2026-11-30T10:00:00Z"), catalog: DeviceCatalog = LinkRemovalScenesTests.catalog()) -> InsteonService {
    let network = DeviceNetwork(modem: modem, catalog: catalog, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: identity, porch: identity])), now: { clock.now })
    return InsteonService(network: network, now: { clock.now })
  }

  private func remove(cascade: Bool = false) -> LinkChange { LinkChange(action: .remove, device: lamp, method: .database, cascade: cascade) }

  private func consent(_ plan: LinkPlan) -> DatabaseLinkConsent {
    DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: plan.id ?? "")
  }

  private func read(_ modem: InMemoryModem, catalog: DeviceCatalog = LinkRemovalScenesTests.catalog()) async throws -> InsteonService {
    let service = service(modem, catalog: catalog)
    _ = try await service.refreshScenes()
    return service
  }

  private static func hasAddress(_ text: String) -> Bool {
    text.range(of: #"[0-9A-Fa-f]{2}\.[0-9A-Fa-f]{2}\.[0-9A-Fa-f]{2}"#, options: .regularExpression) != nil
  }

  // MARK: The guard

  @Test func refusesToRemoveADeviceThatIsStillInScenesAndListsThemByNumber() async throws {
    let memory = await modem(scenes: [3, 5])
    let service = try await read(memory)
    let writes = await memory.writes.count

    let plan = try await service.planLink(remove()).plan

    #expect(plan.refusals.map(\.code) == [.deviceInScenes])
    // What the removal would do is said too, so a client can decide before it asks again with cascade.
    #expect(plan.warnings.map(\.code) == [.removesEveryLink])
    #expect(plan.scenes == [
      LinkPlanScene(number: 3, role: .member, controlledBy: .modem, isRemoved: false),
      LinkPlanScene(number: 5, role: .member, controlledBy: .modem, isRemoved: false)
    ])
    #expect(plan.refusals.first?.detail?.contains("3") == true && plan.refusals.first?.detail?.contains("5") == true)
    #expect(!Self.hasAddress(plan.refusals.first?.detail ?? ""))
    #expect(plan.steps.isEmpty)
    #expect(plan.id == nil)
    #expect(plan.requiredConsent == nil)
    #expect(!plan.isApplicable)
    #expect(await memory.writes.count == writes)
  }

  @Test func listsTheScenesAnotherDeviceControlsAndTheOnesTheDeviceControlsItself() async throws {
    let memory = await modem(scenes: [3], controlledBy: [7], controls: [9])
    let service = try await read(memory)

    let plan = try await service.planLink(remove()).plan

    #expect(plan.refusals.map(\.code) == [.deviceInScenes])
    #expect(plan.scenes == [
      LinkPlanScene(number: 3, role: .member, controlledBy: .modem, isRemoved: false),
      LinkPlanScene(number: 7, role: .member, controlledBy: .device, isRemoved: false),
      LinkPlanScene(number: 9, role: .source, controlledBy: .device, isRemoved: false)
    ])
  }

  @Test func doesNotCountTheLinksTheCatalogGivesTheDeviceAsScenes() async throws {
    let memory = await modem()
    let service = try await read(memory)

    let plan = try await service.planLink(remove()).plan

    // The modem controls group 0 for the lamp and the lamp controls group 1 with only the modem answering: no scene.
    #expect(plan.scenes.isEmpty)
    #expect(plan.refusals.isEmpty)
    #expect(plan.isApplicable)
    #expect(!plan.warnings.map(\.code).contains(.removesFromScenes))
  }

  @Test func doesNotCountAGroupTheCatalogsLinkNamesEvenWhenItIsNotGroupZero() async throws {
    let catalog = Self.catalog(controllerGroup: 4)
    let memory = await modem(linkGroup: 4)
    let service = try await read(memory, catalog: catalog)

    let plan = try await service.planLink(remove()).plan

    #expect(plan.scenes.isEmpty)
    #expect(plan.isApplicable)
  }

  @Test func doesNotCountGroupZeroAsASceneWhenTheCatalogsLinkIsAnotherGroup() async throws {
    // A device `insteon link` put in the modem's default group is linked, not in a scene.
    let memory = await modem(linkGroup: 4, scenes: [0])
    let service = try await read(memory, catalog: Self.catalog(controllerGroup: 4))

    let plan = try await service.planLink(remove()).plan

    #expect(plan.scenes.isEmpty)
    #expect(plan.isApplicable)
  }

  @Test func countsTheCatalogsLinkGroupAsASceneWhenAnotherDeviceJoinedIt() async throws {
    let memory = await modem(linkGroup: 4)
    await memory.setModemRecords(await memory.modemRecords + [controller(4, naming: porch)])
    var porchRecords: [UInt16: AllLinkRecord] = [0x0FFF: responder(0, naming: modemAddress), 0x0FF7: responder(4, naming: modemAddress)]
    porchRecords[0x0FF7] = responder(4, naming: modemAddress)
    await memory.setDatabase(porchRecords, of: porch)
    let service = try await read(memory, catalog: Self.catalog(controllerGroup: 4))

    let plan = try await service.planLink(remove()).plan

    #expect(plan.refusals.map(\.code) == [.deviceInScenes])
    #expect(plan.scenes == [LinkPlanScene(number: 4, role: .member, controlledBy: .modem, isRemoved: false)])
  }

  @Test func changesThePlanIdWhenARecordThatFlipsAGroupBetweenTheHubLinkAndASceneChanges() async throws {
    let catalog = Self.catalog(controllerGroup: 4)
    let alone = try await read(await modem(linkGroup: 4), catalog: catalog)
    let shared = await modem(linkGroup: 4)
    await shared.setModemRecords(await shared.modemRecords + [controller(4, naming: porch)])
    await shared.setDatabase([0x0FFF: responder(0, naming: modemAddress), 0x0FF7: responder(4, naming: modemAddress)], of: porch)
    let sharedService = try await read(shared, catalog: catalog)

    let first = try await alone.planLink(remove(cascade: true)).plan
    let second = try await sharedService.planLink(remove(cascade: true)).plan

    // The group is the lamp's own link in the first and a scene in the second, and the plan ids differ.
    #expect(first.scenes.isEmpty)
    #expect(second.scenes.count == 1)
    #expect(first.id != nil && second.id != nil)
    #expect(first.id != second.id)
  }

  @Test func refusesADeviceTheCatalogDoesNotDescribeForEveryGroupTheModemControlsAndSaysItMayBeItsOwnLink() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)
    let backup = await service.networkBackup()

    let plan = try LinkPlan.planned(remove(), from: backup, registered: nil, modemLinkData: nil)

    #expect(plan.refusals.map(\.code) == [.deviceInScenes])
    #expect(plan.scenes == [LinkPlanScene(number: 3, role: .member, controlledBy: .modem, isRemoved: false)])
    #expect(plan.warnings.map(\.code).contains(.scenesMayIncludeHubLink))
    #expect(plan.steps.isEmpty)
    #expect(!Self.hasAddress(plan.warnings.first { $0.code == .scenesMayIncludeHubLink }?.detail ?? ""))
  }

  @Test func cascadesADeviceTheCatalogDoesNotDescribeWithoutCheckingTheScenePlannerAndNeverRefusesTheSceneRemoval() async throws {
    let memory = await modem(scenes: [3])
    // The scene planner would refuse scene 3 here, since the modem also holds a responder record of the group for the lamp.
    await memory.setModemRecords(await memory.modemRecords + [responder(3, naming: lamp)])
    let service = try await read(memory)
    let backup = await service.networkBackup()

    let plan = try LinkPlan.planned(remove(cascade: true), from: backup, registered: nil, modemLinkData: nil)

    #expect(plan.isApplicable)
    #expect(plan.refusals.isEmpty)
    #expect(plan.scenes == [LinkPlanScene(number: 3, role: .member, controlledBy: .modem, isRemoved: true)])
    #expect(plan.warnings.map(\.code).contains(.scenesMayIncludeHubLink))
    let removes = plan.warnings.first { $0.code == .removesFromScenes }
    #expect(removes?.detail?.contains("could not be checked") == true)
  }

  @Test func countsALinkGroupAsASceneWhenAnotherDeviceIsInItWithNoResponderHalfForTheListingToSee() async throws {
    let memory = await modem(linkGroup: 4)
    // The modem holds a record of the porch in the group; the porch's database holds none and was not read.
    await memory.setModemRecords(await memory.modemRecords + [controller(4, naming: porch)])
    let service = try await read(memory, catalog: Self.catalog(controllerGroup: 4))

    let plan = try await service.planLink(remove()).plan

    #expect(plan.refusals.map(\.code) == [.deviceInScenes])
    #expect(plan.scenes == [LinkPlanScene(number: 4, role: .member, controlledBy: .modem, isRemoved: false)])
  }

  @Test func guardsOnlyARemovalThatWouldWriteSomething() async throws {
    let memory = await modem(controlledBy: [7])
    // The lamp and the modem hold nothing of each other, but the porch's scene 7 still has the lamp.
    await memory.setModemRecords([controller(0, naming: porch)])
    await memory.setDatabase([0x0FFF: responder(7, naming: porch)], of: lamp)
    let service = try await read(memory)

    let plan = try await service.planLink(remove()).plan

    #expect(plan.warnings.map(\.code) == [.notLinked])
    #expect(plan.refusals.isEmpty)
    #expect(plan.steps.isEmpty)
  }

  @Test func leavesAnAdditionAndItsConsentOptionAlone() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)

    let plain = try await service.planLink(LinkChange(action: .add, device: lamp, method: .database)).plan
    let asked = try await service.planLink(LinkChange(action: .add, device: lamp, method: .database, cascade: true)).plan

    #expect(plain == asked.withChange(plain.change))
    #expect(asked.scenes.isEmpty)
  }

  // MARK: The cascade

  @Test func foldsTheRemovalFromEachSceneIntoTheSamePlanWhenAskedAndNamesThePlanByTheSameFingerprint() async throws {
    let memory = await modem(scenes: [3, 5])
    let service = try await read(memory)

    let plan = try await service.planLink(remove(cascade: true)).plan

    #expect(plan.isApplicable)
    #expect(plan.refusals.isEmpty)
    #expect(plan.scenes == [
      LinkPlanScene(number: 3, role: .member, controlledBy: .modem, isRemoved: true),
      LinkPlanScene(number: 5, role: .member, controlledBy: .modem, isRemoved: true)
    ])
    #expect(plan.warnings.map(\.code) == [.removesEveryLink, .removesFromScenes])
    #expect(!Self.hasAddress(plan.warnings.last?.detail ?? ""))
    // The writes: every modem record of the device (the link, the two scenes), then every device record.
    #expect(plan.steps.map(\.kind) == [.removeModemRecord, .removeModemRecord, .removeModemRecord, .removeModemRecord, .removeDeviceRecord, .removeDeviceRecord, .removeDeviceRecord, .removeDeviceRecord])
    #expect(plan.id == plan.databasePlan?.fingerprint)
    #expect(plan.requiredConsent == DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: plan.id ?? ""))
    #expect(await service.openLinkPlan(plan.id ?? "") == plan)
  }

  @Test func takesEveryStepOfTheSceneRemovalFromTheScenePlannerAndNoneItDoesNotMake() async throws {
    let memory = await modem(scenes: [3, 5])
    let service = try await read(memory)
    let link = try await service.planLink(remove(cascade: true)).plan

    for scene in [UInt8(3), 5] {
      let scenePlan = try await service.planSceneMembership(SceneMembershipChange(scene: scene, additions: [], removals: [.init(device: lamp)])!).plan
      #expect(scenePlan.isApplicable)
      for step in scenePlan.steps {
        let target: LinkEndpoint = step.endpoint
        let matches = link.steps.filter { linked in
          linked.kind.rawValue == step.kind.rawValue && linked.target == target && linked.record.group == step.record.group && linked.record.address == step.record.address
            && linked.record.isController == step.record.isController && linked.record.memoryAddress == step.record.memoryAddress
        }
        #expect(matches.count == 1, "scene \(scene)'s \(step.kind) is one step of the link plan")
      }
    }
  }

  @Test func appliesTheCascadeWithOneConsentAndLeavesTheDeviceInNoSceneAndUnlinked() async throws {
    let memory = await modem(scenes: [3, 5])
    let service = try await read(memory)
    let plan = try await service.planLink(remove(cascade: true)).plan
    let events = await service.events()

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .applied)
    #expect(application.result.mismatches.isEmpty)
    #expect(application.result.steps.map(\.outcome).allSatisfy { $0 == .written || $0 == .unverifiable })
    #expect(application.isCacheReloaded)
    #expect(await memory.modemRecords.allSatisfy { $0.address != lamp })
    #expect(await memory.modemRecords.contains { $0.address == porch })
    #expect(Set(await memory.writes.map(\.device)) == [lamp])
    #expect(await service.scenes().scenes.allSatisfy { scene in !scene.members.contains { $0.address == lamp } })
    var reader = events.makeAsyncIterator()
    guard case let .linkChanged(changed)? = try await reader.next() else { Issue.record("expected a linkChanged event"); return }
    #expect(changed.device == lamp)
    #expect(changed.outcome == .applied)
    #expect(changed.stepsMade == plan.steps.count)
  }

  @Test func readsAndWritesOnlyTheDeviceAndTheModemWhenItAppliesTheCascade() async throws {
    let memory = await modem(scenes: [3], controlledBy: [7])
    let service = try await read(memory)
    let plan = try await service.planLink(remove(cascade: true)).plan
    let porchReads = await memory.databaseReads[porch] ?? 0

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    #expect(application.outcome == .applied)
    #expect(application.result.changedDevices == [lamp])
    #expect(await memory.databaseReads[porch] ?? 0 == porchReads)
    #expect(Set(await memory.writes.map(\.device)) == [lamp])
  }

  @Test func leavesTheScenesAnotherDeviceControlsAndSaysSoInTheSamePlan() async throws {
    let memory = await modem(scenes: [3], controlledBy: [7], controls: [9])
    let service = try await read(memory)

    let plan = try await service.planLink(remove(cascade: true)).plan

    #expect(plan.isApplicable)
    #expect(plan.scenes == [
      LinkPlanScene(number: 3, role: .member, controlledBy: .modem, isRemoved: true),
      LinkPlanScene(number: 7, role: .member, controlledBy: .device, isRemoved: false),
      LinkPlanScene(number: 9, role: .source, controlledBy: .device, isRemoved: false)
    ])
    #expect(plan.warnings.map(\.code) == [.removesEveryLink, .removesFromScenes, .scenesLeftInPlace])
    #expect(!Self.hasAddress(plan.warnings.last?.detail ?? ""))
    #expect(plan.warnings.last?.detail?.contains("7") == true && plan.warnings.last?.detail?.contains("9") == true)

    _ = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))

    // The porch's database and the lamp's records of the porch's scenes are as they were.
    #expect(await memory.record(of: porch, at: 0x0FF7) == controller(7, naming: lamp))
    #expect(await memory.record(of: porch, at: 0x0FEF) == responder(9, naming: lamp))
    #expect(Set(await memory.writes.map(\.device)) == [lamp])
  }

  @Test func refusesTheCascadeWhenTheSceneRemovalRefusesAndSaysWhichScene() async throws {
    let memory = await modem(scenes: [3])
    // The modem also holds a responder record of group 3 for the lamp, which deleting its controller record would remove too.
    await memory.setModemRecords(await memory.modemRecords + [responder(3, naming: lamp)])
    let service = try await read(memory)

    let plan = try await service.planLink(remove(cascade: true)).plan

    #expect(plan.refusals.map(\.code) == [.sceneRemovalRefused])
    #expect(plan.refusals.first?.detail?.contains("scene 3") == true)
    #expect(plan.refusals.first?.detail?.contains("unexpectedDatabaseLayout") == true)
    #expect(!Self.hasAddress(plan.refusals.first?.detail ?? ""))
    #expect(plan.scenes.map(\.isRemoved) == [false])
    #expect(plan.steps.isEmpty)
    #expect(plan.id == nil)
    #expect(plan.requiredConsent == nil)
  }

  @Test func refusesACascadeWhoseSceneRemovalMakesAStepTheUnlinkDoesNot() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)
    let plan = try await service.planLink(remove(cascade: true)).plan
    let backup = await service.networkBackup()
    let registered = await DeviceRegistry(catalog: Self.catalog(), snapshot: DeviceRegistrySnapshot(identities: [lamp: identity])).device(lamp)

    // The unlink's own steps cover the scene's.
    #expect(LinkPlan.sceneRemovalRefusal(3, of: lamp, in: plan.steps, from: backup, registered: registered, modemLinkData: nil) == nil)
    // Without the step that deletes the modem's record of the scene, or the one that clears the device's, they don't.
    for index in plan.steps.indices where plan.steps[index].record.group == 3 {
      var fewer = plan.steps
      fewer.remove(at: index)
      #expect(LinkPlan.sceneRemovalRefusal(3, of: lamp, in: fewer, from: backup, registered: registered, modemLinkData: nil)?.contains("not among the steps") == true)
    }
  }

  @Test func warnsThatTheSceneListMayBeIncompleteWhenADeviceWasNotReadWhole() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)
    var backup = await service.networkBackup()
    let silent = InsteonAddress(0x7A, 0x8B, 0x9C)
    backup = NetworkBackup(createdAt: backup.createdAt, source: backup.source, modem: backup.modem, devices: backup.devices + [BackupDevice(address: silent, unreadable: BackupUnreadable(reason: .notCached))])
    let registered = await DeviceRegistry(catalog: Self.catalog(), snapshot: DeviceRegistrySnapshot(identities: [lamp: identity])).device(lamp)

    for cascade in [false, true] {
      let plan = try LinkPlan.planned(remove(cascade: cascade), from: backup, registered: registered, modemLinkData: nil)
      #expect(plan.warnings.map(\.code).contains(.scenesMayBeIncomplete), "cascade \(cascade)")
      let incomplete = plan.warnings.first { $0.code == .scenesMayBeIncomplete }
      #expect(incomplete?.device == nil)
      #expect(incomplete?.detail?.contains("scenes whose controllers could not be read") == true)
      #expect(!Self.hasAddress(incomplete?.detail ?? ""))
    }
    // A removal that finds every device read whole says nothing of the kind.
    let whole = try await service.planLink(remove(cascade: true)).plan
    #expect(!whole.warnings.map(\.code).contains(.scenesMayBeIncomplete))
  }

  @Test func asksForNothingMoreOfARemovalThatIsInNoSceneWhetherOrNotItCascades() async throws {
    let memory = await modem()
    let service = try await read(memory)

    let plain = try await service.planLink(remove()).plan
    let asked = try await service.planLink(remove(cascade: true)).plan

    #expect(plain.scenes.isEmpty)
    #expect(plain.steps.map(\.kind) == [.removeModemRecord, .removeModemRecord, .removeDeviceRecord, .removeDeviceRecord])
    #expect(plain.warnings.map(\.code) == [.removesEveryLink])
    #expect(asked.id == plain.id)
    #expect(asked.steps == plain.steps)
    #expect(asked.warnings == plain.warnings)
  }

  // MARK: Applying keeps every safety rule

  @Test func closesACascadePlanAsStaleAndWritesNothingWhenAnotherSceneJoinedTheDeviceAfterThePlan() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)
    let plan = try await service.planLink(remove(cascade: true)).plan
    await memory.setModemRecords(await memory.modemRecords + [controller(6, naming: lamp)])

    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }

    #expect(await memory.writes.isEmpty)
    await #expect(throws: ServiceControlError.planStale) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
    // The service forgot its copies, so a plan made again from them is not this plan.
    let again = try await service.planLink(remove(cascade: true)).plan
    #expect(!again.isApplicable)
    #expect(again.id != plan.id)
  }

  @Test func writesNothingWithoutConsentThatNamesTheCascadePlan() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)
    let plan = try await service.planLink(remove(cascade: true)).plan
    let id = plan.id ?? ""

    await #expect(throws: ServiceControlError.consentRequired) { try await service.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: false, readFingerprint: id)) }
    await #expect(throws: ServiceControlError.consentMismatch) { try await service.applyLink(planId: id, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: "sha256:" + String(repeating: "0", count: 64))) }

    #expect(await memory.writes.isEmpty)
    #expect(try await service.applyLink(planId: id, consent: consent(plan)).isComplete)
  }

  @Test func usesACascadePlanOnceAndReportsAnIncompleteApplyWithoutAnAddress() async throws {
    let memory = await modem(scenes: [3])
    let service = try await read(memory)
    let plan = try await service.planLink(remove(cascade: true)).plan
    await memory.setForgetful(lamp)

    let application = try await service.applyLink(planId: plan.id ?? "", consent: consent(plan))
    let writes = await memory.writes.count

    #expect(application.outcome == .incomplete)
    #expect(!Self.hasAddress(application.message ?? ""))
    #expect(!Self.hasAddress(application.interruption.map { "\($0)" } ?? ""))
    await #expect(throws: ServiceControlError.planAlreadyApplied) { try await service.applyLink(planId: plan.id ?? "", consent: consent(plan)) }
    #expect(await memory.writes.count == writes)
  }
}

private extension LinkPlan {
  /// The plan as it would be for another change, so two plans can be compared by what they say apart from the request.
  func withChange(_ change: LinkChange) -> LinkPlan {
    var copy = self
    copy.change = change
    return copy
  }
}
