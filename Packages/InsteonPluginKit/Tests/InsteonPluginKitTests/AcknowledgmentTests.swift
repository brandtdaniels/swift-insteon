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

/// One connection: whether the server accepts it, the replies it hands over and whether it then drops.
private struct Connection {
  var opens = true, replies: [Reply] = [], drops = false
}

/// Plays one connection at a time, and cancels the listener when the connections are spent.
private final class ScriptedReplies: ReplyStreaming, @unchecked Sendable {
  private let lock = NSLock()
  private var scripts: [Connection]
  private var asked: [String?] = []
  private let readable: Bool

  init(_ scripts: [[Reply]], readable: Bool = true) {
    self.scripts = scripts.map { Connection(replies: $0) }
    self.readable = readable
  }

  init(connections: [Connection]) {
    scripts = connections
    readable = true
  }

  func isReadable() async throws -> Bool { readable }

  var requestedAfter: [String?] { lock.withLock { asked } }

  func replies(after id: String?, opened: @Sendable () async -> Void, receive: @Sendable (Reply) async -> Void) async throws {
    let script: Connection? = lock.withLock {
      asked.append(id)
      return scripts.isEmpty ? nil : scripts.removeFirst()
    }
    guard let script else { throw CancellationError() }
    if script.opens { await opened() }
    for reply in script.replies { await receive(reply) }
    if script.drops { throw DeliveryError.unreachable }
  }
}

private final class RecordingAcknowledger: Acknowledging, @unchecked Sendable {
  private let lock = NSLock()
  private var ids: [String] = []
  private var notices: [String?] = []
  private let usable: Bool
  var acknowledged: [String] { lock.withLock { ids } }
  var noticed: [String?] { lock.withLock { notices } }
  private var unanswered: Int
  init(usable: Bool = true, unanswered: Int = 0) { (self.usable, self.unanswered) = (usable, unanswered) }
  func isUsable() async throws -> Bool {
    let fails = lock.withLock {
      unanswered -= 1
      return unanswered >= 0
    }
    if fails { throw DeliveryError.unreachable }
    return usable
  }
  func acknowledge(ruleID: String, noticedAt: String?) async throws -> Bool {
    lock.withLock {
      ids.append(ruleID)
      notices.append(noticedAt)
    }
    return true
  }
}

private final class Recorder<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Value] = []
  var values: [Value] { lock.withLock { recorded } }
  func append(_ value: Value) { lock.withLock { recorded.append(value) } }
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
    #expect(action["body"] as? String == "ack hub-down 2027-01-15T08:00:00Z")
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
    try await NtfyDeliverer(server: server, topic: alertTopic, sender: sender, button: AcknowledgmentButton(replyTopic: replyTopic)).confirm(.acknowledged)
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

  @Test func aReplyTheServerHandsOverTwiceIsActedOnOnce() async {
    // ntfy can send a message taken just before a subscription twice: from its cache and as it arrives.
    let source = ScriptedReplies([[reply("a1", "ack hub-down"), reply("a1", "ack hub-down"), reply("a2", "ack modem-down")]])
    let service = RecordingAcknowledger()
    await listen(source, service)
    #expect(service.acknowledged == ["hub-down", "modem-down"])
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

  @Test func aTapNamesTheNoticeItsButtonCameWith() async {
    let source = ScriptedReplies([[reply("a1", "ack hub-down 2027-01-15T08:00:00Z"), reply("a2", "ack hub-down"), reply("a3", "ack hub-down soon")]])
    let service = RecordingAcknowledger()
    await listen(source, service)
    #expect(service.noticed == ["2027-01-15T08:00:00Z", nil])
  }

  @Test func theBackoffStartsOverOnceAConnectionIsAccepted() async {
    let source = ScriptedReplies(connections: [
      Connection(opens: false, drops: true), Connection(opens: false, drops: true), Connection(drops: true), Connection(drops: true)
    ])
    let clock = RecordingClock()
    let listener = AcknowledgmentListener(source: source, service: RecordingAcknowledger(), clock: clock, now: { start })
    await #expect(throws: CancellationError.self) { try await listener.run() }
    #expect(clock.sleeps == [.seconds(1), .seconds(2), .seconds(1), .seconds(1)])
  }

  @Test func aTapThatArrivesTooLateIsAnsweredAndNotActedOn() async {
    let answers = Recorder<AcknowledgmentAnswer>()
    let service = RecordingAcknowledger()
    let listener = AcknowledgmentListener(source: ScriptedReplies([[reply("a1", "ack hub-down", age: 601)]]), service: service, clock: RecordingClock(), now: { start }, answer: { answers.append($0) })
    await #expect(throws: CancellationError.self) { try await listener.run() }
    #expect(service.acknowledged == [])
    #expect(answers.values == [.tooLate])
  }

  @Test(arguments: [(true, true, []), (false, true, [AcknowledgmentAnswer.tokenRefused]), (true, false, [.replyTopicUnreadable]), (false, false, [.tokenRefused, .replyTopicUnreadable])])
  func theCheckAtStartupSaysWhatWouldStopAButtonFromWorking(token: Bool, topic: Bool, expected: [AcknowledgmentAnswer]) async throws {
    let answers = Recorder<AcknowledgmentAnswer>()
    let listener = AcknowledgmentListener(source: ScriptedReplies([], readable: topic), service: RecordingAcknowledger(usable: token), clock: RecordingClock(), answer: { answers.append($0) })
    try await listener.check()
    #expect(answers.values.count == expected.count && expected.allSatisfy(answers.values.contains))
  }

  @Test func severalLateTapsReplayedTogetherAreAnsweredOnce() async {
    let answers = Recorder<AcknowledgmentAnswer>()
    let reports = Recorder<AcknowledgmentReport>()
    let replies = [reply("a1", "ack hub-down", age: 601), reply("a2", "ack hub-down", age: 601), reply("a3", "ack hub-down", age: 601)]
    let listener = AcknowledgmentListener(source: ScriptedReplies([replies]), service: RecordingAcknowledger(), clock: RecordingClock(), now: { start }, report: { reports.append($0) }, answer: { answers.append($0) })
    await #expect(throws: CancellationError.self) { try await listener.run() }
    #expect(answers.values == [.tooLate])
    #expect(reports.values.filter { $0 == .stale(ruleID: "hub-down") }.count == 3)
  }

  @Test func aStartupCheckThatKeepsGettingNoAnswerSaysSoOnce() async throws {
    let reports = Recorder<AcknowledgmentReport>()
    let listener = AcknowledgmentListener(source: ScriptedReplies([]), service: RecordingAcknowledger(unanswered: 5), clock: RecordingClock(), report: { reports.append($0) })
    try await listener.check()
    #expect(reports.values == [.checkUnanswered(check: "token")])
  }

  @Test func aWarningThatCouldNotBeSentIsSentAgain() async throws {
    let answers = Recorder<AcknowledgmentAnswer>()
    let clock = RecordingClock()
    let listener = AcknowledgmentListener(source: ScriptedReplies([]), service: RecordingAcknowledger(usable: false), clock: clock, answer: {
      answers.append($0)
      if answers.values.count < 3 { throw DeliveryError.unreachable }
    })
    try await listener.check()
    #expect(answers.values == [.tokenRefused, .tokenRefused, .tokenRefused])
    #expect(clock.sleeps == [.seconds(1), .seconds(2)])
  }

  @Test(arguments: [(404, "unknownNotificationRule", true), (401, "unauthorized", false), (403, "forbidden", false)])
  func theTokenIsUsableWhenTheServiceGetsAsFarAsTheRule(status: Int, code: String, usable: Bool) throws {
    let response = ServiceClient.Response(status: status, body: Data("{\"code\":\"\(code)\"}".utf8))
    #expect(try ServiceAcknowledger.isUsable(answer: response) == usable)
  }

  @Test(arguments: [404, 500])
  func anAnswerThatSaysNothingOfTheTokenIsAskedAgain(status: Int) {
    let response = ServiceClient.Response(status: status, body: Data())
    #expect(throws: PluginError.self) { try ServiceAcknowledger.isUsable(answer: response) }
  }

  @Test(arguments: [(200, true), (401, false), (403, false)])
  func theReplyTopicIsReadableWhenNtfyAnswersAPoll(status: Int, readable: Bool) async throws {
    let sender = RecordingSender([status])
    let source = NtfyReplySource(server: server, topic: replyTopic, accessToken: "tk_example", sender: sender)
    #expect(try await source.isReadable() == readable)
    let request = try #require(sender.requests.first)
    #expect(request.url?.absoluteString == "https://ntfy.example/" + replyTopic + "/json?poll=1&since=1s")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tk_example")
  }

  @Test func theFirstConnectionAsksByHowLongItHasRunAndNotByThisComputersClock() {
    let source = NtfyReplySource(server: server, topic: replyTopic)
    #expect(source.url(after: nil, running: .milliseconds(2_500)).absoluteString == "https://ntfy.example/" + replyTopic + "/json?since=4s")
    #expect(source.url(after: "a1", running: .seconds(90)).absoluteString == "https://ntfy.example/" + replyTopic + "/json?since=a1")
  }

  @Test func theReplyTopicMustDifferFromTheAlertTopic() {
    #expect(throws: DeliveryChannels.Problem.self) {
      try DeliveryChannels.configured(by: ["INSTEON_NTFY_TOPIC": alertTopic, "INSTEON_NTFY_REPLY_TOPIC": alertTopic])
    }
  }
}
