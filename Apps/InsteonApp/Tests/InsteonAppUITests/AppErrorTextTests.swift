@testable import InsteonAppUI
import InsteonClient
import InsteonProtocol
import Testing

@Suite("A screen's words for a settings error")
struct AppErrorTextTests {
  @Test func aDeviceThatHoldsAnotherValueIsNeverSaidToBeUnreachable() {
    let error = DeviceSettingNotChanged(address: InsteonAddress(0x1A, 0x2B, 0x3C), key: "glow", button: nil, requested: "on", reported: "off", before: "off", alsoChanged: [], persistence: .saved)

    let text = AppErrorText.message(for: error)

    #expect(text.contains("another value"))
    #expect(!text.contains("reached"))
  }
}
