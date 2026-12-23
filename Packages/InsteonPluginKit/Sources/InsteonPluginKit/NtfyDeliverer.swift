import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sends one HTTP request and returns the status, for a deliverer that a test gives a fake.
public protocol HTTPSending: Sendable {
  /// Sends the request and returns the answer's status.
  /// - Throws: When nothing answered.
  func send(_ request: URLRequest) async throws -> Int
}

/// Sends requests with an ephemeral `URLSession`. It follows no redirect, so an answer can't send a
/// request's token on to another address, and the redirect's status is the answer.
public struct URLSessionSender: HTTPSending {
  private let session: URLSession

  /// Creates a sender whose requests give up after `timeout`.
  public init(timeout: Duration = .seconds(30)) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
    configuration.timeoutIntervalForRequest = seconds
    configuration.timeoutIntervalForResource = seconds
    session = URLSession(configuration: configuration, delegate: RefusingRedirects(), delegateQueue: nil)
  }

  public func send(_ request: URLRequest) async throws -> Int {
    try await withCheckedThrowingContinuation { continuation in
      session.dataTask(with: request) { _, response, _ in
        if let http = response as? HTTPURLResponse {
          continuation.resume(returning: http.statusCode)
        } else {
          continuation.resume(throwing: DeliveryError.unreachable)
        }
      }.resume()
    }
  }
}

/// Why a delivery channel didn't deliver. A description never carries an address, a topic or a credential.
public enum DeliveryError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The channel answered with a status it doesn't take as delivered.
  case rejected(status: Int)
  /// Nothing answered in time.
  case unreachable
  /// The mail program failed with this exit status.
  case mailFailed(status: Int32)

  /// Whether retrying can't fix it: a 4xx answer other than 408 (timeout) and 429 (too many requests),
  /// such as a refused token or a message too large; or curl failing to start (127), to log in (67), or
  /// finding its settings unusable (2, 3).
  public var isPermanent: Bool {
    switch self {
    case let .rejected(status): (400..<500).contains(status) && status != 408 && status != 429
    case .unreachable: false
    case let .mailFailed(status): [2, 3, 67, 127].contains(status)
    }
  }

  public var description: String {
    switch self {
    case let .rejected(status) where Redirect.isRedirect(status): Redirect.description(of: "The channel's address", status: status)
    case let .rejected(status): "The channel answered \(status)."
    case .unreachable: "The channel didn't answer."
    case let .mailFailed(status): "Sending the mail failed with exit status \(status)."
    }
  }
}

/// How a notification reads to a person: a title and a body, built from what the notifier was allowed to pass on.
public struct NotificationText: Sendable, Equatable {
  /// The rule's name.
  public let title: String
  /// When the rule fired, in the reader's time zone, and the device and event when the notifier includes detail.
  public let body: String

  /// The text for a payload. Control characters become spaces, so no field starts another line.
  /// - Parameters:
  ///   - payload: What the notifier passes on.
  ///   - timeZone: The time zone the time is shown in; the computer's own by default.
  public init(_ payload: DeliveryPayload, timeZone: TimeZone = .current) {
    title = Self.flattened(payload.ruleName)
    var lines = ["Fired at " + Self.flattened(Self.localTime(payload.firedAt, in: timeZone)) + "."]
    if let address = payload.address { lines.append("Device: " + Self.flattened(address)) }
    if let event = payload.event { lines.append("Event: " + Self.flattened(event)) }
    if payload.reminder > 0 {
      lines.append("Reminder " + String(payload.reminder) + ": still going on. Acknowledge it to stop the reminders" + (payload.ruleID.map { " (POST /api/v1/notification-rules/" + Self.flattened($0) + "/acknowledgment)" } ?? "") + ".")
    }
    body = lines.joined(separator: "\n")
  }

  /// An ISO 8601 time as a person reads it, with its offset from UTC, such as `2027-01-15 00:00:00 -08:00`. Text that
  /// isn't such a time is returned as it is, so a message never loses it.
  static func localTime(_ text: String, in timeZone: TimeZone) -> String {
    guard let date = try? Date(text, strategy: .iso8601) else { return text }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss xxx"
    return formatter.string(from: date)
  }

  static func flattened(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
  }
}

/// Publishes each notification to an ntfy topic, which the ntfy app on a phone subscribes to.
///
/// It sends one JSON publish to the server's root: the topic, the rule's name as the title, the time as
/// the message, and the priority. A public server such as ntfy.sh needs no account: the topic's name is
/// the only thing that keeps others from reading it, so it should be long and random. A server you host
/// yourself, or a reserved topic, can take an access token. Neither the topic nor the token appears in a
/// description or an error.
public struct NtfyDeliverer: Deliverer, CustomStringConvertible, CustomDebugStringConvertible {
  /// ntfy's priorities, from 1 (min) through 5 (max).
  public static let priorities = 1...5

  private let server: URL
  private let topic: String
  private let accessToken: String?
  private let priority: Int
  private let timeZone: TimeZone
  private let sender: any HTTPSending
  private let button: AcknowledgmentButton?

  /// Creates a deliverer.
  /// - Parameters:
  ///   - server: The ntfy server, such as `https://ntfy.sh`.
  ///   - topic: The topic the phone subscribes to.
  ///   - accessToken: A token for a server or topic that needs one.
  ///   - priority: 1 through 5; 4 (high) by default, which ntfy shows as a heads-up notification.
  ///   - timeZone: The time zone a message's time is shown in; the computer's own by default.
  ///   - sender: What sends the request.
  ///   - button: The Acknowledge button to put on a notice, or `nil` for none.
  public init(server: URL, topic: String, accessToken: String? = nil, priority: Int = 4, timeZone: TimeZone = .current, sender: any HTTPSending = URLSessionSender(), button: AcknowledgmentButton? = nil) {
    self.server = server
    self.topic = topic
    self.accessToken = accessToken
    self.priority = min(max(priority, Self.priorities.lowerBound), Self.priorities.upperBound)
    self.timeZone = timeZone
    self.sender = sender
    self.button = button
  }

  /// Whether a topic name is one ntfy takes: 1 through 64 letters, digits, `-` and `_`.
  public static func isValidTopic(_ topic: String) -> Bool {
    (1...64).contains(topic.count) && topic.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
  }

  public var description: String { "NtfyDeliverer" }
  public var debugDescription: String { description }

  /// The request for one payload.
  func request(for payload: DeliveryPayload, acknowledgeable: Bool = false) throws -> URLRequest {
    let text = NotificationText(payload, timeZone: timeZone)
    var message: [String: Any] = ["topic": topic, "title": text.title, "message": text.body, "priority": priority, "tags": ["bell"]]
    if acknowledgeable, let button, let ruleID = payload.acknowledgmentRuleID, AcknowledgmentReply.isRuleID(ruleID) {
      message["actions"] = [[
        "action": "http", "label": "Acknowledge", "method": "POST",
        "url": server.appendingPathComponent(button.replyTopic).absoluteString, "body": AcknowledgmentReply.body(ruleID: ruleID)
      ] as [String: Any]]
    }
    return try publishing(message)
  }

  private func publishing(_ message: [String: Any]) throws -> URLRequest {
    var request = URLRequest(url: server)
    request.httpMethod = "POST"
    request.httpBody = try JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let accessToken { request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization") }
    return request
  }

  /// Publishes that a rule's reminders stopped, since the button itself shows nothing when tapped. It carries
  /// no button.
  public func confirmAcknowledgment() async throws {
    let message: [String: Any] = ["topic": topic, "title": "Acknowledged", "message": "The reminders are stopped until the next outage.", "priority": 3]
    let status = try await sender.send(publishing(message))
    guard (200..<300).contains(status) else { throw DeliveryError.rejected(status: status) }
  }

  public func deliver(_ payload: DeliveryPayload) async throws {
    var acknowledgeable = false
    if let button, let ruleID = payload.acknowledgmentRuleID { acknowledgeable = await button.offers(ruleID) }
    let status = try await sender.send(request(for: payload, acknowledgeable: acknowledgeable))
    guard (200..<300).contains(status) else { throw DeliveryError.rejected(status: status) }
  }
}
