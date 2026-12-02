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
private let planId = "sha256:" + String(repeating: "ab", count: 32)
private let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
private let keypad = InsteonAddress(0x4D, 0x5E, 0x6F)
private let modem = InsteonAddress(0x11, 0x22, 0x33)

/// What `POST /api/v1/scenes/4/plans` answers for adding the lamp and removing the keypad, with the keys sorted
/// as the route writes them.
private let applicablePlan = json(
  #"""
  {"consent":{"readFingerprint":"\#(planId)","writeLinkRecords":true},"devices":[\#
  {"acceptsRemoteWrite":true,"address":"1A.2B.3C","engine":"i2cs","product":"Example Dimmer"},\#
  {"acceptsRemoteWrite":false,"address":"4D.5E.6F","engine":null,"product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":true,"isEmpty":false,"planId":"\#(planId)","refusals":[],"scene":4,"steps":[\#
  {"effect":"write","kind":"markEndOfDatabase","order":1,"record":{"address":"00.00.00","data":[0,0,0],"group":0,"memoryAddress":"0x0FE7","role":"responder"},"risks":["movesEndOfDatabase"],"target":"1A.2B.3C","updateInPlace":false},\#
  {"dataFields":[{"label":"On-level","name":"onLevel","perGroup":false,"position":1,"value":128,"valueName":null},{"label":null,"name":"rampRate","perGroup":false,"position":2,"value":31,"valueName":"0.5 s"},{"label":null,"name":"group","perGroup":true,"position":3,"value":1,"valueName":null}],"effect":"write","kind":"addDeviceRecord","order":2,"record":{"address":"11.22.33","data":[128,31,1],"group":4,"memoryAddress":"0x0FEF","role":"responder"},"risks":[],"target":"1A.2B.3C","updateInPlace":false},\#
  {"effect":"write","kind":"addModemRecord","order":3,"record":{"address":"1A.2B.3C","data":[0,0,0],"group":4,"memoryAddress":null,"role":"controller"},"risks":[],"target":"modem","updateInPlace":false},\#
  {"effect":"delete","kind":"removeModemRecord","order":4,"record":{"address":"4D.5E.6F","data":[0,0,0],"group":4,"memoryAddress":null,"role":"controller"},"risks":[],"target":"modem","updateInPlace":false},\#
  {"effect":"delete","kind":"removeDeviceRecord","order":5,"record":{"address":"11.22.33","data":[255,31,1],"group":4,"memoryAddress":"0x0FF7","role":"responder"},"risks":["rejectsModemOnceUnlinked"],"target":"4D.5E.6F","updateInPlace":false}],\#
  "version":1,"warnings":[{"code":"unverifiedLinkData","detail":"The catalog says nothing about Data 3.","device":"1A.2B.3C"}]}
  """#)

private let refusedPlan = json(
  #"""
  {"consent":null,"devices":[{"acceptsRemoteWrite":false,"address":"1A.2B.3C","engine":null,"product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"planId":"\#(planId)",\#
  "refusals":[{"code":"notIdentified","detail":null,"device":"1A.2B.3C"},{"code":"databaseNotCached","detail":null,"device":null}],\#
  "scene":4,"steps":[],"version":1,"warnings":[]}
  """#)

private func applied(outcome: String, isComplete: Bool, message: String? = nil, extra: String = "") -> String {
  let message = message.map { #","message":"\#($0)""# } ?? ""
  return #"""
    {"cacheReload":"reloaded","deviceChecks":[{"check":"checked","device":"1A.2B.3C"}],"expectedUnreadable":[],"interruption":null,"interruptionDetail":null,\#
    "isComplete":\#(isComplete),"mismatches":[],"modemChecked":true\#(message),"notWritten":0,"outcome":"\#(outcome)","persistence":"saved","planId":"\#(planId)","scene":4,\#
    "steps":[{"effect":"write","kind":"addDeviceRecord","order":1,"outcome":"written","record":{"address":"11.22.33","data":[128,31,1],"group":4,"memoryAddress":"0x0FEF","role":"responder"},"target":"1A.2B.3C"},\#
    {"effect":"write","kind":"addModemRecord","order":2,"outcome":"writtenOnRetry","record":{"address":"1A.2B.3C","data":[0,0,0],"group":4,"memoryAddress":null,"role":"controller"},"target":"modem"}],\#
    "version":1,"written":2\#(extra)}
    """#
}

/// What the apply answers when step 2 was not written and the databases read back differently: the 502 body carries
/// the error's fields as well.
private let incompleteBody = #"""
  {"cacheReload":"failed","code":"outcomeUnknown","deviceChecks":[{"check":"unanswered","device":"1A.2B.3C"},{"check":"rejectsModemAfterUnlinking","device":"4D.5E.6F"}],\#
  "expectedUnreadable":["4D.5E.6F"],"interruption":"failed","interruptionDetail":"The modem stopped answering.","isComplete":false,\#
  "mismatches":[{"expected":{"address":"11.22.33","data":[128,31,1],"group":4,"memoryAddress":"0x0FEF","role":"responder"},"found":null,"memoryAddress":"0x0FEF","target":"1A.2B.3C"},\#
  {"expected":null,"found":{"address":"1A.2B.3C","data":[0,0,0],"group":4,"memoryAddress":null,"role":"controller"},"memoryAddress":null,"target":"modem"}],\#
  "message":"1 of 2 steps were made.","modemChecked":true,"notWritten":1,"outcome":"incomplete","persistence":"notConfigured","planId":"\#(planId)","requestId":"r-1","scene":4,"sent":true,\#
  "steps":[{"effect":"write","kind":"addDeviceRecord","order":1,"outcome":"written","record":{"address":"11.22.33","data":[128,31,1],"group":4,"memoryAddress":"0x0FEF","role":"responder"},"target":"1A.2B.3C"},\#
  {"effect":"write","kind":"addModemRecord","order":2,"outcome":"unanswered","record":{"address":"1A.2B.3C","data":[0,0,0],"group":4,"memoryAddress":null,"role":"controller"},"target":"modem"}],\#
  "version":1,"written":1}
  """#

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

private let consent = SceneMembershipConsent(writeLinkRecords: true, readFingerprint: planId)

@Suite("ServicePath plans a scene's members", .timeLimit(.minutes(1)))
struct ServicePathMembershipPlanTests {

  // MARK: The request

  @Test func aPlanIsPostedAsJSONWithTheMarkerAndNoIdempotencyKey() async throws {
    let (c, http) = try await calls(applicablePlan)

    _ = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: [])

    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/api/v1/scenes/4/plans")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == "1")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == nil)
  }

  @Test func theBodyNamesEachAdditionWithItsBytesAndGroupAndEachRemovalAsAnAddressOrADeviceAndGroup() async throws {
    let (c, http) = try await calls(applicablePlan)

    _ = try await c.planSceneMembership(
      scene: 4, add: [SceneMembershipAddition(device: lamp, onLevel: 128, rampRate: 31, group: 2), SceneMembershipAddition(device: keypad)],
      remove: [SceneMembershipRemoval(device: modem), SceneMembershipRemoval(device: keypad, group: 3)])

    #expect(body(await http.requests.last) == #"{"add":[{"device":"1A.2B.3C","group":2,"onLevel":128,"rampRate":31},{"device":"4D.5E.6F"}],"remove":["11.22.33",{"device":"4D.5E.6F","group":3}]}"#)
  }

  @Test func anEmptyListIsLeftOut() async throws {
    let (c, http) = try await calls(applicablePlan)

    _ = try await c.planSceneMembership(scene: 4, add: [], remove: [SceneMembershipRemoval(device: keypad)])
    #expect(body(await http.requests.last) == #"{"remove":["4D.5E.6F"]}"#)

    _ = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: [])
    #expect(body(await http.requests.last) == #"{"add":[{"device":"1A.2B.3C"}]}"#)
  }

  @Test func theBoundariesOfThePercentageRoundingAreExact() {
    // The documented rounding is (percent * 255 + 50) / 100: the nearest byte, halves up.
    let table: [(Int, UInt8)] = [(0, 0), (1, 3), (2, 5), (49, 125), (50, 128), (99, 252), (100, 255)]
    for (percent, byte) in table {
      #expect((percent * 255 + 50) / 100 == Int(byte), "\(percent)")
      #expect(SceneMembershipAddition(device: lamp, onLevelPercent: percent).onLevel == byte, "\(percent)")
    }
  }

  @Test func anOnLevelGivenAsAPercentageIsWrittenAsTheByteItStandsFor() async throws {
    let table: [(Int, UInt8)] = [(0, 0), (50, 128), (75, 191), (100, 255), (-5, 0), (140, 255)]
    for (percent, byte) in table {
      #expect(SceneMembershipAddition(device: lamp, onLevelPercent: percent).onLevel == byte, "\(percent)")
    }
  }

  // MARK: The plan

  @Test func aPlanCarriesItsIdItsExpiryAndWhetherItCanBeApplied() async throws {
    let (c, _) = try await calls(applicablePlan)

    let plan = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: [])

    #expect(plan.scene == 4)
    #expect(plan.id == planId)
    #expect(plan.fingerprint == planId)
    #expect(plan.expiresAt == Date(timeIntervalSince1970: 1_795_953_900))
    #expect(plan.isApplicable && !plan.isEmpty)
    #expect(plan.consent == SceneMembershipConsent(writeLinkRecords: true, readFingerprint: planId))
  }

  @Test func eachStepSaysWhatIsWrittenAndWhere() async throws {
    let (c, _) = try await calls(applicablePlan)

    let steps = try await c.planSceneMembership(scene: 4, add: [], remove: [SceneMembershipRemoval(device: keypad)]).steps

    #expect(steps.map(\.order) == [1, 2, 3, 4, 5])
    #expect(steps.map(\.kind) == [.markEndOfDatabase, .addDeviceRecord, .addModemRecord, .removeModemRecord, .removeDeviceRecord])
    #expect(steps.map(\.target) == [.device(lamp), .device(lamp), .modem, .modem, .device(keypad)])
    #expect(steps.map(\.effect) == [.write, .write, .write, .delete, .delete])
    #expect(steps.map(\.updatesInPlace) == [false, false, false, false, false])
    #expect(steps[1].record == SceneMembershipPlan.Record(role: .responder, group: 4, address: modem, data: [128, 31, 1], memoryAddress: 0x0FEF))
    #expect(steps[2].record == SceneMembershipPlan.Record(role: .controller, group: 4, address: lamp, data: [0, 0, 0], memoryAddress: nil))
    #expect(steps[0].risks == [.movesEndOfDatabase])
    #expect(steps[4].risks == [.rejectsModemOnceUnlinked])
    #expect(steps[1].risks.isEmpty)
  }

  @Test func aStepNamesEachByteOfTheRecordItWritesFromTheCatalogAndAServerThatSendsNoneGivesNone() async throws {
    let (c, _) = try await calls(applicablePlan)

    let steps = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []).steps

    #expect(steps[1].dataFields == [
      SceneMembershipPlan.DataField(position: 1, name: "onLevel", label: "On-level", value: 128, valueName: nil, isPerGroup: false),
      SceneMembershipPlan.DataField(position: 2, name: "rampRate", label: nil, value: 31, valueName: "0.5 s", isPerGroup: false),
      SceneMembershipPlan.DataField(position: 3, name: "group", label: nil, value: 1, valueName: nil, isPerGroup: true)
    ])
    #expect(steps.map(\.dataFields.count) == [0, 3, 0, 0, 0])
    let older = #"{"consent":null,"devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":false,"planId":"\#(planId)","refusals":[],"scene":4,"steps":[{"effect":"write","kind":"addModemRecord","order":1,"record":{"address":"11.22.33","data":[1,2,3],"group":4,"memoryAddress":null,"role":"controller"},"risks":[],"target":"modem","updateInPlace":false}],"version":1,"warnings":[]}"#
    let (old, _) = try await calls(json(older))
    #expect(try await old.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []).steps.first?.dataFields == [])
  }

  @Test func aStepKindOrRiskTheClientDoesNotKnowIsKeptByName() async throws {
    let body = #"{"consent":null,"devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":false,"planId":"\#(planId)","refusals":[],"scene":4,"steps":[{"effect":"write","kind":"rewriteEverything","order":1,"record":{"address":"11.22.33","data":[1,2,3],"group":4,"memoryAddress":null,"role":"responder"},"risks":["catchesFire"],"target":"modem","updateInPlace":true}],"version":1,"warnings":[]}"#
    let (c, _) = try await calls(json(body))

    let step = try #require(try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []).steps.first)

    #expect(step.kind == .other("rewriteEverything"))
    #expect(step.risks == [.other("catchesFire")])
    #expect(step.updatesInPlace)
  }

  @Test func eachDeviceSaysWhetherItTakesARemoteWrite() async throws {
    let (c, _) = try await calls(applicablePlan)

    let devices = try await c.planSceneMembership(scene: 4, add: [], remove: [SceneMembershipRemoval(device: keypad)]).devices

    #expect(devices == [
      SceneMembershipPlan.Device(address: lamp, product: "Example Dimmer", engine: "i2cs", acceptsRemoteWrite: true),
      SceneMembershipPlan.Device(address: keypad, product: nil, engine: nil, acceptsRemoteWrite: false)
    ])
  }

  @Test func aWarningKeepsItsCodeItsDeviceAndItsDetail() async throws {
    let (c, _) = try await calls(applicablePlan)

    let plan = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: [])

    #expect(plan.warnings == [SceneMembershipPlan.Finding(code: .unverifiedLinkData, device: lamp, detail: "The catalog says nothing about Data 3.")])
    #expect(plan.refusals.isEmpty)
  }

  @Test func aPlanThatCannotBeAppliedHasNoConsentAndSaysWhyPerDeviceOrForTheModem() async throws {
    let (c, _) = try await calls(refusedPlan)

    let plan = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: [])

    #expect(!plan.isApplicable && plan.isEmpty)
    #expect(plan.consent == nil)
    #expect(plan.refusals == [
      SceneMembershipPlan.Finding(code: .notIdentified, device: lamp, detail: nil),
      SceneMembershipPlan.Finding(code: .databaseNotCached, device: nil, detail: nil)
    ])
  }

  @Test func everyCodeTheServiceGivesIsTypedAndOneItDoesNotKnowIsKeptByName() async throws {
    let table: [(String, SceneMembershipPlan.Finding.Code)] = [
      ("alreadyMember", .alreadyMember), ("notAMember", .notAMember), ("halfLinkCompleted", .halfLinkCompleted),
      ("unverifiedLinkData", .unverifiedLinkData), ("databaseNotCached", .databaseNotCached), ("unknownGroup", .unknownGroup),
      ("duplicateEntry", .duplicateEntry), ("addedAndRemoved", .addedAndRemoved), ("notIdentified", .notIdentified),
      ("notInCatalog", .notInCatalog), ("unsupportedEngine", .unsupportedEngine), ("rejectsModem", .rejectsModem),
      ("damagedRecords", .damagedRecords), ("noEndOfDatabase", .noEndOfDatabase), ("databaseFull", .databaseFull),
      ("unexpectedDatabaseLayout", .unexpectedDatabaseLayout), ("groupCannotRespond", .groupCannotRespond),
      ("undescribedLinkData", .undescribedLinkData), ("unknownLinkDataByte", .unknownLinkDataByte), ("valueNotTaken", .valueNotTaken),
      ("valueOutOfRange", .valueOutOfRange), ("notYetSupported", .notYetSupported), ("laterCode", .other("laterCode"))
    ]
    for (name, code) in table {
      let body = #"{"consent":null,"devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"planId":"\#(planId)","refusals":[{"code":"\#(name)","detail":null,"device":null}],"scene":4,"steps":[],"version":1,"warnings":[]}"#
      let (c, _) = try await calls(json(body))

      let plan = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: [])

      #expect(plan.refusals.map(\.code) == [code], "\(name)")
    }
  }

  @Test func aPlanThatBreaksTheContractIsABadResponseAndNeverAHalfReadPlan() async throws {
    let good = #"{"consent":null,"devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"planId":"\#(planId)","refusals":[],"scene":4,"steps":[],"version":1,"warnings":[]}"#
    let step = #"{"effect":"write","kind":"addModemRecord","order":1,"record":{"address":"11.22.33","data":[1,2,3],"group":4,"memoryAddress":null,"role":"controller"},"target":"modem","updateInPlace":false,"risks":[]}"#
    let bodies = [
      "not json", "{}",
      good.replacingOccurrences(of: "2026-11-29T12:05:00Z", with: "tomorrow"),
      good.replacingOccurrences(of: #""steps":[]"#, with: #""steps":[\#(step.replacingOccurrences(of: "\"target\":\"modem\"", with: "\"target\":\"nonsense\""))]"#),
      good.replacingOccurrences(of: #""steps":[]"#, with: #""steps":[\#(step.replacingOccurrences(of: "\"effect\":\"write\"", with: "\"effect\":\"smudge\""))]"#),
      good.replacingOccurrences(of: #""steps":[]"#, with: #""steps":[\#(step.replacingOccurrences(of: "\"role\":\"controller\"", with: "\"role\":\"sideways\""))]"#),
      good.replacingOccurrences(of: #""steps":[]"#, with: #""steps":[\#(step.replacingOccurrences(of: "[1,2,3]", with: "[1,2,300]"))]"#),
      good.replacingOccurrences(of: #""steps":[]"#, with: #""steps":[\#(step.replacingOccurrences(of: "null", with: "\"0xZZ\""))]"#),
      good.replacingOccurrences(of: #""refusals":[]"#, with: #""refusals":[{"code":"notIdentified","detail":null,"device":"nonsense"}]"#),
      good.replacingOccurrences(of: #""consent":null"#, with: #""consent":{"readFingerprint":"x","writeLinkRecords":"yes"}"#)
    ]
    for body in bodies {
      let (c, _) = try await calls(json(body))

      await #expect(throws: ConnectionPathError.badResponse, "\(body)") { _ = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []) }
    }
  }

  @Test func aPlanLostInFlightIsInterruptedAndAnAnswerThatIsNotTheServiceIsABadResponse() async throws {
    await #expect(throws: ConnectionPathError.interrupted) { _ = try await lost().planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []) }

    let (other, _) = try await calls(HTTPResponse(statusCode: 404, body: Data("<html>no</html>".utf8)))
    await #expect(throws: ConnectionPathError.badResponse) { _ = try await other.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []) }
  }

  // MARK: Refusals

  @Test func theServicesPlanRefusalsBecomeTheErrorsTheyAre() async throws {
    let controlErrors: [(String, Int, ServiceControlError)] = [
      ("unknownScene", 404, .unknownScene), ("databasesUnavailable", 422, .databasesUnavailable), ("busy", 409, .busy)
    ]
    for (code, status, expected) in controlErrors {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []) }
    }
    let connectionErrors: [(String, Int, ConnectionError)] = [
      ("invalidScene", 400, .invalidScene), ("invalidMembership", 400, .invalidMembership), ("invalidBody", 400, .invalidBody)
    ]
    for (code, status, expected) in connectionErrors {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []) }
    }
  }

  @Test func aCredentialRefusedOrWithoutTheAdminScopeIsUnauthorizedOrForbidden() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await c.planSceneMembership(scene: 4, add: [SceneMembershipAddition(device: lamp)], remove: []) }
    }
  }
}

@Suite("ServicePath applies a scene membership plan", .timeLimit(.minutes(1)))
struct ServicePathMembershipApplyTests {

  // MARK: The request

  @Test func anApplyIsPostedToThePlansPathWithTheMarkerTheKeyAndTheConsentAndNothingElse() async throws {
    let (c, http) = try await calls(json(applied(outcome: "applied", isComplete: true)))

    _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/api/v1/scenes/4/plans/\(planId)/apply")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == "1")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "apply-1")
    #expect(body(request) == #"{"consent":{"readFingerprint":"\#(planId)","writeLinkRecords":true}}"#)
  }

  @Test func consentThatDoesNotAgreeIsSentAsItIsSoTheServiceRefusesItNotTheClient() async throws {
    let (c, http) = try await calls(refusal("consentRequired", sent: false, status: 422))

    await #expect(throws: ServiceControlError.consentRequired) {
      _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: SceneMembershipConsent(writeLinkRecords: false, readFingerprint: planId), idempotencyKey: "apply-1")
    }
    #expect(body(await http.requests.last) == #"{"consent":{"readFingerprint":"\#(planId)","writeLinkRecords":false}}"#)
  }

  // MARK: The outcome

  @Test func aCompleteApplyIsAppliedWithEachStepsOutcomeAndTheCacheReloaded() async throws {
    let (c, _) = try await calls(json(applied(outcome: "applied", isComplete: true)))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .applied)
    #expect(outcome.isComplete)
    #expect(outcome.scene == 4 && outcome.planId == planId)
    #expect(outcome.written == 2 && outcome.notWritten == 0)
    #expect(outcome.steps.map(\.outcome) == [.written, .writtenOnRetry])
    #expect(outcome.steps.map(\.order) == [1, 2])
    #expect(outcome.steps.map(\.kind) == [.addDeviceRecord, .addModemRecord])
    #expect(outcome.steps.map(\.target) == [.device(lamp), .modem])
    #expect(outcome.steps[0].record == SceneMembershipPlan.Record(role: .responder, group: 4, address: modem, data: [128, 31, 1], memoryAddress: 0x0FEF))
    #expect(outcome.mismatches.isEmpty)
    #expect(outcome.cacheReload == .reloaded)
    #expect(outcome.expectedUnreadable.isEmpty)
    #expect(outcome.isModemChecked)
    #expect(outcome.deviceChecks == [SceneMembershipOutcome.DeviceCheck(device: lamp, check: .checked)])
    #expect(outcome.interruption == nil)
    #expect(outcome.persistence == .saved)
    #expect(outcome.message == nil)
  }

  @Test func anApplyWhoseReadBackDidNotFinishIsAppliedUnverifiedWithItsMessage() async throws {
    let text = "Every step was made, but reading the databases again did not finish."
    let (c, _) = try await calls(json(applied(outcome: "appliedUnverified", isComplete: false, message: text)))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .appliedUnverified)
    #expect(!outcome.isComplete)
    #expect(outcome.message == text)
  }

  @Test func aDeviceThatWasNotReadAgainIsANamedCheckAndNotAnUnknownOne() async throws {
    let (c, _) = try await calls(json(incompleteBody.replacingOccurrences(of: #""check":"unanswered""#, with: #""check":"notRead""#), status: 502))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.deviceChecks.map(\.check) == [.notRead, .rejectsModemAfterUnlinking])
  }

  @Test func anApplyThatStoppedPartwayAnswers502YetIsAnIncompleteOutcomeNotAnError() async throws {
    let (c, _) = try await calls(json(incompleteBody, status: 502))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .incomplete)
    #expect(!outcome.isComplete)
    #expect(outcome.written == 1 && outcome.notWritten == 1)
    #expect(outcome.steps.map(\.outcome) == [.written, .unanswered])
    #expect(outcome.mismatches == [
      SceneMembershipOutcome.Mismatch(
        target: .device(lamp), memoryAddress: 0x0FEF,
        expected: SceneMembershipPlan.Record(role: .responder, group: 4, address: modem, data: [128, 31, 1], memoryAddress: 0x0FEF), found: nil),
      SceneMembershipOutcome.Mismatch(
        target: .modem, memoryAddress: nil, expected: nil,
        found: SceneMembershipPlan.Record(role: .controller, group: 4, address: lamp, data: [0, 0, 0], memoryAddress: nil))
    ])
    #expect(outcome.cacheReload == .failed)
    #expect(outcome.expectedUnreadable == [keypad])
    #expect(outcome.deviceChecks.map(\.check) == [.unanswered, .rejectsModemAfterUnlinking])
    #expect(outcome.interruption == .failed("The modem stopped answering."))
    #expect(outcome.persistence == .notConfigured)
  }

  @Test func everyStepOutcomeTheServiceGivesIsTypedAndOneItDoesNotKnowIsKeptByName() async throws {
    let table: [(String, SceneMembershipOutcome.StepOutcome)] = [
      ("written", .written), ("writtenOnRetry", .writtenOnRetry), ("unverifiable", .unverifiable), ("notWritten", .notWritten),
      ("rejected", .rejected), ("unanswered", .unanswered), ("notReached", .notReached), ("laterOutcome", .other("laterOutcome"))
    ]
    for (name, expected) in table {
      let body = applied(outcome: "incomplete", isComplete: false).replacingOccurrences(of: "\"outcome\":\"written\"", with: "\"outcome\":\"\(name)\"")
      let (c, _) = try await calls(json(body, status: 502))

      let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

      #expect(outcome.steps.first?.outcome == expected, "\(name)")
    }
  }

  @Test func aCanceledApplyIsAnInterruptionWithNoDetail() async throws {
    let body = applied(outcome: "incomplete", isComplete: false).replacingOccurrences(of: #""interruption":null"#, with: #""interruption":"canceled""#)
    let (c, _) = try await calls(json(body, status: 502))

    #expect(try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1").interruption == .canceled)
  }

  @Test func anApplyAnswerThatCannotBeReadMayHaveWrittenSoItIsAnUnknownOutcomeNeverABadResponse() async throws {
    let good = applied(outcome: "applied", isComplete: true)
    let bodies = [
      "{}", "not json",
      good.replacingOccurrences(of: #""target":"modem""#, with: #""target":"nonsense""#)
    ]
    for body in bodies {
      let (c, _) = try await calls(json(body))

      await #expect(throws: ConnectionError.outcomeUnknown(sent: true), "\(body)") { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
    }
  }

  @Test func aNewNameInAnAnswerAfterWritesKeepsTheRealOutcomeAndIsKeptByName() async throws {
    let body = incompleteBody
      .replacingOccurrences(of: #""interruption":"failed""#, with: #""interruption":"powerLost""#)
      .replacingOccurrences(of: #""cacheReload":"failed""#, with: #""cacheReload":"partial""#)
      .replacingOccurrences(of: #""persistence":"notConfigured""#, with: #""persistence":"someday""#)
      .replacingOccurrences(of: #""check":"unanswered""#, with: #""check":"slow""#)
    let (c, _) = try await calls(json(body, status: 502))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .incomplete)
    #expect(outcome.steps.map(\.outcome) == [.written, .unanswered])
    #expect(outcome.interruption == .other("powerLost"))
    #expect(outcome.cacheReload == .other("partial"))
    #expect(outcome.persistence == nil)
    #expect(outcome.deviceChecks.map(\.check) == [.other("slow"), .rejectsModemAfterUnlinking])
  }

  @Test func aMissingKeyNeverTurnsAWrittenOutcomeIntoAnUnknownOne() async throws {
    var object = try #require(try JSONSerialization.jsonObject(with: Data(incompleteBody.utf8)) as? [String: Any])
    for key in ["persistence", "cacheReload", "interruption", "interruptionDetail", "message", "expectedUnreadable", "deviceChecks", "mismatches", "modemChecked"] { object[key] = nil }
    let body = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    let (c, _) = try await calls(json(body, status: 502))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .incomplete)
    #expect(outcome.steps.map(\.outcome) == [.written, .unanswered])
    #expect(outcome.written == 1 && outcome.notWritten == 1)
    #expect(outcome.mismatches.isEmpty && outcome.deviceChecks.isEmpty && outcome.expectedUnreadable.isEmpty)
    #expect(outcome.interruption == nil && outcome.persistence == nil && outcome.message == nil)
    #expect(outcome.cacheReload == .other("missing"))
    #expect(!outcome.isModemChecked)
  }

  @Test func aMissingStepsListStillMakesTheAnswerUnreadable() async throws {
    var object = try #require(try JSONSerialization.jsonObject(with: Data(applied(outcome: "applied", isComplete: true).utf8)) as? [String: Any])
    object["steps"] = nil
    let body = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    let (c, _) = try await calls(json(body))

    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
  }

  @Test func anOutcomeNameTheClientDoesNotKnowIsKeptByNameWithTheRestOfTheAnswer() async throws {
    let (c, _) = try await calls(json(applied(outcome: "finishedLater", isComplete: false)))

    let outcome = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1")

    #expect(outcome.result == .other("finishedLater"))
    #expect(outcome.written == 2 && outcome.steps.count == 2)
  }

  @Test func aFailureAnswerThatCannotBeReadAsAnOutcomeIsAnUnknownOutcomeThatSaysItWasSent() async throws {
    let (c, _) = try await calls(refusal("outcomeUnknown", sent: true, status: 502))

    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }

    let (unsent, _) = try await calls(refusal("outcomeUnknown", sent: false, status: 502))
    await #expect(throws: ConnectionError.outcomeUnknown(sent: false)) { _ = try await unsent.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
  }

  @Test func anApplyLostAfterItWasSentIsAnUnknownOutcomeThatSaysItWasSent() async throws {
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await lost().applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
  }

  @Test func aGatewayAnswerThatIsNotTheServicesAfterTheRequestWasSentIsAnUnknownOutcomeNotARefusal() async throws {
    let answers = [
      HTTPResponse(statusCode: 502, body: Data("<html>Bad Gateway</html>".utf8)), HTTPResponse(statusCode: 504, body: Data("<html>Gateway Timeout</html>".utf8)),
      HTTPResponse(statusCode: 503, body: Data()), json(#"{"error":"bad gateway"}"#, status: 502), json(#"{"version":1,"code":"x"}"#, status: 504)
    ]
    for answer in answers {
      let (c, _) = try await calls(answer)

      await #expect(throws: ConnectionError.outcomeUnknown(sent: true), "\(answer.statusCode)") { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
    }
  }

  @Test func aTypedRefusalThatSentNothingStaysARefusalEvenOn504() async throws {
    let (c, _) = try await calls(refusal("deviceNotAnswering", sent: false, status: 504))

    await #expect(throws: ServiceControlError.deviceNotAnswering) { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
  }

  // MARK: Refusals

  @Test func theServicesApplyRefusalsBecomeTheServiceControlErrorsTheyAre() async throws {
    let table: [(String, Int, Bool, ServiceControlError)] = [
      ("unknownPlan", 404, false, .unknownPlan), ("planExpired", 410, false, .planExpired), ("planAlreadyApplied", 409, false, .planAlreadyApplied),
      ("planNotApplicable", 422, false, .planNotApplicable), ("planStale", 409, false, .planStale), ("consentRequired", 422, false, .consentRequired),
      ("consentMismatch", 422, false, .consentMismatch), ("deviceNotAnswering", 504, false, .deviceNotAnswering), ("busy", 409, false, .busy),
      ("databasesUnavailable", 422, false, .databasesUnavailable), ("unknownScene", 404, false, .unknownScene)
    ]
    for (code, status, sent, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: sent, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
    }
  }

  @Test func anInvalidBodyAnInvalidSceneAndAReusedKeyAreConnectionErrors() async throws {
    let table: [(String, Int, ConnectionError)] = [("invalidBody", 400, .invalidBody), ("invalidScene", 400, .invalidScene), ("idempotencyKeyReused", 422, .idempotencyKeyReused)]
    for (code, status, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
    }
  }

  @Test func aModemThatIsAwayKeepsItsCause() async throws {
    let (c, _) = try await calls(json(#"{"version":1,"code":"modemUnavailable","message":"Away.","sent":false,"requestId":"r-1","cause":"connecting"}"#, status: 503))

    await #expect(throws: ServiceControlError.modemUnavailable(.connecting)) { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
  }

  @Test func aCredentialWithoutTheAdminScopeIsForbiddenAndOneRefusedIsUnauthorized() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await c.applySceneMembership(scene: 4, planId: planId, consent: consent, idempotencyKey: "apply-1") }
    }
  }
}

@Suite("A scene membership request is checked before anything is sent", .timeLimit(.minutes(1)))
struct MembershipRequestValidationTests {
  private let add = [SceneMembershipAddition(device: lamp)]

  /// How many requests reached the service beyond the health check that opens the path.
  private func sent(_ http: FakeHTTPClient) async -> Int { await http.requests.count - 1 }

  @Test func aPlanIdThatIsNotAPlainTokenIsRefusedAndNothingIsSent() async throws {
    let bad = ["", "a/b", "a?x=1", "a#b", "..", "../x", "a b", "sha256:ab\n", "é", String(repeating: "a", count: 129), "a%2Fb"]
    for id in bad {
      let (c, http) = try await calls(json(applied(outcome: "applied", isComplete: true)))

      await #expect(throws: ServiceControlError.unknownPlan, "\(id)") { _ = try await c.applySceneMembership(scene: 4, planId: id, consent: consent, idempotencyKey: "k") }
      #expect(await sent(http) == 0, "\(id)")
    }
  }

  @Test func theIdOfARealPlanAndOtherPlainTokensAreAccepted() async throws {
    for id in [planId, "abc-DEF_123", String(repeating: "a", count: 128)] {
      let (c, http) = try await calls(json(applied(outcome: "applied", isComplete: true)))

      _ = try await c.applySceneMembership(scene: 4, planId: id, consent: consent, idempotencyKey: "k")

      #expect(await sent(http) == 1, "\(id)")
    }
  }

  @Test func aSceneOutsideOneThrough254IsInvalidSceneForBothCallsAndNothingIsSent() async throws {
    for number in [0, 255, -1, 1000] {
      let (c, http) = try await calls(applicablePlan)

      await #expect(throws: ConnectionError.invalidScene, "\(number)") { _ = try await c.planSceneMembership(scene: number, add: add, remove: []) }
      await #expect(throws: ConnectionError.invalidScene, "\(number)") { _ = try await c.applySceneMembership(scene: number, planId: planId, consent: consent, idempotencyKey: "k") }
      #expect(await sent(http) == 0)
    }
  }

  @Test func aGroupOutsideOneThrough255AnEmptyChangeAndTooLongAListAreInvalidMembership() async throws {
    let many = (0..<33).map { _ in SceneMembershipAddition(device: lamp) }
    let changes: [([SceneMembershipAddition], [SceneMembershipRemoval])] = [
      ([SceneMembershipAddition(device: lamp, group: 0)], []), ([SceneMembershipAddition(device: lamp, group: 256)], []),
      ([], [SceneMembershipRemoval(device: lamp, group: 0)]), ([], [SceneMembershipRemoval(device: lamp, group: -1)]),
      ([], []), (many, []), ([], many.map { SceneMembershipRemoval(device: $0.device) })
    ]
    for (add, remove) in changes {
      let (c, http) = try await calls(applicablePlan)

      await #expect(throws: ConnectionError.invalidMembership) { _ = try await c.planSceneMembership(scene: 4, add: add, remove: remove) }
      #expect(await sent(http) == 0)
    }
  }

  @Test func theGroupsAtTheEdgesOfTheRangeAreSent() async throws {
    let (c, http) = try await calls(applicablePlan)

    _ = try await c.planSceneMembership(scene: 254, add: [SceneMembershipAddition(device: lamp, group: 255)], remove: [SceneMembershipRemoval(device: keypad, group: 1)])

    #expect(await sent(http) == 1)
  }
}
