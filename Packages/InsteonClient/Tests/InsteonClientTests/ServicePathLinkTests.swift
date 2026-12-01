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
private let planId = "sha256:" + String(repeating: "cd", count: 32)
private let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
private let modem = InsteonAddress(0x11, 0x22, 0x33)

/// What `POST /api/v1/links/plans` answers for adding the lamp, with the keys sorted as the route writes them.
private let addPlan = json(
  #"""
  {"action":"add","consent":{"readFingerprint":"\#(planId)","writeLinkRecords":true},"device":"1A.2B.3C","devices":[\#
  {"acceptsRemoteWrite":true,"address":"1A.2B.3C","engine":"i2cs","product":"Example Dimmer"}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":true,"isEmpty":false,\#
  "linksInPlace":[{"address":"11.22.33","data":[0,0,0],"group":1,"memoryAddress":"0x0FF7","role":"controller"}],\#
  "method":"database","orphans":[{"address":"0A.0B.0C","data":[0,0,0],"group":3,"memoryAddress":"0x0FDF","role":"responder"}],\#
  "planId":"\#(planId)","refusals":[],"steps":[\#
  {"effect":"write","kind":"markEndOfDatabase","order":1,"record":{"address":"00.00.00","data":[0,0,0],"group":0,"memoryAddress":"0x0FE7","role":"responder"},"risks":["movesEndOfDatabase"],"target":"1A.2B.3C"},\#
  {"effect":"write","kind":"addDeviceRecord","order":2,"record":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"risks":[],"target":"1A.2B.3C"},\#
  {"effect":"write","kind":"addModemRecord","order":3,"record":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"risks":[],"target":"modem"}],\#
  "version":1,"warnings":[{"code":"partlyLinked","detail":"1 of the records the links need are in place.","device":"1A.2B.3C"}]}
  """#)

private let removePlan = json(
  #"""
  {"action":"remove","consent":{"readFingerprint":"\#(planId)","writeLinkRecords":true},"device":"1A.2B.3C","devices":[\#
  {"acceptsRemoteWrite":true,"address":"1A.2B.3C","engine":"i2cs","product":null}],\#
  "expiresAt":"2026-11-29T12:05:00.250Z","isApplicable":true,"isEmpty":false,"linksInPlace":[],"method":"database","orphans":[],"planId":"\#(planId)","refusals":[],"steps":[\#
  {"effect":"delete","kind":"removeModemRecord","order":1,"record":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"risks":["removesLink"],"target":"modem"},\#
  {"effect":"delete","kind":"removeOrphanRecord","order":2,"record":{"address":"0A.0B.0C","data":[0,0,0],"group":3,"memoryAddress":"0x0FDF","role":"responder"},"risks":[],"target":"1A.2B.3C"},\#
  {"effect":"delete","kind":"removeDeviceRecord","order":3,"record":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"risks":["removesLink","rejectsModemOnceUnlinked"],"target":"1A.2B.3C"}],\#
  "version":1,"warnings":[{"code":"removesEveryLink","detail":null,"device":"1A.2B.3C"}]}
  """#)

private let refusedPlan = json(
  #"""
  {"action":"add","consent":null,"device":"1A.2B.3C","devices":[{"acceptsRemoteWrite":false,"address":"1A.2B.3C","engine":null,"product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database","orphans":[],"planId":null,\#
  "refusals":[{"code":"notIdentified","detail":null,"device":"1A.2B.3C"},{"code":"databaseNotCached","detail":null,"device":null}],\#
  "steps":[],"version":1,"warnings":[]}
  """#)

private func refusal(_ code: String, sent: Bool, status: Int) -> HTTPResponse {
  json(#"{"version":1,"code":"\#(code)","message":"Refused.","sent":\#(sent),"requestId":"r-1"}"#, status: status)
}

private func calls(_ answer: HTTPResponse) async throws -> (any ConnectionCalls, FakeHTTPClient) {
  let http = FakeHTTPClient { request in request.url?.path == "/api/v1/health" ? healthy : answer }
  return (try await ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: token, http: http).open(), http)
}

private func body(_ request: URLRequest?) -> String { request?.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }

@Suite("ServicePath plans adding and removing a device", .timeLimit(.minutes(1)))
struct ServicePathLinkPlanTests {

  // MARK: The request

  @Test func aPlanIsPostedAsJSONWithTheMarkerAndNoIdempotencyKey() async throws {
    let (c, http) = try await calls(addPlan)

    _ = try await c.planLink(action: .add, device: lamp)

    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/api/v1/links/plans")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == "1")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == nil)
  }

  @Test func theBodyHoldsTheActionTheDeviceAndTheDatabaseMethodAndNothingElse() async throws {
    let (c, http) = try await calls(addPlan)

    _ = try await c.planLink(action: .add, device: lamp)
    #expect(body(await http.requests.last) == #"{"action":"add","device":"1A.2B.3C","method":"database"}"#)

    _ = try await c.planLink(action: .remove, device: modem)
    #expect(body(await http.requests.last) == #"{"action":"remove","device":"11.22.33","method":"database"}"#)
  }

  // MARK: The plan

  @Test func anAdditionCarriesItsIdExpiryStepsAndTheConsentThatNamesThePlan() async throws {
    let (c, _) = try await calls(addPlan)

    let plan = try await c.planLink(action: .add, device: lamp)

    #expect(plan.action == .add)
    #expect(plan.device == lamp)
    #expect(plan.id == planId)
    #expect(plan.expiresAt == Date(timeIntervalSince1970: 1_795_953_900))
    #expect(plan.isApplicable && !plan.isEmpty)
    #expect(plan.consent == DeviceLinkConsent(writeLinkRecords: true, readFingerprint: planId))
    #expect(plan.steps.map(\.order) == [1, 2, 3])
    #expect(plan.steps.map(\.kind) == [.markEndOfDatabase, .addDeviceRecord, .addModemRecord])
    #expect(plan.steps.map(\.target) == [.device(lamp), .device(lamp), .modem])
    #expect(plan.steps.map(\.effect) == [.write, .write, .write])
    #expect(plan.steps.map(\.risks) == [[.movesEndOfDatabase], [], []])
    #expect(plan.steps[1].record == SceneMembershipPlan.Record(role: .responder, group: 1, address: modem, data: [255, 31, 1], memoryAddress: 0x0FEF))
    #expect(plan.steps[2].record.memoryAddress == nil)
    #expect(plan.devices == [SceneMembershipPlan.Device(address: lamp, product: "Example Dimmer", engine: "i2cs", acceptsRemoteWrite: true)])
    #expect(plan.linksInPlace == [SceneMembershipPlan.Record(role: .controller, group: 1, address: modem, data: [0, 0, 0], memoryAddress: 0x0FF7)])
    #expect(plan.orphans == [SceneMembershipPlan.Record(role: .responder, group: 3, address: InsteonAddress(0x0A, 0x0B, 0x0C), data: [0, 0, 0], memoryAddress: 0x0FDF)])
    #expect(plan.warnings == [DeviceLinkPlan.Finding(code: .partlyLinked, device: lamp, detail: "1 of the records the links need are in place.")])
    #expect(plan.refusals.isEmpty)
  }

  @Test func aRemovalDeletesAndItsRisksAreTyped() async throws {
    let (c, _) = try await calls(removePlan)

    let plan = try await c.planLink(action: .remove, device: lamp)

    #expect(plan.action == .remove)
    #expect(plan.expiresAt == Date(timeIntervalSince1970: 1_795_953_900.25), "fractional seconds are read")
    #expect(plan.steps.map(\.kind) == [.removeModemRecord, .removeOrphanRecord, .removeDeviceRecord])
    #expect(plan.steps.map(\.effect) == [.delete, .delete, .delete])
    #expect(plan.steps.map(\.risks) == [[.removesLink], [], [.removesLink, .rejectsModemOnceUnlinked]])
    #expect(plan.warnings.map(\.code) == [.removesEveryLink])
  }

  @Test func aPlanThatCannotBeAppliedHasNoIdNoConsentAndSaysWhyPerDeviceOrForTheModem() async throws {
    let (c, _) = try await calls(refusedPlan)

    let plan = try await c.planLink(action: .add, device: lamp)

    #expect(plan.id == nil)
    #expect(plan.consent == nil)
    #expect(!plan.isApplicable && plan.isEmpty)
    #expect(plan.refusals == [
      DeviceLinkPlan.Finding(code: .notIdentified, device: lamp, detail: nil),
      DeviceLinkPlan.Finding(code: .databaseNotCached, device: nil, detail: nil)
    ])
  }

  @Test func everyFindingCodeTheServiceGivesIsTypedAndOneItDoesNotKnowIsKeptByName() async throws {
    let table: [(String, DeviceLinkPlan.Finding.Code)] = [
      ("alreadyLinked", .alreadyLinked), ("partlyLinked", .partlyLinked), ("notLinked", .notLinked), ("removesEveryLink", .removesEveryLink),
      ("orphansLeftInPlace", .orphansLeftInPlace), ("notIdentified", .notIdentified), ("notInCatalog", .notInCatalog), ("noCatalogLinks", .noCatalogLinks),
      ("undescribedLinkData", .undescribedLinkData), ("unknownLinkDataByte", .unknownLinkDataByte), ("unsupportedEngine", .unsupportedEngine),
      ("rejectsModem", .rejectsModem), ("damagedRecords", .damagedRecords), ("noEndOfDatabase", .noEndOfDatabase), ("databaseFull", .databaseFull),
      ("databaseNotCached", .databaseNotCached), ("unexpectedDatabaseLayout", .unexpectedDatabaseLayout), ("wouldOverwriteRecord", .wouldOverwriteRecord),
      ("changedSincePlanned", .changedSincePlanned), ("aCodeFromALaterService", .other("aCodeFromALaterService"))
    ]
    for (name, code) in table {
      let text = #"{"action":"add","consent":null,"device":"1A.2B.3C","devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database","orphans":[],"planId":null,"refusals":[{"code":"\#(name)","detail":null,"device":null}],"steps":[],"version":1,"warnings":[]}"#
      let (c, _) = try await calls(json(text))

      let plan = try await c.planLink(action: .add, device: lamp)

      #expect(plan.refusals.map(\.code) == [code], "\(name)")
    }
  }

  @Test func aStepKindRiskActionOrEffectTheClientDoesNotKnowIsKeptByNameNotACrash() async throws {
    let text = #"""
      {"action":"swap","consent":null,"device":"1A.2B.3C","devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":false,"linksInPlace":[],"method":"database","orphans":[],"planId":null,"refusals":[],\#
      "steps":[{"effect":"write","kind":"rewriteRecord","order":1,"record":{"address":"11.22.33","data":[0,0,0],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"risks":["burnsTheFuse"],"target":"1A.2B.3C"}],"version":1,"warnings":[]}
      """#
    let (c, _) = try await calls(json(text))

    let plan = try await c.planLink(action: .add, device: lamp)

    #expect(plan.action == .other("swap"))
    #expect(plan.steps.map(\.kind) == [.other("rewriteRecord")])
    #expect(plan.steps.map(\.risks) == [[.other("burnsTheFuse")]])
  }

  @Test func aPlanThatBreaksTheContractIsABadResponseAndNeverAHalfReadPlan() async throws {
    let broken = [
      #"{"version":1}"#,
      addPlan.bodyText.replacingOccurrences(of: "2026-11-29T12:05:00Z", with: "tomorrow"),
      addPlan.bodyText.replacingOccurrences(of: #""target":"modem""#, with: #""target":"nowhere""#),
      addPlan.bodyText.replacingOccurrences(of: #""role":"controller""#, with: #""role":"boss""#),
      addPlan.bodyText.replacingOccurrences(of: #""effect":"write","kind":"addModemRecord""#, with: #""effect":"scribble","kind":"addModemRecord""#),
      addPlan.bodyText.replacingOccurrences(of: #""device":"1A.2B.3C","devices""#, with: #""device":"not an address","devices""#)
    ]
    for text in broken {
      let (c, _) = try await calls(json(text))

      await #expect(throws: ConnectionPathError.badResponse) { _ = try await c.planLink(action: .add, device: lamp) }
    }
  }

  @Test func aPlanLostInFlightIsInterruptedAndAnAnswerThatIsNotTheServiceIsABadResponse() async throws {
    let http = FakeHTTPClient { request in
      if request.url?.path == "/api/v1/health" { return healthy }
      throw Unplugged()
    }
    let lost = try await ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: token, http: http).open()
    await #expect(throws: ConnectionPathError.interrupted) { _ = try await lost.planLink(action: .add, device: lamp) }

    let (page, _) = try await calls(HTTPResponse(statusCode: 404, body: Data("<html>Not Found</html>".utf8)))
    await #expect(throws: ConnectionPathError.badResponse) { _ = try await page.planLink(action: .add, device: lamp) }
  }

  // MARK: Refusals

  @Test func theServicesPlanRefusalsBecomeTheErrorsTheyAre() async throws {
    let controlErrors: [(String, Int, ServiceControlError)] = [("databasesUnavailable", 422, .databasesUnavailable), ("busy", 409, .busy)]
    for (code, status, expected) in controlErrors {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.planLink(action: .add, device: lamp) }
    }
    let others: [(String, Int)] = [
      ("invalidLinkRequest", 400), ("invalidAddress", 400), ("apiMarkerMissing", 400), ("unsupportedMediaType", 415), ("bodyTooLarge", 413), ("requestRejected", 400), ("canceled", 499)
    ]
    for (code, status) in others {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: ConnectionError.rejected(code: code, sent: false), "\(code)") { _ = try await c.planLink(action: .add, device: lamp) }
    }
  }

  @Test func aCredentialRefusedOrWithoutTheAdminScopeIsUnauthorizedOrForbidden() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await c.planLink(action: .add, device: lamp) }
    }
  }
}

extension HTTPResponse {
  fileprivate var bodyText: String { String(decoding: body, as: UTF8.self) }
}
