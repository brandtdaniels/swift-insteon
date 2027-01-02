import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonService
import Testing
@testable import InsteonHTTP

/// A person reads a device's settings in the browser and changes one.
@Suite(.timeLimit(.minutes(1)))
struct SettingsWebsiteTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }
  private var form: HTTPFields { [.authorization: basic, .contentType: "application/x-www-form-urlencoded"] }
  private let path = "/devices/1A.2B.3C/settings"

  private func setup() async throws -> (FakeService, some ApplicationProtocol) {
    let service = FakeService()
    await service.scriptSettings(listing: DeviceSettingExample.listing)
    return (service, Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder()))
  }

  private func page(_ client: some TestClientProtocol, _ uri: String) async throws -> String {
    String(buffer: try await client.execute(uri: uri, method: .get, headers: [.authorization: basic]).body)
  }

  private func formKey(_ html: String) throws -> String {
    let start = try #require(html.range(of: "name=\"formKey\" value=\""))
    return String(html[start.upperBound...].prefix { $0 != "\"" })
  }

  @Test func thePageShowsEachSettingWithTheControlItsKindTakes() async throws {
    let (service, app) = try await setup()
    try await app.test(.router) { client in
      let html = try await page(client, path)
      #expect(html.contains("aria-pressed=\"true\">on</button>"))
      #expect(html.contains("aria-pressed=\"false\">off</button>"))
      #expect(html.contains("<option selected>slow</option>"))
      #expect(html.contains("name=\"value\" value=\"50%\""))
      #expect(html.contains("What Noise does."))
      #expect(html.contains("Not reported"))
      #expect(!html.contains("name=\"key\" value=\"noise\""))
      #expect(html.contains("name=\"button\" value=\"2\""))
      let advanced = try #require(html.range(of: "<summary>Advanced</summary>"))
      let code = try #require(html.range(of: "<h3>Code</h3>"))
      #expect(code.lowerBound > advanced.lowerBound)
    }
    #expect(await service.settingsReads.count == 1)
    #expect(await service.settingWrites.isEmpty)
  }

  @Test func aCardLinksToItsSettings() async throws {
    let (_, app) = try await setup()
    try await app.test(.router) { client in
      let shown = try await page(client, "/")
      #expect(shown.contains("<a href=\"/devices/1A.2B.3C/settings\">Settings</a>"))
    }
  }

  @Test(arguments: [(DeviceSettingReceipt.Outcome.applied, "Saved."), (.appliedUnverified, "not confirmed"), (.notChanged, "another value")])
  func aFormWritesOnceAndSaysWhatCameOfIt(_ outcome: DeviceSettingReceipt.Outcome, _ words: String) async throws {
    let (service, app) = try await setup()
    await service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(outcome))
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path))
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: "key=shine&button=2&value=0x41&formKey=" + key))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains(words))
    }
    #expect(await service.settingWrites == [DeviceSettingRequest(address: DeviceSettingExample.lamp, key: "shine", value: "0x41", button: 2)])
  }

  @Test func aWriteThatChangedOtherSettingsSaysSo() async throws {
    let (service, app) = try await setup()
    await service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(alsoChanged: [DeviceSettingReceipt.AlsoChanged(key: "fade", label: "Fade", button: nil, before: "slow", after: "fast")]))
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path))
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: "key=glow&value=on&formKey=" + key))
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains("1 other setting changed too"))
    }
  }

  @Test(arguments: ["key=glow&value=on", "key=glow&value=on&formKey=no", "key=glow&formKey=VALID", "key=..&value=on&formKey=VALID", "key=glow&value=on&button=0&formKey=VALID"])
  func aBadFormSendsNothingAndSaysWhy(_ body: String) async throws {
    let (service, app) = try await setup()
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path))
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: body.replacingOccurrences(of: "VALID", with: key)))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains("role=\"alert\""))
    }
    #expect(await service.settingWrites.isEmpty)
  }

  @Test func aSettingTheCatalogIsNotSureOfIsMarkedAndAsksFirst() {
    var setting = DeviceSetting(key: "hum", label: "Hum", section: nil, summary: "What Hum does.", isAdvanced: true, isWritable: true, isPerButton: false, control: .byte(range: 0x01...0x7F))
    setting.verification = "inferred"
    let listing = DeviceSettingsListing(address: DeviceSettingExample.lamp, productName: nil, entries: [DeviceSettingsReading.Entry(setting: setting, button: nil, raw: 1, text: "0x01", defaultText: nil)])
    let html = HTMLRenderer.settings(listing, address: DeviceSettingExample.lamp, device: nil, formKey: "key", notice: nil, error: nil, changed: "hum")

    #expect(html.contains("Unverified"))
    #expect(html.contains("name=\"sure\" value=\"1\" required"))
    #expect(html.contains("Takes 0x01 to 0x7F"))
    #expect(html.contains("<details open><summary>Advanced</summary>"))
  }

  @Test func aReadThatFailsSaysWhyAndShowsNoControls() async throws {
    let (service, app) = try await setup()
    await service.scriptSettings(failure: ServiceControlError.notIdentified)
    try await app.test(.router) { client in
      let html = try await page(client, path)
      #expect(html.contains("role=\"alert\""))
      #expect(!html.contains("name=\"key\""))
    }
  }
}
