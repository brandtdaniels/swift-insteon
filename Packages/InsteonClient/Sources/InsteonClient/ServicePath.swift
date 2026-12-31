import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonCore
import InsteonNetworking
import InsteonProtocol
import InsteonService

/// The service's HTTP contract, spoken to one address with one client token.
///
/// The address is the service on a local network, or the local end of a transport's route. The
/// `HTTPClient` supplies the timeouts: give a client that gives up quickly, so a path that
/// doesn't answer passes the call on to the next.
public struct ServicePath: ConnectionPath, CustomStringConvertible, CustomDebugStringConvertible {

  public let name: String
  private let baseURL: URL
  private let token: String
  fileprivate let http: any HTTPClient

  /// Creates a path.
  ///
  /// - Parameters:
  ///   - name: What to call the path.
  ///   - baseURL: The service's address, such as `http://192.0.2.20:8080`.
  ///   - token: The client token from the pairing document.
  ///   - http: Sends the requests.
  public init(name: String, baseURL: URL, token: String, http: any HTTPClient) {
    self.name = name
    self.baseURL = baseURL
    self.token = token
    self.http = http
  }

  /// Names the path and its address, never the token.
  public var description: String { "ServicePath(\(name), \(baseURL.absoluteString))" }

  public var debugDescription: String { description }

  public func open() async throws -> any ConnectionCalls {
    let request = try request("GET", "/api/v1/health")
    let response: HTTPResponse
    do {
      response = try await http.send(request)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw ConnectionPathError.notReached("the service didn't answer")
    }
    switch response.statusCode {
    case 200..<300: return ServiceCalls(path: self)
    case 401: throw ConnectionPathError.unauthorized
    case 403: throw ConnectionPathError.forbidden
    default: throw ConnectionPathError.notReached("the service answered with status \(response.statusCode)")
    }
  }

  /// The address of an API path, under the base address's own path.
  private func address(_ path: String, query: [URLQueryItem] = []) throws -> URL {
    guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
      let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = components.host, !host.isEmpty
    else { throw ConnectionPathError.notReached("the service address isn't an HTTP address") }
    if scheme == "http", !LocalAddress.isLocal(host: host) {
      throw ConnectionPathError.notReached("the token is never sent over HTTP to a host outside the local network")
    }
    components.queryItems = query.isEmpty ? nil : query
    components.fragment = nil
    let base = components.path.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
    components.path = (base.isEmpty ? "" : "/" + base) + path
    guard let url = components.url else { throw ConnectionPathError.notReached("the service address isn't an HTTP address") }
    return url
  }

  fileprivate func request(_ method: String, _ path: String, body: Data? = nil, query: [URLQueryItem] = []) throws -> URLRequest {
    var request = URLRequest(url: try address(path, query: query))
    request.httpMethod = method
    // A probe of a path that isn't there gives up soon, so the next one is tried. A call that sends or reads
    // hardware can be silent for minutes while the service works, past URLSession's own minute.
    if path == "/api/v1/health" {
      request.timeoutInterval = 15
    } else if path.hasSuffix("/commands") {
      request.timeoutInterval = 120
    } else if method != "GET" || path.hasSuffix("/settings") {
      request.timeoutInterval = 600
    }
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    if method != "GET" { request.setValue("1", forHTTPHeaderField: "X-Insteon-Request") }
    if let body {
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    return request
  }

  fileprivate func send(_ request: URLRequest) async throws -> HTTPResponse {
    do {
      return try await http.send(request)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw ConnectionPathError.interrupted
    }
  }

}

/// The calls of an open ``ServicePath``.
private struct ServiceCalls: ConnectionCalls {

  let path: ServicePath

  func devices() async throws -> [ServiceDevice] {
    let response = try await path.send(try path.request("GET", "/api/v1/devices"))
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    let decoder = JSONDecoder()
    // Both forms, with and without fractional seconds, on every platform.
    decoder.dateDecodingStrategy = .custom { decoder in
      let text = try decoder.singleValueContainer().decode(String.self)
      let plain = ISO8601DateFormatter()
      let fractional = ISO8601DateFormatter()
      fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      guard let date = plain.date(from: text) ?? fractional.date(from: text) else {
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an ISO 8601 date"))
      }
      return date
    }
    // One entry that can't be read fails the whole list: a partial list would look complete.
    do {
      return try decoder.decode(DeviceList.self, from: response.body).devices.map { try $0.device() }
    } catch {
      throw ConnectionPathError.badResponse
    }
  }

  func execute(_ command: ServiceCommand) async throws -> CommandReceipt {
    let body = try JSONSerialization.data(withJSONObject: Self.wire(command), options: [.sortedKeys])
    let response = try await path.send(try path.request("POST", "/api/v1/devices/\(Self.dotted(command.address))/commands", body: body))
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WireReceipt.self, from: response.body).receipt()
    } catch {
      // The command was accepted and its answer can't be read: it may have taken effect.
      throw ConnectionPathError.badResponse
    }
  }

  func acknowledgeNotification(ruleID: String, noticedAt: Date) async throws -> Bool {
    let time = ISO8601DateFormatter().string(from: noticedAt)
    let request = try path.request("POST", "/api/v1/notification-rules/\(ruleID)/acknowledgment", query: [URLQueryItem(name: "noticedAt", value: time)])
    let response = try await path.send(request)
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WireAcknowledgment.self, from: response.body).acknowledged
    } catch {
      // The service accepted it and its answer can't be read. Acknowledging again is harmless.
      throw ConnectionPathError.badResponse
    }
  }

  func scenes() async throws -> SceneList {
    try readList(try await path.send(try path.request("GET", "/api/v1/scenes")))
  }

  func refreshScenes() async throws -> SceneList {
    try readList(try await path.send(try path.request("POST", "/api/v1/scenes/refresh")))
  }

  func runScene(_ number: Int, action: SceneAction, idempotencyKey: String) async throws -> SceneRunReceipt {
    let body = Data((action == .on ? #"{"action":"on"}"# : #"{"action":"off"}"#).utf8)
    var request = try path.request("POST", "/api/v1/scenes/\(number)/commands", body: body)
    request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
    let response = try await path.send(request)
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WireSceneReceipt.self, from: response.body).receipt()
    } catch {
      // The service accepted the run and its answer can't be read: the scene ran. That is an unknown
      // outcome, never a bad response, which would read as nothing having happened.
      throw ConnectionError.outcomeUnknown(sent: true)
    }
  }

  func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan {
    try SceneMembershipRequest.check(scene: scene)
    try SceneMembershipRequest.check(add: add, remove: remove)
    var object: [String: Any] = [:]
    if !add.isEmpty {
      object["add"] = add.map { addition -> [String: Any] in
        var item: [String: Any] = ["device": Self.dotted(addition.device)]
        if let onLevel = addition.onLevel { item["onLevel"] = Int(onLevel) }
        if let rampRate = addition.rampRate { item["rampRate"] = Int(rampRate) }
        if let group = addition.group { item["group"] = group }
        return item
      }
    }
    if !remove.isEmpty {
      object["remove"] = remove.map { removal -> Any in
        guard let group = removal.group else { return Self.dotted(removal.device) }
        return ["device": Self.dotted(removal.device), "group": group] as [String: Any]
      }
    }
    let body = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    let response = try await path.send(try path.request("POST", "/api/v1/scenes/\(scene)/plans", body: body))
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WirePlan.self, from: response.body).plan()
    } catch {
      // A plan writes nothing, so an answer that can't be read says nothing happened.
      throw ConnectionPathError.badResponse
    }
  }

  func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String) async throws -> SceneMembershipOutcome {
    try SceneMembershipRequest.check(scene: scene)
    try SceneMembershipRequest.check(planId: planId)
    let response = try await sendApply("/api/v1/scenes/\(scene)/plans/\(planId)/apply", writeLinkRecords: consent.writeLinkRecords, readFingerprint: consent.readFingerprint, idempotencyKey: idempotencyKey)
    return try outcome(response)
  }

  func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String) async throws -> DeviceLinkOutcome {
    try SceneMembershipRequest.check(planId: planId)
    let response = try await sendApply("/api/v1/links/plans/\(planId)/apply", writeLinkRecords: consent.writeLinkRecords, readFingerprint: consent.readFingerprint, idempotencyKey: idempotencyKey)
    // An answer that can't be read may have written, so it is an unknown outcome, never a bad response.
    do {
      return try JSONDecoder().decode(WireLinkApplication.self, from: response.body).result()
    } catch {
      throw ConnectionError.outcomeUnknown(sent: true)
    }
  }

  /// Posts an apply and answers the response that carries an outcome: a 2xx, or the 502 of a plan that stopped partway.
  private func sendApply(_ route: String, writeLinkRecords: Bool, readFingerprint: String, idempotencyKey: String) async throws -> HTTPResponse {
    let object: [String: Any] = ["consent": ["writeLinkRecords": writeLinkRecords, "readFingerprint": readFingerprint] as [String: Any]]
    let body = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return try await sendWrite("POST", route, body: body, idempotencyKey: idempotencyKey, isAnswer: WireApplication.isApplication)
  }

  /// Sends a request that may change something and answers the response that carries its answer: a 2xx, or a 502 whose
  /// body `isAnswer` says is the write's own, such as a plan that stopped partway or a device that reported another value.
  /// Once the request may have reached the service, a lost connection, or a server error that isn't the service's own
  /// refusal, such as a gateway's page, says nothing about what was written, so it is an unknown outcome that was sent.
  private func sendWrite(_ method: String, _ route: String, body: Data, idempotencyKey: String, isAnswer: (Data) -> Bool) async throws -> HTTPResponse {
    var request = try path.request(method, route, body: body)
    request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
    let response: HTTPResponse
    do {
      response = try await path.send(request)
    } catch ConnectionPathError.interrupted {
      throw ConnectionError.outcomeUnknown(sent: true)
    }
    if response.statusCode == 502, isAnswer(response.body) { return response }
    guard (200..<300).contains(response.statusCode) else {
      let error = try failure(response)
      if let error = error as? ConnectionPathError, error == .interrupted { throw ConnectionError.outcomeUnknown(sent: true) }
      throw error
    }
    return response
  }

  func planLink(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool) async throws -> DeviceLinkPlan {
    try action.checkCascade(cascade)
    let name = action == .add ? "add" : "remove"
    var object: [String: Any] = ["action": name, "device": Self.dotted(device), "method": "database"]
    // The service takes a missing cascade as false, so the body carries it only when it asks for one.
    if cascade { object["cascade"] = true }
    let body = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    let response = try await path.send(try path.request("POST", "/api/v1/links/plans", body: body))
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WireLinkPlan.self, from: response.body).plan()
    } catch {
      // A plan writes nothing, so an answer that can't be read says nothing happened.
      throw ConnectionPathError.badResponse
    }
  }

  func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettings {
    let response = try await path.send(try path.request("GET", "/api/v1/devices/\(Self.dotted(address))/settings"))
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WireSettings.self, from: response.body).listing()
    } catch {
      // A read writes nothing, so an answer that can't be read says nothing happened.
      throw ConnectionPathError.badResponse
    }
  }

  func setDeviceSetting(of address: InsteonAddress, key: String, value: String, button: Int?, idempotencyKey: String) async throws -> DeviceSettingOutcome {
    try SettingAttempt.check(key: key)
    var object: [String: Any] = ["value": value]
    if let button { object["button"] = button }
    let body = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    let response = try await sendWrite("PUT", "/api/v1/devices/\(Self.dotted(address))/settings/\(key)", body: body, idempotencyKey: idempotencyKey, isAnswer: WireSettingWrite.isWrite)
    return try settingAnswer(response)
  }

  /// A write's answer. One that can't be read may have changed the device, so it is an unknown outcome, never a bad
  /// response.
  private func settingAnswer(_ response: HTTPResponse) throws -> DeviceSettingOutcome {
    let write: WireSettingWrite
    do {
      write = try JSONDecoder().decode(WireSettingWrite.self, from: response.body)
    } catch {
      throw ConnectionError.outcomeUnknown(sent: true)
    }
    return try write.answer()
  }

  /// An apply's answer. One that can't be read may have written, so it is an unknown outcome, never a bad response.
  private func outcome(_ response: HTTPResponse) throws -> SceneMembershipOutcome {
    do {
      return try JSONDecoder().decode(WireApplication.self, from: response.body).result()
    } catch {
      throw ConnectionError.outcomeUnknown(sent: true)
    }
  }

  /// A listing's answer, or the refusal it stands for.
  private func readList(_ response: HTTPResponse) throws -> SceneList {
    guard (200..<300).contains(response.statusCode) else { throw try failure(response) }
    do {
      return try JSONDecoder().decode(WireSceneList.self, from: response.body).list()
    } catch {
      throw ConnectionPathError.badResponse
    }
  }

  func sequencedEvents(after cursor: EventCursor?) async throws -> SequencedEvents {
    var request = try path.request("GET", "/api/v1/events")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    if let cursor, !cursor.runID.isEmpty { request.setValue(cursor.token, forHTTPHeaderField: "Last-Event-ID") }
    let response: HTTPStreamResponse
    do {
      response = try await path.http.stream(request)
    } catch is CancellationError {
      throw CancellationError()
    } catch HTTPClientError.streamingUnsupported {
      throw ConnectionPathError.unsupported
    } catch {
      throw ConnectionPathError.interrupted
    }
    switch response.statusCode {
    case 200..<300: break
    case 401: throw ConnectionPathError.unauthorized
    case 403: throw ConnectionPathError.forbidden
    // A server error, such as a proxy's, or a service with all its streams in use, may pass.
    case 429, 500...: throw ConnectionPathError.interrupted
    default: throw ConnectionPathError.badResponse
    }
    // Something that answers 2xx but isn't an event stream, such as a proxy's page, isn't the service.
    guard response.headers["content-type"]?.lowercased().hasPrefix("text/event-stream") == true else { throw ConnectionPathError.badResponse }
    // The reader pulls from the bytes in the task that reads the items, so nothing runs unobserved.
    let reader = EventStreamReader(chunks: response.body)
    return SequencedEvents(AsyncThrowingStream { try await reader.next() })
  }

  /// The address as the service's path names it: two uppercase hexadecimal digits a byte, dotted.
  private static func dotted(_ address: InsteonAddress) -> String {
    [address.high, address.middle, address.low].map { String(format: "%02X", $0) }.joined(separator: ".")
  }

  private static func wire(_ command: ServiceCommand) -> [String: Any] {
    let action: String = switch command.action {
    case .identify: "identify"
    case .status: "status"
    case .on: "on"
    case .off: "off"
    }
    var object: [String: Any] = ["action": action]
    if let level = command.levelPercent { object["levelPercent"] = level }
    return object
  }

  /// The error a refusal stands for.
  private func failure(_ response: HTTPResponse) throws -> any Error {
    let refusal = try? JSONDecoder().decode(Refusal.self, from: response.body)
    if response.statusCode == 401 { return ConnectionPathError.unauthorized }
    if response.statusCode == 403 { return ConnectionPathError.forbidden }
    // An answer that isn't the service's own refusal comes from something else. A server error,
    // such as a proxy's, says nothing about whether the request reached the service. A 3xx or 4xx,
    // such as a wrong prefix, means the service did not accept the request: a bad response.
    guard let refusal else { return response.statusCode >= 500 ? ConnectionPathError.interrupted : ConnectionPathError.badResponse }
    switch refusal.code {
    case "unknownDevice": return ServiceControlError.unknownDevice
    case "invalidLevel": return ServiceControlError.invalidLevel
    case "unsupportedControl": return ServiceControlError.unsupportedControl
    case "notIdentified": return ServiceControlError.notIdentified
    case "notLinked": return ServiceControlError.notLinked
    case "busy": return ServiceControlError.busy
    case "unknownScene": return ServiceControlError.unknownScene
    case "sceneEmpty": return ServiceControlError.sceneEmpty
    case "databasesUnavailable": return ServiceControlError.databasesUnavailable
    case "unknownPlan": return ServiceControlError.unknownPlan
    case "planExpired": return ServiceControlError.planExpired
    case "planAlreadyApplied": return ServiceControlError.planAlreadyApplied
    case "planNotApplicable": return ServiceControlError.planNotApplicable
    case "planStale": return ServiceControlError.planStale
    case "consentRequired": return ServiceControlError.consentRequired
    case "consentMismatch": return ServiceControlError.consentMismatch
    case "deviceNotAnswering": return ServiceControlError.deviceNotAnswering
    case "settingsUnavailable": return ServiceControlError.settingsUnavailable
    case "unknownSetting": return ServiceControlError.unknownSetting
    case "settingNotWritable": return ServiceControlError.settingNotWritable
    case "settingValueRefused": return ServiceControlError.settingValueRefused
    case "invalidSetting": return ConnectionError.invalidSetting
    case "invalidMembership": return ConnectionError.invalidMembership
    case "invalidLinkRequest": return ConnectionError.invalidLinkRequest
    case "invalidBody": return ConnectionError.invalidBody
    case "invalidScene": return ConnectionError.invalidScene
    case "idempotencyKeyReused": return ConnectionError.idempotencyKeyReused
    case "outcomeUnknown": return ConnectionError.outcomeUnknown(sent: refusal.sent ?? true)
    case "modemUnavailable":
      if let cause = Self.cause(refusal.cause) { return ServiceControlError.modemUnavailable(cause) }
      return ConnectionError.modemUnavailable(cause: refusal.cause)
    default: return ConnectionError.rejected(code: refusal.code, sent: refusal.sent ?? true)
    }
  }

  /// The cause, when it has a case here that needs nothing the wire doesn't carry.
  private static func cause(_ name: String?) -> ModemUnavailability? {
    switch name {
    case "connecting": .connecting
    case "hubUnreachable": .hubUnreachable
    case "credentialsRejected": .credentialsRejected
    case "modemUnreachable": .modemUnreachable
    case "connectionLost": .connectionLost
    default: nil
    }
  }

  /// The service's own error body. Anything short of its whole shape is not the service's.
  private struct Refusal: Decodable {
    let version: Int
    let code: String
    let message: String
    let sent: Bool?
    let requestId: String
    let cause: String?

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: Keys.self)
      version = try container.decode(Int.self, forKey: .version)
      guard version == 1 else { throw ConnectionPathError.badResponse }
      code = try container.decode(String.self, forKey: .code)
      message = try container.decode(String.self, forKey: .message)
      sent = try container.decode(Bool.self, forKey: .sent)
      requestId = try container.decode(String.self, forKey: .requestId)
      cause = try container.decodeIfPresent(String.self, forKey: .cause)
    }

    private enum Keys: String, CodingKey { case version, code, message, sent, requestId, cause }
  }

  private struct DeviceList: Decodable {
    let devices: [Entry]

    struct Entry: Decodable {
      let address: String
      let productName: String?
      let canTurnOnAndOff: Bool
      let canDim: Bool
      let value: UInt8?
      let lastAnsweredAt: Date?
      /// Absent from a list a service older than the field gave.
      let isIdentified: Bool?
      /// Absent for a device with no name or room, and from a service older than the fields.
      let name: String?
      let room: String?

      func device() throws -> ServiceDevice {
        guard let address = InsteonAddress(address) else { throw ConnectionPathError.badResponse }
        // Unverified guess for a service older than the field: a product or an answer shows it knew the
        // device. One identified with no product and never heard from reads as unidentified. A newer
        // service sends the field, and it is used as sent.
        let identified = isIdentified ?? (productName != nil || lastAnsweredAt != nil)
        return ServiceDevice(address: address, productName: productName, canTurnOnAndOff: canTurnOnAndOff, canDim: canDim, value: value, lastAnsweredAt: lastAnsweredAt, isIdentified: identified, name: name, room: room)
      }
    }
  }

}

/// The acknowledgment route's answer.
private struct WireAcknowledgment: Decodable {
  let acknowledged: Bool
}
