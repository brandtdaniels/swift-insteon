@testable import InsteonAppUI
import InsteonClient
import InsteonProtocol
import Testing

@Suite("A screen's words for a settings error")
struct AppErrorTextTests {
  @Test(arguments: [(ConnectionError.unauthorized(paths: ["lan"]), "pair again"), (.forbidden(path: "lan"), "wider scope"), (.badResponse(path: "lan"), "current state before")])
  func aRefusalAPersonCanActOnSaysHow(error: ConnectionError, way: String) {
    #expect(AppErrorText.message(for: error).contains(way))
  }

  @Test func aDeviceThatHoldsAnotherValueIsNeverSaidToBeUnreachable() {
    let error = DeviceSettingNotChanged(address: InsteonAddress(0x1A, 0x2B, 0x3C), key: "glow", button: nil, requested: "on", reported: "off", before: "off", alsoChanged: [], persistence: .saved)

    let text = AppErrorText.message(for: error)

    #expect(text.contains("another value"))
    #expect(!text.contains("reached"))
  }

  // The shared mapping knows nothing of settings, so a link apply or a scene run is never told about settings.
  @Test func theSharedMappingIsNeutralAboutAWriteThatMayHaveBeenMade() {
    let text = AppErrorText.message(for: ConnectionError.outcomeUnknown(sent: true))

    #expect(text == "The change may have been made. Check its current state before trying again.")
    #expect(!text.lowercased().contains("setting"))
    #expect(text != "The service couldn't be reached.")
  }

  // A device command, a scene run or a link apply may already have taken effect when its connection was lost.
  @Test func aLostConnectionInTheSharedMappingSaysTheChangeMayHaveBeenMadeAndNeverJustTryAgain() {
    let text = AppErrorText.message(for: ConnectionError.interrupted(path: "lan"))

    #expect(text == "The connection was lost. The change may have been made. Check its current state before trying again.")
    #expect(!text.lowercased().contains("setting"))
  }

  @Test func aSettingsReadThatLostItsConnectionIsNeverToldAChangeWasMade() {
    let text = AppErrorText.message(for: ConnectionError.interrupted(path: "lan"), during: .settingsRead)

    #expect(text == "The connection was lost. Try again.")
    #expect(!text.contains("change"))
  }

  @Test func aSettingsWriteThatMayHaveBeenMadeSaysToReadTheSettings() {
    for error in [ConnectionError.outcomeUnknown(sent: true), .interrupted(path: "lan")] {
      let text = AppErrorText.message(for: error, during: .settingsWrite)

      #expect(text.contains("The change may have been made. Read the settings again to see."), "\(error)")
    }
  }

  @Test func aReusedKeyOnAWriteSaysToReadTheSettingsAndTryAgainWithoutNamingTheKey() {
    let text = AppErrorText.message(for: ConnectionError.idempotencyKeyReused, during: .settingsWrite)

    #expect(text == "Read the settings and try again.")
    #expect(!text.lowercased().contains("key"))
  }

  @Test func theOtherConnectionErrorsOfAWriteHaveWordsOfTheirOwn() {
    let errors: [ConnectionError] = [.invalidSetting, .idempotencyKeyReused, .outcomeUnknown(sent: false)]
    let texts = errors.map { AppErrorText.message(for: $0) }

    #expect(texts.allSatisfy { $0 != "The service couldn't be reached." })
    #expect(Set(texts).count == 3)
  }
}
