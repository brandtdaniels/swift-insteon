import InsteonCore
import InsteonDeviceCatalog
import InsteonProtocol
import InsteonService
import Testing

@testable import InsteonDemo

/// The service the app runs on when no Hub is at hand.
@Suite(.timeLimit(.minutes(1)))
struct DemoNetworkTests {
  @Test func listsEveryDemoDeviceWithAnInventedProductName() async throws {
    let devices = try await DemoNetwork.make().devices()

    #expect(devices.count == DemoNetwork.devices.count)
    #expect(devices.allSatisfy { $0.productName?.hasPrefix("Demo ") == true })
    #expect(devices.allSatisfy { $0.canTurnOnAndOff })
  }

  @Test func aCommandReachesTheDeviceAndTheListReadsItBack() async throws {
    let service = DemoNetwork.make()

    _ = try await service.execute(ServiceCommand(address: DemoNetwork.lamp, action: .on))
    let level = try await service.devices().first { $0.address == DemoNetwork.lamp }?.value

    #expect(level == 0xFF)
  }

  @Test func statusReadsTheLevelTheDeviceHolds() async throws {
    let service = DemoNetwork.make()
    _ = try await service.execute(ServiceCommand(address: DemoNetwork.lamp, action: .on, levelPercent: 50))

    let receipt = try await service.execute(ServiceCommand(address: DemoNetwork.lamp, action: .status))

    #expect(receipt.outcome == .read)
    #expect(receipt.status != nil)
    #expect((0x7F...0x80).contains(try await service.devices().first { $0.address == DemoNetwork.lamp }?.value ?? 0))
  }
}

/// The scenes the app lists and runs on the demo network.
@Suite(.timeLimit(.minutes(1)))
struct DemoNetworkSceneTests {
  @Test func readingTheDatabasesListsAWritableSceneWithItsMembersAndTheirStoredData() async throws {
    let listing = try await DemoNetwork.make().refreshScenes()

    let scene = try #require(listing.scenes.first { $0.number == 20 })
    #expect(scene.isWritable)
    #expect(Set(scene.members.map(\.address)) == [DemoNetwork.lamp, DemoNetwork.ceiling])
    #expect(scene.members.allSatisfy { $0.data == [0xFF, 0x1F, 0x01] })
    #expect(listing.isWhole)
  }

  @Test func everyDemoSceneIsWritableAndHasMembers() async throws {
    let listing = try await DemoNetwork.make().refreshScenes()

    #expect(listing.scenes.map { AllLinkGroupNumber(rawValue: $0.number) } == DemoNetwork.scenes.map(\.group))
    #expect(listing.scenes.allSatisfy { $0.isWritable && !$0.members.isEmpty })
  }

  @Test func runningTheSceneOnTurnsItsMembersOnAndOffTurnsThemOff() async throws {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()

    // A run reads no member afterward, so each member is asked what level it holds.
    func level(_ address: InsteonAddress) async throws -> UInt8? {
      try await service.execute(ServiceCommand(address: address, action: .status)).status?.value
    }

    let on = try await service.runScene(SceneCommand(number: 20, action: .on))

    #expect(on.isComplete)
    #expect(Set(on.acknowledged) == [DemoNetwork.lamp, DemoNetwork.ceiling])
    #expect(try await level(DemoNetwork.lamp) == 0xFF)
    #expect(try await level(DemoNetwork.ceiling) == 0xFF)
    #expect(try await level(DemoNetwork.outlet) == 0x00)

    _ = try await service.runScene(SceneCommand(number: 20, action: .off))
    #expect(try await level(DemoNetwork.lamp) == 0x00)
    #expect(try await level(DemoNetwork.ceiling) == 0x00)
  }

  @Test func aSceneIsNotRunnableBeforeTheDatabasesAreRead() async throws {
    await #expect(throws: ServiceControlError.unknownScene) { try await DemoNetwork.make().runScene(SceneCommand(number: 20, action: .on)) }
  }
}

/// Changing a demo scene's members: plan from the databases the service holds, then apply on the
/// in-memory modem.
@Suite(.timeLimit(.minutes(1)))
struct DemoNetworkMembershipTests {
  private func change(add: [InsteonAddress] = [], remove: [InsteonAddress] = []) throws -> SceneMembershipChange {
    try #require(SceneMembershipChange(
      scene: 20, additions: add.map { SceneMembershipChange.Addition(device: $0, onLevel: 0x80, rampRate: 0x1F) },
      removals: remove.map { SceneMembershipChange.Removal(device: $0) }))
  }

  private func apply(_ plan: SceneMembershipPlanReceipt, on service: InsteonService) async throws -> SceneMembershipApplication {
    let consent = try #require(plan.plan.requiredConsent)
    return try await service.applySceneMembership(scene: plan.plan.scene, planId: plan.plan.id, consent: consent)
  }

  @Test func adding_a_device_to_a_scene_plans_one_write_to_the_device_and_one_to_the_modem() async throws {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()

    let receipt = try await service.planSceneMembership(try change(add: [DemoNetwork.outlet]))

    #expect(receipt.plan.refusals.isEmpty)
    #expect(receipt.plan.isApplicable)
    #expect(receipt.plan.steps.map(\.kind).contains(.addDeviceRecord))
    #expect(receipt.plan.steps.map(\.kind).contains(.addModemRecord))
    #expect(receipt.plan.devices.allSatisfy { $0.acceptsRemoteWrite })
  }

  @Test func an_applied_addition_shows_in_the_scenes_with_the_level_asked_for_and_the_scene_runs_it() async throws {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    let receipt = try await service.planSceneMembership(try change(add: [DemoNetwork.outlet]))

    let application = try await apply(receipt, on: service)

    #expect(application.outcome == .applied)
    let scene = try #require(await service.scenes().scenes.first { $0.number == 20 })
    let member = try #require(scene.members.first { $0.address == DemoNetwork.outlet })
    #expect(member.data == [0x80, 0x1F, 0x01])
    #expect(Set(scene.members.map(\.address)) == [DemoNetwork.lamp, DemoNetwork.ceiling, DemoNetwork.outlet])
    let run = try await service.runScene(SceneCommand(number: 20, action: .on))
    #expect(Set(run.acknowledged) == [DemoNetwork.lamp, DemoNetwork.ceiling, DemoNetwork.outlet])
  }

  @Test func an_applied_removal_takes_the_device_out_of_the_scene_and_leaves_its_other_scenes() async throws {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    let receipt = try await service.planSceneMembership(try change(remove: [DemoNetwork.lamp]))

    let application = try await apply(receipt, on: service)

    #expect(application.outcome == .applied)
    let scenes = await service.scenes().scenes
    #expect(scenes.first { $0.number == 20 }?.members.map(\.address) == [DemoNetwork.ceiling])
    #expect(scenes.first { $0.number == 21 }?.members.map(\.address).contains(DemoNetwork.lamp) == true)
  }

  @Test func a_plan_made_before_the_databases_are_read_is_refused_for_the_missing_copy() async throws {
    let receipt = try await DemoNetwork.make().planSceneMembership(try change(add: [DemoNetwork.outlet]))

    #expect(!receipt.plan.isApplicable)
    #expect(receipt.plan.refusals.map(\.code).contains(.databaseNotCached))
  }

  @Test func aRemovalThatFreesASlotInTheMiddleLeavesTheDevicesOtherScenesWholeAndASecondAddReusesIt() async throws {
    let service = DemoNetwork.make()
    _ = try await service.refreshScenes()
    let removal = try await service.planSceneMembership(try change(remove: [DemoNetwork.lamp]))
    _ = try await apply(removal, on: service)

    let listing = await service.scenes()
    #expect(listing.isWhole)
    #expect(listing.scenes.first { $0.number == 21 }?.members.map(\.address).contains(DemoNetwork.lamp) == true)

    let addition = try await service.planSceneMembership(try change(add: [DemoNetwork.lamp]))
    #expect(addition.plan.isApplicable)
    let application = try await apply(addition, on: service)

    #expect(application.outcome == .applied)
    let scenes = await service.scenes()
    #expect(scenes.isWhole)
    #expect(Set(scenes.scenes.first { $0.number == 20 }?.members.map(\.address) ?? []) == [DemoNetwork.ceiling, DemoNetwork.lamp])
    #expect(scenes.scenes.first { $0.number == 21 }?.members.map(\.address).contains(DemoNetwork.lamp) == true)
  }
}

/// The demo's identities are invented, so a check can treat them as fixture data.
@Suite(.timeLimit(.minutes(1)))
struct DemoIdentityTests {
  @Test func noIdentityTheDemoReportsIsOneTheCatalogKnows() async throws {
    let catalog = try DeviceCatalog.bundled()
    let modem = try await DemoModem().modemInfo()
    let reported = DemoNetwork.devices.map(\.identity)
      + [ReportedIdentity(category: modem.category, subcategory: modem.subcategory, firmwareVersion: modem.firmwareVersion)]

    for identity in reported {
      #expect(catalog.profile(category: identity.category, subcategory: identity.subcategory, firmwareVersion: identity.firmwareVersion)?.model == nil)
    }
    #expect(modem.isModem)
  }

  @Test func noIdentityOrProductKeyTheDemoCatalogDeclaresIsOneTheCatalogKnows() throws {
    let real = try DeviceCatalog.bundled().profiles
    let demo = DemoCatalog.catalog.profiles

    #expect(Set(demo.flatMap(Self.identities)).isDisjoint(with: real.flatMap(Self.identities)))
    #expect(Set(demo.flatMap(Self.productKeys)).isDisjoint(with: real.flatMap(Self.productKeys)))
  }

  /// Every category and subcategory a profile names: its identities, engines and command sets.
  private static func identities(of profile: DeviceProfile) -> [String] {
    profile.identities.map { "\($0.category) \($0.subcategory)" }
      + profile.engines.map { "\($0.category) \($0.subcategory)" }
      + profile.commandSets.map { "\($0.category) \($0.subcategory)" }
  }

  private static func productKeys(of profile: DeviceProfile) -> [ProductKey] {
    profile.identities.compactMap { $0.productKey?.productKey }
  }
}
