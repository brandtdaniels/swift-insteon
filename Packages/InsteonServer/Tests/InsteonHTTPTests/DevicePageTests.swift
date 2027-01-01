import Foundation
import InsteonCore
import InsteonService
import Testing
@testable import InsteonHTTP

/// The browser page names the Insteon network it serves and says what each device card is.
@Suite(.timeLimit(.minutes(1)))
struct DevicePageTests {
  private func device(_ address: String, productName: String?, isIdentified: Bool) -> ServiceDevice {
    ServiceDevice(address: InsteonAddress(address)!, productName: productName, canTurnOnAndOff: true, canDim: true, value: nil, lastAnsweredAt: nil, isIdentified: isIdentified)
  }

  @Test func thePageIsTitledInsteonNetwork() {
    let page = HTMLRenderer.page(devices: [], formKey: "key")

    #expect(page.contains("<title>Insteon network</title>"))
    #expect(page.contains("<h1>Insteon network</h1>"))
    #expect(!page.contains("Insteon home"))
  }

  @Test func aCardNamesTheProductWhenTheCatalogHasOne() {
    let page = HTMLRenderer.page(devices: [device("1A.2B.3C", productName: "Example Dimmer", isIdentified: true)], formKey: "key")

    #expect(page.contains("<h3>Example Dimmer</h3>"))
  }

  @Test func aDeviceTheServiceHasIdentifiedButTheCatalogHasNoProductForIsNotCalledUnidentified() {
    let page = HTMLRenderer.page(devices: [device("1A.2B.3C", productName: nil, isIdentified: true)], formKey: "key")

    #expect(page.contains("<h3>Unknown product</h3>"))
    #expect(!page.contains("Unidentified device"))
  }

  @Test func aDeviceTheServiceHasNotIdentifiedIsCalledUnidentified() {
    let page = HTMLRenderer.page(devices: [device("1A.2B.3C", productName: nil, isIdentified: false)], formKey: "key")

    #expect(page.contains("<h3>Unidentified device</h3>"))
  }

  private func lamp(_ last: UInt8, name: String, room: String?, value: UInt8? = nil, answered: Bool = true) -> ServiceDevice {
    ServiceDevice(address: InsteonAddress(0x1A, 0x2B, last), productName: "Example Dimmer", canTurnOnAndOff: true, canDim: true, value: value, lastAnsweredAt: nil, isIdentified: answered, name: name, room: room)
  }

  private func positions(_ texts: [String], in page: String) throws -> [String.Index] {
    try texts.map { try #require(page.range(of: $0)).lowerBound }
  }

  @Test func devicesAreListedUnderTheirRoomsThenTheRestThenTheSilentOnes() throws {
    let page = HTMLRenderer.page(devices: [lamp(1, name: "Silent", room: "Attic", answered: false), lamp(2, name: "Loose", room: nil), lamp(3, name: "Sink", room: "Kitchen"), lamp(4, name: "Sofa", room: "Den")], formKey: "key")

    let order = try positions(["<h2>Den</h2>", "<h3>Sofa</h3>", "<h2>Kitchen</h2>", "<h3>Sink</h3>", "<h2>No room</h2>", "<h3>Loose</h3>", "<h2>Never answered</h2>", "<h3>Silent</h3>"], in: page)
    #expect(order == order.sorted())
    #expect(!page.contains("<h2>Attic</h2>"))
  }

  @Test(arguments: [(UInt8(255), "On, 100%", "true", "false"), (UInt8(0), "Off", "false", "true")])
  func theSwitchMarksTheCachedState(_ value: UInt8, _ summary: String, _ on: String, _ off: String) {
    let card = HTMLRenderer.card(lamp(1, name: "Sofa", room: nil, value: value), formKey: "key")

    #expect(card.contains("<p class=\"state\">" + summary + "</p>"))
    #expect(card.contains("aria-pressed=\"" + on + "\">On</button>"))
    #expect(card.contains("aria-pressed=\"" + off + "\">Off</button>"))
  }

  @Test func neitherSideOfTheSwitchIsMarkedWhileTheStateIsUnknown() {
    let card = HTMLRenderer.card(lamp(1, name: "Sofa", room: nil), formKey: "key")

    #expect(card.contains("State unknown"))
    #expect(!card.contains("aria-pressed"))
  }

  @Test func oneRoomHasOneHeadingHoweverItWasTyped() throws {
    let page = HTMLRenderer.page(devices: [lamp(1, name: "Sink", room: "Office"), lamp(2, name: "Sofa", room: "attic"), lamp(3, name: "Loft", room: "Attic")], formKey: "key")

    #expect(page.components(separatedBy: "<h2>").count == 3)
    let order = try positions(["data-order=\"0attic\"", "data-order=\"0office\""], in: page)
    #expect(order == order.sorted())
  }

  @Test func aDeviceThatCannotBeSwitchedIsNotCalledOff() {
    let sensor = ServiceDevice(address: InsteonAddress(0x1A, 0x2B, 0x01), productName: nil, canTurnOnAndOff: false, canDim: false, value: 0, lastAnsweredAt: nil, isIdentified: true)

    #expect(HTMLRenderer.card(sensor, formKey: "key").contains("<p class=\"state\">value 0</p>"))
  }

  @Test func aCardWithAnErrorShowsTheControlsItsAdviceNames() {
    let card = HTMLRenderer.card(lamp(1, name: "Sofa", room: nil), formKey: "key", error: "Read status first.")

    #expect(card.contains("<details open>"))
  }

  @Test func aCardSaysWhichHeadingItBelongsUnderSoItCanBeMoved() {
    let card = HTMLRenderer.card(lamp(1, name: "Sofa", room: "<Den>"), formKey: "key")

    #expect(card.contains("data-heading=\"&lt;Den&gt;\" data-order=\"0&lt;den&gt;\""))
  }

  @Test func settingALevelAsksForANumberFirst() {
    let card = HTMLRenderer.card(lamp(1, name: "Sofa", room: nil), formKey: "key")

    #expect(card.contains("name=\"levelPercent\" min=\"0\" max=\"100\" step=\"1\" required>"))
  }

  @Test func aCardKeepsItsOtherControlsBehindOneDisclosure() throws {
    let card = HTMLRenderer.card(lamp(1, name: "Sofa", room: nil), formKey: "key")

    #expect(card.components(separatedBy: "<details>").count == 2)
    let order = try positions([">Off</button>", "<details>", "Set level</button>", "Read status</button>", "Identify</button>", "Save</button>", "</details>"], in: card)
    #expect(order == order.sorted())
  }

  @Test func theTabsMarkThePageAPersonIsOn() {
    let devices = HTMLRenderer.page(devices: [], formKey: "key")
    let schedules = HTMLRenderer.schedules([], devices: [], formKey: "key", newID: "web-1", timeZone: nil, loaded: true, error: nil)

    #expect(devices.contains("<a href=\"/\" aria-current=\"page\">Devices</a><a href=\"/scenes\">Scenes</a><a href=\"/schedules\">Schedules</a>"))
    #expect(schedules.contains("<a href=\"/\">Devices</a><a href=\"/scenes\">Scenes</a><a href=\"/schedules\" aria-current=\"page\">Schedules</a>"))
    #expect(!schedules.contains("/controls.js"))
  }
}
