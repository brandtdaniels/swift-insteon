import InsteonDeviceCatalog
import InsteonLinking
import InsteonProtocol
import Testing
@testable import InsteonCore

/// The groups the modem controls in the catalog's links between a device and a Hub, which a scene list must not mistake for scenes.
@Suite(.timeLimit(.minutes(1)))
struct RegisteredDeviceHubLinksTests {
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let identity = ReportedIdentity(category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45)

  private func registered(legs: [DeviceLifecycle.HubLinking.Leg]?) async -> RegisteredDevice? {
    let profile = DeviceProfile(
      model: "9001",
      name: "Example Dimmer",
      identities: [DeviceIdentity(category: 0x01, subcategory: 0x7D)],
      engines: [DeviceEngine(engine: .i2cs, category: 0x01, subcategory: 0x7D)],
      groups: [.init(number: 1, name: "Load", role: .both, type: "load")],
      lifecycle: legs.map { DeviceLifecycle(fromHub: DeviceLifecycle.HubLinking(legs: $0)) }
    )
    let registry = DeviceRegistry(catalog: DeviceCatalog(profiles: [profile], commandSets: []), snapshot: DeviceRegistrySnapshot(identities: [lamp: identity]))
    return await registry.device(lamp)
  }

  @Test func namesTheGroupsTheModemControlsAndNotTheOnesItAnswers() async throws {
    let device = await registered(legs: [
      .init(modemRole: .controller, modemGroup: AllLinkGroupNumber(rawValue: 0), deviceGroup: AllLinkGroupNumber(rawValue: 1)),
      .init(modemRole: .responder, modemGroup: AllLinkGroupNumber(rawValue: 1), deviceGroup: AllLinkGroupNumber(rawValue: 1)),
      .init(modemRole: .controller, modemGroup: AllLinkGroupNumber(rawValue: 4), deviceGroup: AllLinkGroupNumber(rawValue: 2))
    ])

    #expect(try #require(device).hubControlledGroups == [0, 4])
  }

  @Test func isEmptyWhenTheCatalogGivesNoLinks() async throws {
    let device = await registered(legs: nil)

    #expect(try #require(device).hubControlledGroups.isEmpty)
  }
}
