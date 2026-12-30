import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonModem
import InsteonProtocol
import InsteonService
import Logging
import Testing
@testable import InsteonHTTP

/// What the settings routes answer for example settings, built from invented names.
enum DeviceSettingExample {
  static let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)

  static func entry(_ key: String, label: String, control: DeviceSettingControl, value: String?, raw: UInt8? = nil, isWritable: Bool = true, isAdvanced: Bool = false, isPerButton: Bool = false, button: Int? = nil, section: String? = "Load", defaultText: String? = nil) -> DeviceSettingsReading.Entry {
    DeviceSettingsReading.Entry(
      setting: DeviceSetting(key: key, label: label, section: section, summary: "What \(label) does.", isAdvanced: isAdvanced, isWritable: isWritable, isPerButton: isPerButton, control: control),
      button: button,
      raw: raw,
      text: value,
      defaultText: defaultText
    )
  }

  static let listing = DeviceSettingsListing(address: lamp, productName: "Example Lamp", entries: [
    entry("glow", label: "Glow", control: .toggle, value: "on", raw: 0x0A, defaultText: "off"),
    entry("fade", label: "Fade", control: .choice(["slow", "fast"]), value: "slow", raw: 0x01),
    entry("level", label: "Level", control: .number(range: 0...100, unit: "%"), value: "50%", raw: 0x80),
    entry("code", label: "Code", control: .byte(range: 0x01...0x7F), value: "0x1C", raw: 0x1C, isAdvanced: true, section: nil),
    entry("keys", label: "Keys", control: .buttons, value: "1, 3", raw: 0x05),
    entry("noise", label: "Noise", control: .reading, value: nil, isWritable: false),
    entry("shine", label: "Shine", control: .byte(range: nil), value: "0x40", raw: 0x40, isPerButton: true, button: 2)
  ])

  static func receipt(_ outcome: DeviceSettingReceipt.Outcome = .applied, key: String = "glow", button: Int? = nil, before: String? = "off", requested: String = "on", reported: String? = "on", alsoChanged: [DeviceSettingReceipt.AlsoChanged] = [], persistence: PersistenceOutcome = .saved) -> DeviceSettingReceipt {
    DeviceSettingReceipt(address: lamp, key: key, button: button, outcome: outcome, before: before, requested: requested, reported: reported, alsoChanged: alsoChanged, persistence: persistence)
  }
}

/// `GET /api/v1/devices/{address}/settings` and `PUT /api/v1/devices/{address}/settings/{key}`: what the catalog lists for
/// a device with the values it reports, and a write that reads the value back and says what it saw.
@Suite(.timeLimit(.minutes(1)))
struct DeviceSettingsRoutesTests {
  let password = String(repeating: "p", count: 40)
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }

  private struct Setup {
    let service: FakeService
    let clients: ClientStore
    let capture: LogCapture
    let app: Application<RouterResponder<BasicRequestContext>>
    init(password: String, service: FakeService) throws {
      let clients = ClientStore(persistence: InMemoryClientPersistence())
      let capture = LogCapture()
      self.service = service
      self.clients = clients
      self.capture = capture
      app = Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password), clients: clients, logger: capture.logger).buildResponder())
    }
  }

  private func setup(_ service: FakeService = FakeService()) async throws -> Setup {
    let setup = try Setup(password: password, service: service)
    await service.scriptSettings(listing: DeviceSettingExample.listing)
    return setup
  }

  private func token(_ setup: Setup, scope: ClientScope) async throws -> String {
    "Bearer " + (try await setup.clients.issue(name: "Client", scope: scope)).token
  }

  private func object(_ response: TestResponse) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
  }

  private func read(_ setup: Setup, address: String = "1A.2B.3C", authorization: String?) async throws -> TestResponse {
    let headers: HTTPFields = authorization.map { [.authorization: $0] } ?? [:]
    return try await setup.app.test(.router) { client in
      try await client.execute(uri: "/api/v1/devices/\(address)/settings", method: .get, headers: headers)
    }
  }

  private func write(_ setup: Setup, address: String = "1A.2B.3C", key: String = "glow", body: String = #"{"value":"on"}"#, authorization: String?, marker: Bool = true, idempotencyKey: String? = nil, contentType: String = "application/json") async throws -> TestResponse {
    var fields: HTTPFields = authorization.map { [.authorization: $0] } ?? [:]
    fields[.contentType] = contentType
    if marker { fields[HTTPField.Name("X-Insteon-Request")!] = "1" }
    if let idempotencyKey { fields[.idempotencyKey] = idempotencyKey }
    let headers = fields
    return try await setup.app.test(.router) { client in
      try await client.execute(uri: "/api/v1/devices/\(address)/settings/\(key)", method: .put, headers: headers, body: ByteBuffer(string: body))
    }
  }

  // MARK: Reading

  @Test func listsEachSettingTheCatalogGivesWithItsLabelKindAllowedValuesAndTheValueTheDeviceReported() async throws {
    let setup = try await setup()
    let response = try await read(setup, authorization: basic)
    let body = try object(response)
    let settings = try #require(body["settings"] as? [[String: Any]])

    #expect(response.status == .ok)
    #expect(response.headers[.contentType] == "application/json")
    #expect(body["version"] as? Int == 1)
    #expect(body["address"] as? String == "1A.2B.3C")
    #expect(body["productName"] as? String == "Example Lamp")
    #expect(settings.map { $0["key"] as? String } == ["glow", "fade", "level", "code", "keys", "noise", "shine"])
    #expect(settings.map { $0["label"] as? String } == ["Glow", "Fade", "Level", "Code", "Keys", "Noise", "Shine"])
    #expect(settings.map { $0["kind"] as? String } == ["toggle", "choice", "number", "byte", "buttons", "reading", "byte"])
    #expect(settings[0]["choices"] as? [String] == ["on", "off"])
    #expect(settings[1]["choices"] as? [String] == ["slow", "fast"])
    #expect(settings[2]["minimum"] as? Double == 0 && settings[2]["maximum"] as? Double == 100 && settings[2]["unit"] as? String == "%")
    #expect(settings[3]["minimum"] as? Double == 1 && settings[3]["maximum"] as? Double == 127)
    #expect(settings[0]["value"] as? String == "on" && settings[0]["raw"] as? Int == 10 && settings[0]["defaultValue"] as? String == "off")
    #expect(settings[0]["section"] as? String == "Load" && settings[3]["section"] is NSNull)
    #expect(settings[0]["isWritable"] as? Bool == true && settings[5]["isWritable"] as? Bool == false)
    #expect(settings[3]["isAdvanced"] as? Bool == true && settings[0]["isAdvanced"] as? Bool == false)
    #expect(settings[5]["value"] is NSNull && settings[5]["raw"] is NSNull)
    #expect(settings[6]["button"] as? Int == 2 && settings[6]["isPerButton"] as? Bool == true && settings[0]["button"] is NSNull)
    #expect(await setup.service.settingsReads == [DeviceSettingExample.lamp])
  }

  @Test func saysWhenTheDeviceDidNotAnswer() async throws {
    let setup = try await setup()
    await setup.service.scriptSettings(listing: DeviceSettingsListing(address: DeviceSettingExample.lamp, productName: nil, entries: [], deviceAnswered: false))
    let body = try object(try await read(setup, authorization: basic))

    #expect(body["deviceAnswered"] as? Bool == false)
  }

  @Test func listsNoSettingForAProductTheCatalogDescribesNone() async throws {
    let setup = try await setup()
    await setup.service.scriptSettings(listing: DeviceSettingsListing(address: DeviceSettingExample.lamp, productName: nil, entries: []))
    let body = try object(try await read(setup, authorization: basic))

    #expect((body["settings"] as? [Any])?.isEmpty == true)
    #expect(body["productName"] is NSNull)
  }

  @Test func readingNeedsTheControlScope() async throws {
    let setup = try await setup()

    let readOnly = try await read(setup, authorization: try await token(setup, scope: .read))
    let control = try await read(setup, authorization: try await token(setup, scope: .control))
    let admin = try await read(setup, authorization: try await token(setup, scope: .admin))
    let none = try await read(setup, authorization: nil)

    #expect(readOnly.status == .forbidden)
    #expect(try object(readOnly)["code"] as? String == "forbidden")
    #expect(control.status == .ok)
    #expect(admin.status == .ok)
    #expect(none.status == .unauthorized)
    #expect(await setup.service.settingsReads.count == 2)
  }

  @Test func refusesAnAddressThatIsNotAnInsteonAddressWithoutAskingTheService() async throws {
    let setup = try await setup()
    let response = try await read(setup, address: "not-an-address", authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidAddress")
    #expect(await setup.service.settingsReads.isEmpty)
  }

  @Test(arguments: [
    (ServiceControlError.unknownDevice as any Error, "unknownDevice", 404),
    (ServiceControlError.busy, "busy", 409),
    (ServiceControlError.notIdentified, "notIdentified", 409),
    (ServiceControlError.notLinked, "notLinked", 409),
    (ServiceControlError.settingsUnavailable, "settingsUnavailable", 422),
    (ServiceControlError.modemUnavailable(.hubUnreachable), "modemUnavailable", 503),
    (ModemError.rejected(.getModemInfo), "modemRejected", 503),
    (ModemError.deviceTimedOut(DeviceSettingExample.lamp), "deviceNotAnswering", 504),
    (ModemError.connectionClosed, "deviceNotAnswering", 504)
  ])
  func aFailedReadIsATypedErrorThatSentNothing(_ failure: any Error, _ code: String, _ status: Int) async throws {
    let setup = try await setup()
    await setup.service.scriptSettings(failure: failure)
    let response = try await read(setup, authorization: basic)
    let body = try object(response)

    #expect(Int(response.status.code) == status)
    #expect(body["code"] as? String == code)
    #expect(body["sent"] as? Bool == false)
  }

  @Test func aCanceledReadIsNotASentWrite() async throws {
    let setup = try await setup()
    await setup.service.scriptSettings(failure: CancellationError())
    let body = try object(try await read(setup, authorization: basic))

    #expect(body["code"] as? String == "canceled")
    #expect(body["sent"] as? Bool == false)
  }

  // MARK: Writing

  @Test func writesTheSettingAndAnswersWhatTheDeviceReportedAfterward() async throws {
    let setup = try await setup()
    let response = try await write(setup, authorization: try await token(setup, scope: .admin))
    let body = try object(response)

    #expect(response.status == .ok)
    #expect(response.headers[.contentType] == "application/json")
    #expect(body["version"] as? Int == 1)
    #expect(body["address"] as? String == "1A.2B.3C")
    #expect(body["key"] as? String == "glow")
    #expect(body["button"] is NSNull)
    #expect(body["outcome"] as? String == "applied")
    #expect(body["before"] as? String == "off")
    #expect(body["requested"] as? String == "on")
    #expect(body["reported"] as? String == "on")
    #expect((body["alsoChanged"] as? [Any])?.isEmpty == true)
    #expect(body["persistence"] as? String == "saved")
    #expect(body["message"] == nil && body["code"] == nil && body["sent"] == nil)
  }

  @Test func handsTheServiceTheDeviceTheKeyTheValueAndTheButtonExactlyAsGiven() async throws {
    let setup = try await setup()
    _ = try await write(setup, key: "shine", body: #"{"value":"0x40","button":2}"#, authorization: basic)
    _ = try await write(setup, key: "glow", body: #"{"value":"off"}"#, authorization: basic)

    #expect(await setup.service.settingWrites == [
      DeviceSettingRequest(address: DeviceSettingExample.lamp, key: "shine", value: "0x40", button: 2),
      DeviceSettingRequest(address: DeviceSettingExample.lamp, key: "glow", value: "off", button: nil)
    ])
  }

  @Test func answersAWriteTheDeviceDidNotReportBackAsNotConfirmedWithTheOkStatusAndNoReportedValue() async throws {
    let setup = try await setup()
    await setup.service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(.appliedUnverified, reported: nil))
    let response = try await write(setup, authorization: basic)
    let body = try object(response)

    #expect(response.status == .ok)
    #expect(body["outcome"] as? String == "appliedUnverified")
    #expect(body["reported"] is NSNull)
    #expect((body["message"] as? String)?.contains("not confirmed") == true)
    #expect(body["code"] == nil)
  }

  @Test func answersAWriteTheDeviceAnsweredWithAnotherValueAsAnErrorThatCarriesTheDevicesAnswer() async throws {
    let setup = try await setup()
    await setup.service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(.notChanged, before: nil, reported: "off"))
    let response = try await write(setup, authorization: basic)
    let body = try object(response)

    #expect(response.status == .badGateway)
    #expect(body["outcome"] as? String == "notChanged")
    #expect(body["requested"] as? String == "on")
    #expect(body["reported"] as? String == "off")
    #expect(body["code"] as? String == "settingNotChanged")
    #expect(body["sent"] as? Bool == true)
    #expect(body["requestId"] as? String == setup.capture.records.first { $0.message == "request" }?.metadata["request_id"].map { "\($0)" })
  }

  @Test func listsEachOtherSettingTheWriteChanged() async throws {
    let setup = try await setup()
    let other = DeviceSettingReceipt.AlsoChanged(key: "fade", label: "Fade", button: nil, before: "slow", after: "fast")
    await setup.service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(alsoChanged: [other]))
    let body = try object(try await write(setup, authorization: basic))
    let changed = try #require(body["alsoChanged"] as? [[String: Any]])

    #expect(changed.count == 1)
    #expect(changed[0]["key"] as? String == "fade" && changed[0]["label"] as? String == "Fade" && changed[0]["before"] as? String == "slow" && changed[0]["after"] as? String == "fast")
    #expect(changed[0]["button"] is NSNull)
  }

  @Test func writingNeedsTheAdminScopeAndSendsNothingForALesserOne() async throws {
    let setup = try await setup()

    let readOnly = try await write(setup, authorization: try await token(setup, scope: .read))
    let control = try await write(setup, authorization: try await token(setup, scope: .control))
    let none = try await write(setup, authorization: nil)
    let admin = try await write(setup, authorization: try await token(setup, scope: .admin))

    #expect(readOnly.status == .forbidden)
    #expect(control.status == .forbidden)
    #expect(try object(control)["code"] as? String == "forbidden")
    #expect(none.status == .unauthorized)
    #expect(admin.status == .ok)
    #expect(await setup.service.settingWrites.count == 1)
  }

  @Test func refusesAWriteWithoutTheRequestMarkerOrTheJsonMediaTypeBeforeAskingTheService() async throws {
    let setup = try await setup()

    let noMarker = try await write(setup, authorization: basic, marker: false)
    let wrongType = try await write(setup, authorization: basic, contentType: "text/plain")

    #expect(noMarker.status == .forbidden)
    #expect(try object(noMarker)["code"] as? String == "apiMarkerMissing")
    #expect(wrongType.status == .unsupportedMediaType)
    #expect(await setup.service.settingWrites.isEmpty)
  }

  @Test(arguments: [
    "", "[]", "null", "{}", #"{"value":""}"#, #"{"value":5}"#, #"{"value":null}"#, #"{"value":" on"}"#, #"{"value":"on "}"#,
    #"{"value":"on","extra":1}"#, #"{"value":"on","force":true}"#, #"{"value":"on\n"}"#,
    #"{"value":"on","button":0}"#, #"{"value":"on","button":256}"#, #"{"value":"on","button":true}"#, #"{"value":"on","button":1.5}"#, #"{"value":"on","button":"2"}"#, #"{"value":"on","button":null}"#
  ])
  func refusesABodyThatIsNotAValueAndAnOptionalButtonAndNothingElse(_ body: String) async throws {
    let setup = try await setup()
    let response = try await write(setup, body: body, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidSetting")
    #expect(await setup.service.settingWrites.isEmpty)
  }

  @Test func refusesAValueOfMoreThanTheLongestAllowedLength() async throws {
    let setup = try await setup()
    let response = try await write(setup, body: #"{"value":"\#(String(repeating: "x", count: SettingInput.longestValue + 1))"}"#, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidSetting")
    #expect(await setup.service.settingWrites.isEmpty)
  }

  @Test(arguments: ["1glow", "-glow", "gl%20ow", "gl$ow", "glow%2F..", String(repeating: "g", count: 65)])
  func refusesASettingKeyThatIsNotAKeyWithoutAskingTheService(_ key: String) async throws {
    let setup = try await setup()
    let response = try await write(setup, key: key, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidSetting")
    #expect(await setup.service.settingWrites.isEmpty)
  }

  @Test func refusesAnAddressThatIsNotAnInsteonAddressForAWrite() async throws {
    let setup = try await setup()
    let response = try await write(setup, address: "nope", authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidAddress")
    #expect(await setup.service.settingWrites.isEmpty)
  }

  @Test(arguments: [
    (ServiceControlError.unknownDevice as any Error, "unknownDevice", 404, false),
    (ServiceControlError.unknownSetting, "unknownSetting", 404, false),
    (ServiceControlError.settingNotWritable, "settingNotWritable", 422, false),
    (ServiceControlError.settingValueRefused, "settingValueRefused", 422, false),
    (ServiceControlError.settingsUnavailable, "settingsUnavailable", 422, false),
    (ServiceControlError.busy, "busy", 409, false),
    (ServiceControlError.notIdentified, "notIdentified", 409, false),
    (ServiceControlError.notLinked, "notLinked", 409, false),
    (ServiceControlError.modemUnavailable(.hubUnreachable), "modemUnavailable", 503, false),
    (ModemError.rejected(.getModemInfo), "modemRejected", 503, false),
    (ModemError.deviceRejected(DeviceSettingExample.lamp, NAKReason(rawValue: 0xFD)), "deviceRejected", 422, false),
    // A write that timed out or was canceled may have reached the device.
    (ModemError.deviceTimedOut(DeviceSettingExample.lamp), "outcomeUnknown", 502, true),
    (ModemError.connectionClosed, "outcomeUnknown", 502, true),
    (CancellationError(), "canceled", 503, true)
  ])
  func aFailedWriteIsATypedErrorThatSaysWhetherItMayHaveReachedTheDevice(_ failure: any Error, _ code: String, _ status: Int, _ sent: Bool) async throws {
    let setup = try await setup()
    await setup.service.scriptSettingWrite(failure: failure)
    let response = try await write(setup, authorization: basic)
    let body = try object(response)

    #expect(Int(response.status.code) == status)
    #expect(body["code"] as? String == code)
    #expect(body["sent"] as? Bool == sent)
  }

  // MARK: Idempotency

  @Test func aRepeatWithTheSameKeyAndWriteGetsTheRecordedAnswerAndSendsNothingAgain() async throws {
    let setup = try await setup()
    let first = try await write(setup, authorization: basic, idempotencyKey: "k-1")
    let second = try await write(setup, authorization: basic, idempotencyKey: "k-1")

    #expect(first.status == .ok && second.status == .ok)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(first.headers[.idempotentReplay] == nil)
    #expect(Data(first.body.readableBytesView) == Data(second.body.readableBytesView))
    #expect(await setup.service.settingWrites.count == 1)
  }

  @Test func anOmittedButtonAndButtonOneAreTheSameWriteForTheKey() async throws {
    let setup = try await setup()
    let first = try await write(setup, key: "shine", body: #"{"value":"0x40"}"#, authorization: basic, idempotencyKey: "k-5")
    let second = try await write(setup, key: "shine", body: #"{"value":"0x40","button":1}"#, authorization: basic, idempotencyKey: "k-5")
    let other = try await write(setup, key: "shine", body: #"{"value":"0x40","button":2}"#, authorization: basic, idempotencyKey: "k-5")

    #expect(first.status == .ok && second.status == .ok)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(other.status == .unprocessableContent)
    #expect(await setup.service.settingWrites.count == 1)
  }

  @Test func theSameKeyForAnotherValueOrSettingOrButtonIsRefusedAsReusedAndSendsNothing() async throws {
    let setup = try await setup()
    _ = try await write(setup, authorization: basic, idempotencyKey: "k-1")

    for (key, body) in [("glow", #"{"value":"off"}"#), ("fade", #"{"value":"on"}"#), ("glow", #"{"value":"on","button":2}"#)] {
      let response = try await write(setup, key: key, body: body, authorization: basic, idempotencyKey: "k-1")
      #expect(response.status == .unprocessableContent)
      #expect(try object(response)["code"] as? String == "idempotencyKeyReused")
    }
    #expect(await setup.service.settingWrites.count == 1)
  }

  @Test func aWriteThatWasRefusedBeforeAnythingWasSentIsNotRecordedSoTheRepeatAsksAgain() async throws {
    let setup = try await setup()
    await setup.service.scriptSettingWrite(failure: ServiceControlError.busy)
    let first = try await write(setup, authorization: basic, idempotencyKey: "k-2")
    await setup.service.scriptSettingWrite()
    let second = try await write(setup, authorization: basic, idempotencyKey: "k-2")

    #expect(first.status == .conflict)
    #expect(second.status == .ok)
    #expect(second.headers[.idempotentReplay] == nil)
    #expect(await setup.service.settingWrites.count == 2)
  }

  @Test func aWriteThatMayHaveReachedTheDeviceIsRecordedSoARepeatNeverSendsItAgain() async throws {
    let setup = try await setup()
    await setup.service.scriptSettingWrite(failure: ModemError.deviceTimedOut(DeviceSettingExample.lamp))
    let first = try await write(setup, authorization: basic, idempotencyKey: "k-3")
    await setup.service.scriptSettingWrite()
    let second = try await write(setup, authorization: basic, idempotencyKey: "k-3")

    #expect(first.status == .badGateway && second.status == .badGateway)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(await setup.service.settingWrites.count == 1)
  }

  @Test func aWriteTheDeviceAnsweredWithAnotherValueIsRecordedWithItsBody() async throws {
    let setup = try await setup()
    await setup.service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(.notChanged, before: nil, reported: "off"))
    let first = try await write(setup, authorization: basic, idempotencyKey: "k-4")
    let second = try await write(setup, authorization: basic, idempotencyKey: "k-4")

    #expect(first.status == .badGateway && second.status == .badGateway)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(try object(second)["reported"] as? String == "off")
    #expect(await setup.service.settingWrites.count == 1)
  }

  @Test func refusesAKeyThatIsNotOneToken() async throws {
    let setup = try await setup()
    let response = try await write(setup, authorization: basic, idempotencyKey: "has space")

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidIdempotencyKey")
    #expect(await setup.service.settingWrites.isEmpty)
  }

  // MARK: Events

  @Test func anEventForAWriteOfUnknownOutcomeSaysSo() throws {
    let frame = EventDTO(.settingChanged(SettingChanged(device: DeviceSettingExample.lamp, key: "glow", button: nil, source: .api, outcome: .unknown, firedAt: Date(timeIntervalSince1970: 1_800_000_000))), at: EventCursor(runID: "run1", sequence: 8))
    let body = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any])

    #expect(body["outcome"] as? String == "unknown")
  }

  @Test func theSettingChangedEventNamesTheDeviceTheKeyTheButtonAndTheOutcomeAndNoValue() throws {
    let at = Date(timeIntervalSince1970: 1_800_000_000)
    let frame = EventDTO(.settingChanged(SettingChanged(device: DeviceSettingExample.lamp, key: "shine", button: 2, source: .api, outcome: .notChanged, firedAt: at)), at: EventCursor(runID: "run1", sequence: 7))
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any]
    let body = try #require(encoded)

    #expect(body["kind"] as? String == "settingChanged")
    #expect(body["address"] as? String == "1A.2B.3C")
    #expect(body["name"] as? String == "shine")
    #expect(body["group"] as? Int == 2)
    #expect(body["source"] as? String == "api")
    #expect(body["outcome"] as? String == "notChanged")
    #expect(body["firedAt"] as? String == ISO8601DateFormatter().string(from: at))
    #expect(body["sequence"] as? Int == 7)
    #expect(body["value"] == nil && body["requested"] == nil && body["reported"] == nil)
    #expect(body["scene"] == nil && body["stepsMade"] == nil)
  }

  // MARK: Logs

  @Test func noLogRecordCarriesTheDevicesAddress() async throws {
    let setup = try await setup()
    _ = try await read(setup, authorization: basic)
    _ = try await write(setup, authorization: basic)
    await setup.service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(.notChanged, before: nil, reported: "off"))
    _ = try await write(setup, authorization: basic)
    await setup.service.scriptSettingWrite(receipt: DeviceSettingExample.receipt(.appliedUnverified, reported: nil))
    _ = try await write(setup, authorization: basic)
    await setup.service.scriptSettingWrite(failure: ServiceControlError.settingNotWritable)
    _ = try await write(setup, authorization: basic)

    let rendered = setup.capture.records.map(\.rendered).joined(separator: "\n")
    #expect(!rendered.contains("1A.2B.3C"))
    #expect(setup.capture.records.contains { $0.message == "device setting written" })
    #expect(setup.capture.records.contains { $0.message == "device setting not changed" && $0.level == .warning })
    #expect(setup.capture.records.contains { $0.message == "device setting written without confirmation" && $0.level == .warning })
    #expect(setup.capture.records.contains { $0.message == "device setting refused" && $0.metadata["code"] == .string("settingNotWritable") })
  }
}
