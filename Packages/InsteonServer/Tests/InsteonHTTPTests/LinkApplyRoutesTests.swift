import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
@testable import InsteonCore
import InsteonLinking
import InsteonModem
import InsteonProtocol
import InsteonService
import Logging
import Testing
@testable import InsteonHTTP
@testable import InsteonService

/// What applying the example link plan answers, built from the plan the plan routes' tests use.
enum LinkApplyExample {
  static let lamp = LinkPlanExample.lamp

  static func plan() async throws -> LinkPlan {
    try await LinkPlanExample.plan(LinkPlanExample.add())
  }

  static func application(_ plan: LinkPlan, outcomes: [DatabaseLinkStepOutcome]? = nil, mismatches: [DatabaseMismatch] = [], interruption: LinkApplication.Interruption? = nil, isCacheReloaded: Bool = true, expectedUnreadable: [InsteonAddress] = [], deviceCheck: DatabaseLinkResult.DeviceCheck = .checked, isModemChecked: Bool = true) -> LinkApplication {
    let core = plan.databasePlan!
    let outcomes = outcomes ?? core.steps.map { _ in .written }
    let result = DatabaseLinkResult(
      plan: core,
      steps: zip(core.steps, outcomes).map { DatabaseLinkResult.StepResult(step: $0, outcome: $1) },
      mismatches: mismatches,
      deviceCheck: deviceCheck,
      isModemChecked: isModemChecked
    )
    return LinkApplication(change: plan.change, planId: plan.id ?? "", result: result, interruption: interruption, persistence: .saved, isCacheReloaded: isCacheReloaded, expectedUnreadable: expectedUnreadable)
  }
}

/// `POST /api/v1/links/plans/{id}/apply`: writes a link plan's ALL-Link records with consent that names the plan,
/// answers each step's outcome, and never repeats a step.
@Suite(.timeLimit(.minutes(1)))
struct LinkApplyRoutesTests {
  let password = String(repeating: "p", count: 40)
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }

  private struct Setup {
    let service: FakeService
    let clients: ClientStore
    let plan: LinkPlan
    let app: Application<RouterResponder<BasicRequestContext>>
  }

  private func setup(outcomes: [DatabaseLinkStepOutcome]? = nil, mismatches: [DatabaseMismatch] = [], interruption: LinkApplication.Interruption? = nil, isCacheReloaded: Bool = true, expectedUnreadable: [InsteonAddress] = [], deviceCheck: DatabaseLinkResult.DeviceCheck = .checked, isModemChecked: Bool = true, failure: (any Error)? = nil, logger: Logger? = nil) async throws -> Setup {
    let plan = try await LinkApplyExample.plan()
    let service = FakeService()
    await service.scriptLinkApply(answer: failure == nil ? LinkApplyExample.application(plan, outcomes: outcomes, mismatches: mismatches, interruption: interruption, isCacheReloaded: isCacheReloaded, expectedUnreadable: expectedUnreadable, deviceCheck: deviceCheck, isModemChecked: isModemChecked) : nil, failure: failure)
    let clients = ClientStore(persistence: InMemoryClientPersistence())
    let app = Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password), clients: clients, logger: logger ?? Logger(label: "test")).buildResponder())
    return Setup(service: service, clients: clients, plan: plan, app: app)
  }

  private func token(_ setup: Setup, scope: ClientScope) async throws -> String {
    "Bearer " + (try await setup.clients.issue(name: "Client", scope: scope)).token
  }

  private func object(_ response: TestResponse) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
  }

  private func consent(_ plan: LinkPlan, writeLinkRecords: Bool = true) -> String {
    #"{"consent":{"writeLinkRecords":\#(writeLinkRecords),"readFingerprint":"\#(plan.id ?? "")"}}"#
  }

  private func apply(_ setup: Setup, planId: String? = nil, body: String? = nil, authorization: String?, marker: Bool = true, contentType: String = "application/json", key: String? = nil) async throws -> TestResponse {
    var fields: HTTPFields = authorization.map { [.authorization: $0] } ?? [:]
    fields[.contentType] = contentType
    if marker { fields[HTTPField.Name("X-Insteon-Request")!] = "1" }
    if let key { fields[.idempotencyKey] = key }
    let headers = fields
    let id = planId ?? setup.plan.id ?? ""
    let payload = body ?? consent(setup.plan)
    return try await setup.app.test(.router) { client in
      try await client.execute(uri: "/api/v1/links/plans/\(id)/apply", method: .post, headers: headers, body: ByteBuffer(string: payload))
    }
  }

  // MARK: The answer

  @Test func answersEachStepWithItsOutcomeAndThatTheRecordsReadBackAsPlanned() async throws {
    let setup = try await setup()
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)
    let steps = try #require(body["steps"] as? [[String: Any]])

    #expect(response.status == .ok)
    #expect(response.headers[.contentType] == "application/json")
    #expect(body["version"] as? Int == 1)
    #expect(body["action"] as? String == "add")
    #expect(body["device"] as? String == "1A.2B.3C")
    #expect(body["planId"] as? String == setup.plan.id)
    #expect(body["outcome"] as? String == "applied")
    #expect(body["isComplete"] as? Bool == true)
    #expect(body["persistence"] as? String == "saved")
    #expect(steps.map { $0["order"] as? Int } == Array(1...steps.count))
    #expect(steps.map { $0["kind"] as? String } == setup.plan.steps.map(\.kind.rawValue))
    #expect(steps.first?["target"] as? String == "1A.2B.3C")
    #expect(steps.last?["target"] as? String == "modem")
    #expect(steps.allSatisfy { $0["outcome"] as? String == "written" && $0["effect"] as? String == "write" })
    #expect((body["mismatches"] as? [Any])?.isEmpty == true)
    #expect(body["modemChecked"] as? Bool == true)
    let checks = try #require(body["deviceChecks"] as? [[String: Any]])
    #expect(checks.map { $0["device"] as? String } == ["1A.2B.3C"])
    #expect(checks.map { $0["check"] as? String } == ["checked"])
    #expect(body["message"] == nil)
  }

  @Test func handsTheServiceThePlanAndTheConsentExactlyAsGiven() async throws {
    let setup = try await setup()
    _ = try await apply(setup, authorization: basic)

    #expect(await setup.service.linkApplyRequests == [FakeService.LinkApplyRequest(planId: setup.plan.id ?? "", consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: setup.plan.id ?? ""))])
  }

  @Test func saysEachStepThatReadBackDifferentlyOnceAndWasWrittenAgainWasWrittenOnRetry() async throws {
    let setup = try await setup(outcomes: [.writtenOnRetry, .written, .written])
    let body = try object(try await apply(setup, authorization: basic))
    let steps = try #require(body["steps"] as? [[String: Any]])

    #expect(steps.map { $0["outcome"] as? String }.prefix(2) == ["writtenOnRetry", "written"])
    #expect(body["isComplete"] as? Bool == true)
  }

  @Test func answersADeleteStepAsDelete() async throws {
    let plan = try await LinkPlanExample.plan(LinkPlanExample.remove(), lampRecords: LinkPlanExample.linkedLampRecords, modemRecords: LinkPlanExample.linkedModemRecords)
    let service = FakeService()
    await service.scriptLinkApply(answer: LinkApplyExample.application(plan))
    let app = Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder())
    let setup = Setup(service: service, clients: ClientStore(persistence: InMemoryClientPersistence()), plan: plan, app: app)

    let body = try object(try await apply(setup, authorization: basic))
    let steps = try #require(body["steps"] as? [[String: Any]])

    #expect(body["action"] as? String == "remove")
    #expect(steps.map { $0["effect"] as? String }.allSatisfy { $0 == "delete" })
  }

  // MARK: Made but not confirmed

  @Test func answers200AppliedUnverifiedWhenEveryStepWasMadeAndADeviceDidNotAnswerTheFinalRead() async throws {
    let setup = try await setup(deviceCheck: .unanswered)
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)

    #expect(response.status == .ok)
    #expect(body["outcome"] as? String == "appliedUnverified")
    #expect(body["isComplete"] as? Bool == false)
    #expect(body["notWritten"] as? Int == 0)
    #expect((body["mismatches"] as? [Any])?.isEmpty == true)
    #expect((body["deviceChecks"] as? [[String: Any]])?.first?["check"] as? String == "unanswered")
    // Not an error body: nothing says the records are wrong, and the message says to refresh and check.
    #expect(body["code"] == nil)
    #expect(body["sent"] == nil)
    #expect((body["message"] as? String)?.contains("Refresh the databases") == true)
  }

  @Test func answersAppliedUnverifiedWhenTheModemsFinalReadDidNotFinish() async throws {
    let setup = try await setup(isModemChecked: false)
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)

    #expect(response.status == .ok)
    #expect(body["outcome"] as? String == "appliedUnverified")
    #expect(body["modemChecked"] as? Bool == false)
  }

  @Test func recordsAnUnverifiedAnswerForReplayLikeAnyApplyThatWrote() async throws {
    let setup = try await setup(deviceCheck: .unanswered)
    let first = try await apply(setup, authorization: basic, key: "unverified-1")
    let second = try await apply(setup, authorization: basic, key: "unverified-1")

    #expect(first.status == .ok)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(await setup.service.linkApplyRequests.count == 1)
  }

  @Test func saysWhatIsTrueFromTheCountsInTheIncompleteMessage() async throws {
    let partial = try object(try await apply(try await setup(outcomes: [.written, .notReached, .notReached]), authorization: basic))
    let mismatch = DatabaseMismatch(isDevice: false, memoryAddress: nil, expected: nil, found: LinkRecord(isController: true, isInUse: true, group: 9, address: LinkApplyExample.lamp, data: [0, 0, 0]))
    let mismatched = try object(try await apply(try await setup(mismatches: [mismatch]), authorization: basic))

    #expect((partial["message"] as? String)?.contains("1 of 3 steps were made") == true)
    #expect((partial["message"] as? String)?.contains("plan again") == true)
    #expect((mismatched["message"] as? String)?.contains("Every step was made") == true)
    #expect((mismatched["message"] as? String)?.contains("1 record") == true)
    #expect(partial["outcome"] as? String == "incomplete")
    #expect(mismatched["outcome"] as? String == "incomplete")
  }

  // MARK: What a client and the log are told

  @Test func saysWhetherTheServiceReadTheChangedDatabasesIntoItsCache() async throws {
    let reloaded = try object(try await apply(try await setup(), authorization: basic))
    let notReloaded = try object(try await apply(try await setup(isCacheReloaded: false), authorization: basic))

    #expect(reloaded["cacheReload"] as? String == "reloaded")
    #expect(notReloaded["cacheReload"] as? String == "failed")
  }

  @Test func listsADeviceThatRejectsTheModemAsExpectedAndStillSaysReloaded() async throws {
    let body = try object(try await apply(try await setup(expectedUnreadable: [LinkApplyExample.lamp]), authorization: basic))

    #expect(body["cacheReload"] as? String == "reloaded")
    #expect(body["expectedUnreadable"] as? [String] == ["1A.2B.3C"])
    #expect((try object(try await apply(try await setup(), authorization: basic))["expectedUnreadable"] as? [String])?.isEmpty == true)
  }

  @Test func logsAnIncompleteApplyAtWarningWithTheCountsAndNoAddress() async throws {
    let capture = LogCapture()
    let setup = try await setup(outcomes: [.written, .notWritten, .notReached], logger: capture.logger)
    _ = try await apply(setup, authorization: basic)

    let line = try #require(capture.records.first { $0.message == "link apply incomplete" })
    #expect(line.level == .warning)
    #expect(line.metadata["written"] == "1")
    #expect(line.metadata["notWritten"] == "2")
    #expect(!"\(line.metadata)".contains("1A.2B.3C"))
    #expect(capture.records.contains { $0.message == "link applied" } == false)
    #expect(!line.rendered.contains("Nothing was written"))
  }

  @Test func logsACompleteApplyAtInfoAndAStaleCacheAtWarning() async throws {
    let capture = LogCapture()
    _ = try await apply(try await setup(logger: capture.logger), authorization: basic)
    let stale = LogCapture()
    _ = try await apply(try await setup(isCacheReloaded: false, logger: stale.logger), authorization: basic)

    #expect(capture.records.first { $0.message == "link applied" }?.level == .info)
    #expect(stale.records.first { $0.message == "link apply left the cache stale" }?.level == .warning)
  }

  // MARK: The documented failures

  /// Every failure the route can answer besides the credential's, each produced by a request below.
  private static let answeredCodes: Set<String> = [
    "invalidCommand", "invalidBody", "invalidIdempotencyKey", "apiMarkerMissing", "unsupportedMediaType", "bodyTooLarge",
    "consentRequired", "consentMismatch", "unknownPlan", "planExpired", "planAlreadyApplied", "planNotApplicable", "planStale",
    "idempotencyKeyReused", "busy", "modemUnavailable", "databasesUnavailable", "deviceNotAnswering", "deviceRejected", "notLinked", "modemRejected",
    "canceled", "outcomeUnknown"
  ]

  @Test func documentsExactlyTheCodesTheRouteAnswers() async throws {
    let documented = Set(APIOperation.applyLink.errorCodes.map(\.rawValue)).subtracting(["authenticationRequired", "authenticationFailed", "forbidden"])

    #expect(documented == Self.answeredCodes)
  }

  @Test func answersEachDocumentedCodeFromARequest() async throws {
    var produced: Set<String> = []
    let failures: [any Error] = [
      ServiceControlError.unknownPlan, ServiceControlError.planExpired, ServiceControlError.planAlreadyApplied, ServiceControlError.planNotApplicable,
      ServiceControlError.planStale, ServiceControlError.consentMismatch, ServiceControlError.deviceNotAnswering, ServiceControlError.busy, ServiceControlError.modemUnavailable(.connecting),
      ServiceControlError.databasesUnavailable, ModemError.deviceTimedOut(LinkApplyExample.lamp), ModemError.deviceRejected(LinkApplyExample.lamp, NAKReason(rawValue: 0xFD)),
      ModemError.deviceRejected(LinkApplyExample.lamp, .notLinked), ModemError.rejected(.getModemInfo), CancellationError()
    ]
    for failure in failures {
      let setup = try await setup(failure: failure)
      let response = try await apply(setup, authorization: basic)
      produced.insert(try #require(try object(response)["code"] as? String))
      #expect(try object(response)["sent"] as? Bool == false)
    }
    let setup = try await setup(outcomes: [.written, .unanswered, .notReached])
    produced.insert(try #require(try object(try await apply(setup, authorization: basic))["code"] as? String))
    let requests: [(String, Bool, String)] = [("{}", true, "application/json"), ("[1]", true, "application/json"),
      (#"{"consent":"x"}"#, true, "application/json"), (consent(setup.plan), false, "application/json"), (consent(setup.plan), true, "text/plain"),
      (String(repeating: " ", count: 8193), true, "application/json")]
    for (body, marker, type) in requests {
      let response = try await apply(setup, body: body, authorization: basic, marker: marker, contentType: type)
      produced.insert(try #require(try object(response)["code"] as? String))
    }
    produced.insert(try #require(try object(try await apply(setup, authorization: basic, key: "bad key!"))["code"] as? String))
    _ = try await apply(setup, authorization: basic, key: "k1")
    produced.insert(try #require(try object(try await apply(setup, planId: "sha256:" + String(repeating: "a", count: 64), authorization: basic, key: "k1"))["code"] as? String))
    produced.insert(try #require(try object(try await apply(setup, body: #"{"consent":{"writeLinkRecords":true,"readFingerprint":"x"},"force":true}"#, authorization: basic))["code"] as? String))
    produced.insert(try #require(try object(try await apply(setup, body: #"{"consent":{"writeLinkRecords":1,"readFingerprint":"x"}}"#, authorization: basic))["code"] as? String))

    #expect(produced == Self.answeredCodes)
  }

  // MARK: A step that fails

  @Test func answersOutcomeUnknownWithEveryStepsOutcomeWhenAStepFailsAndTheLaterOnesWereNotReached() async throws {
    let setup = try await setup(outcomes: [.written, .notReached, .notReached])
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)
    let steps = try #require(body["steps"] as? [[String: Any]])

    #expect(response.status == .badGateway)
    #expect(body["code"] as? String == "outcomeUnknown")
    #expect(body["sent"] as? Bool == true)
    #expect(body["outcome"] as? String == "incomplete")
    #expect(body["isComplete"] as? Bool == false)
    #expect(steps.map { $0["outcome"] as? String } == ["written", "notReached", "notReached"])
    #expect(body["written"] as? Int == 1)
    #expect(body["notWritten"] as? Int == 2)
    #expect((body["message"] as? String)?.contains("plan again") == true)
  }

  @Test func answersIncompleteWhenEveryStepWasMadeButTheFinalReadFoundADifferentRecord() async throws {
    let record = DatabaseMismatch(isDevice: true, memoryAddress: 0x0FF7, expected: LinkRecord(isController: false, isInUse: true, group: 0, address: LinkPlanExample.modem, data: [255, 28, 1], memoryAddress: 0x0FF7), found: nil)
    let setup = try await setup(mismatches: [record])
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)
    let mismatches = try #require(body["mismatches"] as? [[String: Any]])

    #expect(response.status == .badGateway)
    #expect(body["outcome"] as? String == "incomplete")
    #expect(mismatches.count == 1)
    #expect(mismatches[0]["target"] as? String == "1A.2B.3C")
    #expect(mismatches[0]["memoryAddress"] as? String == "0x0FF7")
    #expect(mismatches[0]["found"] is NSNull)
  }

  @Test func saysTheRequestWasCanceledBetweenStepsAndWhichStepsWereMade() async throws {
    let setup = try await setup(outcomes: [.written, .notReached, .notReached], interruption: .canceled)
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)

    #expect(response.status == .badGateway)
    #expect(body["interruption"] as? String == "canceled")
    #expect(body["written"] as? Int == 1)
  }

  @Test func carriesTheDetailOfAFailureThatNamesTheStepAndNoAddress() async throws {
    let detail = "A slot that step 2 writes changed after 1 of 3 steps were made. Step 2 and the steps after it were not made, and nothing was undone."
    let setup = try await setup(outcomes: [.written, .notReached, .notReached], interruption: .failed(detail))
    let body = try object(try await apply(setup, authorization: basic))

    #expect(body["interruption"] as? String == "failed")
    #expect(body["interruptionDetail"] as? String == detail)
  }

  // MARK: Consent

  @Test(arguments: [
    "{}",
    #"{"consent":null}"#,
    #"{"consent":{}}"#,
    #"{"consent":{"writeLinkRecords":false,"readFingerprint":"sha256:x"}}"#,
    #"{"consent":{"readFingerprint":"sha256:x"}}"#,
    #"{"consent":{"writeLinkRecords":true}}"#,
    #"{"consent":{"writeLinkRecords":true,"readFingerprint":""}}"#
  ])
  func writesNothingWithoutConsentThatAgrees(_ body: String) async throws {
    let setup = try await setup()
    let response = try await apply(setup, body: body, authorization: basic)
    let answer = try object(response)

    #expect(Int(response.status.code) == 422)
    #expect(answer["code"] as? String == "consentRequired")
    #expect(answer["sent"] as? Bool == false)
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test func neverTakesAnAdminCredentialAsConsent() async throws {
    let setup = try await setup()
    let response = try await apply(setup, body: "{}", authorization: basic)

    #expect(try object(response)["code"] as? String == "consentRequired")
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test func judgesConsentBeforeThePlanSoARequestThatNeverAgreedLearnsNothingAboutThePlans() async throws {
    let setup = try await setup()
    let response = try await apply(setup, planId: "not-a-plan", body: "{}", authorization: basic)

    #expect(try object(response)["code"] as? String == "consentRequired")
  }

  @Test func refusesConsentThatNamesAnotherPlanBecauseTheServiceSaysSo() async throws {
    let setup = try await setup()
    await setup.service.scriptLinkApply(failure: ServiceControlError.consentMismatch)
    let response = try await apply(setup, body: #"{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:\#(String(repeating: "0", count: 64))"}}"#, authorization: basic)
    let body = try object(response)

    #expect(Int(response.status.code) == 422)
    #expect(body["code"] as? String == "consentMismatch")
    #expect(body["sent"] as? Bool == false)
  }

  @Test(arguments: [
    #"{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:x"},"force":true}"#,
    #"{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:x","force":true}}"#,
    #"{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:x"},"extra":1}"#,
    "not json",
    "[]"
  ])
  func takesNoForceFieldAndNoOtherFieldBecauseNothingDestructiveIsSent(_ body: String) async throws {
    let setup = try await setup()
    let response = try await apply(setup, body: body, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidCommand")
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test(arguments: [
    #"{"consent":{"writeLinkRecords":"yes","readFingerprint":"sha256:x"}}"#,
    #"{"consent":{"writeLinkRecords":1,"readFingerprint":"sha256:x"}}"#,
    #"{"consent":{"writeLinkRecords":true,"readFingerprint":5}}"#,
    #"{"consent":"yes"}"#,
    #"{"consent":7}"#
  ])
  func refusesAConsentOfTheWrongTypeAsAnInvalidBodyAndNotAsMissingConsent(_ body: String) async throws {
    let setup = try await setup()
    let response = try await apply(setup, body: body, authorization: basic)
    let answer = try object(response)

    #expect(response.status == .badRequest)
    #expect(answer["code"] as? String == "invalidBody")
    #expect(answer["sent"] as? Bool == false)
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  // MARK: The plan

  @Test(arguments: [
    (ServiceControlError.unknownPlan as any Error, 404, "unknownPlan"),
    (ServiceControlError.planExpired as any Error, 410, "planExpired"),
    (ServiceControlError.planAlreadyApplied as any Error, 409, "planAlreadyApplied"),
    (ServiceControlError.planNotApplicable as any Error, 422, "planNotApplicable"),
    (ServiceControlError.planStale as any Error, 409, "planStale"),
    (ServiceControlError.busy as any Error, 409, "busy"),
    (ServiceControlError.databasesUnavailable as any Error, 422, "databasesUnavailable"),
    (ServiceControlError.modemUnavailable(.connecting) as any Error, 503, "modemUnavailable"),
    (ModemError.deviceTimedOut(LinkApplyExample.lamp) as any Error, 504, "deviceNotAnswering"),
    (ModemError.connectionClosed as any Error, 504, "deviceNotAnswering"),
    (CancellationError() as any Error, 503, "canceled")
  ])
  func answersEachRefusalWithOneCodeAndSaysNothingWasSent(_ failure: any Error, _ status: Int, _ code: String) async throws {
    let setup = try await setup(failure: failure)
    let response = try await apply(setup, authorization: basic)
    let body = try object(response)

    #expect(Int(response.status.code) == status)
    #expect(body["code"] as? String == code)
    #expect(body["sent"] as? Bool == false)
    #expect(await setup.service.linkApplyRequests.count == 1)
  }

  @Test func answersAnUnreadablePlanIdAsUnknownWithoutAskingTheService() async throws {
    let setup = try await setup()
    let response = try await apply(setup, planId: "not-a-plan", authorization: basic)

    #expect(response.status == .notFound)
    #expect(try object(response)["code"] as? String == "unknownPlan")
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  // MARK: Scope, marker and media type

  @Test func refusesAControlClientBecauseAnApplyNeedsTheAdminScope() async throws {
    let setup = try await setup()
    let response = try await apply(setup, authorization: try await token(setup, scope: .control))
    let read = try await apply(setup, authorization: try await token(setup, scope: .read))

    #expect(response.status == .forbidden)
    #expect(read.status == .forbidden)
    #expect(try object(response)["code"] as? String == "forbidden")
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test func acceptsAnAdminClient() async throws {
    let setup = try await setup()

    #expect(try await apply(setup, authorization: try await token(setup, scope: .admin)).status == .ok)
  }

  @Test func refusesACallWithNoCredential() async throws {
    let setup = try await setup()

    #expect(try await apply(setup, authorization: nil).status == .unauthorized)
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test func refusesARequestWithoutTheExplicitRequestMarker() async throws {
    let setup = try await setup()
    let response = try await apply(setup, authorization: basic, marker: false)

    #expect(response.status == .forbidden)
    #expect(try object(response)["code"] as? String == "apiMarkerMissing")
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test func refusesABodyThatIsNotJSON() async throws {
    let setup = try await setup()
    let response = try await apply(setup, authorization: basic, contentType: "text/plain")

    #expect(response.status == .unsupportedMediaType)
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  // MARK: Idempotency

  @Test func answersARepeatWithTheRecordedAnswerAndWritesOnce() async throws {
    let setup = try await setup()
    let first = try await apply(setup, authorization: basic, key: "apply-1")
    let second = try await apply(setup, authorization: basic, key: "apply-1")

    #expect(first.status == .ok)
    #expect(second.status == .ok)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(first.headers[.idempotentReplay] == nil)
    #expect(Array(first.body.readableBytesView) == Array(second.body.readableBytesView))
    #expect(await setup.service.linkApplyRequests.count == 1)
  }

  @Test func recordsAnIncompleteAnswerAndRepeatsItWithoutWritingAgain() async throws {
    let setup = try await setup(outcomes: [.written, .unanswered, .notReached])
    let first = try await apply(setup, authorization: basic, key: "apply-2")
    let second = try await apply(setup, authorization: basic, key: "apply-2")

    #expect(first.status == .badGateway)
    #expect(second.status == .badGateway)
    #expect(second.headers[.idempotentReplay] == "true")
    #expect(Array(first.body.readableBytesView) == Array(second.body.readableBytesView))
    #expect(await setup.service.linkApplyRequests.count == 1)
  }

  @Test(arguments: [
    ServiceControlError.deviceNotAnswering, ServiceControlError.busy, ServiceControlError.modemUnavailable(.connecting), ServiceControlError.planStale, ServiceControlError.consentMismatch, ServiceControlError.planNotApplicable
  ])
  func performsTheApplyOnARetryWithTheSameKeyAfterAFailureThatWroteNothing(_ failure: ServiceControlError) async throws {
    let setup = try await setup(failure: failure)
    let first = try await apply(setup, authorization: basic, key: "retry-1")
    await setup.service.scriptLinkApply(answer: LinkApplyExample.application(setup.plan))
    let second = try await apply(setup, authorization: basic, key: "retry-1")

    // A failure that sent nothing is not recorded, as for a device command, so the retry is not answered with it.
    #expect(first.status != .ok)
    #expect(second.status == .ok)
    #expect(second.headers[.idempotentReplay] == nil)
    #expect(await setup.service.linkApplyRequests.count == 2)
  }

  @Test func performsTheApplyOnARetryAfterAPlainFailureBeforeTheFirstWrite() async throws {
    let setup = try await setup(failure: ModemError.deviceTimedOut(LinkApplyExample.lamp))
    let first = try await apply(setup, authorization: basic, key: "retry-2")
    await setup.service.scriptLinkApply(answer: LinkApplyExample.application(setup.plan))
    let second = try await apply(setup, authorization: basic, key: "retry-2")

    #expect(try object(first)["code"] as? String == "deviceNotAnswering")
    #expect(second.status == .ok)
    #expect(await setup.service.linkApplyRequests.count == 2)
  }

  @Test func refusesAKeyUsedForADifferentPlanOrConsent() async throws {
    let setup = try await setup()
    _ = try await apply(setup, authorization: basic, key: "apply-4")
    let other = try await apply(setup, planId: "sha256:\(String(repeating: "a", count: 64))", authorization: basic, key: "apply-4")
    let otherConsent = try await apply(setup, body: #"{"consent":{"writeLinkRecords":true,"readFingerprint":"sha256:\#(String(repeating: "b", count: 64))"}}"#, authorization: basic, key: "apply-4")

    #expect(try object(other)["code"] as? String == "idempotencyKeyReused")
    #expect(try object(otherConsent)["code"] as? String == "idempotencyKeyReused")
    #expect(await setup.service.linkApplyRequests.count == 1)
  }

  @Test func refusesAMalformedIdempotencyKey() async throws {
    let setup = try await setup()
    let response = try await apply(setup, authorization: basic, key: "bad key!")

    #expect(try object(response)["code"] as? String == "invalidIdempotencyKey")
    #expect(await setup.service.linkApplyRequests.isEmpty)
  }

  @Test func doesNotShareAKeyWithASceneApplyOfTheSamePlanText() async throws {
    // A scene apply and a link apply name different routes, so one key never replays the other's answer.
    let setup = try await setup()
    _ = try await apply(setup, authorization: basic, key: "shared-1")
    let scene = try await setup.app.test(.router) { client in
      var fields: HTTPFields = [.authorization: basic, .contentType: "application/json", .idempotencyKey: "shared-1"]
      fields[HTTPField.Name("X-Insteon-Request")!] = "1"
      return try await client.execute(uri: "/api/v1/scenes/4/plans/\(setup.plan.id ?? "")/apply", method: .post, headers: fields, body: ByteBuffer(string: consent(setup.plan)))
    }

    #expect(try object(scene)["code"] as? String == "idempotencyKeyReused")
  }
}

/// The `linkChanged` event: published after a link plan is applied, in whole or in part. It is not a `scene` event.
@Suite(.timeLimit(.minutes(1)))
struct LinkChangedEventTests {
  private func wire(_ event: ServiceEvent) throws -> [String: Any] {
    let frame = EventDTO(event, at: EventCursor(runID: "run1", sequence: 7))
    return try #require(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(frame)) as? [String: Any])
  }

  @Test func isItsOwnKindWithTheDeviceTheOutcomeAndHowManyStepsWereMade() throws {
    let moment = Date(timeIntervalSince1970: 1_800_000_000)
    let device = LinkApplyExample.lamp
    let whole = try wire(.linkChanged(LinkChanged(device: device, source: .api, outcome: .applied, stepsMade: 3, stepsNotMade: 0, firedAt: moment)))
    let unverified = try wire(.linkChanged(LinkChanged(device: device, source: .api, outcome: .appliedUnverified, stepsMade: 3, stepsNotMade: 0, firedAt: moment)))
    let partial = try wire(.linkChanged(LinkChanged(device: device, source: .api, outcome: .incomplete, stepsMade: 1, stepsNotMade: 2, firedAt: moment)))

    #expect(whole["kind"] as? String == "linkChanged")
    #expect(whole["address"] as? String == "1A.2B.3C")
    #expect(whole["source"] as? String == "api")
    #expect(whole["outcome"] as? String == "applied")
    #expect(whole["stepsMade"] as? Int == 3)
    #expect(whole["stepsNotMade"] as? Int == 0)
    #expect(unverified["outcome"] as? String == "appliedUnverified")
    #expect(partial["outcome"] as? String == "incomplete")
    #expect(partial["stepsMade"] as? Int == 1)
    #expect(partial["stepsNotMade"] as? Int == 2)
    #expect(whole["firedAt"] as? String == ISO8601DateFormatter().string(from: moment))
    #expect(whole["sequence"] as? Int == 7)
  }

  @Test func isNeitherASceneEventNorASceneMembershipEvent() throws {
    let frame = try wire(.linkChanged(LinkChanged(device: LinkApplyExample.lamp, source: .api, outcome: .applied, stepsMade: 3, stepsNotMade: 0, firedAt: Date(timeIntervalSince1970: 1_800_000_000))))

    #expect(frame["kind"] as? String != "scene")
    #expect(frame["kind"] as? String != "sceneMembership")
    #expect(frame["scene"] == nil)
    #expect(frame["action"] == nil)
    #expect(frame["acknowledged"] == nil)
    #expect(frame["isComplete"] == nil)
    #expect(frame["name"] == nil)
  }
}
