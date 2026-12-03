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

    #expect(page.contains("<h2>Example Dimmer</h2>"))
  }

  @Test func aDeviceTheServiceHasIdentifiedButTheCatalogHasNoProductForIsNotCalledUnidentified() {
    let page = HTMLRenderer.page(devices: [device("1A.2B.3C", productName: nil, isIdentified: true)], formKey: "key")

    #expect(page.contains("<h2>Unknown product</h2>"))
    #expect(!page.contains("Unidentified device"))
  }

  @Test func aDeviceTheServiceHasNotIdentifiedIsCalledUnidentified() {
    let page = HTMLRenderer.page(devices: [device("1A.2B.3C", productName: nil, isIdentified: false)], formKey: "key")

    #expect(page.contains("<h2>Unidentified device</h2>"))
  }
}
