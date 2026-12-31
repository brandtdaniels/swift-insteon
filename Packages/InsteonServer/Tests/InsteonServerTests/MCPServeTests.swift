import Foundation
import InsteonCore
import InsteonDeviceCatalog
import InsteonMCP
import InsteonModem
import InsteonService
import Testing
@testable import InsteonServerSupport

/// The assistant's tools against the real server, router and service over a scripted modem.
@Suite(.timeLimit(.minutes(2)))
struct MCPServeTests: ServingTests {
  let gatewayPassword = String(repeating: "g", count: 40)
  let device = InsteonAddress(0x1A, 0x2B, 0x3C)

  /// A made-up dimmer, identified the way the scratch state names the device.
  static let catalog = DeviceCatalog(profiles: [DeviceProfile(
    model: "9202",
    name: "Example Dimmer",
    identities: [DeviceIdentity(category: 1, subcategory: 125)],
    groups: [DeviceProfile.Group(number: 1, name: "Load", role: .both)],
    capabilities: [.onOff, .dimmable]
  )], commandSets: DeviceCatalog.madeUpFallback.commandSets)

  private func connected(scope: String = "control", directory: URL? = nil) async throws -> (server: RunningServer, link: HubLink, mcp: MCPServer) {
    let link = HubLink()
    let server = try await start(try directory ?? scratch(), openModem: opener(ScriptedHubOpener([.connect(link)], catalog: Self.catalog, clock: SteppingClock())))
    _ = await server.code("modem_connected")
    _ = try await server.request("/api/v1/devices/1A.2B.3C/label", method: "PUT", body: #"{"name":"Lamp","room":"Den"}"#, password: gatewayPassword)
    let token = try await server.token(named: "Assistant", scope: scope, password: gatewayPassword)
    return (server, link, MCPServer(tools: DeviceTools(service: server.plugin(token: token))))
  }

  private func object(_ line: String?) throws -> [String: Any] {
    let text = try #require(line)
    let parsed = try JSONSerialization.jsonObject(with: Data(text.utf8))
    return try #require(parsed as? [String: Any])
  }

  private func call(_ mcp: MCPServer, _ tool: String, _ arguments: String = "{}") async throws -> (text: String, isError: Bool) {
    let answer = try object(await mcp.answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":""# + tool + #"","arguments":"# + arguments + "}}"))
    let result = try #require(answer["result"] as? [String: Any])
    let content = try #require((result["content"] as? [[String: Any]])?.first)
    return (try #require(content["text"] as? String), try #require(result["isError"] as? Bool))
  }

  @Test func theHandshakeAndTheToolListFollowTheProtocol() async throws {
    let (server, _, mcp) = try await connected()
    let hello = try object(await mcp.answer(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
    #expect((hello["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18")
    #expect(await mcp.answer(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    let listed = try object(await mcp.answer(#"{"jsonrpc":"2.0","id":"a","method":"tools/list"}"#))
    let tools = try #require((listed["result"] as? [String: Any])?["tools"] as? [[String: Any]])
    #expect(tools.compactMap { $0["name"] as? String } == ["list_devices", "get_state", "turn_on", "turn_off"])
    let unknown = try object(await mcp.answer(#"{"jsonrpc":"2.0","id":2,"method":"server/discover"}"#))
    #expect((unknown["error"] as? [String: Any])?["code"] as? Int == -32601)
    #expect((try object(await mcp.answer("not json"))["error"] as? [String: Any])?["code"] as? Int == -32700)
    await server.stop()
  }

  @Test func devicesAreListedByNameAndSwitchedByNameOrByRoomAndName() async throws {
    let (server, link, mcp) = try await connected()
    let list = try await call(mcp, "list_devices")
    #expect(!list.isError && list.text.contains(#""name":"Lamp""#) && list.text.contains(#""room":"Den""#))
    let on = try await call(mcp, "turn_on", #"{"device":"lamp"}"#)
    #expect(!on.isError && on.text.contains("acknowledged"))
    #expect(await link.modem.levels[device] == 0xFF)
    let off = try await call(mcp, "turn_off", #"{"device":"den LAMP"}"#)
    #expect(!off.isError)
    #expect(await link.modem.levels[device] == 0x00)
    await server.stop()
  }

  @Test func theStateIsReadFromTheDevice() async throws {
    let (server, link, mcp) = try await connected()
    let state = try await call(mcp, "get_state", #"{"device":"1a.2b.3c"}"#)
    #expect(!state.isError && state.text.contains(#""outcome":"read""#) && state.text.contains(#""isOn""#))
    #expect(await link.modem.requestCounts[device] == 1)
    await server.stop()
  }

  @Test func anUnknownNameAndABadLevelSendNothing() async throws {
    let (server, link, mcp) = try await connected()
    let unknown = try await call(mcp, "turn_on", #"{"device":"Porch"}"#)
    let level = try await call(mcp, "turn_on", #"{"device":"Lamp","level":0}"#)
    let misspelled = try await call(mcp, "turn_on", #"{"device":"Lamp","brightness":10}"#)
    #expect(misspelled.isError && misspelled.text.hasSuffix("Nothing was sent."))
    #expect(unknown.isError && unknown.text.hasSuffix("Nothing was sent."))
    let address = try await call(mcp, "turn_on", #"{"device":"AA.BB.CC"}"#)
    #expect(address.isError && !address.text.contains("AA.BB.CC"))
    #expect(level.isError && level.text.hasSuffix("Nothing was sent."))
    #expect(await link.modem.requestCounts[device] == nil)
    await server.stop()
  }

  @Test func aReadClientListsButCannotSwitch() async throws {
    let (server, link, mcp) = try await connected(scope: "read")
    #expect(try await call(mcp, "list_devices").isError == false)
    let refused = try await call(mcp, "turn_on", #"{"device":"Lamp"}"#)
    #expect(refused.isError && !refused.text.contains("may have reached"))
    #expect(await link.modem.requestCounts[device] == nil)
    await server.stop()
  }

  @Test func aCommandThatMayHaveArrivedIsReportedAsUnknownAndSentOnce() async throws {
    let (server, link, mcp) = try await connected()
    await link.modem.fail(device, with: ModemError.deviceTimedOut(device))
    let answer = try await call(mcp, "turn_on", #"{"device":"Lamp"}"#)
    #expect(answer.isError && answer.text.contains("may have reached the device"))
    #expect(await link.modem.requestCounts[device] == 1)
    await server.stop()
  }

  @Test func aLevelDimsTheDeviceToThatBrightness() async throws {
    let (server, link, mcp) = try await connected()
    let on = try await call(mcp, "turn_on", #"{"device":"Lamp","level":50}"#)
    #expect(!on.isError)
    let level = try #require(await link.modem.levels[device])
    #expect(level > 0x70 && level < 0x90)
    #expect(await link.modem.requestCounts[device] == 1)
    await server.stop()
  }

  @Test func aNameTwoDevicesShareSwitchesNeitherAndNamesNoAddress() async throws {
    let second = InsteonAddress(0x4D, 0x5E, 0x6F)
    let directory = try scratch(savedDevice: false)
    let identity = ReportedIdentity(category: 1, subcategory: 125, firmwareVersion: 69)
    try JSONFileDeviceRegistryStore(fileURL: directory.appendingPathComponent("state.json"))
      .saveNetwork(NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [device: identity, second: identity]), devices: [:]))
    let (server, link, mcp) = try await connected(directory: directory)
    let labeled = try await server.request("/api/v1/devices/4D.5E.6F/label", method: "PUT", body: #"{"name":"Lamp","room":"Hall"}"#, password: gatewayPassword)
    #expect(labeled.status == 200)
    let shared = try await call(mcp, "turn_on", #"{"device":"Lamp"}"#)
    #expect(shared.isError && shared.text.contains("Den Lamp") && shared.text.contains("Hall Lamp") && shared.text.hasSuffix("Nothing was sent."))
    #expect(!shared.text.contains("1A.2B.3C"))
    #expect(await link.modem.requestCounts.isEmpty)
    let one = try await call(mcp, "turn_on", #"{"device":"Den Lamp"}"#)
    #expect(!one.isError)
    #expect(await link.modem.requestCounts == [device: 1])
    await server.stop()
  }

  @Test func aDeviceThatDoesNotAnswerAReadIsNotSaidToHaveBeenSentNothing() async throws {
    let (server, link, mcp) = try await connected()
    await link.modem.fail(device, with: ModemError.deviceTimedOut(device))
    let state = try await call(mcp, "get_state", #"{"device":"Lamp"}"#)
    #expect(state.isError && !state.text.contains("Nothing was sent") && !state.text.contains("may have reached"))
    #expect(await link.modem.requestCounts[device] == 1)
    await server.stop()
  }

  @Test func aTurnOffThatMayHaveArrivedIsReportedAsUnknownAndSentOnce() async throws {
    let (server, link, mcp) = try await connected()
    await link.modem.fail(device, with: ModemError.deviceTimedOut(device))
    let answer = try await call(mcp, "turn_off", #"{"device":"Lamp"}"#)
    #expect(answer.isError && answer.text.contains("may have reached the device"))
    #expect(await link.modem.requestCounts[device] == 1)
    await server.stop()
  }

  @Test(arguments: [#"{"device":"Lamp","level":101}"#, #"{"device":"Lamp","level":"50"}"#, #"{"device":"Lamp","level":1.5}"#, #"{"device":"Lamp","level":true}"#, "{}", #"{"device":7}"#])
  func argumentsOutsideTheSchemaSendNothing(_ arguments: String) async throws {
    let (server, link, mcp) = try await connected()
    let answer = try await call(mcp, "turn_on", arguments)
    #expect(answer.isError && answer.text.hasSuffix("Nothing was sent."))
    #expect(await link.modem.requestCounts[device] == nil)
    await server.stop()
  }
}
