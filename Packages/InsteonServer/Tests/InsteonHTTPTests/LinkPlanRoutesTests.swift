import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonDeviceCatalog
import InsteonProtocol
import InsteonService
import Testing
@testable import InsteonHTTP
@testable import InsteonService

/// Link plans made from a made-up catalog and cached databases, as the service would answer them.
enum LinkPlanExample {
  static let modem = InsteonAddress(0x11, 0x22, 0x33)
  static let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  static let stale = InsteonAddress(0x4D, 0x5E, 0x6F)
  static let expiresAt = Date(timeIntervalSince1970: 1_800_000_300)

  private static let identity = ReportedIdentity(category: 0x01, subcategory: 0x7D, firmwareVersion: 0x45)

  private static let catalog: DeviceCatalog = {
    let load = GroupType(
      name: "load",
      label: "Load",
      kind: .dimmer,
      linkData: GroupType.LinkData(responder: [
        LinkDataByte(position: 1, name: "onLevel", summary: "The on-level.", defaultValue: 0xFF),
        LinkDataByte(position: 2, name: "rampRate", summary: "The ramp rate.", defaultValue: 0x1C),
        LinkDataByte(position: 3, name: "button", summary: "The device's own group.", isPerGroup: true)
      ])
    )
    let profile = DeviceProfile(
      model: "9001",
      name: "Example Dimmer",
      identities: [DeviceIdentity(category: 0x01, subcategory: 0x7D)],
      engines: [DeviceEngine(engine: .i2cs, category: 0x01, subcategory: 0x7D)],
      commandSets: [CommandSetEntry(commandSet: "madeUpDimmer", category: 0x01, subcategory: 0x7D)],
      groups: [.init(number: 1, name: "Load", role: .both, type: "load")],
      lifecycle: DeviceLifecycle(fromHub: DeviceLifecycle.HubLinking(legs: [
        DeviceLifecycle.HubLinking.Leg(modemRole: .controller, modemGroup: 0x00, deviceGroup: 0x01),
        DeviceLifecycle.HubLinking.Leg(modemRole: .responder, modemGroup: 0x01, deviceGroup: 0x01)
      ]))
    )
    return DeviceCatalog(profiles: [profile], commandSets: [CommandSet(id: "madeUpDimmer", name: "Made-Up Dimmer", summary: "A made-up command set.", groupTypes: [load])])
  }()

  private static func record(_ role: BackupRecordRole, group: UInt8, _ address: InsteonAddress, data: [UInt8] = [0, 0, 0], memory: UInt16? = nil, state: BackupRecordState = .inUse) -> BackupRecord {
    BackupRecord(state: state, role: role, group: group, address: address, data: data, memoryAddress: memory)
  }

  /// The lamp's database holds a controller record of the modem for group 1, a deleted record, a responder record of the
  /// modem's scene 5, without which an i2CS lamp rejects the modem, and the end.
  static let lampRecords: [BackupRecord] = [
    record(.controller, group: 1, modem, memory: 0x0FFF),
    record(.responder, group: 9, InsteonAddress(0x77, 0x88, 0x99), memory: 0x0FF7, state: .free),
    record(.responder, group: 5, modem, memory: 0x0FEF),
    record(.responder, group: 0, InsteonAddress(0, 0, 0), memory: 0x0FE7, state: .end)
  ]

  static func plan(_ change: LinkChange, lampRecords: [BackupRecord]? = nil, modemRecords: [BackupRecord] = [], engine: BackupEngine? = .i2cs) async throws -> LinkPlan {
    let backup = NetworkBackup(
      createdAt: Date(timeIntervalSince1970: 1_800_000_000),
      source: .service,
      modem: BackupModem(address: modem, allLinkDatabase: modemRecords),
      devices: [
        BackupDevice(address: lamp, identity: BackupIdentity(identity), engine: engine, allLinkDatabase: BackupDatabase(delta: 1, records: lampRecords ?? Self.lampRecords)),
        BackupDevice(address: stale, unreadable: BackupUnreadable(reason: .notCached))
      ]
    )
    let registry = DeviceRegistry(catalog: catalog, snapshot: DeviceRegistrySnapshot(identities: [lamp: identity, stale: identity]))
    return try LinkPlan.planned(change, from: backup, registered: await registry.device(change.device), modemLinkData: nil)
  }

  static func receipt(_ change: LinkChange, lampRecords: [BackupRecord]? = nil, modemRecords: [BackupRecord] = [], engine: BackupEngine? = .i2cs) async throws -> LinkPlanReceipt {
    LinkPlanReceipt(plan: try await plan(change, lampRecords: lampRecords, modemRecords: modemRecords, engine: engine), expiresAt: expiresAt)
  }

  static func add(_ device: InsteonAddress = lamp) -> LinkChange { LinkChange(action: .add, device: device, method: .database) }
  static func remove(_ device: InsteonAddress = lamp, cascade: Bool = false) -> LinkChange { LinkChange(action: .remove, device: device, method: .database, cascade: cascade) }

  /// The lamp holds every record of its links with the modem.
  static let linkedLampRecords: [BackupRecord] = [
    record(.controller, group: 1, modem, memory: 0x0FFF),
    record(.responder, group: 0, modem, data: [255, 28, 1], memory: 0x0FF7),
    record(.responder, group: 0, InsteonAddress(0, 0, 0), memory: 0x0FEF, state: .end)
  ]
  static let linkedModemRecords: [BackupRecord] = [
    record(.controller, group: 0, lamp),
    record(.responder, group: 1, lamp)
  ]

  /// The lamp is also a member of scene 3, which the modem controls.
  static let sceneLampRecords: [BackupRecord] = [
    record(.controller, group: 1, modem, memory: 0x0FFF),
    record(.responder, group: 0, modem, data: [255, 28, 1], memory: 0x0FF7),
    record(.responder, group: 3, modem, data: [255, 31, 1], memory: 0x0FEF),
    record(.responder, group: 0, InsteonAddress(0, 0, 0), memory: 0x0FE7, state: .end)
  ]
  static let sceneModemRecords: [BackupRecord] = linkedModemRecords + [record(.controller, group: 3, lamp)]
}

/// `POST /api/v1/links/plans`: what adding or removing a device would write, from the cache and the
/// catalog, with nothing sent.
@Suite(.timeLimit(.minutes(1)))
struct LinkPlanRoutesTests {
  let password = String(repeating: "p", count: 40)
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }

  private struct Setup {
    let service: FakeService
    let clients: ClientStore
    let app: Application<RouterResponder<BasicRequestContext>>
    init(password: String, service: FakeService) throws {
      let clients = ClientStore(persistence: InMemoryClientPersistence())
      self.service = service
      self.clients = clients
      app = Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password), clients: clients).buildResponder())
    }
  }

  private func token(_ setup: Setup, scope: ClientScope) async throws -> String {
    "Bearer " + (try await setup.clients.issue(name: "Client", scope: scope)).token
  }

  private func object(_ response: TestResponse) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(response.body.readableBytesView)) as? [String: Any])
  }

  private func plan(_ setup: Setup, body: String = #"{"action":"add","device":"1A.2B.3C","method":"database"}"#, authorization: String?, marker: Bool = true, contentType: String = "application/json") async throws -> TestResponse {
    var fields: HTTPFields = authorization.map { [.authorization: $0] } ?? [:]
    fields[.contentType] = contentType
    if marker { fields[HTTPField.Name("X-Insteon-Request")!] = "1" }
    let headers = fields
    return try await setup.app.test(.router) { client in
      try await client.execute(uri: "/api/v1/links/plans", method: .post, headers: headers, body: ByteBuffer(string: body))
    }
  }

  private func setup(_ receipt: LinkPlanReceipt) throws -> Setup {
    try Setup(password: password, service: FakeService(linkReceipt: receipt))
  }

  // MARK: The plan

  @Test func answersTheOrderedStepsWithTheRecordsAndWhereEachWouldBeWritten() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, authorization: basic)
    let body = try object(response)
    let steps = try #require(body["steps"] as? [[String: Any]])

    #expect(response.status == .ok)
    #expect(response.headers[.contentType] == "application/json")
    #expect(body["version"] as? Int == 1)
    #expect(body["action"] as? String == "add")
    #expect(body["method"] as? String == "database")
    #expect(body["device"] as? String == "1A.2B.3C")
    #expect(body["isApplicable"] as? Bool == true)
    #expect(body["isEmpty"] as? Bool == false)
    #expect(steps.map { $0["order"] as? Int } == [1, 2, 3])
    #expect(steps.map { $0["kind"] as? String } == ["addDeviceRecord", "addModemRecord", "addModemRecord"])
    #expect(steps.map { $0["target"] as? String } == ["1A.2B.3C", "modem", "modem"])
    #expect(steps.map { $0["effect"] as? String } == ["write", "write", "write"])
    let deviceRecord = try #require(steps[0]["record"] as? [String: Any])
    #expect(deviceRecord["role"] as? String == "responder")
    #expect(deviceRecord["group"] as? Int == 0)
    #expect(deviceRecord["address"] as? String == "11.22.33")
    #expect(deviceRecord["data"] as? [Int] == [255, 28, 1])
    #expect(deviceRecord["memoryAddress"] as? String == "0x0FF7")
    let modemRecord = try #require(steps[1]["record"] as? [String: Any])
    #expect(modemRecord["role"] as? String == "controller")
    #expect(modemRecord["address"] as? String == "1A.2B.3C")
    #expect(modemRecord["memoryAddress"] is NSNull)
    let inPlace = try #require(body["linksInPlace"] as? [[String: Any]])
    #expect(inPlace.count == 1)
    #expect(inPlace[0]["memoryAddress"] as? String == "0x0FFF")
    #expect(try #require(body["orphans"] as? [Any]).isEmpty)
  }

  @Test func answersThePlanIdItsExpiryAndTheConsentTheApplyStepWillNeed() async throws {
    let receipt = try await LinkPlanExample.receipt(LinkPlanExample.add())
    let setup = try setup(receipt)
    let body = try object(try await plan(setup, authorization: basic))
    let consent = try #require(body["consent"] as? [String: Any])

    #expect(body["planId"] as? String == receipt.plan.id)
    #expect((body["planId"] as? String)?.hasPrefix("sha256:") == true)
    #expect(body["expiresAt"] as? String == ISO8601DateFormatter().string(from: LinkPlanExample.expiresAt))
    #expect(consent["writeLinkRecords"] as? Bool == true)
    #expect(consent["readFingerprint"] as? String == receipt.plan.id)
  }

  @Test func tellsWhetherTheDeviceAcceptsARemoteWriteAndWhatItIs() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let body = try object(try await plan(setup, authorization: basic))
    let devices = try #require(body["devices"] as? [[String: Any]])

    #expect(devices.count == 1)
    #expect(devices[0]["address"] as? String == "1A.2B.3C")
    #expect(devices[0]["acceptsRemoteWrite"] as? Bool == true)
    #expect(devices[0]["engine"] as? String == "i2cs")
    #expect(devices[0]["product"] as? String != nil)
  }

  @Test func listsEveryLinkARemovalWouldRemoveAsARiskAndTheModemsRecordsFirst() async throws {
    let records: [BackupRecord] = LinkPlanExample.linkedLampRecords
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.remove(), lampRecords: records, modemRecords: LinkPlanExample.linkedModemRecords))
    let body = try object(try await plan(setup, body: #"{"action":"remove","device":"1A.2B.3C","method":"database"}"#, authorization: basic))
    let steps = try #require(body["steps"] as? [[String: Any]])
    let warnings = try #require(body["warnings"] as? [[String: Any]])

    #expect(body["action"] as? String == "remove")
    #expect(steps.map { $0["kind"] as? String } == ["removeModemRecord", "removeModemRecord", "removeDeviceRecord", "removeDeviceRecord"])
    #expect(steps.map { $0["target"] as? String } == ["modem", "modem", "1A.2B.3C", "1A.2B.3C"])
    #expect(steps.map { $0["effect"] as? String } == ["delete", "delete", "delete", "delete"])
    #expect(steps.map { $0["risks"] as? [String] } == [["removesLink"], ["removesLink"], ["removesLink"], ["removesLink", "rejectsModemOnceUnlinked"]])
    // The fixture holds a device whose database was never read.
    #expect(warnings.map { $0["code"] as? String } == ["removesEveryLink", "scenesMayBeIncomplete"])
    #expect(body["isApplicable"] as? Bool == true)
  }

  @Test func marksTheEndOfADatabaseTheStepMovesAsARisk() async throws {
    let full: [BackupRecord] = [
      BackupRecord(state: .inUse, role: .controller, group: 1, address: LinkPlanExample.modem, data: [0, 0, 0], memoryAddress: 0x0FFF),
      BackupRecord(state: .inUse, role: .responder, group: 5, address: LinkPlanExample.modem, data: [255, 28, 1], memoryAddress: 0x0FF7),
      BackupRecord(state: .end, role: .responder, group: 0, address: InsteonAddress(0, 0, 0), data: [0, 0, 0], memoryAddress: 0x0FEF)
    ]
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add(), lampRecords: full))
    let steps = try #require(try object(try await plan(setup, authorization: basic))["steps"] as? [[String: Any]])

    #expect(steps.first?["kind"] as? String == "markEndOfDatabase")
    #expect(steps.first?["risks"] as? [String] == ["movesEndOfDatabase"])
  }

  @Test func answersARefusalForADeviceWhoseDatabaseIsNotCachedWithNoPlanIdOrConsent() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add(LinkPlanExample.stale)))
    let body = try object(try await plan(setup, body: #"{"action":"add","device":"4D.5E.6F","method":"database"}"#, authorization: basic))
    let refusals = try #require(body["refusals"] as? [[String: Any]])

    #expect(body["isApplicable"] as? Bool == false)
    #expect((body["steps"] as? [Any])?.isEmpty == true)
    #expect(body["planId"] is NSNull)
    #expect(body["consent"] is NSNull)
    #expect(refusals.count == 1)
    // The modem's database was cached and the device's was not.
    #expect(refusals[0]["code"] as? String == "databaseNotCached")
    #expect(refusals[0]["device"] as? String == "4D.5E.6F")
    #expect(body["expiresAt"] as? String == ISO8601DateFormatter().string(from: LinkPlanExample.expiresAt))
  }

  @Test func answersAWarningAndNoStepForADeviceAlreadyLinkedAsTheCatalogSays() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add(), lampRecords: LinkPlanExample.linkedLampRecords, modemRecords: LinkPlanExample.linkedModemRecords))
    let body = try object(try await plan(setup, authorization: basic))
    let warnings = try #require(body["warnings"] as? [[String: Any]])

    #expect((body["steps"] as? [Any])?.isEmpty == true)
    #expect(body["isEmpty"] as? Bool == true)
    #expect(body["consent"] is NSNull)
    #expect(body["planId"] is NSNull)
    #expect(warnings.map { $0["code"] as? String } == ["alreadyLinked"])
  }

  @Test func answersARefusalForAnAddressTheServiceHoldsNoIdentityFor() async throws {
    let receipt = try await LinkPlanExample.receipt(LinkPlanExample.add(InsteonAddress(0x7A, 0x8B, 0x9C)))
    let setup = try setup(receipt)
    let body = try object(try await plan(setup, body: #"{"action":"add","device":"7A.8B.9C","method":"database"}"#, authorization: basic))
    let refusals = try #require(body["refusals"] as? [[String: Any]])

    // Nothing is cached for the address either, so both reasons are answered.
    #expect(refusals.map { $0["code"] as? String } == ["notIdentified", "databaseNotCached"])
    #expect(try #require(body["devices"] as? [[String: Any]]).first?["acceptsRemoteWrite"] as? Bool == false)
  }

  // MARK: A device that is in scenes

  @Test func answersTheScenesADeviceIsInAndRefusesItsRemovalWithTheTypedRefusal() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.remove(), lampRecords: LinkPlanExample.sceneLampRecords, modemRecords: LinkPlanExample.sceneModemRecords))
    let body = try object(try await plan(setup, body: #"{"action":"remove","device":"1A.2B.3C","method":"database"}"#, authorization: basic))
    let refusals = try #require(body["refusals"] as? [[String: Any]])
    let scenes = try #require(body["scenes"] as? [[String: Any]])

    #expect(refusals.map { $0["code"] as? String } == ["deviceInScenes"])
    #expect(scenes.count == 1)
    #expect(scenes[0]["number"] as? Int == 3)
    #expect(scenes[0]["role"] as? String == "member")
    #expect(scenes[0]["controlledBy"] as? String == "modem")
    #expect(scenes[0]["removed"] as? Bool == false)
    #expect(Set(scenes[0].keys) == ["number", "role", "controlledBy", "removed"])
    #expect(body["isApplicable"] as? Bool == false)
    #expect(body["planId"] is NSNull)
    #expect(body["consent"] is NSNull)
    #expect((body["steps"] as? [Any])?.isEmpty == true)
  }

  @Test func answersTheCascadeAsOnePlanWithTheScenesMarkedRemovedAndOneConsent() async throws {
    let receipt = try await LinkPlanExample.receipt(LinkPlanExample.remove(cascade: true), lampRecords: LinkPlanExample.sceneLampRecords, modemRecords: LinkPlanExample.sceneModemRecords)
    let setup = try setup(receipt)
    let body = try object(try await plan(setup, body: #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":true}"#, authorization: basic))
    let scenes = try #require(body["scenes"] as? [[String: Any]])
    let steps = try #require(body["steps"] as? [[String: Any]])

    #expect(scenes.map { $0["removed"] as? Bool } == [true])
    #expect((body["warnings"] as? [[String: Any]])?.map { $0["code"] as? String } == ["removesEveryLink", "scenesMayBeIncomplete", "removesFromScenes"])
    #expect(try #require(body["refusals"] as? [Any]).isEmpty)
    #expect(body["isApplicable"] as? Bool == true)
    #expect(body["planId"] as? String == receipt.plan.id)
    #expect((body["consent"] as? [String: Any])?["readFingerprint"] as? String == receipt.plan.id)
    // Scene 3's two records are steps of the one plan.
    #expect(steps.filter { ($0["record"] as? [String: Any])?["group"] as? Int == 3 }.count == 2)
  }

  @Test func answersNoScenesForADeviceInNone() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let body = try object(try await plan(setup, authorization: basic))

    #expect(try #require(body["scenes"] as? [Any]).isEmpty)
  }

  @Test func passesTheCascadeToTheServiceWhenAskedAndOnlyThen() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    _ = try await plan(setup, body: #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":true}"#, authorization: basic)
    _ = try await plan(setup, body: #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":false}"#, authorization: basic)
    _ = try await plan(setup, body: #"{"action":"remove","device":"1A.2B.3C","method":"database"}"#, authorization: basic)

    #expect(await setup.service.linkRequests.map(\.cascade) == [true, false, false])
  }

  @Test(arguments: [
    #"{"action":"add","device":"1A.2B.3C","method":"database","cascade":true}"#,
    #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":"true"}"#,
    #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":1}"#,
    #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":0}"#,
    #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":null}"#,
    #"{"action":"remove","device":"1A.2B.3C","method":"database","cascade":[true]}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"database","cascade":"false"}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"database","cascade":0}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"database","cascade":null}"#
  ])
  func refusesACascadeThatIsNotABooleanOnARemoval(_ body: String) async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, body: body, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidLinkRequest")
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func takesCascadeFalseOnAnAdditionAsNothingAndPassesNoCascade() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, body: #"{"action":"add","device":"1A.2B.3C","method":"database","cascade":false}"#, authorization: basic)

    #expect(response.status == .ok)
    #expect(await setup.service.linkRequests == [LinkChange(action: .add, device: LinkPlanExample.lamp, method: .database)])
  }

  @Test func passesTheChangeToTheServiceAsAsked() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    _ = try await plan(setup, body: #"{"method":"database","device":"7a.8b.9c","action":"remove"}"#, authorization: basic)

    #expect(await setup.service.linkRequests == [LinkChange(action: .remove, device: InsteonAddress(0x7A, 0x8B, 0x9C), method: .database)])
  }

  // MARK: Scope, marker and input

  @Test func refusesAReadClientBeforeTheServiceIsAsked() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, authorization: try await token(setup, scope: .read))

    #expect(response.status == .forbidden)
    #expect(try object(response)["code"] as? String == "forbidden")
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func refusesAControlClientBecauseAPlanNeedsTheAdminScope() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, authorization: try await token(setup, scope: .control))

    #expect(response.status == .forbidden)
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func acceptsAnAdminClient() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))

    #expect(try await plan(setup, authorization: try await token(setup, scope: .admin)).status == .ok)
  }

  @Test func refusesACallWithNoCredential() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))

    #expect(try await plan(setup, authorization: nil).status == .unauthorized)
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func refusesARequestWithoutTheExplicitRequestMarker() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, authorization: basic, marker: false)

    #expect(response.status == .forbidden)
    #expect(try object(response)["code"] as? String == "apiMarkerMissing")
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func refusesABodyThatIsNotJSON() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, authorization: basic, contentType: "text/plain")

    #expect(response.status == .unsupportedMediaType)
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test(arguments: [
    "{}",
    "not json",
    "[]",
    #"{"action":"add","device":"1A.2B.3C"}"#,
    #"{"action":"add","method":"database"}"#,
    #"{"device":"1A.2B.3C","method":"database"}"#,
    #"{"action":"link","device":"1A.2B.3C","method":"database"}"#,
    #"{"action":"Add","device":"1A.2B.3C","method":"database"}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"setButton"}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"address"}"#,
    #"{"action":"add","device":"1A.2B.3C","method":""}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"database","force":true}"#,
    #"{"action":"add","device":"1A.2B.3C","method":"database","consent":{"writeLinkRecords":true}}"#,
    #"{"action":1,"device":"1A.2B.3C","method":"database"}"#,
    #"{"action":"add","device":5,"method":"database"}"#,
    #"{"action":"add","device":null,"method":"database"}"#,
    #"{"action":["add"],"device":"1A.2B.3C","method":"database"}"#
  ])
  func refusesARequestThatIsNotAnActionADeviceAndTheDatabaseMethod(_ body: String) async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, body: body, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidLinkRequest")
    #expect(try object(response)["sent"] as? Bool == false)
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func saysInTheMessageThatCascadeIsABooleanAndForARemoval() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, body: #"{"action":"add","device":"1A.2B.3C","method":"database","cascade":true}"#, authorization: basic)
    let message = try #require(try object(response)["message"] as? String)

    #expect(message.contains("cascade"))
    #expect(message.contains("boolean"))
    #expect(message.contains("removal"))
  }

  @Test(arguments: ["not an address", "1A.2B", "1A.2B.3C.4D", "GG.HH.II", ""])
  func refusesADeviceThatIsNotAnInsteonAddress(_ address: String) async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let response = try await plan(setup, body: #"{"action":"add","device":"\#(address)","method":"database"}"#, authorization: basic)

    #expect(response.status == .badRequest)
    #expect(try object(response)["code"] as? String == "invalidAddress")
    #expect(await setup.service.linkRequests.isEmpty)
  }

  @Test func refusesABodyOverEightKibibytes() async throws {
    let setup = try setup(await LinkPlanExample.receipt(LinkPlanExample.add()))
    let padding = String(repeating: " ", count: 9000)
    let response = try await plan(setup, body: #"{"action":"add","device":"1A.2B.3C","method":"database"}"# + padding, authorization: basic)

    #expect(response.status == .contentTooLarge)
    #expect(await setup.service.linkRequests.isEmpty)
  }

  // MARK: Refusals are answers, and only real failures are errors

  private static func refusedReceipts() async throws -> [(codes: [String], receipt: LinkPlanReceipt)] {
    let strangers: [BackupRecord] = [
      BackupRecord(state: .inUse, role: .controller, group: 1, address: LinkPlanExample.stale, data: [0, 0, 0], memoryAddress: 0x0FFF),
      BackupRecord(state: .end, role: .responder, group: 0, address: InsteonAddress(0, 0, 0), data: [0, 0, 0], memoryAddress: 0x0FF7)
    ]
    var swapped = LinkPlanExample.lampRecords
    swapped.swapAt(0, 1)
    let overwrite = LinkPlan(
      change: LinkPlanExample.add(), id: nil, steps: [], devices: [],
      warnings: [], refusals: [LinkPlanFinding(code: .wouldOverwriteRecord, device: LinkPlanExample.lamp)], linksInPlace: [], orphans: []
    )
    return [
      (["databaseNotCached"], try await LinkPlanExample.receipt(LinkPlanExample.add(LinkPlanExample.stale))),
      (["notIdentified", "databaseNotCached"], try await LinkPlanExample.receipt(LinkPlanExample.add(InsteonAddress(0x7A, 0x8B, 0x9C)))),
      (["unsupportedEngine"], try await LinkPlanExample.receipt(LinkPlanExample.add(), engine: .i1)),
      (["rejectsModem"], try await LinkPlanExample.receipt(LinkPlanExample.add(), lampRecords: strangers)),
      (["unexpectedDatabaseLayout"], try await LinkPlanExample.receipt(LinkPlanExample.add(), lampRecords: swapped)),
      (["wouldOverwriteRecord"], LinkPlanReceipt(plan: overwrite, expiresAt: LinkPlanExample.expiresAt))
    ]
  }

  @Test func answersEveryKindOfRefusalAs200WithTheTypedRefusalNoPlanIdAndNoConsent() async throws {
    for (codes, receipt) in try await Self.refusedReceipts() {
      let setup = try setup(receipt)
      let response = try await plan(setup, authorization: basic)
      let body = try object(response)

      #expect(response.status == .ok, "\(codes)")
      #expect((body["refusals"] as? [[String: Any]])?.map { $0["code"] as? String } == codes)
      #expect(body["isApplicable"] as? Bool == false)
      #expect(body["planId"] is NSNull)
      #expect(body["consent"] is NSNull)
      #expect((body["steps"] as? [Any])?.isEmpty == true)
    }
  }

  @Test func answersAnUnexpectedFailureAsAnErrorAndNotAPlan() async throws {
    struct Broken: Error {}
    let setup = try Setup(password: password, service: FakeService(linkFailure: Broken()))
    let response = try await plan(setup, authorization: basic)

    #expect(response.status != .ok)
    #expect(try object(response)["code"] is String)
    #expect(try object(response)["planId"] == nil)
  }

  // MARK: The plan's identifier

  @Test func theIdIsNullExactlyWhenThePlanHasARefusalOrNoStepsAndTheFingerprintOtherwise() async throws {
    var receipts = try await Self.refusedReceipts().map(\.receipt)
    receipts.append(try await LinkPlanExample.receipt(LinkPlanExample.add()))
    receipts.append(try await LinkPlanExample.receipt(LinkPlanExample.add(), lampRecords: LinkPlanExample.linkedLampRecords, modemRecords: LinkPlanExample.linkedModemRecords))
    receipts.append(try await LinkPlanExample.receipt(LinkPlanExample.remove(), lampRecords: LinkPlanExample.linkedLampRecords, modemRecords: LinkPlanExample.linkedModemRecords))
    var applicable = 0
    for receipt in receipts {
      let setup = try setup(receipt)
      let body = try object(try await plan(setup, authorization: basic))
      let plan = receipt.plan
      if !plan.refusals.isEmpty || plan.steps.isEmpty {
        #expect(body["planId"] is NSNull)
        #expect(plan.id == nil)
      } else {
        applicable += 1
        let fingerprint = try #require(plan.databasePlan?.fingerprint)
        #expect(body["planId"] as? String == fingerprint)
        #expect((body["consent"] as? [String: Any])?["readFingerprint"] as? String == fingerprint)
      }
    }
    #expect(applicable == 2)
  }

  // MARK: Failures

  @Test func answersAHubProAsDatabasesUnavailableWithSentFalse() async throws {
    let setup = try Setup(password: password, service: FakeService(linkFailure: ServiceControlError.databasesUnavailable))
    let response = try await plan(setup, authorization: basic)
    let body = try object(response)

    #expect(response.status == .unprocessableContent)
    #expect(body["code"] as? String == "databasesUnavailable")
    #expect(body["sent"] as? Bool == false)
  }

  @Test func answersACanceledPlanAsCanceled() async throws {
    let setup = try Setup(password: password, service: FakeService(linkFailure: CancellationError()))
    let response = try await plan(setup, authorization: basic)

    #expect(response.status == .serviceUnavailable)
    #expect(try object(response)["code"] as? String == "canceled")
  }
}
