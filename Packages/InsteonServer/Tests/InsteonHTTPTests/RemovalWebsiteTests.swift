import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonService
import Testing
@testable import InsteonHTTP
@testable import InsteonService

/// A person removes a device in the browser: the page shows what would be deleted, and nothing is
/// written until they agree to it.
@Suite(.timeLimit(.minutes(1)))
struct RemovalWebsiteTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }
  private var form: HTTPFields { [.authorization: basic, .contentType: "application/x-www-form-urlencoded"] }
  private let path = "/devices/1A.2B.3C/remove"

  private func removalPlan() async throws -> LinkPlan {
    try await LinkPlanExample.plan(LinkPlanExample.remove(), lampRecords: LinkPlanExample.linkedLampRecords, modemRecords: LinkPlanExample.linkedModemRecords)
  }

  private func setup(_ plan: LinkPlan? = nil, answer: LinkApplication? = nil, failure: (any Error)? = nil) async throws -> (FakeService, some ApplicationProtocol) {
    let service = FakeService()
    if let plan { await service.scriptLinkPlan(LinkPlanReceipt(plan: plan, expiresAt: LinkPlanExample.expiresAt)) }
    await service.scriptLinkApply(answer: answer, failure: failure)
    return (service, Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder()))
  }

  private func page(_ client: some TestClientProtocol, _ uri: String) async throws -> String {
    String(buffer: try await client.execute(uri: uri, method: .get, headers: [.authorization: basic]).body)
  }

  private func formKey(_ html: String) throws -> String {
    let start = try #require(html.range(of: "name=\"formKey\" value=\""))
    return String(html[start.upperBound...].prefix { $0 != "\"" })
  }

  @Test func thePageShowsWhatWouldBeDeletedAndWritesNothing() async throws {
    let plan = try await removalPlan()
    let (service, app) = try await setup(plan)
    try await app.test(.router) { client in
      let html = try await page(client, path)
      let modem = plan.steps.filter { $0.target == .modem }.count
      #expect(html.contains("Deletes " + String(modem) + " link record"))
      #expect(html.contains("name=\"planId\" value=\"" + (plan.id ?? "") + "\""))
      #expect(html.contains("name=\"sure\" value=\"1\" required"))
    }
    #expect(await service.linkRequests == [LinkPlanExample.remove()])
    #expect(await service.linkApplyRequests.isEmpty)
  }

  @Test func aCardLinksToRemoval() async throws {
    let (_, app) = try await setup()
    try await app.test(.router) { client in
      let shown = try await page(client, "/")
      #expect(shown.contains("<a href=\"/devices/1A.2B.3C/remove\">Remove device</a>"))
    }
  }

  @Test(arguments: [(ApplyExampleOutcome.applied, "Removed."), (.unverified, "all be read back to confirm"), (.incomplete, "Only")])
  func anAgreedFormAppliesThePlanOnceAndSaysWhatCameOfIt(_ outcome: ApplyExampleOutcome, _ words: String) async throws {
    let plan = try await removalPlan()
    let (service, app) = try await setup(plan, answer: outcome.application(plan))
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path))
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: "planId=" + (plan.id ?? "") + "&sure=1&formKey=" + key))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains(words))
    }
    #expect(await service.linkApplyRequests == [FakeService.LinkApplyRequest(planId: plan.id ?? "", consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: plan.id ?? ""))])
  }

  @Test(arguments: ["planId=PLAN&formKey=VALID", "planId=PLAN&sure=1", "planId=nonsense&sure=1&formKey=VALID"])
  func aFormWithoutAgreementOrKeyOrPlanAppliesNothing(_ body: String) async throws {
    let plan = try await removalPlan()
    let (service, app) = try await setup(plan)
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path))
      let sent = body.replacingOccurrences(of: "VALID", with: key).replacingOccurrences(of: "PLAN", with: plan.id ?? "")
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: sent))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains("role=\"alert\""))
    }
    #expect(await service.linkApplyRequests.isEmpty)
  }

  @Test func aStalePlanSaysNothingWasWritten() async throws {
    let plan = try await removalPlan()
    let (_, app) = try await setup(plan, failure: ServiceControlError.planStale)
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path))
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: "planId=" + (plan.id ?? "") + "&sure=1&formKey=" + key))
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains("Nothing was written"))
    }
  }

  @Test func readingLinksTheDeviceDoesNotAnswerSaysSo() async throws {
    let service = FakeService(scenes: SceneListing(scenes: [], unreadable: [LinkPlanExample.lamp]))
    let app = Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder())
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, "/scenes"))
      let response = try await client.execute(uri: path + "/read", method: .post, headers: form, body: ByteBuffer(string: "cascade=1&formKey=" + key))
      #expect(response.headers[.location] == path + "?unread=device&cascade=1")
    }
  }

  @Test func aDeviceThatRejectsTheModemIsNotBlamedForNotAnswering() async throws {
    let service = FakeService(scenes: SceneListing(scenes: [], unreadable: [LinkPlanExample.lamp], unreadableReasons: [LinkPlanExample.lamp: .rejectedModem]))
    let app = Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder())
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, "/scenes"))
      let response = try await client.execute(uri: path + "/read", method: .post, headers: form, body: ByteBuffer(string: "formKey=" + key))
      #expect(response.headers[.location] == path)
    }
  }

  @Test func aRefusalForUnreadLinksOffersToReadThem() async throws {
    let plan = LinkPlan(change: LinkPlanExample.remove(), id: nil, steps: [], devices: [], warnings: [], refusals: [LinkPlanFinding(code: .databaseNotCached, device: LinkPlanExample.lamp)], linksInPlace: [], orphans: [])
    let (service, app) = try await setup(plan)
    try await app.test(.router) { client in
      let html = try await page(client, path)
      #expect(html.contains("action=\"/devices/1A.2B.3C/remove/read\""))
      #expect(!html.contains("name=\"planId\""))
      let key = try formKey(html)
      let response = try await client.execute(uri: path + "/read", method: .post, headers: form, body: ByteBuffer(string: "formKey=" + key))
      #expect(response.headers[.location] == path)
    }
    #expect(await service.refreshedDevices == [LinkPlanExample.lamp])
    #expect(await service.linkApplyRequests.isEmpty)
  }

  @Test func aDeviceInScenesAsksBeforeTakingItOutOfThem() async throws {
    let plan = LinkPlan(change: LinkPlanExample.remove(), id: nil, steps: [], devices: [], warnings: [], refusals: [LinkPlanFinding(code: .deviceInScenes, device: LinkPlanExample.lamp)], linksInPlace: [], orphans: [], scenes: [LinkPlanScene(number: 5, role: .member, controlledBy: .modem, isRemoved: false)])
    let (service, app) = try await setup(plan)
    try await app.test(.router) { client in
      let html = try await page(client, path)
      #expect(html.contains("scene 5"))
      #expect(html.contains("href=\"/devices/1A.2B.3C/remove?cascade=1\""))
      #expect(!html.contains("name=\"planId\""))
      _ = try await page(client, path + "?cascade=1")
    }
    #expect(await service.linkRequests.map(\.cascade) == [false, true])
  }
}

/// The three outcomes of applying a plan.
enum ApplyExampleOutcome: Sendable {
  case applied, unverified, incomplete

  func application(_ plan: LinkPlan) -> LinkApplication {
    let count = plan.databasePlan!.steps.count
    switch self {
    case .applied: return LinkApplyExample.application(plan)
    case .unverified: return LinkApplyExample.application(plan, outcomes: Array(repeating: .unverifiable, count: count), deviceCheck: .unanswered)
    case .incomplete: return LinkApplyExample.application(plan, outcomes: [.written] + Array(repeating: .notReached, count: count - 1))
    }
  }
}
