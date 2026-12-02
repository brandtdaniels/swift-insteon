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
  "method":"database","scenes":[],"orphans":[{"address":"0A.0B.0C","data":[0,0,0],"group":3,"memoryAddress":"0x0FDF","role":"responder"}],\#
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
  "expiresAt":"2026-11-29T12:05:00.250Z","isApplicable":true,"isEmpty":false,"linksInPlace":[],"method":"database","scenes":[],"orphans":[],"planId":"\#(planId)","refusals":[],"steps":[\#
  {"effect":"delete","kind":"removeModemRecord","order":1,"record":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"risks":["removesLink"],"target":"modem"},\#
  {"effect":"delete","kind":"removeOrphanRecord","order":2,"record":{"address":"0A.0B.0C","data":[0,0,0],"group":3,"memoryAddress":"0x0FDF","role":"responder"},"risks":[],"target":"1A.2B.3C"},\#
  {"effect":"delete","kind":"removeDeviceRecord","order":3,"record":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"risks":["removesLink","rejectsModemOnceUnlinked"],"target":"1A.2B.3C"}],\#
  "version":1,"warnings":[{"code":"removesEveryLink","detail":null,"device":"1A.2B.3C"}]}
  """#)

private let refusedPlan = json(
  #"""
  {"action":"add","consent":null,"device":"1A.2B.3C","devices":[{"acceptsRemoteWrite":false,"address":"1A.2B.3C","engine":null,"product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database","scenes":[],"orphans":[],"planId":null,\#
  "refusals":[{"code":"notIdentified","detail":null,"device":"1A.2B.3C"},{"code":"databaseNotCached","detail":null,"device":null}],\#
  "steps":[],"version":1,"warnings":[]}
  """#)

/// A removal of a device in scenes, asked without `cascade`: refused, listing the scenes by number, with no steps and no consent.
private let inScenesRefusal = json(
  #"""
  {"action":"remove","consent":null,"device":"1A.2B.3C","devices":[{"acceptsRemoteWrite":true,"address":"1A.2B.3C","engine":"i2cs","product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database","orphans":[],"planId":null,\#
  "refusals":[{"code":"deviceInScenes","detail":"The device is in scenes 20 and 21.","device":"1A.2B.3C"}],\#
  "scenes":[{"controlledBy":"modem","number":20,"removed":false,"role":"member"},{"controlledBy":"device","number":30,"removed":false,"role":"member"},\#
  {"controlledBy":"modem","number":21,"removed":false,"role":"source"}],\#
  "steps":[],"version":1,"warnings":[{"code":"scenesMayBeIncomplete","detail":null,"device":null},{"code":"scenesLeftInPlace","detail":null,"device":"1A.2B.3C"}]}
  """#)

/// The same removal asked with `cascade`: applicable, with the scenes the modem controls marked removed.
private let cascadePlan = json(
  #"""
  {"action":"remove","consent":{"readFingerprint":"\#(planId)","writeLinkRecords":true},"device":"1A.2B.3C","devices":[\#
  {"acceptsRemoteWrite":true,"address":"1A.2B.3C","engine":"i2cs","product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":true,"isEmpty":false,"linksInPlace":[],"method":"database","orphans":[],"planId":"\#(planId)","refusals":[],\#
  "scenes":[{"controlledBy":"modem","number":20,"removed":true,"role":"member"},{"controlledBy":"device","number":30,"removed":false,"role":"member"}],\#
  "steps":[\#
  {"effect":"delete","kind":"removeModemRecord","order":1,"record":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"risks":["removesLink"],"target":"modem"},\#
  {"effect":"delete","kind":"removeDeviceRecord","order":2,"record":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"risks":["removesLink","rejectsModemOnceUnlinked"],"target":"1A.2B.3C"}],\#
  "version":1,"warnings":[{"code":"removesFromScenes","detail":"Scene 20.","device":"1A.2B.3C"},{"code":"scenesMayIncludeHubLink","detail":null,"device":"1A.2B.3C"},\#
  {"code":"removesEveryLink","detail":null,"device":"1A.2B.3C"}]}
  """#)

/// A cascaded removal the service refused because it could not take the device out of scene 20.
private let sceneRemovalRefusal = json(
  #"""
  {"action":"remove","consent":null,"device":"1A.2B.3C","devices":[{"acceptsRemoteWrite":true,"address":"1A.2B.3C","engine":"i2cs","product":null}],\#
  "expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database","orphans":[],"planId":null,\#
  "refusals":[{"code":"sceneRemovalRefused","detail":"Scene 20 could not be changed.","device":"1A.2B.3C"}],\#
  "scenes":[{"controlledBy":"modem","number":20,"removed":false,"role":"member"}],\#
  "steps":[],"version":1,"warnings":[{"code":"removesEveryLink","detail":null,"device":"1A.2B.3C"}]}
  """#)

/// A plan with one scene object, written out in full so that a scene that does not read cannot be hidden by an edit that matches nothing.
private func planWithScene(_ scene: String) -> HTTPResponse {
  json(
    #"""
    {"action":"add","consent":null,"device":"1A.2B.3C","devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database",\#
    "orphans":[],"planId":null,"refusals":[],"scenes":[\#(scene)],"steps":[],"version":1,"warnings":[]}
    """#)
}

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

    _ = try await c.planLink(action: .add, device: lamp, cascade: false)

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

    _ = try await c.planLink(action: .add, device: lamp, cascade: false)
    #expect(body(await http.requests.last) == #"{"action":"add","device":"1A.2B.3C","method":"database"}"#)

    _ = try await c.planLink(action: .remove, device: modem, cascade: false)
    #expect(body(await http.requests.last) == #"{"action":"remove","device":"11.22.33","method":"database"}"#)
  }

  // MARK: The plan

  @Test func anAdditionCarriesItsIdExpiryStepsAndTheConsentThatNamesThePlan() async throws {
    let (c, _) = try await calls(addPlan)

    let plan = try await c.planLink(action: .add, device: lamp, cascade: false)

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

    let plan = try await c.planLink(action: .remove, device: lamp, cascade: false)

    #expect(plan.action == .remove)
    #expect(plan.expiresAt == Date(timeIntervalSince1970: 1_795_953_900.25), "fractional seconds are read")
    #expect(plan.steps.map(\.kind) == [.removeModemRecord, .removeOrphanRecord, .removeDeviceRecord])
    #expect(plan.steps.map(\.effect) == [.delete, .delete, .delete])
    #expect(plan.steps.map(\.risks) == [[.removesLink], [], [.removesLink, .rejectsModemOnceUnlinked]])
    #expect(plan.warnings.map(\.code) == [.removesEveryLink])
  }

  @Test func aPlanThatCannotBeAppliedHasNoIdNoConsentAndSaysWhyPerDeviceOrForTheModem() async throws {
    let (c, _) = try await calls(refusedPlan)

    let plan = try await c.planLink(action: .add, device: lamp, cascade: false)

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
      let text = #"{"action":"add","consent":null,"device":"1A.2B.3C","devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":true,"linksInPlace":[],"method":"database","scenes":[],"orphans":[],"planId":null,"refusals":[{"code":"\#(name)","detail":null,"device":null}],"steps":[],"version":1,"warnings":[]}"#
      let (c, _) = try await calls(json(text))

      let plan = try await c.planLink(action: .add, device: lamp, cascade: false)

      #expect(plan.refusals.map(\.code) == [code], "\(name)")
    }
  }

  // MARK: Cascade and scenes

  @Test func aCascadeIsInTheBodyOnlyWhenAskedFor() async throws {
    let (c, http) = try await calls(cascadePlan)

    _ = try await c.planLink(action: .remove, device: lamp, cascade: true)
    #expect(body(await http.requests.last) == #"{"action":"remove","cascade":true,"device":"1A.2B.3C","method":"database"}"#)

    _ = try await c.planLink(action: .remove, device: lamp, cascade: false)
    #expect(body(await http.requests.last) == #"{"action":"remove","device":"1A.2B.3C","method":"database"}"#)
  }

  @Test func aCascadeOnAnAdditionIsInvalidAndNothingIsSent() async throws {
    let (c, http) = try await calls(addPlan)
    let before = await http.requests.count

    await #expect(throws: ConnectionError.invalidLinkRequest) { _ = try await c.planLink(action: .add, device: lamp, cascade: true) }
    #expect(await http.requests.count == before)
  }

  @Test func aRemovalWithoutCascadeIsRefusedWithTheScenesInTheOrderTheServiceGivesAndNoConsent() async throws {
    let (c, _) = try await calls(inScenesRefusal)

    let plan = try await c.planLink(action: .remove, device: lamp, cascade: false)

    #expect(!plan.isApplicable && plan.id == nil && plan.consent == nil && plan.steps.isEmpty)
    #expect(plan.refusals == [DeviceLinkPlan.Finding(code: .deviceInScenes, device: lamp, detail: "The device is in scenes 20 and 21.")])
    #expect(plan.scenes == [
      DeviceLinkPlan.Scene(number: 20, role: .member, controlledBy: .modem, isRemoved: false),
      DeviceLinkPlan.Scene(number: 30, role: .member, controlledBy: .device, isRemoved: false),
      DeviceLinkPlan.Scene(number: 21, role: .source, controlledBy: .modem, isRemoved: false)
    ])
    #expect(plan.warnings == [
      DeviceLinkPlan.Finding(code: .scenesMayBeIncomplete, device: nil, detail: nil),
      DeviceLinkPlan.Finding(code: .scenesLeftInPlace, device: lamp, detail: nil)
    ])
  }

  @Test func aCascadedRemovalIsApplicableWithRemovedScenesAndTheWarnings() async throws {
    let (c, _) = try await calls(cascadePlan)

    let plan = try await c.planLink(action: .remove, device: lamp, cascade: true)

    #expect(plan.isApplicable && plan.id == planId && plan.refusals.isEmpty)
    #expect(plan.consent == DeviceLinkConsent(writeLinkRecords: true, readFingerprint: planId))
    #expect(plan.scenes.map(\.isRemoved) == [true, false])
    #expect(plan.scenes.map(\.controlledBy) == [.modem, .device])
    #expect(plan.warnings.map(\.code) == [.removesFromScenes, .scenesMayIncludeHubLink, .removesEveryLink])
  }

  @Test func aPlanWithNoScenesKeyIsABadResponseSoAMissingListIsNeverReadAsNoScenes() async throws {
    let (c, _) = try await calls(json(addPlan.bodyText.replacingOccurrences(of: #""scenes":[],"#, with: "")))

    await #expect(throws: ConnectionPathError.badResponse) { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
  }

  @Test func anEmptyScenesListIsNoScenes() async throws {
    let (c, _) = try await calls(addPlan)

    #expect(try await c.planLink(action: .add, device: lamp, cascade: false).scenes.isEmpty)
  }

  @Test func aSceneRoleOrControllerTheClientDoesNotKnowIsKeptByNameNotACrash() async throws {
    let (c, _) = try await calls(planWithScene(#"{"controlledBy":"cloud","number":7,"removed":false,"role":"observer"}"#))

    let plan = try await c.planLink(action: .add, device: lamp, cascade: false)

    #expect(plan.scenes == [DeviceLinkPlan.Scene(number: 7, role: .other("observer"), controlledBy: .other("cloud"), isRemoved: false)])
  }

  @Test func aSceneNumberTheServiceDoesNotGiveInOneThroughTwoFiftyFourIsKeptNotTheWholePlanLost() async throws {
    for number in [0, 255] {
      let (c, _) = try await calls(planWithScene(#"{"controlledBy":"modem","number":\#(number),"removed":false,"role":"member"}"#))

      let plan = try await c.planLink(action: .remove, device: lamp, cascade: false)

      #expect(plan.scenes.map(\.number) == [number])
    }
  }

  @Test func aSceneNumberOutsideZeroThroughTwoFiftyFiveOrAMissingOrMistypedFieldIsABadResponse() async throws {
    let broken = [
      #"{"controlledBy":"modem","number":-1,"removed":false,"role":"member"}"#,
      #"{"controlledBy":"modem","number":256,"removed":false,"role":"member"}"#,
      #"{"controlledBy":"modem","number":2.5,"removed":false,"role":"member"}"#,
      #"{"controlledBy":"modem","number":2,"role":"member"}"#,
      #"{"controlledBy":"modem","number":"2","removed":false,"role":"member"}"#
    ]
    for scene in broken {
      let (c, _) = try await calls(planWithScene(scene))

      await #expect(throws: ConnectionPathError.badResponse, "\(scene)") { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
    }
  }

  @Test func aCascadedRemovalTheServiceRefusesWholeIsASceneRemovalRefusedWithNoConsent() async throws {
    let (c, _) = try await calls(sceneRemovalRefusal)

    let plan = try await c.planLink(action: .remove, device: lamp, cascade: true)

    #expect(!plan.isApplicable && plan.id == nil && plan.consent == nil && plan.steps.isEmpty)
    #expect(plan.refusals == [DeviceLinkPlan.Finding(code: .sceneRemovalRefused, device: lamp, detail: "Scene 20 could not be changed.")])
    #expect(plan.scenes == [DeviceLinkPlan.Scene(number: 20, role: .member, controlledBy: .modem, isRemoved: false)])
  }

  @Test func everySceneFindingCodeIsTypedAndOneItDoesNotKnowIsKeptByName() async throws {
    let table: [(String, DeviceLinkPlan.Finding.Code)] = [
      ("deviceInScenes", .deviceInScenes), ("sceneRemovalRefused", .sceneRemovalRefused), ("removesFromScenes", .removesFromScenes),
      ("scenesMayBeIncomplete", .scenesMayBeIncomplete), ("scenesMayIncludeHubLink", .scenesMayIncludeHubLink), ("scenesLeftInPlace", .scenesLeftInPlace),
      ("scenesFromALaterService", .other("scenesFromALaterService"))
    ]
    for (name, code) in table {
      let text = refusedPlan.bodyText.replacingOccurrences(of: #""refusals":[{"code":"notIdentified","detail":null,"device":"1A.2B.3C"},{"code":"databaseNotCached","detail":null,"device":null}]"#, with: #""refusals":[{"code":"\#(name)","detail":null,"device":null}]"#)
      let (c, _) = try await calls(json(text))

      #expect(try await c.planLink(action: .add, device: lamp, cascade: false).refusals.map(\.code) == [code], "\(name)")
    }
  }

  @Test func aStepKindRiskActionOrEffectTheClientDoesNotKnowIsKeptByNameNotACrash() async throws {
    let text = #"""
      {"action":"swap","consent":null,"device":"1A.2B.3C","devices":[],"expiresAt":"2026-11-29T12:05:00Z","isApplicable":false,"isEmpty":false,"linksInPlace":[],"method":"database","scenes":[],"orphans":[],"planId":null,"refusals":[],\#
      "steps":[{"effect":"write","kind":"rewriteRecord","order":1,"record":{"address":"11.22.33","data":[0,0,0],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"risks":["burnsTheFuse"],"target":"1A.2B.3C"}],"version":1,"warnings":[]}
      """#
    let (c, _) = try await calls(json(text))

    let plan = try await c.planLink(action: .add, device: lamp, cascade: false)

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

      await #expect(throws: ConnectionPathError.badResponse) { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
    }
  }

  @Test func aPlanLostInFlightIsInterruptedAndAnAnswerThatIsNotTheServiceIsABadResponse() async throws {
    let http = FakeHTTPClient { request in
      if request.url?.path == "/api/v1/health" { return healthy }
      throw Unplugged()
    }
    let lost = try await ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: token, http: http).open()
    await #expect(throws: ConnectionPathError.interrupted) { _ = try await lost.planLink(action: .add, device: lamp, cascade: false) }

    let (page, _) = try await calls(HTTPResponse(statusCode: 404, body: Data("<html>Not Found</html>".utf8)))
    await #expect(throws: ConnectionPathError.badResponse) { _ = try await page.planLink(action: .add, device: lamp, cascade: false) }
  }

  // MARK: Refusals

  @Test func theServicesPlanRefusalsBecomeTheErrorsTheyAre() async throws {
    let controlErrors: [(String, Int, ServiceControlError)] = [("databasesUnavailable", 422, .databasesUnavailable), ("busy", 409, .busy)]
    for (code, status, expected) in controlErrors {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
    }
    let others: [(String, Int)] = [
      ("invalidAddress", 400), ("apiMarkerMissing", 400), ("unsupportedMediaType", 415), ("bodyTooLarge", 413), ("requestRejected", 400), ("canceled", 499)
    ]
    for (code, status) in others {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: ConnectionError.rejected(code: code, sent: false), "\(code)") { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
    }
  }

  @Test func aPlanRequestTheServiceCallsInvalidIsInvalidLinkRequestAndNothingWasSent() async throws {
    let (c, _) = try await calls(refusal("invalidLinkRequest", sent: false, status: 400))

    await #expect(throws: ConnectionError.invalidLinkRequest) { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
  }

  @Test func aCredentialRefusedOrWithoutTheAdminScopeIsUnauthorizedOrForbidden() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await c.planLink(action: .add, device: lamp, cascade: false) }
    }
  }
}

private let consent = DeviceLinkConsent(writeLinkRecords: true, readFingerprint: planId)

private func applied(outcome: String, isComplete: Bool, message: String? = nil, checks: String = #"[{"check":"checked","device":"1A.2B.3C"}]"#) -> String {
  let message = message.map { #","message":"\#($0)""# } ?? ""
  return #"""
    {"action":"add","cacheReload":"reloaded","device":"1A.2B.3C","deviceChecks":\#(checks),"expectedUnreadable":[],"interruption":null,"interruptionDetail":null,\#
    "isComplete":\#(isComplete),"mismatches":[],"modemChecked":true\#(message),"notWritten":0,"outcome":"\#(outcome)","persistence":"saved","planId":"\#(planId)",\#
    "steps":[{"effect":"write","kind":"addDeviceRecord","order":1,"outcome":"written","record":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"target":"1A.2B.3C"},\#
    {"effect":"write","kind":"addModemRecord","order":2,"outcome":"writtenOnRetry","record":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"target":"modem"}],\#
    "version":1,"written":2}
    """#
}

/// What the apply answers when step 2 was not written and the databases read back differently: the 502 body carries
/// the error's fields as well.
private let incompleteBody = #"""
  {"action":"remove","cacheReload":"failed","code":"outcomeUnknown","device":"1A.2B.3C","deviceChecks":[{"check":"notRead","device":"1A.2B.3C"}],\#
  "expectedUnreadable":["1A.2B.3C"],"interruption":"failed","interruptionDetail":"The modem stopped answering after step 1.","isComplete":false,\#
  "mismatches":[{"expected":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"found":null,"memoryAddress":"0x0FEF","target":"1A.2B.3C"},\#
  {"expected":null,"found":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"memoryAddress":null,"target":"modem"}],\#
  "message":"1 of 2 steps were made.","modemChecked":false,"notWritten":1,"outcome":"incomplete","persistence":"notConfigured","planId":"\#(planId)","requestId":"r-1","sent":true,\#
  "steps":[{"effect":"delete","kind":"removeModemRecord","order":1,"outcome":"written","record":{"address":"1A.2B.3C","data":[0,0,0],"group":1,"memoryAddress":null,"role":"controller"},"target":"modem"},\#
  {"effect":"delete","kind":"removeDeviceRecord","order":2,"outcome":"unanswered","record":{"address":"11.22.33","data":[255,31,1],"group":1,"memoryAddress":"0x0FEF","role":"responder"},"target":"1A.2B.3C"}],\#
  "version":1,"written":1}
  """#

private func lost() async throws -> any ConnectionCalls {
  let http = FakeHTTPClient { request in
    if request.url?.path == "/api/v1/health" { return healthy }
    throw Unplugged()
  }
  return try await ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: token, http: http).open()
}

private func apply(_ c: any ConnectionCalls, key: String = "apply-1") async throws -> DeviceLinkOutcome {
  try await c.applyLink(planId: planId, consent: consent, idempotencyKey: key)
}

@Suite("ServicePath applies a link plan", .timeLimit(.minutes(1)))
struct ServicePathLinkApplyTests {

  // MARK: The request

  @Test func anApplyIsPostedToThePlansPathWithTheMarkerTheKeyAndTheConsentAndNothingElse() async throws {
    let (c, http) = try await calls(json(applied(outcome: "applied", isComplete: true)))

    _ = try await apply(c)

    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/api/v1/links/plans/\(planId)/apply")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token)
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == "1")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "apply-1")
    #expect(body(request) == #"{"consent":{"readFingerprint":"\#(planId)","writeLinkRecords":true}}"#)
  }

  @Test func consentThatDoesNotAgreeIsSentAsItIsSoTheServiceRefusesItNotTheClient() async throws {
    let (c, http) = try await calls(refusal("consentRequired", sent: false, status: 422))

    await #expect(throws: ServiceControlError.consentRequired) {
      _ = try await c.applyLink(planId: planId, consent: DeviceLinkConsent(writeLinkRecords: false, readFingerprint: planId), idempotencyKey: "apply-1")
    }
    #expect(body(await http.requests.last) == #"{"consent":{"readFingerprint":"\#(planId)","writeLinkRecords":false}}"#)
  }

  // MARK: The three outcomes

  @Test func aCompleteApplyIsAppliedWithEachStepsOutcomeAndTheCacheReloaded() async throws {
    let (c, _) = try await calls(json(applied(outcome: "applied", isComplete: true)))

    let outcome = try await apply(c)

    #expect(outcome.result == .applied)
    #expect(outcome.isComplete)
    #expect(outcome.action == .add && outcome.device == lamp && outcome.planId == planId)
    #expect(outcome.written == 2 && outcome.notWritten == 0)
    #expect(outcome.steps.map(\.order) == [1, 2])
    #expect(outcome.steps.map(\.kind) == [.addDeviceRecord, .addModemRecord])
    #expect(outcome.steps.map(\.target) == [.device(lamp), .modem])
    #expect(outcome.steps.map(\.outcome) == [.written, .writtenOnRetry])
    #expect(outcome.mismatches.isEmpty && outcome.isModemChecked)
    #expect(outcome.deviceChecks == [SceneMembershipOutcome.DeviceCheck(device: lamp, check: .checked)])
    #expect(outcome.cacheReload == .reloaded)
    #expect(outcome.interruption == nil && outcome.message == nil)
    #expect(outcome.persistence == .saved)
  }

  @Test func anApplyWhoseReadBackDidNotFinishIsAppliedUnverifiedWithItsMessage() async throws {
    let checks = #"[{"check":"unanswered","device":"1A.2B.3C"}]"#
    let (c, _) = try await calls(json(applied(outcome: "appliedUnverified", isComplete: false, message: "Refresh the databases and check them.", checks: checks)))

    let outcome = try await apply(c)

    #expect(outcome.result == .appliedUnverified)
    #expect(!outcome.isComplete)
    #expect(outcome.deviceChecks.map(\.check) == [.unanswered])
    #expect(outcome.message == "Refresh the databases and check them.")
  }

  @Test func aDeviceThatWasNotReadAgainIsANamedCheckAndNotAnUnknownOne() async throws {
    let (c, _) = try await calls(json(applied(outcome: "appliedUnverified", isComplete: false, checks: #"[{"check":"notRead","device":"1A.2B.3C"}]"#)))

    #expect(try await apply(c).deviceChecks.map(\.check) == [.notRead])
  }

  @Test func anApplyThatStoppedPartwayAnswers502YetIsAnIncompleteOutcomeNotAnErrorAndSaysWhatIsKnown() async throws {
    let (c, _) = try await calls(json(incompleteBody, status: 502))

    let outcome = try await apply(c)

    #expect(outcome.result == .incomplete)
    #expect(outcome.action == .remove)
    #expect(!outcome.isComplete)
    #expect(outcome.written == 1 && outcome.notWritten == 1)
    #expect(outcome.steps.map(\.outcome) == [.written, .unanswered])
    #expect(outcome.steps.map(\.kind) == [.removeModemRecord, .removeDeviceRecord])
    #expect(outcome.steps.map(\.effect) == [.delete, .delete])
    #expect(outcome.mismatches == [
      SceneMembershipOutcome.Mismatch(
        target: .device(lamp), memoryAddress: 0x0FEF,
        expected: SceneMembershipPlan.Record(role: .responder, group: 1, address: modem, data: [255, 31, 1], memoryAddress: 0x0FEF), found: nil),
      SceneMembershipOutcome.Mismatch(
        target: .modem, memoryAddress: nil, expected: nil,
        found: SceneMembershipPlan.Record(role: .controller, group: 1, address: lamp, data: [0, 0, 0], memoryAddress: nil))
    ])
    #expect(!outcome.isModemChecked)
    #expect(outcome.deviceChecks == [SceneMembershipOutcome.DeviceCheck(device: lamp, check: .notRead)])
    #expect(outcome.cacheReload == .failed)
    #expect(outcome.expectedUnreadable == [lamp])
    #expect(outcome.interruption == .failed("The modem stopped answering after step 1."))
    #expect(outcome.persistence == .notConfigured)
    #expect(outcome.message == "1 of 2 steps were made.")
  }

  @Test func aCanceledApplyIsAnInterruptionWithNoDetail() async throws {
    let text = incompleteBody.replacingOccurrences(of: #""interruption":"failed""#, with: #""interruption":"canceled""#)
    let (c, _) = try await calls(json(text, status: 502))

    #expect(try await apply(c).interruption == .canceled)
  }

  @Test func everyNameTheClientDoesNotKnowIsKeptByNameAndTheRealOutcomeIsKept() async throws {
    var text = applied(outcome: "applied", isComplete: true)
    text = text.replacingOccurrences(of: #""cacheReload":"reloaded""#, with: #""cacheReload":"warming""#)
    text = text.replacingOccurrences(of: #""outcome":"written""#, with: #""outcome":"smudged""#)
    text = text.replacingOccurrences(of: #""check":"checked""#, with: #""check":"sulking""#)
    text = text.replacingOccurrences(of: #""kind":"addDeviceRecord""#, with: #""kind":"rewriteRecord""#)
    let (c, _) = try await calls(json(text))

    let outcome = try await apply(c)

    #expect(outcome.cacheReload == .other("warming"))
    #expect(outcome.steps.map(\.outcome) == [.other("smudged"), .writtenOnRetry])
    #expect(outcome.deviceChecks.map(\.check) == [.other("sulking")])
    #expect(outcome.steps.map(\.kind) == [.other("rewriteRecord"), .addModemRecord])
    #expect(outcome.result == .applied)
  }

  @Test func anOutcomeNameTheClientDoesNotKnowIsKeptByNameWithTheRestOfTheAnswer() async throws {
    let (c, _) = try await calls(json(applied(outcome: "halfDone", isComplete: false)))

    let outcome = try await apply(c)

    #expect(outcome.result == .other("halfDone"))
    #expect(outcome.written == 2)
  }

  @Test func aMissingOptionalKeyNeverTurnsAWrittenOutcomeIntoAnUnknownOne() async throws {
    var text = applied(outcome: "applied", isComplete: true)
    text = text.replacingOccurrences(of: #""deviceChecks":[{"check":"checked","device":"1A.2B.3C"}],"#, with: "")
    text = text.replacingOccurrences(of: #""mismatches":[],"#, with: "")
    let (c, _) = try await calls(json(text))

    let outcome = try await apply(c)

    #expect(outcome.result == .applied)
    #expect(outcome.deviceChecks.isEmpty && outcome.mismatches.isEmpty)
  }

  // MARK: What may have written

  @Test func anApplyAnswerThatCannotBeReadMayHaveWrittenSoItIsAnUnknownOutcomeNeverABadResponse() async throws {
    let broken = [
      "{}", "not json",
      applied(outcome: "applied", isComplete: true).replacingOccurrences(of: #""device":"1A.2B.3C","deviceChecks""#, with: #""device":"nowhere","deviceChecks""#),
      applied(outcome: "applied", isComplete: true).replacingOccurrences(of: #""target":"modem""#, with: #""target":"nowhere""#)
    ]
    for text in broken {
      let (c, _) = try await calls(json(text))

      await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await apply(c) }
    }
  }

  @Test func aFailureAnswerThatCarriesNoStepsIsTheUnknownOutcomeTheServiceNamed() async throws {
    let (c, _) = try await calls(refusal("outcomeUnknown", sent: true, status: 502))
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await apply(c) }

    let (unsent, _) = try await calls(refusal("outcomeUnknown", sent: false, status: 502))
    await #expect(throws: ConnectionError.outcomeUnknown(sent: false)) { _ = try await apply(unsent) }
  }

  @Test func anApplyLostAfterItWasSentIsAnUnknownOutcomeThatSaysItWasSent() async throws {
    await #expect(throws: ConnectionError.outcomeUnknown(sent: true)) { _ = try await apply(lost()) }
  }

  @Test func aGatewayAnswerThatIsNotTheServicesAfterTheRequestWasSentIsAnUnknownOutcomeNotARefusal() async throws {
    let answers = [
      HTTPResponse(statusCode: 502, body: Data("<html>Bad Gateway</html>".utf8)), HTTPResponse(statusCode: 504, body: Data("<html>Gateway Timeout</html>".utf8)),
      HTTPResponse(statusCode: 503, body: Data()), json(#"{"error":"bad gateway"}"#, status: 502)
    ]
    for answer in answers {
      let (c, _) = try await calls(answer)

      await #expect(throws: ConnectionError.outcomeUnknown(sent: true), "\(answer.statusCode)") { _ = try await apply(c) }
    }
  }

  // MARK: Refusals

  @Test func theServicesApplyRefusalsBecomeTheServiceControlErrorsTheyAre() async throws {
    let table: [(String, Int, ServiceControlError)] = [
      ("unknownPlan", 404, .unknownPlan), ("planExpired", 410, .planExpired), ("planAlreadyApplied", 409, .planAlreadyApplied),
      ("planNotApplicable", 422, .planNotApplicable), ("planStale", 409, .planStale), ("consentRequired", 422, .consentRequired),
      ("consentMismatch", 422, .consentMismatch), ("deviceNotAnswering", 504, .deviceNotAnswering), ("busy", 409, .busy),
      ("databasesUnavailable", 422, .databasesUnavailable), ("notLinked", 422, .notLinked)
    ]
    for (code, status, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await apply(c) }
    }
  }

  @Test func aRefusalTheClientHasNoTypedCaseForIsKeptByCodeWithWhetherItWasSent() async throws {
    let table: [(String, Int, Bool)] = [
      ("invalidCommand", 400, false), ("invalidIdempotencyKey", 400, false), ("apiMarkerMissing", 400, false), ("unsupportedMediaType", 415, false),
      ("bodyTooLarge", 413, false), ("modemRejected", 502, false), ("deviceRejected", 502, false), ("canceled", 499, false)
    ]
    for (code, status, sent) in table {
      let (c, _) = try await calls(refusal(code, sent: sent, status: status))

      await #expect(throws: ConnectionError.rejected(code: code, sent: sent), "\(code)") { _ = try await apply(c) }
    }
  }

  @Test func anInvalidBodyAndAReusedKeyAreConnectionErrors() async throws {
    let table: [(String, Int, ConnectionError)] = [("invalidBody", 400, .invalidBody), ("idempotencyKeyReused", 422, .idempotencyKeyReused)]
    for (code, status, expected) in table {
      let (c, _) = try await calls(refusal(code, sent: false, status: status))

      await #expect(throws: expected, "\(code)") { _ = try await apply(c) }
    }
  }

  @Test func aModemThatIsAwayKeepsItsCauseAndOneWithACauseNobodyKnowsIsKeptByName() async throws {
    let (c, _) = try await calls(json(#"{"version":1,"code":"modemUnavailable","message":"Away.","sent":false,"requestId":"r-1","cause":"connecting"}"#, status: 503))
    await #expect(throws: ServiceControlError.modemUnavailable(.connecting)) { _ = try await apply(c) }

    let (odd, _) = try await calls(json(#"{"version":1,"code":"modemUnavailable","message":"Away.","sent":false,"requestId":"r-1","cause":"onVacation"}"#, status: 503))
    await #expect(throws: ConnectionError.modemUnavailable(cause: "onVacation")) { _ = try await apply(odd) }
  }

  @Test func aCredentialWithoutTheAdminScopeIsForbiddenAndOneRefusedIsUnauthorized() async throws {
    for (status, expected) in [(401, ConnectionPathError.unauthorized), (403, ConnectionPathError.forbidden)] {
      let (c, _) = try await calls(refusal("forbidden", sent: false, status: status))

      await #expect(throws: expected) { _ = try await apply(c) }
    }
  }

  @Test func aPlanIdThatIsNotAPlainTokenIsAnUnknownPlanAndNothingIsSent() async throws {
    let (c, http) = try await calls(json(applied(outcome: "applied", isComplete: true)))

    for bad in ["", "../x", "a/b", "a b", String(repeating: "a", count: 129)] {
      await #expect(throws: ServiceControlError.unknownPlan, "\(bad)") { _ = try await c.applyLink(planId: bad, consent: consent, idempotencyKey: "k") }
    }
    #expect(await http.requests.count == 1, "only the health check that opened the path")
  }
}

extension HTTPResponse {
  fileprivate var bodyText: String { String(decoding: body, as: UTF8.self) }
}
