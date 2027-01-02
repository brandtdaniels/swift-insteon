import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonService
import Testing
@testable import InsteonHTTP

/// A person changes which devices are in a scene: the page shows what would be written, and nothing is
/// written until they agree to it.
@Suite(.timeLimit(.minutes(1)))
struct SceneEditWebsiteTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }
  private var form: HTTPFields { [.authorization: basic, .contentType: "application/x-www-form-urlencoded"] }
  private let path = "/scenes/4/edit"

  private func setup(scenes: SceneListing = SceneListing(scenes: []), plan: SceneMembershipPlan? = nil, answer: SceneMembershipApplication? = nil, failure: (any Error)? = nil) async throws -> (FakeService, some ApplicationProtocol) {
    let service = FakeService(scenes: scenes)
    if let plan { await service.scriptMembershipPlan(SceneMembershipPlanReceipt(plan: plan, expiresAt: ScenePlanExample.expiresAt)) }
    await service.scriptApply(answer: answer, failure: failure)
    return (service, Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder()))
  }

  private func page(_ client: some TestClientProtocol, _ uri: String) async throws -> String {
    String(buffer: try await client.execute(uri: uri, method: .get, headers: [.authorization: basic]).body)
  }

  private func formKey(_ html: String) throws -> String {
    let start = try #require(html.range(of: "name=\"formKey\" value=\""))
    return String(html[start.upperBound...].prefix { $0 != "\"" })
  }

  private let listing = SceneListing(scenes: [SceneListing.Scene(number: 4, controller: .modem, members: [SceneListing.Member(address: ScenePlanExample.lamp, data: [255, 28, 1])], halfLinks: [])])

  @Test func thePageListsTheDevicesAndScenesLinkToIt() async throws {
    let (service, app) = try await setup(scenes: listing)
    try await app.test(.router) { client in
      let html = try await page(client, path)
      #expect(html.contains("href=\"" + path + "?remove=1A.2B.3C\""))
      let scenes = try await page(client, "/scenes")
      #expect(scenes.contains("href=\"" + path + "\">Change devices</a>"))
      #expect(scenes.contains("href=\"/scenes/1/edit\">New scene</a>"))
    }
    #expect(await service.membershipRequests.isEmpty)
  }

  @Test func choosingADeviceShowsThePlanAndWritesNothing() async throws {
    let plan = await SceneApplyExample.plan()
    let (service, app) = try await setup(plan: plan)
    try await app.test(.router) { client in
      let html = try await page(client, path + "?add=1A.2B.3C")
      #expect(html.contains("Writes "))
      #expect(html.contains("name=\"planId\" value=\"" + plan.id + "\""))
      #expect(html.contains("name=\"sure\" value=\"1\" required"))
    }
    #expect(await service.membershipRequests == [SceneMembershipChange(scene: 4, additions: [.init(device: ScenePlanExample.lamp, onLevel: nil, rampRate: nil)], removals: [])!])
    #expect(await service.applyRequests.isEmpty)
  }

  @Test func anAgreedFormAppliesThePlanOnceAndSaysItChanged() async throws {
    let plan = await SceneApplyExample.plan()
    let (service, app) = try await setup(plan: plan, answer: SceneApplyExample.application(plan))
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path + "?add=1A.2B.3C"))
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: "planId=" + plan.id + "&sure=1&formKey=" + key))
      #expect(response.status == .seeOther)
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains("Changed."))
    }
    #expect(await service.applyRequests.count == 1)
  }

  @Test(arguments: ["planId=PLAN&formKey=VALID", "planId=PLAN&sure=1", "planId=nonsense&sure=1&formKey=VALID"])
  func aFormWithoutAgreementOrKeyOrPlanAppliesNothing(_ body: String) async throws {
    let plan = await SceneApplyExample.plan()
    let (service, app) = try await setup(plan: plan)
    try await app.test(.router) { client in
      let key = try formKey(try await page(client, path + "?add=1A.2B.3C"))
      let sent = body.replacingOccurrences(of: "VALID", with: key).replacingOccurrences(of: "PLAN", with: plan.id)
      let response = try await client.execute(uri: path, method: .post, headers: form, body: ByteBuffer(string: sent))
      let location = try #require(response.headers[.location])
      let shown = try await page(client, location)
      #expect(shown.contains("role=\"alert\""))
    }
    #expect(await service.applyRequests.isEmpty)
  }

  @Test func aRemovalThatLeavesADeviceRejectingTheModemSaysSo() async throws {
    let change = SceneMembershipChange(scene: 4, additions: [], removals: [.init(device: ScenePlanExample.lamp)])!
    let records = [
      BackupRecord(state: .inUse, role: .responder, group: 4, address: ScenePlanExample.modem, data: [255, 31, 1], memoryAddress: 0x0FFF),
      BackupRecord(state: .end, role: .responder, group: 0, address: InsteonAddress(0, 0, 0), data: [0, 0, 0], memoryAddress: 0x0FF7)
    ]
    let modem = [BackupRecord(state: .inUse, role: .controller, group: 4, address: ScenePlanExample.lamp, data: [0, 0, 0], memoryAddress: nil)]
    let plan = await ScenePlanExample.plan(change, lampRecords: records, modemRecords: modem)
    let (_, app) = try await setup(plan: plan)
    try await app.test(.router) { client in
      let html = try await page(client, path + "?remove=1A.2B.3C")
      #expect(html.contains("will stop answering"))
    }
  }

  @Test func aSceneADeviceControlsCannotBeChanged() async throws {
    let (_, app) = try await setup()
    try await app.test(.router) { client in
      let html = try await page(client, path + "?add=1A.2B.3C")
      #expect(html.contains("can&#39;t be changed here"))
      #expect(!html.contains("name=\"planId\""))
    }
  }
}
