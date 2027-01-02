import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonProtocol
import InsteonService
import Testing
@testable import InsteonHTTP

/// A person turns a scene on or off from the browser.
@Suite(.timeLimit(.minutes(1)))
struct SceneWebsiteTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }
  private var form: HTTPFields { [.authorization: basic, .contentType: "application/x-www-form-urlencoded"] }
  private let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  private let keypad = InsteonAddress(0x4D, 0x5E, 0x6F)

  private var listing: SceneListing {
    SceneListing(scenes: [
      SceneListing.Scene(number: 3, controller: .modem, members: [SceneListing.Member(address: lamp, data: [0xFF, 0x1F, 0x01])]),
      SceneListing.Scene(number: 4, controller: .device(keypad), members: [SceneListing.Member(address: lamp, data: [0xFF, 0x1F, 0x01])])
    ])
  }

  private func app(_ service: FakeService) throws -> some ApplicationProtocol {
    Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder())
  }

  private func page(_ client: some TestClientProtocol, _ uri: String = "/scenes") async throws -> String {
    String(buffer: try await client.execute(uri: uri, method: .get, headers: [.authorization: basic]).body)
  }

  private func formKey(_ html: String) throws -> String {
    let start = try #require(html.range(of: "name=\"formKey\" value=\""))
    return String(html[start.upperBound...].prefix { $0 != "\"" })
  }

  @Test func theScenesTabListsEachSceneWithItsDevicesAndSwitchesOnlyThoseTheModemRuns() async throws {
    let service = FakeService(scenes: listing)
    try await app(service).test(.router) { client in
      let html = try await page(client)
      #expect(html.contains("<a href=\"/scenes\" aria-current=\"page\">Scenes</a>"))
      #expect(html.contains("<h3>Scene 3</h3>"))
      #expect(html.contains("&lt;script&gt;Example&lt;/script&gt;"))
      #expect(html.contains("action=\"/scenes/3\""))
      #expect(html.contains("<h3>Scene 4</h3>"))
      #expect(!html.contains("action=\"/scenes/4\""))
    }
    #expect(await service.sceneCommands.isEmpty)
    #expect(await service.refreshes == 0)
  }

  @Test(arguments: ["on", "off"])
  func aSceneButtonRunsTheSceneOnceAndSaysItWasSent(_ action: String) async throws {
    let service = FakeService(scenes: listing)
    try await app(service).test(.router) { client in
      let key = try formKey(try await page(client))
      let response = try await client.execute(uri: "/scenes/3", method: .post, headers: form, body: ByteBuffer(string: "action=" + action + "&formKey=" + key))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      #expect(try await page(client, location).contains("Scene 3 was sent"))
    }
    #expect(await service.sceneCommands == [SceneCommand(number: 3, action: action == "on" ? .on : .off)])
  }

  @Test func aRunTheModemDidNotFinishSaysSo() async throws {
    let receipt = SceneReceipt(scene: 3, action: .on, acknowledged: [], unacknowledged: [], isComplete: false, responderCount: 1)
    let service = FakeService(scenes: listing, sceneReceipt: receipt)
    try await app(service).test(.router) { client in
      let key = try formKey(try await page(client))
      let response = try await client.execute(uri: "/scenes/3", method: .post, headers: form, body: ByteBuffer(string: "action=on&formKey=" + key))
      let location = try #require(response.headers[.location])
      #expect(try await page(client, location).contains("didn&#39;t report that every device got it"))
    }
  }

  @Test func aRunSomeDevicesDidNotConfirmOrThatWasNotSavedSaysSo() async throws {
    let receipt = SceneReceipt(scene: 3, action: .on, acknowledged: [], unacknowledged: [lamp], isComplete: true, responderCount: 1, persistence: .failed)
    let service = FakeService(scenes: listing, sceneReceipt: receipt)
    try await app(service).test(.router) { client in
      let key = try formKey(try await page(client))
      let response = try await client.execute(uri: "/scenes/3", method: .post, headers: form, body: ByteBuffer(string: "action=on&formKey=" + key))
      let html = try await page(client, try #require(response.headers[.location]))
      #expect(html.contains("1 device didn&#39;t confirm it"))
      #expect(html.contains("snapshot could not be saved"))
    }
  }

  @Test func twoDevicesWithOneNameAreBothListed() {
    let devices = [lamp, keypad].map { ServiceDevice(address: $0, productName: nil, canTurnOnAndOff: true, canDim: false, value: nil, lastAnsweredAt: nil, isIdentified: true, name: "Lamp", room: $0 == lamp ? "Den" : "Hall") }
    let members = [lamp, keypad, lamp].map { SceneListing.Member(address: $0, data: [0xFF, 0x1F, 0x01]) }
    let html = HTMLRenderer.scenes(SceneListing(scenes: [SceneListing.Scene(number: 3, controller: .modem, members: members)]), devices: devices, newNumber: nil, formKey: "key", notice: nil, error: nil)

    #expect(html.contains("<p class=\"state\">Lamp, Den; Lamp, Hall</p>"))
  }

  @Test func aSceneWithNoDevicesHasNoButtons() {
    let html = HTMLRenderer.scenes(SceneListing(scenes: [SceneListing.Scene(number: 3, controller: .modem, members: [])]), devices: [], newNumber: nil, formKey: "key", notice: nil, error: nil)

    #expect(html.contains("No devices"))
    #expect(!html.contains("action=\"/scenes/3\""))
  }

  @Test(arguments: ["action=on", "action=on&formKey=no", "action=dim&formKey=VALID", "formKey=VALID"])
  func aBadSceneFormSendsNothingAndSaysWhy(_ body: String) async throws {
    let service = FakeService(scenes: listing)
    try await app(service).test(.router) { client in
      let key = try formKey(try await page(client))
      let response = try await client.execute(uri: "/scenes/3", method: .post, headers: form, body: ByteBuffer(string: body.replacingOccurrences(of: "VALID", with: key)))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      #expect(try await page(client, location).contains("role=\"alert\""))
    }
    #expect(await service.sceneCommands.isEmpty)
  }

  @Test func theReadButtonReadsTheDevicesAgain() async throws {
    let service = FakeService(scenes: listing)
    try await app(service).test(.router) { client in
      let key = try formKey(try await page(client))
      let response = try await client.execute(uri: "/scenes", method: .post, headers: form, body: ByteBuffer(string: "formKey=" + key))
      #expect(response.status == .seeOther)
      #expect(response.headers[.location] == "/scenes")
    }
    #expect(await service.refreshes == 1)
    #expect(await service.sceneCommands.isEmpty)
  }

  @Test func aListingThatIsNotWholeSaysSo() {
    let partial = SceneListing(scenes: [], unreadable: [lamp])
    let html = HTMLRenderer.scenes(partial, devices: [], newNumber: nil, formKey: "key", notice: nil, error: nil)

    #expect(html.contains("so this list may be incomplete"))
    #expect(html.contains("Some devices haven"))
    let halves = HTMLRenderer.scenes(SceneListing(scenes: [], unlisted: [lamp]), devices: [], newNumber: nil, formKey: "key", notice: nil, error: nil)
    #expect(halves.contains("Some links are incomplete"))
  }
}
