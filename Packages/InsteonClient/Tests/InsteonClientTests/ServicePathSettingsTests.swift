import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonClient
import InsteonNetworking
import InsteonProtocol
import InsteonService
import Testing

private let token = "tok-3f9a0c-invented"
private let healthy = json(#"{"version":1,"status":"ready","modem":{"connected":true,"cause":null}}"#)
private let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)

/// What `GET /api/v1/devices/1A.2B.3C/settings` answers, with the keys sorted as the route writes them: one setting of
/// each kind, one the device did not report and one for each of two buttons.
private let listing = json(
  #"""
  {"address":"1A.2B.3C","productName":"Example Dimmer","settings":[\#
  {"button":null,"choices":["on","off"],"defaultValue":"on","isAdvanced":false,"isPerButton":false,"isWritable":true,"key":"glow","kind":"toggle","label":"Glow","maximum":null,"minimum":null,"raw":2,"section":"Load","summary":"Glows.","unit":null,"value":"on"},\#
  {"button":null,"choices":["0.1 s","0.5 s","1 s"],"defaultValue":"0.5 s","isAdvanced":true,"isPerButton":false,"isWritable":true,"key":"rampRate","kind":"choice","label":"Ramp rate","maximum":null,"minimum":null,"raw":28,"section":"Load","summary":"How fast it ramps.","unit":null,"value":"0.5 s"},\#
  {"button":null,"choices":null,"defaultValue":null,"isAdvanced":false,"isPerButton":false,"isWritable":true,"key":"delay","kind":"number","label":"Delay","maximum":60.5,"minimum":0.5,"raw":null,"section":null,"summary":"Waits.","unit":"s","value":null},\#
  {"button":null,"choices":null,"defaultValue":"0x00","isAdvanced":true,"isPerButton":false,"isWritable":false,"key":"configuration","kind":"byte","label":"Configuration","maximum":255,"minimum":0,"raw":5,"section":null,"summary":"Raw.","unit":null,"value":"0x05"},\#
  {"button":null,"choices":null,"defaultValue":null,"isAdvanced":false,"isPerButton":false,"isWritable":false,"key":"battery","kind":"reading","label":"Battery","maximum":null,"minimum":null,"raw":97,"section":null,"summary":"Level.","unit":null,"value":"97"},\#
  {"button":null,"choices":null,"defaultValue":null,"isAdvanced":false,"isPerButton":false,"isWritable":true,"key":"keys","kind":"buttons","label":"Keys","maximum":null,"minimum":null,"raw":3,"section":null,"summary":"Which.","unit":null,"value":"1, 2"},\#
  {"button":1,"choices":null,"defaultValue":"100%","isAdvanced":false,"isPerButton":true,"isWritable":true,"key":"onLevel","kind":"number","label":"On level","maximum":100,"minimum":0,"raw":255,"section":null,"summary":"Level.","unit":"%","value":"100%"},\#
  {"button":2,"choices":null,"defaultValue":"100%","isAdvanced":false,"isPerButton":true,"isWritable":true,"key":"onLevel","kind":"number","label":"On level","maximum":100,"minimum":0,"raw":128,"section":null,"summary":"Level.","unit":"%","value":"50%"}],\#
  "version":1}
  """#)

/// What a write answers, with the keys sorted as the route writes them: `applied`, with the glow changed too.
private func written(outcome: String = "applied", reported: String? = "on", persistence: String = "saved", extra: String = "") -> String {
  let reported = reported.map { #""\#($0)""# } ?? "null"
  return #"""
    {"address":"1A.2B.3C","alsoChanged":[{"after":"1 s","before":"0.5 s","button":null,"key":"rampRate","label":"Ramp rate"}],"before":"off","button":null,"key":"glow","outcome":"\#(outcome)",\#
    "persistence":"\#(persistence)","reported":\#(reported),"requested":"on","version":1\#(extra)}
    """#
}

private let notChangedExtra = #","code":"settingNotChanged","message":"The device reported another value.","requestId":"r-1","sent":true"#

private func refusal(_ code: String, sent: Bool, status: Int) -> HTTPResponse {
  json(#"{"version":1,"code":"\#(code)","message":"Refused.","sent":\#(sent),"requestId":"r-1"}"#, status: status)
}

private func calls(_ answer: HTTPResponse) async throws -> (any ConnectionCalls, FakeHTTPClient) {
  let http = FakeHTTPClient { request in request.url?.path == "/api/v1/health" ? healthy : answer }
  return (try await ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: token, http: http).open(), http)
}

private func lost() async throws -> any ConnectionCalls {
  let http = FakeHTTPClient { request in
    if request.url?.path == "/api/v1/health" { return healthy }
    throw Unplugged()
  }
  return try await ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: token, http: http).open()
}

private func body(_ request: URLRequest?) -> String { request?.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }

private func set(_ c: any ConnectionCalls, key: String = "glow", value: String = "on", button: Int? = nil, idempotencyKey: String = "k-1") async throws -> DeviceSettingOutcome {
  try await c.setDeviceSetting(of: lamp, key: key, value: value, button: button, idempotencyKey: idempotencyKey)
}

@Suite("ServicePath reads a device's settings", .timeLimit(.minutes(1)))
struct ServicePathSettingsReadTests {

  // MARK: The request

  @Test func aReadIsAGetOfTheDevicesSettingsWithTheTokenAndNoMarkerOrKey() async throws {
    let (c, http) = try await calls(listing)

    _ = try await c.deviceSettings(of: lamp)

    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "GET")
    #expect(request.url?.path == "/api/v1/devices/1A.2B.3C/settings")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == nil)
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == nil)
    #expect(request.httpBody == nil)
  }

  // MARK: The listing

  @Test func theListingKeepsTheDeviceTheProductAndEachEntryInTheServicesOrder() async throws {
    let (c, _) = try await calls(listing)

    let settings = try await c.deviceSettings(of: lamp)

    #expect(settings.address == lamp)
    #expect(settings.productName == "Example Dimmer")
    #expect(settings.entries.map(\.key) == ["glow", "rampRate", "delay", "configuration", "battery", "keys", "onLevel", "onLevel"])
    #expect(settings.entries.map(\.button) == [nil, nil, nil, nil, nil, nil, 1, 2])
  }

  @Test func aSettingCarriesHowSureTheCatalogIsAndOneTheServiceDidNotSayAboutIsNotCalledUnverified() async throws {
    let withStatus = json(
      #"""
      {"address":"1A.2B.3C","productName":"Example Dimmer","settings":[\#
      {"button":null,"choices":null,"defaultValue":null,"isAdvanced":false,"isPerButton":false,"isWritable":true,"key":"glow","kind":"byte","label":"Glow","maximum":null,"minimum":null,"raw":2,"section":null,"summary":"Glows.","unit":null,"value":"0x02","verification":"inferred"},\#
      {"button":null,"choices":null,"defaultValue":null,"isAdvanced":false,"isPerButton":false,"isWritable":true,"key":"hum","kind":"byte","label":"Hum","maximum":null,"minimum":null,"raw":2,"section":null,"summary":"Hums.","unit":null,"value":"0x02","verification":"observed"}],\#
      "version":1}
      """#)
    let (c, _) = try await calls(withStatus)
    let entries = try await c.deviceSettings(of: lamp).entries
    #expect(entries.map(\.verification) == ["inferred", "observed"])
    #expect(entries.map(\.isUnverified) == [true, false])

    let (older, _) = try await calls(listing)
    let silent = try await older.deviceSettings(of: lamp).entries
    #expect(silent.allSatisfy { $0.verification == nil && !$0.isUnverified })
  }

  @Test func eachKindCarriesItsChoicesOrItsRangeAndUnit() async throws {
    let (c, _) = try await calls(listing)

    let entries = try await c.deviceSettings(of: lamp).entries

    #expect(entries.map(\.kind) == [.toggle, .choice, .number, .byte, .reading, .buttons, .number, .number])
    #expect(entries[0].choices == ["on", "off"])
    #expect(entries[1].choices == ["0.1 s", "0.5 s", "1 s"])
    #expect(entries[2].minimum == 0.5 && entries[2].maximum == 60.5 && entries[2].unit == "s")
    #expect(entries[3].minimum == 0 && entries[3].maximum == 255 && entries[3].unit == nil)
    #expect(entries[6].minimum == 0 && entries[6].maximum == 100 && entries[6].unit == "%")
    #expect(entries[5].choices == nil && entries[4].choices == nil)
  }

  @Test func anEntryCarriesItsLabelSectionSummaryFlagsValueRawByteAndFactoryDefault() async throws {
    let (c, _) = try await calls(listing)

    let entries = try await c.deviceSettings(of: lamp).entries

    let ramp = entries[1]
    #expect(ramp.label == "Ramp rate" && ramp.section == "Load" && ramp.summary == "How fast it ramps.")
    #expect(ramp.isWritable && ramp.isAdvanced && !ramp.isPerButton)
    #expect(ramp.value == "0.5 s" && ramp.raw == 28 && ramp.defaultValue == "0.5 s")
    #expect(entries[3].isWritable == false, "a setting the catalog gives no way to write")
    #expect(entries[7].isPerButton && entries[7].value == "50%" && entries[7].raw == 128)
    #expect(entries[2].section == nil)
  }

  @Test func aSettingTheDeviceDidNotAnswerHasNoValueAndNoRawByteAndIsNotAFailure() async throws {
    let (c, _) = try await calls(listing)

    let silent = try await c.deviceSettings(of: lamp).entries[2]

    #expect(silent.value == nil && silent.raw == nil)
  }

  @Test func aProductWithNoSettingsHasAnEmptyListingAndAnUnnamedOneHasNoName() async throws {
    let (c, _) = try await calls(json(#"{"address":"1A.2B.3C","productName":null,"settings":[],"version":1}"#))

    let settings = try await c.deviceSettings(of: lamp)

    #expect(settings.entries.isEmpty && settings.productName == nil && settings.deviceAnswered == nil)
  }

  @Test func readsWhetherTheDeviceAnswered() async throws {
    let (c, _) = try await calls(json(#"{"address":"1A.2B.3C","deviceAnswered":false,"productName":null,"settings":[],"version":1}"#))

    #expect(try await c.deviceSettings(of: lamp).deviceAnswered == false)
  }

  @Test func aKindTheClientDoesNotKnowIsKeptByNameNotACrash() async throws {
    let odd = json(
      #"{"address":"1A.2B.3C","productName":null,"settings":[{"button":null,"choices":null,"defaultValue":null,"isAdvanced":false,"isPerButton":false,"isWritable":false,"key":"x","kind":"gauge","label":"X","maximum":null,"minimum":null,"raw":1,"section":null,"summary":"S","unit":null,"value":"1"}],"version":1}"#)
    let (c, _) = try await calls(odd)

    let entry = try #require(await c.deviceSettings(of: lamp).entries.first)

    #expect(entry.kind == .other("gauge"))
    #expect(entry.value == "1")
  }

  @Test func aListingThatBreaksTheContractIsABadResponseAndNeverAHalfReadListing() async throws {
    let broken = [
      #"{"address":"1A.2B.3C","productName":null,"settings":[],"version":2}"#,
      #"{"address":"not an address","productName":null,"settings":[],"version":1}"#,
      #"{"address":"1A.2B.3C","productName":null,"version":1}"#,
      #"{"address":"1A.2B.3C","productName":null,"settings":[{"key":"x"}],"version":1}"#,
      "<html>proxy</html>", ""
    ]
    for text in broken {
      let (c, _) = try await calls(json(text))

      await #expect(throws: ConnectionPathError.badResponse, "\(text)") { _ = try await c.deviceSettings(of: lamp) }
    }
  }

  // MARK: Lost and refused

  @Test func aReadLostInFlightIsInterruptedAndAnAnswerThatIsNotTheServiceIsABadResponse() async throws {
    await #expect(throws: ConnectionPathError.interrupted) { _ = try await lost().deviceSettings(of: lamp) }

    let (c, _) = try await calls(HTTPResponse(statusCode: 404, body: Data("<html>nope</html>".utf8)))
    await #expect(throws: ConnectionPathError.badResponse) { _ = try await c.deviceSettings(of: lamp) }
  }

  @Test func theServicesReadRefusalsBecomeTheErrorsTheyAre() async throws {
    let table: [(String, Int, ServiceControlError)] = [
      ("unknownDevice", 404, .unknownDevice), ("busy", 409, .busy), ("notIdentified", 422, .notIdentified), ("notLinked", 422, .notLinked),
      ("unsupportedControl", 422, .unsupportedControl), ("settingsUnavailable", 422, .settingsUnavailable), ("deviceNotAnswering", 504, .deviceNotAnswering)
    ]
    for (code, status, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.deviceSettings(of: lamp) }
    }
  }

  @Test func aReadRefusalTheClientHasNoTypedCaseForIsKeptByCode() async throws {
    for (code, status) in [("invalidAddress", 400), ("modemRejected", 503), ("canceled", 503), ("requestRejected", 400)] {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: ConnectionError.rejected(code: code, sent: false), "\(code)") { _ = try await c.deviceSettings(of: lamp) }
    }
  }

  @Test func aModemThatIsAwayKeepsItsCause() async throws {
    let (c, _) = try await calls(json(#"{"version":1,"code":"modemUnavailable","message":"Away.","sent":false,"requestId":"r-1","cause":"hubUnreachable"}"#, status: 503))

    await #expect(throws: ServiceControlError.modemUnavailable(.hubUnreachable)) { _ = try await c.deviceSettings(of: lamp) }
  }

  @Test func aCredentialRefusedOrWithoutTheControlScopeIsUnauthorizedOrForbidden() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await c.deviceSettings(of: lamp) }
    }
  }
}

@Suite("ServicePath changes a device's setting", .timeLimit(.minutes(1)))
struct ServicePathSettingsWriteTests {

  // MARK: The request

  @Test func aWriteIsAPutToTheSettingsKeyWithTheMarkerTheKeyAndTheValueAndNothingElse() async throws {
    let (c, http) = try await calls(json(written()))

    _ = try await set(c, key: "rampRate", value: "0.5 s", idempotencyKey: "k-42")

    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "PUT")
    #expect(request.url?.path == "/api/v1/devices/1A.2B.3C/settings/rampRate")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == "1")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "k-42")
    #expect(body(request) == #"{"value":"0.5 s"}"#)
  }

  @Test func aButtonIsInTheBodyOnlyWhenOneIsGiven() async throws {
    let (c, http) = try await calls(json(written()))

    _ = try await set(c, key: "onLevel", value: "50%", button: 2)
    #expect(body(await http.requests.last) == #"{"button":2,"value":"50%"}"#)

    _ = try await set(c, key: "onLevel", value: "50%")
    #expect(body(await http.requests.last) == #"{"value":"50%"}"#)
  }

  @Test func aValueTheClientCouldNotJudgeIsSentAsItIsSoTheServiceRefusesIt() async throws {
    let (c, http) = try await calls(refusal("settingValueRefused", sent: false, status: 422))

    await #expect(throws: ServiceControlError.settingValueRefused) { _ = try await set(c, value: "sideways") }
    #expect(body(await http.requests.last) == #"{"value":"sideways"}"#)
  }

  @Test func aKeyThatCouldChangeThePathIsInvalidAndNothingIsSent() async throws {
    let (c, http) = try await calls(json(written()))

    for bad in ["", "a/b", "../x", "..", ".x", "-x", "a b", "a?b", "a#b", "ramp%2Frate", String(repeating: "a", count: 65)] {
      await #expect(throws: ConnectionError.invalidSetting, "\(bad)") { _ = try await set(c, key: bad) }
    }
    #expect(await http.requests.count == 1, "only the health check that opened the path")
  }

  // MARK: The answer

  @Test func aWriteTheDeviceReportedBackIsAppliedWithWhatItWasBeforeWhatChangedWithItAndTheCheckpoint() async throws {
    let (c, _) = try await calls(json(written()))

    let outcome = try await set(c)

    #expect(outcome.result == .applied && outcome.isConfirmed)
    #expect(outcome.address == lamp && outcome.key == "glow" && outcome.button == nil)
    #expect(outcome.before == "off" && outcome.requested == "on" && outcome.reported == "on")
    #expect(outcome.alsoChanged == [DeviceSettingOutcome.AlsoChanged(key: "rampRate", label: "Ramp rate", button: nil, before: "0.5 s", after: "1 s")])
    #expect(outcome.persistence == .saved)
  }

  @Test func aWriteForAButtonSaysWhichButton() async throws {
    let (c, _) = try await calls(json(written().replacingOccurrences(of: #""button":null,"key":"glow""#, with: #""button":2,"key":"glow""#)))

    let outcome = try await set(c, button: 2)

    #expect(outcome.button == 2)
  }

  @Test func aWriteTheDeviceDidNotReportBackIsAppliedUnverifiedWithNoReportedValueAndIsNotConfirmed() async throws {
    let (c, _) = try await calls(json(written(outcome: "appliedUnverified", reported: nil)))

    let outcome = try await set(c)

    #expect(outcome.result == .appliedUnverified)
    #expect(outcome.reported == nil)
    #expect(!outcome.isConfirmed)
  }

  @Test func aDeviceThatReportedAnotherValueIs502AndAnErrorThatCarriesWhatItReportedNeverAResult() async throws {
    let (c, _) = try await calls(json(written(outcome: "notChanged", reported: "off", extra: notChangedExtra), status: 502))

    let error = try await #require(throws: DeviceSettingNotChanged.self) { _ = try await set(c) }

    #expect(error.address == lamp && error.key == "glow" && error.button == nil)
    #expect(error.requested == "on" && error.reported == "off" && error.before == "off")
    #expect(error.alsoChanged.map(\.key) == ["rampRate"])
    #expect(error.persistence == .saved)
  }

  @Test func aNotChangedAnswerIsNeverAResultEvenUnderASuccessStatus() async throws {
    let (c, _) = try await calls(json(written(outcome: "notChanged", reported: "off")))

    await #expect(throws: DeviceSettingNotChanged.self) { _ = try await set(c) }
  }

  @Test func theNotChangedErrorNamesNoAddressWhenItIsPrintedForALog() async throws {
    let (c, _) = try await calls(json(written(outcome: "notChanged", reported: "off", extra: notChangedExtra), status: 502))

    let error = try await #require(throws: DeviceSettingNotChanged.self) { _ = try await set(c) }

    #expect(!"\(error)".contains("1A.2B.3C") && !String(reflecting: error).contains("1A.2B.3C"))
    #expect(!"\(error)".contains("192.0.2.20"))
  }

  @Test func aResultTheClientDoesNotKnowIsKeptByNameAndIsNotConfirmed() async throws {
    let (c, _) = try await calls(json(written(outcome: "sortOf")))

    let outcome = try await set(c)

    #expect(outcome.result == .other("sortOf"))
    #expect(!outcome.isConfirmed)
  }

  @Test func aMissingOptionalKeyNeverTurnsAWrittenOutcomeIntoAnUnknownOne() async throws {
    let (c, _) = try await calls(json(#"{"address":"1A.2B.3C","button":null,"key":"glow","outcome":"applied","requested":"on","reported":"on","before":null,"version":1}"#))

    let outcome = try await set(c)

    #expect(outcome.result == .applied && outcome.before == nil && outcome.alsoChanged.isEmpty && outcome.persistence == nil)
  }

  @Test func aPersistenceNobodyKnowsIsNilAndEveryKnownOneIsTyped() async throws {
    let table: [(String, PersistenceOutcome?)] = [("saved", .saved), ("failed", .failed), ("notConfigured", .notConfigured), ("notAttempted", .notAttempted), ("elsewhere", nil)]
    for (name, expected) in table {
      let (c, _) = try await calls(json(written(persistence: name)))

      #expect(try await set(c).persistence == expected, "\(name)")
    }
  }

  // MARK: A write that may have been sent

  @Test func anAnswerThatCannotBeReadMayHaveChangedTheDeviceSoItIsAnUnknownOutcomeNeverABadResponse() async throws {
    for text in ["<html>ok</html>", "", #"{"version":1}"#, written().replacingOccurrences(of: #""version":1"#, with: #""version":2"#)] {
      let (c, _) = try await calls(json(text))

      await #expect(throws: ConnectionError.outcomeUnknown(sent: true), "\(text)") { _ = try await set(c) }
    }
  }

  @Test func aWriteLostAfterItWasSentIsAnUnknownOutcomeThatSaysItWasSent() async throws {
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await set(try await lost()) }
  }

  @Test func aGatewayAnswerThatIsNotTheServicesAfterTheRequestWasSentIsAnUnknownOutcomeNotARefusal() async throws {
    let answers = [
      HTTPResponse(statusCode: 502, body: Data("<html>Bad Gateway</html>".utf8)), HTTPResponse(statusCode: 504, body: Data("<html>Gateway Timeout</html>".utf8)),
      HTTPResponse(statusCode: 503, body: Data()), json(#"{"error":"bad gateway"}"#, status: 502)
    ]
    for answer in answers {
      let (c, _) = try await calls(answer)

      await #expect(throws: ConnectionError.outcomeUnknown(sent: true), "\(answer.statusCode)") { _ = try await set(c) }
    }
  }

  @Test func theServicesOwnOutcomeUnknownKeepsWhetherItWasSent() async throws {
    let (sent, _) = try await calls(refusal("outcomeUnknown", sent: true, status: 502))
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await set(sent) }

    let (unsent, _) = try await calls(refusal("outcomeUnknown", sent: false, status: 502))
    await #expect(throws: ConnectionError.outcomeUnknown(sent: false)) { _ = try await set(unsent) }
  }

  // Another 502 that happens to carry an `outcome`, such as an apply's, is the error it says it is, not a write's answer.
  @Test func anApplyShapedBadGatewayIsNotAWriteAnswerAndKeepsWhatItSaidAboutBeingSent() async throws {
    let apply = json(#"{"version":1,"code":"outcomeUnknown","message":"Stopped.","sent":false,"requestId":"r-1","outcome":"incomplete","planId":"p","written":1,"notWritten":2}"#, status: 502)
    let (c, _) = try await calls(apply)

    await #expect(throws: ConnectionError.outcomeUnknown(sent: false)) { _ = try await set(c) }
  }

  @Test func aBadGatewayThatIsVersionTwoIsNotAWriteAnswer() async throws {
    let futuristic = json(written(outcome: "notChanged", reported: "off", extra: notChangedExtra).replacingOccurrences(of: #""version":1"#, with: #""version":2"#), status: 502)
    let (c, _) = try await calls(futuristic)

    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await set(c) }
  }

  @Test func aBadGatewayWithAnOutcomeButNoSettingFieldsIsNotAWriteAnswer() async throws {
    let (c, _) = try await calls(json(#"{"version":1,"code":"modemRejected","message":"No.","sent":false,"requestId":"r-1","outcome":"applied"}"#, status: 502))

    await #expect(throws: ConnectionError.rejected(code: "modemRejected", sent: false)) { _ = try await set(c) }
  }

  @Test func aNotChangedErrorBodyThatCannotBeReadAsAWriteIsKeptByCodeAndSent() async throws {
    let (c, _) = try await calls(refusal("settingNotChanged", sent: true, status: 502))

    await #expect(throws: ConnectionError.rejected(code: "settingNotChanged", sent: true)) { _ = try await set(c) }
  }

  // MARK: Refusals

  @Test func theServicesSettingRefusalsBecomeTheErrorsTheyAre() async throws {
    let table: [(String, Int, ServiceControlError)] = [
      ("unknownSetting", 404, .unknownSetting), ("settingNotWritable", 422, .settingNotWritable), ("settingValueRefused", 422, .settingValueRefused),
      ("settingsUnavailable", 422, .settingsUnavailable), ("unsupportedControl", 422, .unsupportedControl), ("unknownDevice", 404, .unknownDevice),
      ("notIdentified", 422, .notIdentified), ("notLinked", 422, .notLinked), ("busy", 409, .busy)
    ]
    for (code, status, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await set(c) }
    }
  }

  @Test func aKeyOrBodyTheServiceCallsInvalidIsInvalidSettingAndAReusedKeyIsAConnectionError() async throws {
    let table: [(String, Int, ConnectionError)] = [("invalidSetting", 400, .invalidSetting), ("idempotencyKeyReused", 422, .idempotencyKeyReused)]
    for (code, status, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await set(c) }
    }
  }

  @Test func aRefusalTheClientHasNoTypedCaseForIsKeptByCodeWithWhetherItWasSent() async throws {
    let table: [(String, Int, Bool)] = [
      ("requestRejected", 400, false), ("invalidAddress", 400, false), ("invalidIdempotencyKey", 400, false), ("apiMarkerMissing", 400, false),
      ("unsupportedMediaType", 415, false), ("bodyTooLarge", 413, false), ("modemRejected", 503, false), ("deviceRejected", 422, false), ("canceled", 503, true)
    ]
    for (code, status, sent) in table {
      let (c, _) = try await calls(refusal(code, sent: sent, status: status))

      await #expect(throws: ConnectionError.rejected(code: code, sent: sent), "\(code)") { _ = try await set(c) }
    }
  }

  @Test func aModemThatIsAwayKeepsItsCauseAndOneWithACauseNobodyKnowsIsKeptByName() async throws {
    let (c, _) = try await calls(json(#"{"version":1,"code":"modemUnavailable","message":"Away.","sent":false,"requestId":"r-1","cause":"connectionLost"}"#, status: 503))
    await #expect(throws: ServiceControlError.modemUnavailable(.connectionLost)) { _ = try await set(c) }

    let (odd, _) = try await calls(json(#"{"version":1,"code":"modemUnavailable","message":"Away.","sent":false,"requestId":"r-1","cause":"onVacation"}"#, status: 503))
    await #expect(throws: ConnectionError.modemUnavailable(cause: "onVacation")) { _ = try await set(odd) }
  }

  @Test func aCredentialWithoutTheAdminScopeIsForbiddenAndOneRefusedIsUnauthorized() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await set(c) }
    }
  }
}
