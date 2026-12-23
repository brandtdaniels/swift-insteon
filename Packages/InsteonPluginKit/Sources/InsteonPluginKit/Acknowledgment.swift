import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The Acknowledge button a push carries. Tapping it publishes to `replyTopic`, which the notifier follows, so
/// no credential leaves the computer the notifier runs on. Whoever knows the alert topic can read the reply
/// topic from the button, and so can stop an outage's reminders; they can do nothing else.
public struct AcknowledgmentButton: Sendable {
  /// The topic the button publishes to.
  public let replyTopic: String
  /// Whether the rule with this identifier takes an acknowledgment.
  public let offers: @Sendable (String) async -> Bool

  /// Creates a button.
  public init(replyTopic: String, offers: @escaping @Sendable (String) async -> Bool = { _ in true }) {
    self.replyTopic = replyTopic
    self.offers = offers
  }
}

/// The message the button publishes, the only one a notifier acts on.
public enum AcknowledgmentReply {
  private static let prefix = "ack "

  /// Whether `text` is a rule identifier the service accepts and a path can hold.
  static func isRuleID(_ text: String) -> Bool {
    (1...64).contains(text.count) && text.contains { $0 != "." }
      && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)) }
  }

  /// The message that acknowledges a rule.
  static func body(ruleID: String) -> String { prefix + ruleID }

  /// The rule a message acknowledges, or `nil` for any other message.
  static func ruleID(in message: String) -> String? {
    guard message.hasPrefix(prefix) else { return nil }
    let id = String(message.dropFirst(prefix.count))
    return isRuleID(id) ? id : nil
  }
}

/// One message on the reply topic.
public struct Reply: Sendable, Equatable {
  /// ntfy's id for it.
  public let id: String
  /// When the server took it.
  public let sentAt: Date
  /// Its text.
  public let message: String

  /// Creates a reply.
  public init(id: String, sentAt: Date, message: String) {
    self.id = id
    self.sentAt = sentAt
    self.message = message
  }

  /// Reads one line of ntfy's JSON stream. An open, a keepalive and anything that isn't a message read as `nil`.
  init?(line: Data) {
    guard let body = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
          body["event"] as? String == "message",
          let id = body["id"] as? String, let time = body["time"] as? Double,
          let message = body["message"] as? String else { return nil }
    self.init(id: id, sentAt: Date(timeIntervalSince1970: time), message: message)
  }
}

/// Where a notifier reads the reply topic.
public protocol ReplyStreaming: Sendable {
  /// Hands each reply after the one with `id` to `receive`, or those since the source was made when `id` is `nil`, until the
  /// connection ends.
  func replies(after id: String?, receive: @Sendable (Reply) async -> Void) async throws
}

/// Reads an ntfy topic's JSON stream.
public struct NtfyReplySource: ReplyStreaming, CustomStringConvertible, CustomDebugStringConvertible {
  private let server: URL
  private let topic: String
  private let accessToken: String?
  private let startedAt = Int(Date().timeIntervalSince1970)

  /// Creates a source.
  public init(server: URL, topic: String, accessToken: String? = nil) {
    self.server = server
    self.topic = topic
    self.accessToken = accessToken
  }

  public var description: String { "NtfyReplySource" }
  public var debugDescription: String { description }

  public func replies(after id: String?, receive: @Sendable (Reply) async -> Void) async throws {
    var url = server.appendingPathComponent(topic).appendingPathComponent("json")
    // With no reply seen yet, ask from when this source was made, so a tap made while reconnecting arrives and
    // one answered before a restart isn't answered again.
    let since = id.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) } ?? String(startedAt)
    url = URL(string: url.absoluteString + "?since=" + since) ?? url
    var request = URLRequest(url: url)
    request.timeoutInterval = 120
    if let accessToken { request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization") }
    var buffer = Data()
    for try await chunk in ServiceEventSource.chunks(of: request) {
      switch chunk {
      case let .refused(status): throw DeliveryError.rejected(status: status)
      case let .data(data):
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
          let line = Data(buffer[buffer.startIndex..<end])
          buffer = Data(buffer[buffer.index(after: end)...])
          if let reply = Reply(line: line) { await receive(reply) }
        }
      }
    }
  }
}

/// Acknowledges a rule's notice on the service.
public protocol Acknowledging: Sendable {
  /// Whether there was a notice to acknowledge.
  func acknowledge(ruleID: String) async throws -> Bool
}

/// `POST /api/v1/notification-rules/{id}/acknowledgment` with a `control` token, and the read of which rules
/// repeat, which a `read` token is enough for.
public struct ServiceAcknowledger: Acknowledging {
  private let service: ServiceClient

  /// Creates an acknowledger.
  public init(service: ServiceClient) {
    self.service = service
  }

  public func acknowledge(ruleID: String) async throws -> Bool {
    let response = try await service.send("POST", "/api/v1/notification-rules/" + ruleID + "/acknowledgment")
    if let failure = response.failure { throw failure }
    guard let acknowledged = ((try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any])?["acknowledged"] as? Bool else {
      throw PluginError.malformedResponse
    }
    return acknowledged
  }

  /// Whether the rule repeats until acknowledged. `true` when the service can't be asked, so a button is
  /// never missing from a notice that needs one.
  public static func repeats(ruleID: String, asking service: ServiceClient) async -> Bool {
    guard let response = try? await service.send("GET", "/api/v1/notification-rules"), response.failure == nil,
          let rules = ((try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any])?["rules"] as? [[String: Any]]
    else { return true }
    return rules.contains { $0["id"] as? String == ruleID && ($0["repeatSeconds"] as? Int ?? 0) > 0 }
  }
}

/// What came of a tap, for the person who tapped.
public enum AcknowledgmentAnswer: Sendable, Equatable {
  /// The reminders stop.
  case acknowledged
  /// There was nothing to stop.
  case nothingToAcknowledge
  /// The service didn't take it.
  case failed

  var title: String {
    switch self {
    case .acknowledged: "Acknowledged"
    case .nothingToAcknowledge: "Nothing to acknowledge"
    case .failed: "Not acknowledged"
    }
  }

  var message: String {
    switch self {
    case .acknowledged: "The reminders are stopped until the next outage."
    case .nothingToAcknowledge: "No alert is waiting to be acknowledged."
    case .failed: "The server didn't take it. Try the next reminder."
    }
  }
}

/// What a listener tells its host. It never carries a token or a topic.
public enum AcknowledgmentReport: Sendable, Equatable {
  /// The rule's reminders stop until the next outage.
  case acknowledged(ruleID: String)
  /// The rule had nothing to acknowledge.
  case nothingToAcknowledge(ruleID: String)
  /// The service didn't take it. The next reminder carries the button again.
  case failed(ruleID: String, reason: String)
  /// A tap was older than the listener takes, which also shows a clock that runs ahead.
  case stale(ruleID: String)
  /// The reply stream ended with an error. The listener waits, then reconnects.
  case disconnected(reason: String)
}

/// Follows the reply topic and acknowledges what the button says. A reply older than `staleAfter` is ignored,
/// so one kept through a long outage of the notifier can't silence a later outage.
public struct AcknowledgmentListener: Sendable {
  private let source: any ReplyStreaming
  private let service: any Acknowledging
  private let clock: any Clock<Duration>
  private let retry: RetryPolicy
  private let staleAfter: TimeInterval
  private let now: @Sendable () -> Date
  private let report: @Sendable (AcknowledgmentReport) -> Void
  private let answer: @Sendable (AcknowledgmentAnswer) async -> Void

  /// Creates a listener. `answer` runs after each tap it acts on, to tell the person what came of it.
  public init(
    source: any ReplyStreaming,
    service: any Acknowledging,
    clock: any Clock<Duration> = ContinuousClock(),
    retry: RetryPolicy = .standard,
    staleAfter: TimeInterval = 600,
    now: @escaping @Sendable () -> Date = { Date() },
    report: @escaping @Sendable (AcknowledgmentReport) -> Void = { _ in },
    answer: @escaping @Sendable (AcknowledgmentAnswer) async -> Void = { _ in }
  ) {
    self.source = source
    self.service = service
    self.clock = clock
    self.retry = retry
    self.staleAfter = staleAfter
    self.now = now
    self.report = report
    self.answer = answer
  }

  /// Follows the reply topic until the task is canceled.
  public func run() async throws {
    let last = LastReply()
    var failures = 0
    while true {
      try Task.checkCancellation()
      let before = await last.id
      do {
        try await source.replies(after: before) { reply in
          await last.record(reply.id)
          await handle(reply)
        }
        failures = 0
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        failures = await last.id == before ? failures + 1 : 1
        report(.disconnected(reason: (error as? DeliveryError)?.description ?? "The reply topic didn't answer."))
      }
      try await clock.sleep(for: retry.delay(afterFailures: max(failures, 1)))
    }
  }

  private func handle(_ reply: Reply) async {
    guard let id = AcknowledgmentReply.ruleID(in: reply.message) else { return }
    guard now().timeIntervalSince(reply.sentAt) <= staleAfter else { return report(.stale(ruleID: id)) }
    do {
      let taken = try await service.acknowledge(ruleID: id)
      report(taken ? .acknowledged(ruleID: id) : .nothingToAcknowledge(ruleID: id))
      await answer(taken ? .acknowledged : .nothingToAcknowledge)
    } catch {
      report(.failed(ruleID: id, reason: (error as? PluginError).map { "\($0)" } ?? "The service didn't answer."))
      await answer(.failed)
    }
  }
}

private actor LastReply {
  private(set) var id: String?
  func record(_ id: String) { self.id = id }
}
