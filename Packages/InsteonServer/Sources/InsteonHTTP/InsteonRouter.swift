import Foundation
import Hummingbird
import HTTPTypes
import InsteonService
import Logging

/// Builds the HTTP adapter around one service instance and an independent authentication policy.
/// Security, request limits, errors, API coding and browser presentation stay in this package.
///
/// Each request logs one record to `logger`: method, route template, status, duration and a stable
/// outcome code, with no path, query, header or body.
///
/// A `Bearer` token authenticates a client the `clients` store holds, with the scope the client was
/// given; the gateway password authenticates as `admin`. A pairing document lists `pairing`'s routes.
///
/// A command that carries an `Idempotency-Key` header is recorded for 10 minutes, up to 256 at a time,
/// measured by `now`, so a repeat returns its outcome without sending anything.
public func makeInsteonRouter<Service: InsteonServiceAPI>(service: Service, authentication: any HTTPAuthenticating, clients: any ClientStoring = ClientStore(persistence: InMemoryClientPersistence()), pairing: PairingConfiguration = PairingConfiguration(), routes: any RouteStoring = RouteStore(), logger: Logger = Logger(label: "insteon-server"), now: @escaping @Sendable () -> Date = { Date() }) -> Router<BasicRequestContext> {
  makeRegisteredRouter(service: service, authentication: authentication, clients: clients, pairing: pairing, routes: routes, logger: logger, now: now).router
}

/// Builds the router and says which operations it registered. Every route comes from ``APIOperation``,
/// so the routes served and the routes described are the same list.
func makeRegisteredRouter<Service: InsteonServiceAPI>(service: Service, authentication: any HTTPAuthenticating, clients: any ClientStoring = ClientStore(persistence: InMemoryClientPersistence()), pairing: PairingConfiguration = PairingConfiguration(), routes: any RouteStoring = RouteStore(), logger: Logger, now: @escaping @Sendable () -> Date) -> (router: Router<BasicRequestContext>, registered: [APIOperation]) {
  let router = Router<BasicRequestContext>()
  router.add(middleware: SecurityHeadersMiddleware<BasicRequestContext>())
  router.add(middleware: ErrorMappingMiddleware<BasicRequestContext>())
  router.add(middleware: RequestLogMiddleware<BasicRequestContext>(logger: logger))
  let signIn = BrowserSignIn(authentication: authentication, now: now)
  router.add(middleware: AuthenticationMiddleware<BasicRequestContext>(authentication: authentication, clients: clients, signIn: signIn))
  router.add(middleware: RequestBodyLimitMiddleware<BasicRequestContext>())
  let streams = EventStreamRegistry(limit: EventStreamPolicy.standard.maximumStreams)
  let idempotency = IdempotencyStore(now: now)
  let api = DeviceAPI(service: service, idempotency: idempotency, registry: streams, isClientActive: { id in ((try? await clients.clients()) ?? []).contains { $0.id == id } })
  let clientAPI = ClientAPI(clients: clients, pairing: pairing, routes: routes, streams: streams)
  let routeAPI = RouteAPI(routes: routes)
  let ruleAPI = NotificationRuleAPI(service: service)
  let backupAPI = BackupAPI(service: service, routes: routes)
  let scheduleAPI = ScheduleAPI(service: service)
  let linkAPI = LinkAPI(service: service, logger: logger, idempotency: idempotency, now: now)
  let sceneAPI = SceneAPI(service: service, logger: logger, idempotency: idempotency, now: now)
  let settingsAPI = SettingsAPI(service: service, logger: logger, idempotency: idempotency, now: now)
  let forms = BrowserFormProtection()
  let website = DeviceWebsite(service: service, forms: forms)
  let scheduleSite = ScheduleWebsite(service: service, forms: forms)
  let sceneSite = SceneWebsite(service: service, forms: forms)
  let settingsSite = SettingsWebsite(service: service, forms: forms, logger: logger)
  let sceneEditSite = SceneEditWebsite(service: service, forms: forms, logger: logger, now: now)
  let serverSite = ServerWebsite(service: service, forms: forms)
  let removalSite = RemovalWebsite(service: service, forms: forms, logger: logger, now: now)

  // The one place a route is registered. The switch is exhaustive, so an operation without a handler doesn't compile.
  func handler(for operation: APIOperation) -> @Sendable (Request, BasicRequestContext) async throws -> Response {
    switch operation {
    case .listDevices: { request, _ in try await api.devices(request) }
    case .health: { _, _ in try await api.health() }
    case .executeCommand: { request, context in try await api.command(request, address: context.parameters.get("address")) }
    case .getDeviceSettings: { _, context in try await settingsAPI.list(address: context.parameters.get("address")) }
    case .putDeviceSetting: { request, context in try await settingsAPI.write(request, address: context.parameters.get("address"), key: context.parameters.get("key"), requestID: "\(context.id)") }
    case .streamEvents: { request, _ in await api.events(resumingAfter: EventCursor(request)) }
    case .openAPI: { _, _ in Response(status: .ok, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(bytes: OpenAPIDocument.bytes))) }
    case .listClients: { _, _ in try await clientAPI.list() }
    case .createClient: { request, _ in try await clientAPI.create(request) }
    case .revokeClient: { request, context in try await clientAPI.revoke(request, id: context.parameters.get("id")) }
    case .createPairing: { request, context in try await clientAPI.pair(request, id: context.parameters.get("id")) }
    case .listNotificationRules: { _, _ in try await ruleAPI.list() }
    case .putNotificationRule: { request, context in try await ruleAPI.put(request, id: context.parameters.get("id")) }
    case .deleteNotificationRule: { request, context in try await ruleAPI.remove(request, id: context.parameters.get("id")) }
    case .acknowledgeNotificationRule: { request, context in try await ruleAPI.acknowledge(request, id: context.parameters.get("id")) }
    case .listSchedules: { _, _ in try await scheduleAPI.listSchedules() }
    case .putSchedule: { request, context in try await scheduleAPI.putSchedule(request, id: context.parameters.get("id")) }
    case .deleteSchedule: { request, context in try await scheduleAPI.removeSchedule(request, id: context.parameters.get("id")) }
    case .listTimers: { _, _ in try await scheduleAPI.listTimers() }
    case .putTimer: { request, context in try await scheduleAPI.putTimer(request, id: context.parameters.get("id")) }
    case .deleteTimer: { request, context in try await scheduleAPI.removeTimer(request, id: context.parameters.get("id")) }
    case .listRoutes: { _, _ in try await routeAPI.list() }
    case .putRoute: { request, context in try await routeAPI.put(request, kind: context.parameters.get("kind")) }
    case .deleteRoute: { request, context in try await routeAPI.remove(request, kind: context.parameters.get("kind")) }
    case .getBackup: { _, _ in try await backupAPI.get() }
    case .listScenes: { _, _ in try await sceneAPI.list() }
    case .refreshScenes: { request, _ in try await sceneAPI.refresh(request) }
    case .runScene: { request, context in try await sceneAPI.run(request, number: context.parameters.get("number")) }
    case .planSceneMembership: { request, context in try await sceneAPI.planMembership(request, number: context.parameters.get("number")) }
    case .applySceneMembership: { request, context in try await sceneAPI.applyMembership(request, number: context.parameters.get("number"), planId: context.parameters.get("id"), requestID: "\(context.id)") }
    case .planLink: { request, _ in try await linkAPI.plan(request) }
    case .applyLink: { request, context in try await linkAPI.apply(request, planId: context.parameters.get("id"), requestID: "\(context.id)") }
    case .browserIndex: { request, _ in try await website.index(request) }
    case .browserControls: { _, _ in Response(status: .ok, headers: [.contentType: "text/javascript; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: BrowserControls.source))) }
    case .browserCard: { _, context in try await website.device(address: context.parameters.get("address")) }
    case .browserCommand: { request, context in try await website.command(request, address: context.parameters.get("address")) }
    case .setDeviceLabel: { request, context in try await api.setLabel(request, address: context.parameters.get("address")) }
    case .browserSchedules: { request, _ in try await scheduleSite.page(request) }
    case .browserScenes: { request, _ in try await sceneSite.page(request) }
    case .browserRunScene: { request, context in await sceneSite.run(request, number: context.parameters.get("number")) }
    case .browserRefreshScenes: { request, _ in await sceneSite.refresh(request) }
    case .browserSettings: { request, context in try await settingsSite.page(request, address: context.parameters.get("address")) }
    case .browserWriteSetting: { request, context in try await settingsSite.write(request, address: context.parameters.get("address")) }
    case .browserSceneEditor: { request, context in try await sceneEditSite.page(request, number: context.parameters.get("number")) }
    case .browserApplyScene: { request, context in try await sceneEditSite.apply(request, number: context.parameters.get("number")) }
    case .browserServer: { _, _ in await serverSite.page() }
    case .browserRemoval: { request, context in try await removalSite.page(request, address: context.parameters.get("address")) }
    case .browserRemoveDevice: { request, context in try await removalSite.remove(request, address: context.parameters.get("address")) }
    case .browserReadLinks: { request, context in try await removalSite.read(request, address: context.parameters.get("address")) }
    case .browserAddSchedule: { request, _ in try await scheduleSite.add(request) }
    case .browserRemoveSchedule: { request, context in try await scheduleSite.remove(request, id: context.parameters.get("id")) }
    case .browserLabel: { request, context in try await website.name(request, address: context.parameters.get("address")) }
    case .browserSignInPage: { request, _ in signIn.page(request) }
    case .browserSignIn: { request, _ in try await signIn.signIn(request) }
    case .browserSignOut: { request, _ in signIn.signOut(request, fromPage: (try? await forms.fields(request, allowing: [])) != nil) }
    }
  }
  var registered: [APIOperation] = []
  for operation in APIOperation.allCases {
    router.on(RouterPath(operation.path), method: operation.method, use: handler(for: operation))
    registered.append(operation)
  }
  return (router, registered)
}

extension EventCursor {
  /// Where a reconnecting client left off: the `Last-Event-ID` header, or the `lastEventId` query
  /// parameter for a client that can't set headers. An id the server can't read stands for another
  /// run, so the client is told to refresh.
  init?(_ request: Request) {
    let header = request.headers[HTTPField.Name("Last-Event-ID")!]
    let query = request.uri.queryParameters["lastEventId"].map { String($0) }
    guard let text = header ?? query else { return nil }
    self = EventCursor(token: text) ?? .unrecognized
  }
}
