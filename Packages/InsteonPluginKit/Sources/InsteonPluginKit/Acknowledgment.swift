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

/// The message the button publishes, the only one a notifier acts on: `ack`, the rule's identifier and, from a
/// button that knows it, the time of its notice.
public enum AcknowledgmentReply {
  private static let prefix = "ack "

  /// Whether `text` is a rule identifier the service accepts and a path can hold.
  static func isRuleID(_ text: String) -> Bool {
    (1...64).contains(text.count) && text.contains { $0 != "." }
      && text.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)) }
  }

  /// Whether `text` is a time as the service writes one.
  private static func isTime(_ text: String) -> Bool {
    (try? Date(text, strategy: .iso8601)) != nil && !text.contains(" ")
  }

  /// The message that acknowledges a rule's notice of `noticedAt`, when that is a time.
  static func body(ruleID: String, noticedAt: String? = nil) -> String {
    prefix + ruleID + (noticedAt.flatMap { isTime($0) ? " " + $0 : nil } ?? "")
  }

  /// What a message acknowledges, or `nil` for any other message.
  static func tap(in message: String) -> (ruleID: String, noticedAt: String?)? {
    guard message.hasPrefix(prefix) else { return nil }
    let words = message.dropFirst(prefix.count).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    guard (1...2).contains(words.count), isRuleID(words[0]) else { return nil }
    guard words.count == 2 else { return (words[0], nil) }
    return isTime(words[1]) ? (words[0], words[1]) : nil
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
  /// connection ends. Calls `opened` once the server has accepted the connection.
  func replies(after id: String?, opened: @Sendable () async -> Void, receive: @Sendable (Reply) async -> Void) async throws

  /// Whether the server lets the topic be read.
  /// - Throws: When the answer doesn't say, such as when nothing answers.
  func isReadable() async throws -> Bool
}

/// Reads an ntfy topic's JSON stream.
public struct NtfyReplySource: ReplyStreaming, CustomStringConvertible, CustomDebugStringConvertible {
  private let server: URL
  private let topic: String
  private let accessToken: String?
  private let sender: any HTTPSending
  private let startedAt = ContinuousClock.now

  /// Creates a source. `sender` sends the one request that checks the topic can be read.
  public init(server: URL, topic: String, accessToken: String? = nil, sender: any HTTPSending = URLSessionSender()) {
    self.server = server
    self.topic = topic
    self.accessToken = accessToken
    self.sender = sender
  }

  public var description: String { "NtfyReplySource" }
  public var debugDescription: String { description }

  /// The stream's address. With no reply seen yet it asks for as long as this source has run, so a tap made while
  /// reconnecting arrives and one answered before a restart isn't answered again. ntfy counts that back on its own
  /// clock, so this computer's clock can't skip a tap. The seconds are rounded up, with one to spare.
  func url(after id: String?, running: Duration) -> URL {
    let seconds = running.components.seconds + (running.components.attoseconds > 0 ? 2 : 1)
    let since = id.flatMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) } ?? "\(seconds)s"
    return address("since=" + since)
  }

  private func address(_ query: String) -> URL {
    let url = server.appendingPathComponent(topic).appendingPathComponent("json")
    return URL(string: url.absoluteString + "?" + query) ?? url
  }

  private func request(_ url: URL) -> URLRequest {
    var request = URLRequest(url: url)
    request.timeoutInterval = 120
    if let accessToken { request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization") }
    return request
  }

  public func isReadable() async throws -> Bool {
    // A poll answers and closes. A refusal that waiting can't fix says the topic can't be read.
    let status = try await sender.send(request(address("poll=1&since=1s")))
    if (200..<300).contains(status) { return true }
    let refusal = DeliveryError.rejected(status: status)
    guard refusal.isPermanent else { throw refusal }
    return false
  }

  public func replies(after id: String?, opened: @Sendable () async -> Void, receive: @Sendable (Reply) async -> Void) async throws {
    let request = request(url(after: id, running: startedAt.duration(to: .now)))
    var buffer = Data()
    for try await chunk in ServiceEventSource.chunks(of: request) {
      switch chunk {
      case let .refused(status): throw DeliveryError.rejected(status: status)
      case let .data(data):
        // Only an accepted subscription sends anything, and ntfy sends a line at once.
        await opened()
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
  /// Whether there was a notice to acknowledge. `noticedAt` is the time of the notice the person answered, as the
  /// service wrote it, so that an earlier outage's notice acknowledges nothing.
  func acknowledge(ruleID: String, noticedAt: String?) async throws -> Bool

  /// Whether the credential may acknowledge.
  /// - Throws: When the answer doesn't say, such as when nothing answers.
  func isUsable() async throws -> Bool
}

/// `POST /api/v1/notification-rules/{id}/acknowledgment` with a `control` token, and the read of which rules
/// repeat, which a `read` token is enough for.
public struct ServiceAcknowledger: Acknowledging {
  private let service: ServiceClient

  /// Creates an acknowledger.
  public init(service: ServiceClient) {
    self.service = service
  }

  public func acknowledge(ruleID: String, noticedAt: String?) async throws -> Bool {
    let query = noticedAt?.addingPercentEncoding(withAllowedCharacters: .alphanumerics).map { "?noticedAt=" + $0 } ?? ""
    let response = try await service.send("POST", "/api/v1/notification-rules/" + ruleID + "/acknowledgment" + query)
    if let failure = response.failure { throw failure }
    guard let acknowledged = ((try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any])?["acknowledged"] as? Bool else {
      throw PluginError.malformedResponse
    }
    return acknowledged
  }

  public func isUsable() async throws -> Bool {
    // No rule can have this identifier, so nothing is acknowledged whatever the answer.
    try Self.isUsable(answer: await service.send("POST", "/api/v1/notification-rules/~/acknowledgment"))
  }

  /// The service judges the credential before it looks for the rule.
  static func isUsable(answer: ServiceClient.Response) throws -> Bool {
    if answer.status == 401 || answer.status == 403 { return false }
    if answer.errorCode == "unknownNotificationRule" { return true }
    throw answer.failure ?? PluginError.malformedResponse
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
  /// The tap reached the notifier too late to act on.
  case tooLate
  /// The service refuses the token the button acknowledges with.
  case tokenRefused
  /// The server doesn't let the reply topic be read.
  case replyTopicUnreadable

  var title: String {
    switch self {
    case .acknowledged: "Acknowledged"
    case .nothingToAcknowledge: "Nothing to acknowledge"
    case .failed, .tooLate: "Not acknowledged"
    case .tokenRefused, .replyTopicUnreadable: "The Acknowledge button won't work"
    }
  }

  var message: String {
    switch self {
    case .acknowledged: "The reminders are stopped until the next outage."
    case .nothingToAcknowledge: "No alert from that button is waiting. If one is still repeating, tap the newest."
    case .failed: "The server didn't take it. Try the next reminder."
    case .tooLate: "The tap arrived too late to act on. If an alert is still repeating, tap the next one. If this keeps happening, check the clock of the notifier's computer."
    case .tokenRefused: "The server refuses its token. Set INSTEON_ACK_TOKEN to a control client's token."
    case .replyTopicUnreadable: "The notifier can't read the reply topic. Check INSTEON_NTFY_REPLY_TOPIC and INSTEON_NTFY_TOKEN."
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
  /// The check found the service refusing the token.
  case tokenRefused
  /// The check found the reply topic can't be read.
  case replyTopicUnreadable
  /// The check of the token or the reply topic, named by `check`, has had no settling answer several times. It goes
  /// on asking.
  case checkUnanswered(check: String)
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
  private let answer: @Sendable (AcknowledgmentAnswer) async throws -> Void
  private let lateAnswers = LateAnswers()

  /// Creates a listener. `answer` tells the person what came of a tap, or what the check found; it throws when they
  /// couldn't be told, and a finding of the check is then given again.
  public init(
    source: any ReplyStreaming,
    service: any Acknowledging,
    clock: any Clock<Duration> = ContinuousClock(),
    retry: RetryPolicy = .standard,
    staleAfter: TimeInterval = 600,
    now: @escaping @Sendable () -> Date = { Date() },
    report: @escaping @Sendable (AcknowledgmentReport) -> Void = { _ in },
    answer: @escaping @Sendable (AcknowledgmentAnswer) async throws -> Void = { _ in }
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

  /// Asks once whether the token may acknowledge and the reply topic can be read, so a button that can't work is
  /// known before anyone taps it. Each is asked again with backoff until it answers, and neither waits for the other.
  public func check() async throws {
    async let token: Void = checkToken()
    async let topic: Void = checkReplyTopic()
    try await token
    try await topic
  }

  private func checkToken() async throws {
    if try await !ask(naming: "token", { try await service.isUsable() }) {
      report(.tokenRefused)
      try await warn(.tokenRefused)
    }
  }

  private func checkReplyTopic() async throws {
    if try await !ask(naming: "reply topic", { try await source.isReadable() }) {
      report(.replyTopicUnreadable)
      try await warn(.replyTopicUnreadable)
    }
  }

  /// Gives a warning of the check until it is taken, since nothing else would give it again. It can be ready before
  /// the network is, such as at boot. A refusal that waiting can't fix ends it.
  private func warn(_ warning: AcknowledgmentAnswer) async throws {
    _ = try await ask {
      do {
        try await answer(warning)
      } catch let error as DeliveryError where error.isPermanent {
        return false
      }
      return true
    }
  }

  /// Asks until there is an answer. With `naming`, the check says once that it has had none for a while, so an answer
  /// that will never come, such as from a server without the route, shows in the log.
  private func ask(naming check: String? = nil, _ question: @Sendable () async throws -> Bool) async throws -> Bool {
    var failures = 0
    while true {
      try Task.checkCancellation()
      do {
        return try await question()
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        failures += 1
        if failures == 4, let check { report(.checkUnanswered(check: check)) }
        try await clock.sleep(for: retry.delay(afterFailures: failures))
      }
    }
  }

  /// Follows the reply topic until the task is canceled.
  public func run() async throws {
    let last = LastReply()
    var failures = 0
    while true {
      try Task.checkCancellation()
      let accepted = Accepted()
      do {
        try await source.replies(after: await last.id, opened: { await accepted.record() }) { reply in
          if await last.record(reply.id) { await handle(reply) }
        }
        failures = 0
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // Only drops with no accepted connection between them lengthen the wait.
        failures = await accepted.value ? 1 : failures + 1
        report(.disconnected(reason: (error as? DeliveryError)?.description ?? "The reply topic didn't answer."))
      }
      try await clock.sleep(for: retry.delay(afterFailures: max(failures, 1)))
    }
  }

  private func handle(_ reply: Reply) async {
    guard let tap = AcknowledgmentReply.tap(in: reply.message) else { return }
    let id = tap.ruleID
    guard now().timeIntervalSince(reply.sentAt) <= staleAfter else {
      report(.stale(ruleID: id))
      // Taps replayed together are all late at once, and one push says it.
      if await lateAnswers.isDue(at: now()) { try? await answer(.tooLate) }
      return
    }
    do {
      let taken = try await service.acknowledge(ruleID: id, noticedAt: tap.noticedAt)
      report(taken ? .acknowledged(ruleID: id) : .nothingToAcknowledge(ruleID: id))
      try? await answer(taken ? .acknowledged : .nothingToAcknowledge)
    } catch {
      report(.failed(ruleID: id, reason: (error as? PluginError).map { "\($0)" } ?? "The service didn't answer."))
      try? await answer(.failed)
    }
  }
}

private actor LastReply {
  private(set) var id: String?
  private var seen: [String] = []
  /// Whether `id` is new. ntfy can send a message taken just before a subscription twice, from its cache and as it
  /// arrives, so the latest ids are kept.
  func record(_ id: String) -> Bool {
    guard !seen.contains(id) else { return false }
    seen = seen.suffix(63) + [id]
    self.id = id
    return true
  }
}

private actor LateAnswers {
  private var last: Date?
  /// Whether a late tap's answer is due at `date`: none was given in the minute before.
  func isDue(at date: Date) -> Bool {
    if let last, date.timeIntervalSince(last) < 60 { return false }
    last = date
    return true
  }
}

private actor Accepted {
  private(set) var value = false
  func record() { value = true }
}
