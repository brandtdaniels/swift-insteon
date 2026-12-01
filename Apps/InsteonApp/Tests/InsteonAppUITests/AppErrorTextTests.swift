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

  @Test func aLostWriteIsNeverToldTheServiceCouldNotBeReached() {
    #expect(AppErrorText.message(for: ConnectionError.outcomeUnknown(sent: true)) == "The change may have been made. Read the settings again to see.")
    #expect(AppErrorText.message(for: ConnectionError.interrupted(path: "lan")) == "The connection was lost. The change may have been made. Read the settings again to see.")
  }

  @Test func theOtherConnectionErrorsOfAWriteHaveWordsOfTheirOwn() {
    let errors: [ConnectionError] = [.invalidSetting, .idempotencyKeyReused, .outcomeUnknown(sent: false)]
    let texts = errors.map { AppErrorText.message(for: $0) }

    #expect(texts.allSatisfy { $0 != "The service couldn't be reached." })
    #expect(Set(texts).count == 3)
  }
}
