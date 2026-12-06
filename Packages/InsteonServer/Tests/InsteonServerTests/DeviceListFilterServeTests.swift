import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonCore
import InsteonHubClient
import InsteonModem
import InsteonProtocol
import Testing
@testable import InsteonServerSupport

/// The device list names every address the modem's records mention. A modem that kept records from an
/// earlier network lists devices that answer nothing, so a client can ask for the ones that have answered.
@Suite(.timeLimit(.minutes(1)))
struct DeviceListFilterServeTests: ServingTests {
  let gatewayPassword = String(repeating: "g", count: 40)
  let device = InsteonAddress(0x1A, 0x2B, 0x3C)
  let identifiedOnly = InsteonAddress(0x2A, 0x2B, 0x3C)
  let leftover = InsteonAddress(0xAA, 0xBB, 0xCC)

  /// Saved state with one device that answered, one identified and never heard from, and one only the modem's records name.
  private func directory() throws -> URL {
    let directory = try scratch(savedDevice: false)
    let snapshot = NetworkSnapshot(
      registry: DeviceRegistrySnapshot(identities: [
        device: ReportedIdentity(category: 1, subcategory: 125, firmwareVersion: 69),
        identifiedOnly: ReportedIdentity(category: 1, subcategory: 125, firmwareVersion: 69)
      ]),
      devices: [device: NetworkDeviceState(level: 77, lastSeen: Date(timeIntervalSince1970: 1_800_000_000))],
      modemDatabase: [AllLinkRecord(flags: [.inUse, .controller], group: 1, address: leftover, data1: 0, data2: 0, data3: 0)]
    )
    try JSONFileDeviceRegistryStore(fileURL: directory.appendingPathComponent("state.json")).saveNetwork(snapshot)
    return directory
  }

  private func addresses(_ json: [String: Any]) -> Set<String> {
    Set((json["devices"] as? [[String: Any]] ?? []).compactMap { $0["address"] as? String })
  }

  @Test func theListIsUnchangedWithoutTheParameterAndNamesEveryAddress() async throws {
    let server = try await start(try directory(), openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    let all = try await server.request("/api/v1/devices", password: gatewayPassword)
    #expect(all.status == 200)
    #expect(addresses(all.json) == [device.description, identifiedOnly.description, leftover.description])
    // Each entry says whether the service holds the identity the device reported, so a client reads the same answer.
    let flags = Dictionary(uniqueKeysWithValues: (all.json["devices"] as? [[String: Any]] ?? []).compactMap { entry in
      (entry["address"] as? String).flatMap { address in (entry["isIdentified"] as? Bool).map { (address, $0) } }
    })
    #expect(flags == [device.description: true, identifiedOnly.description: true, leftover.description: false])
    let explicit = try await server.request("/api/v1/devices?answered=false", password: gatewayPassword)
    #expect(addresses(explicit.json) == addresses(all.json))
    await server.stop()
  }

  @Test func answeredTrueListsOnlyTheDevicesTheServiceHasIdentifiedOrHeardFrom() async throws {
    let server = try await start(try directory(), openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    let list = try await server.request("/api/v1/devices?answered=true", password: gatewayPassword)
    #expect(list.status == 200)
    #expect(addresses(list.json) == [device.description, identifiedOnly.description])
    // The answer says the same as an unfiltered one about the modem being away.
    #expect(list.json["stale"] as? Bool == true)
    await server.stop()
  }

  @Test(arguments: ["maybe", "", "1", "TRUE"]) func anyOtherValueIsRefusedAsInvalidQuery(_ value: String) async throws {
    let server = try await start(try directory(), openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    let refused = try await server.request("/api/v1/devices?answered=" + value, password: gatewayPassword)
    #expect(refused.status == 400)
    #expect(refused.json["code"] as? String == "invalidQuery")
    #expect(refused.json["sent"] as? Bool == false)
    await server.stop()
  }

  @Test func aRepeatedParameterIsRefusedRatherThanReadFromItsFirstValue() async throws {
    let server = try await start(try directory(), openModem: opener(ScriptedHubOpener([.fail(HubStoppedAnswering(underlyingError: URLError(.timedOut)))])))
    for query in ["answered=true&answered=false", "answered=false&answered=true", "answered=true&answered=true"] {
      let refused = try await server.request("/api/v1/devices?" + query, password: gatewayPassword)
      #expect(refused.status == 400)
      #expect(refused.json["code"] as? String == "invalidQuery")
    }
    await server.stop()
  }
}
