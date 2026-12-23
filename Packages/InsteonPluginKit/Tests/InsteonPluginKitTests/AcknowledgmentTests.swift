import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import InsteonPluginKit

private let replyTopic = "p7d2-h4n9-c6s3-reply"
private let alertTopic = "k3v9-q2m7-x8r4-insteon"
private let server = URL(string: "https://ntfy.example")!
private let notice = DeliveryPayload(ruleName: "Hub unreachable", firedAt: "2027-01-15T08:00:00Z", acknowledgmentRuleID: "hub-down")
private let start = Date(timeIntervalSince1970: 1_800_000_000)

/// Hands over one script of replies per connection, and cancels the listener when the scripts are spent.
private final class ScriptedReplies: ReplyStreaming, @unchecked Sendable {
  private let lock = NSLock()
  private var scripts: [[Reply]]
  private var asked: [String?] = []

  init(_ scripts: [[Reply]]) { self.scripts = scripts }

  var requestedAfter: [String?] { lock.withLock { asked } }

  func replies(after id: String?, receive: @Sendable (Reply) async -> Void) async throws {
    let script: [Reply]? = lock.withLock {
      asked.append(id)
      return scripts.isEmpty ? nil : scripts.removeFirst()
    }
    guard let script else { throw CancellationError() }
    for reply in script { await receive(reply) }
  }
}

private final class RecordingAcknowledger: Acknowledging, @unchecked Sendable {
  private let lock = NSLock()
  private var ids: [String] = []
  var acknowledged: [String] { lock.withLock { ids } }
  func acknowledge(ruleID: String) async throws -> Bool {
    lock.withLock { ids.append(ruleID) }
    return true
  }
}

private func reply(_ id: String, _ message: String, age: TimeInterval = 0) -> Reply {
  Reply(id: id, sentAt: start.addingTimeInterval(-age), message: message)
}

private func listen(_ source: ScriptedReplies, _ service: RecordingAcknowledger) async {
  let listener = AcknowledgmentListener(source: source, service: service, clock: RecordingClock(), now: { start })
  await #expect(throws: CancellationError.self) { try await listener.run() }
}

private func actions(of request: URLRequest) throws -> [[String: Any]]? {
  let data = try #require(request.httpBody)
  let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  return body["actions"] as? [[String: Any]]
}

@Suite(.timeLimit(.minutes(1)))
struct AcknowledgmentTests {
  @Test func aNoticeThatRepeatsCarriesAButtonThatPublishesToTheReplyTopic() async throws {
    let sender = RecordingSender()
    let deliverer = NtfyDeliverer(server: server, topic: alertTopic, sender: sender, button: AcknowledgmentButton(replyTopic: replyTopic))
    try await deliverer.deliver(notice)
    let request = try #require(sender.requests.first)
    let action = try #require(try actions(of: request)?.first)
    #expect(action["action"] as? String == "http")
    #expect(action["url"] as? String == "https://ntfy.example/" + replyTopic)
    #expect(action["body"] as? String == "ack hub-down")
    #expect(action["headers"] == nil)
  }

  @Test func aNoticeThatDoesNotRepeatCarriesNoButton() async throws {
    let sender = RecordingSender()
    let button = AcknowledgmentButton(replyTopic: replyTopic) { _ in false }
    try await NtfyDeliverer(server: server, topic: alertTopic, sender: sender, button: button).deliver(notice)
    let request = try #require(sender.requests.first)
    #expect(try actions(of: request) == nil)
  }

  @Test func theConfirmationGoesToTheAlertTopicWithNoButton() async throws {
    let sender = RecordingSender()
    try await NtfyDeliverer(server: server, topic: alertTopic, sender: sender, button: AcknowledgmentButton(replyTopic: replyTopic)).confirmAcknowledgment()
    let request = try #require(sender.requests.first)
    let data = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["topic"] as? String == alertTopic)
    #expect(body["actions"] == nil)
  }

  @Test func aTapIsAcknowledgedAndTheNextConnectionAsksFromIt() async {
    let source = ScriptedReplies([[reply("a1", "ack hub-down")], []])
    let service = RecordingAcknowledger()
    await listen(source, service)
    #expect(service.acknowledged == ["hub-down"])
    #expect(source.requestedAfter == [nil, "a1", "a1"])
  }

  @Test func onlyARecentAcknowledgmentMessageIsActedOn() async {
    let source = ScriptedReplies([[
      reply("a1", "ack hub-down", age: 601), reply("a2", "turn on everything"), reply("a3", "ack ../clients"),
      reply("a4", "ack .."), reply("a5", "ack ")
    ]])
    let service = RecordingAcknowledger()
    await listen(source, service)
    #expect(service.acknowledged == [])
  }

  @Test func aLineOfTheStreamThatIsNotAMessageIsIgnored() {
    #expect(Reply(line: Data(#"{"id":"x","time":1,"event":"keepalive"}"#.utf8)) == nil)
    #expect(Reply(line: Data(#"{"id":"x","time":1,"event":"message","message":"ack hub-down"}"#.utf8))?.message == "ack hub-down")
  }

  @Test func theReplyTopicMustDifferFromTheAlertTopic() {
    #expect(throws: DeliveryChannels.Problem.self) {
      try DeliveryChannels.configured(by: ["INSTEON_NTFY_TOPIC": alertTopic, "INSTEON_NTFY_REPLY_TOPIC": alertTopic])
    }
  }
}
