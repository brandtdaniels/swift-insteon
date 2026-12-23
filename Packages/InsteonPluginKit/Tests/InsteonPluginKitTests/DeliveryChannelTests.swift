import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import InsteonPluginKit

/// Records each request and answers with a scripted status, or fails as unreachable.
final class RecordingSender: HTTPSending, @unchecked Sendable {
  private let lock = NSLock()
  private var statuses: [Int?]
  private var recorded: [URLRequest] = []

  init(_ statuses: [Int?] = [200]) { self.statuses = statuses }

  var requests: [URLRequest] { lock.withLock { recorded } }

  func send(_ request: URLRequest) async throws -> Int {
    let status: Int? = lock.withLock {
      recorded.append(request)
      return statuses.isEmpty ? 200 : statuses.removeFirst()
    }
    guard let status else { throw DeliveryError.unreachable }
    return status
  }
}

#if os(macOS) || os(Linux)
/// Records each run and the input it was given, and what the message file held while it ran.
final class RecordingRunner: ProgramRunning, @unchecked Sendable {
  struct Run { let path: String; let arguments: [String]; let input: String; let message: String? }
  private let lock = NSLock()
  private var recorded: [Run] = []
  private let status: Int32

  init(status: Int32 = 0) { self.status = status }

  var runs: [Run] { lock.withLock { recorded } }

  func run(_ path: String, arguments: [String], input: Data) async throws -> Int32 {
    let text = String(decoding: input, as: UTF8.self)
    let file = text.split(separator: "\n").first { $0.hasPrefix("upload-file = ") }.map { String($0.dropFirst("upload-file = \"".count).dropLast()) }
    let message = file.flatMap { FileManager.default.contents(atPath: $0) }.map { String(decoding: $0, as: UTF8.self) }
    lock.withLock { recorded.append(Run(path: path, arguments: arguments, input: text, message: message)) }
    return status
  }
}

/// Records the permissions of the message file while the program runs.
final class PermissionRecordingRunner: ProgramRunning, @unchecked Sendable {
  private let lock = NSLock()
  private var seen: [Int] = []
  var permissions: [Int] { lock.withLock { seen } }

  func run(_ path: String, arguments: [String], input: Data) async throws -> Int32 {
    let text = String(decoding: input, as: UTF8.self)
    if let line = text.split(separator: "\n").first(where: { $0.hasPrefix("upload-file = ") }) {
      let file = String(line.dropFirst("upload-file = \"".count).dropLast())
      let mode = (try? FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int) ?? -1
      lock.withLock { seen.append(mode) }
    }
    return 0
  }
}
#endif

private let payload = DeliveryPayload(ruleName: "Basement leak", firedAt: "2027-01-15T08:00:00Z")
private let detailed = DeliveryPayload(ruleName: "Basement leak", firedAt: "2027-01-15T08:00:00Z", address: "1A.2B.3C", event: "wet")
private let pacific = TimeZone(secondsFromGMT: -8 * 3600)!
private let topic = "k3v9-q2m7-x8r4-w1t6-insteon"

private func json(_ request: URLRequest) throws -> [String: Any] {
  let body = try #require(request.httpBody)
  return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
}

@Suite(.timeLimit(.minutes(1)))
struct NotificationTextTests {
  @Test func aMessageCarriesTheRulesNameAndTheTimeAndNothingElseByDefault() {
    let text = NotificationText(payload, timeZone: pacific)
    #expect(text.title == "Basement leak")
    #expect(text.body == "Fired at 2027-01-15 00:00:00 -08:00.")
  }

  @Test func detailIsAddedOnlyWhenThePayloadCarriesIt() {
    #expect(NotificationText(detailed, timeZone: pacific).body == "Fired at 2027-01-15 00:00:00 -08:00.\nDevice: 1A.2B.3C\nEvent: wet")
  }

  @Test func aReminderSaysWhichOneItIsAndHowToStopIt() {
    let text = NotificationText(DeliveryPayload(ruleName: "Hub down", firedAt: "2027-01-15T08:30:00Z", reminder: 2, ruleID: "hub-down"), timeZone: pacific)
    #expect(text.title == "Hub down")
    #expect(text.body == "Fired at 2027-01-15 00:30:00 -08:00.\nReminder 2: still going on. Acknowledge it to stop the reminders (POST /api/v1/notification-rules/hub-down/acknowledgment).")
  }

  @Test func theTimeIsShownInTheReadersTimeZoneWithItsOffset() {
    #expect(NotificationText(payload, timeZone: TimeZone(secondsFromGMT: 0)!).body == "Fired at 2027-01-15 08:00:00 +00:00.")
    #expect(NotificationText(payload, timeZone: TimeZone(secondsFromGMT: 19800)!).body == "Fired at 2027-01-15 13:30:00 +05:30.")
  }

  @Test func textThatIsNotATimeIsKeptAsItIs() {
    #expect(NotificationText(DeliveryPayload(ruleName: "Leak", firedAt: "soon"), timeZone: pacific).body == "Fired at soon.")
  }

  @Test func aControlCharacterInAFieldCannotStartAnotherLine() {
    let text = NotificationText(DeliveryPayload(ruleName: "Leak\r\nBcc: someone@example.org", firedAt: "now"))
    #expect(!text.title.contains("\n") && !text.title.contains("\r"))
  }
}

@Suite(.timeLimit(.minutes(1)))
struct NtfyDelivererTests {
  @Test func aNotificationIsOneJSONPublishToTheServersRoot() async throws {
    let sender = RecordingSender()
    try await NtfyDeliverer(server: URL(string: "https://ntfy.example")!, topic: topic, timeZone: pacific, sender: sender).deliver(payload)
    let request = try #require(sender.requests.first)
    #expect(sender.requests.count == 1)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.absoluteString == "https://ntfy.example")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    let body = try json(request)
    #expect(body["topic"] as? String == topic)
    #expect(body["title"] as? String == "Basement leak")
    #expect(body["message"] as? String == "Fired at 2027-01-15 00:00:00 -08:00.")
    #expect(body["priority"] as? Int == 4)
  }

  @Test func anAccessTokenIsSentAsBearerAndThePriorityIsHeldToNtfysRange() async throws {
    let sender = RecordingSender()
    try await NtfyDeliverer(server: URL(string: "https://ntfy.example")!, topic: topic, accessToken: "tk_example", priority: 9, sender: sender).deliver(payload)
    let request = try #require(sender.requests.first)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tk_example")
    #expect(try json(request)["priority"] as? Int == 5)
  }

  @Test func aRefusedOrUnansweredPublishThrowsSoTheNotifierRetriesIt() async throws {
    let deliverer = NtfyDeliverer(server: URL(string: "https://ntfy.example")!, topic: topic, sender: RecordingSender([429, nil]))
    await #expect(throws: DeliveryError.rejected(status: 429)) { try await deliverer.deliver(payload) }
    await #expect(throws: DeliveryError.unreachable) { try await deliverer.deliver(payload) }
  }

  @Test func theTopicAndTokenAppearInNoDescription() {
    let deliverer = NtfyDeliverer(server: URL(string: "https://ntfy.example")!, topic: topic, accessToken: "tk_example")
    for text in [String(describing: deliverer), String(reflecting: deliverer), DeliveryError.rejected(status: 403).description] {
      #expect(!text.contains(topic) && !text.contains("tk_example"))
    }
  }

  @Test func aTopicIsLettersDigitsDashesAndUnderscoresUpTo64() {
    #expect(NtfyDeliverer.isValidTopic(topic))
    #expect(!NtfyDeliverer.isValidTopic(""))
    #expect(!NtfyDeliverer.isValidTopic("has space"))
    #expect(!NtfyDeliverer.isValidTopic("a/b"))
    #expect(!NtfyDeliverer.isValidTopic(String(repeating: "a", count: 65)))
  }
}

#if os(macOS) || os(Linux)
@Suite(.timeLimit(.minutes(1)))
struct EmailDelivererTests {
  private func settings(password: String = "app pass \"word\\") throws -> MailSettings {
    try MailSettings(server: URL(string: "smtps://mail.example:465")!, username: "me@example.org", password: password, from: "insteon@example.org", to: ["me@example.org", "you@example.org"])
  }

  private let fixed: @Sendable () -> Date = { Date(timeIntervalSince1970: 1_800_000_000) }

  @Test func theMessageIsPlainTextWithTheRulesNameAsItsSubject() throws {
    let message = EmailDeliverer(settings: try settings(), timeZone: pacific, now: fixed).message(for: payload)
    #expect(message == [
      "From: insteon@example.org",
      "To: me@example.org, you@example.org",
      "Subject: Basement leak",
      "Date: Fri, 15 Jan 2027 08:00:00 +0000",
      "MIME-Version: 1.0",
      "Content-Type: text/plain; charset=utf-8",
      "Content-Transfer-Encoding: 8bit",
      "",
      "Fired at 2027-01-15 00:00:00 -08:00.",
      ""
    ].joined(separator: "\r\n"))
  }

  @Test func aSubjectOutsideASCIIIsAnEncodedWord() {
    #expect(EmailDeliverer.encodedHeader("Fuite au sous-sol") == "Fuite au sous-sol")
    #expect(EmailDeliverer.encodedHeader("Caf\u{E9}") == "=?UTF-8?B?" + Data("Caf\u{E9}".utf8).base64EncodedString() + "?=")
  }

  @Test func curlGetsItsSettingsOnStandardInputWithTLSRequiredAndTheMessageInAFile() async throws {
    let runner = RecordingRunner()
    try await EmailDeliverer(settings: try settings(), curl: "/opt/bin/curl", runner: runner, now: fixed).deliver(payload)
    let run = try #require(runner.runs.first)
    #expect(run.path == "/opt/bin/curl")
    // The password is on no command line.
    #expect(run.arguments == ["-q", "-K", "-"])
    let lines = run.input.split(separator: "\n").map(String.init)
    #expect(lines.prefix(5) == [
      #"url = "smtps://mail.example:465""#,
      #"user = "me@example.org:app pass \"word\\""#,
      #"mail-from = "insteon@example.org""#,
      #"mail-rcpt = "me@example.org""#,
      #"mail-rcpt = "you@example.org""#
    ])
    #expect(lines.contains("ssl-reqd"))
    #expect(run.message?.contains("Subject: Basement leak") == true)
    #expect(run.message?.contains("app pass") == false)
  }

  @Test func theMessageFileIsReadableOnlyByTheCurrentUserWhileCurlRuns() async throws {
    let runner = PermissionRecordingRunner()
    try await EmailDeliverer(settings: try settings(), runner: runner).deliver(payload)
    #expect(runner.permissions == [0o600])
  }

  @Test func theMessageFileIsRemovedAfterTheSend() async throws {
    let runner = RecordingRunner()
    try await EmailDeliverer(settings: try settings(), runner: runner).deliver(payload)
    let input = try #require(runner.runs.first?.input)
    let line = try #require(input.split(separator: "\n").first { $0.hasPrefix("upload-file = ") })
    let path = String(line.dropFirst("upload-file = \"".count).dropLast())
    #expect(!FileManager.default.fileExists(atPath: path))
  }

  @Test func aFailedSendThrowsSoTheNotifierRetriesIt() async throws {
    let deliverer = EmailDeliverer(settings: try settings(), runner: RecordingRunner(status: 67))
    await #expect(throws: DeliveryError.mailFailed(status: 67)) { try await deliverer.deliver(payload) }
  }

  @Test func settingsThatCouldNotBeSentSafelyAreRefused() throws {
    let server = URL(string: "smtps://mail.example")!
    #expect(throws: MailSettings.Problem.server) { try MailSettings(server: URL(string: "https://mail.example")!, username: "u", password: "p", from: "a@b.c", to: ["a@b.c"]) }
    #expect(throws: MailSettings.Problem.account) { try MailSettings(server: server, username: "u", password: "line\nbreak", from: "a@b.c", to: ["a@b.c"]) }
    #expect(throws: MailSettings.Problem.account) { try MailSettings(server: server, username: "", password: "p", from: "a@b.c", to: ["a@b.c"]) }
    #expect(throws: MailSettings.Problem.noRecipient) { try MailSettings(server: server, username: "u", password: "p", from: "a@b.c", to: []) }
    for address in ["no-at", "a@b.c\r\nBcc: x@y.z", "<a@b.c>", "a@b.c, d@e.f", "@b.c"] {
      #expect(throws: MailSettings.Problem.address) { try MailSettings(server: server, username: "u", password: "p", from: "a@b.c", to: [address]) }
    }
  }

  @Test func neitherTheDelivererNorAProblemNamesThePassword() throws {
    let deliverer = EmailDeliverer(settings: try settings(password: "hunter2-secret"))
    #expect(!String(describing: deliverer).contains("hunter2"))
    #expect(!String(reflecting: deliverer).contains("hunter2"))
  }
}

@Suite(.timeLimit(.minutes(1)))
struct DeliveryChannelsTests {
  private let mail = [
    "INSTEON_MAIL_SERVER": "smtp://mail.example:587",
    "INSTEON_MAIL_USERNAME": "me@example.org",
    "INSTEON_MAIL_PASSWORD": "app-password",
    "INSTEON_MAIL_FROM": "insteon@example.org",
    "INSTEON_MAIL_TO": "me@example.org, you@example.org"
  ]

  @Test func noChannelIsAProblemThatSaysWhatToSet() {
    #expect(throws: DeliveryChannels.Problem.none) { try DeliveryChannels.configured(by: [:]) }
    #expect(DeliveryChannels.Problem.none.description.contains("INSTEON_NTFY_TOPIC"))
  }

  @Test func aTrailingCarriageReturnFromAnEnvironmentFileIsTrimmed() async throws {
    let sender = RecordingSender()
    let channels = try DeliveryChannels.configured(by: ["INSTEON_NTFY_TOPIC": topic + "\r", "INSTEON_NTFY_TOKEN": "tk_example\r"], sender: sender)
    try await channels[0].deliverer.deliver(payload)
    #expect(sender.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer tk_example")
  }

  @Test func ntfyAloneUsesThePublicServerByDefault() async throws {
    let sender = RecordingSender()
    let channels = try DeliveryChannels.configured(by: ["INSTEON_NTFY_TOPIC": topic], sender: sender)
    #expect(channels.map(\.name) == ["ntfy"])
    try await channels[0].deliverer.deliver(payload)
    #expect(sender.requests.first?.url?.absoluteString == "https://ntfy.sh")
  }

  @Test func bothChannelsAreOnWhenBothAreConfiguredAndEachGetsTheNotification() async throws {
    let sender = RecordingSender()
    let runner = RecordingRunner()
    var environment = mail
    environment["INSTEON_NTFY_TOPIC"] = topic
    environment["INSTEON_NTFY_SERVER"] = "https://ntfy.example"
    environment["INSTEON_NTFY_PRIORITY"] = "5"
    let channels = try DeliveryChannels.configured(by: environment, sender: sender, runner: runner)
    #expect(channels.map(\.name) == ["ntfy", "email"])
    for channel in channels { try await channel.deliverer.deliver(payload) }
    #expect(sender.requests.count == 1)
    #expect(try json(try #require(sender.requests.first))["priority"] as? Int == 5)
    #expect(runner.runs.count == 1)
    #expect(runner.runs.first?.path == "/usr/bin/curl")
    #expect(runner.runs.first?.input.contains(#"mail-rcpt = "you@example.org""#) == true)
  }

  @Test func aValueTheChannelCannotUseNamesTheVariableAndNeverTheValue() {
    let cases: [([String: String], String)] = [
      (["INSTEON_NTFY_TOPIC": "bad topic"], "INSTEON_NTFY_TOPIC"),
      (["INSTEON_NTFY_TOPIC": topic, "INSTEON_NTFY_SERVER": "http://ntfy.example"], "INSTEON_NTFY_SERVER"),
      (["INSTEON_NTFY_TOPIC": topic, "INSTEON_NTFY_PRIORITY": "7"], "INSTEON_NTFY_PRIORITY"),
      (mail.merging(["INSTEON_MAIL_PASSWORD": ""]) { $1 }, "INSTEON_MAIL_USERNAME and INSTEON_MAIL_PASSWORD"),
      (mail.merging(["INSTEON_MAIL_TO": ""]) { $1 }, "INSTEON_MAIL_TO"),
      (mail.merging(["INSTEON_CURL": "curl"]) { $1 }, "INSTEON_CURL"),
      (["INSTEON_NTFY_TOPIC": topic, "INSTEON_NTFY_TOKEN": "tk with space"], "INSTEON_NTFY_TOKEN")
    ]
    for (environment, variable) in cases {
      do {
        _ = try DeliveryChannels.configured(by: environment)
        Issue.record("expected \(variable) to be refused")
      } catch {
        guard case let .invalid(named, _) = error else { Issue.record("expected invalid, got \(error)"); continue }
        #expect(named == variable)
        #expect(!error.description.contains("app-password") && !error.description.contains(topic))
      }
    }
  }
}

@Suite(.timeLimit(.minutes(1)))
struct ProcessRunnerTests {
  @Test func aProgramReadsItsInputOnStandardInputAndItsExitStatusIsReturned() async throws {
    let runner = ProcessRunner()
    #expect(try await runner.run("/bin/sh", arguments: ["-c", #"read line; [ "$line" = hello ]"#], input: Data("hello\n".utf8)) == 0)
    #expect(try await runner.run("/bin/sh", arguments: ["-c", "exit 3"], input: Data()) == 3)
  }

  @Test func aProgramThatCannotBeStartedIsAFailedSend() async throws {
    await #expect(throws: DeliveryError.mailFailed(status: 127)) { try await ProcessRunner().run("/nonexistent/curl", arguments: [], input: Data()) }
  }
}
#endif

@Suite(.timeLimit(.minutes(1)))
struct PermanentFailureTests {
  @Test func refusalsRetryingCannotFixArePermanentAndOthersAreNot() {
    for error in [DeliveryError.rejected(status: 400), .rejected(status: 401), .rejected(status: 403), .rejected(status: 413), .mailFailed(status: 67), .mailFailed(status: 127)] {
      #expect(error.isPermanent, "\(error)")
    }
    for error in [DeliveryError.rejected(status: 301), .rejected(status: 302), .rejected(status: 307), .rejected(status: 308), .rejected(status: 408), .rejected(status: 429), .rejected(status: 500), .rejected(status: 503), .unreachable, .mailFailed(status: 7), .mailFailed(status: 28), .mailFailed(status: 55)] {
      #expect(!error.isPermanent, "\(error)")
    }
  }

  @Test func aPermanentRefusalIsSkippedSoLaterNotificationsStillGoOut() async throws {
    let source = ScriptedSource([.init(items: [
      .notification(NotificationEvent(id: "r-1", ruleID: "a", ruleName: "Too long", address: nil, firedAt: "t", event: nil)),
      .notification(NotificationEvent(id: "r-2", ruleID: "b", ruleName: "Leak", address: nil, firedAt: "t", event: nil))
    ])])
    let sender = RecordingSender([413, 200])
    let state = RecordingState()
    let clock = RecordingClock()
    let reports = Reports()
    let notifier = Notifier(source: source, deliverer: NtfyDeliverer(server: URL(string: "https://ntfy.example")!, topic: "t-opic", sender: sender), state: state, clock: clock, report: reports.add)
    _ = try? await notifier.run()
    #expect(reports.all.prefix(2) == [.undeliverable(id: "r-1", reason: "The channel answered 413."), .delivered(id: "r-2")])
    #expect(state.records == ["r-1", "r-2"])
    #expect(clock.sleeps.isEmpty)
  }
}

@Suite(.timeLimit(.minutes(1)))
struct ReminderDeliveryTests {
  @Test func aReminderReachesTheDelivererWithItsNumberAndRuleAndAFirstNoticeWithNeither() async throws {
    let source = ScriptedSource([.init(items: [
      .notification(NotificationEvent(id: "r-1", ruleID: "hub-down", ruleName: "Hub down", address: nil, firedAt: "t1", event: nil)),
      .notification(NotificationEvent(id: "r-2", ruleID: "hub-down", ruleName: "Hub down", address: nil, firedAt: "t2", event: nil, reminder: 1))
    ])])
    let deliverer = ScriptedDeliverer()
    _ = try? await Notifier(source: source, deliverer: deliverer, state: RecordingState(), clock: RecordingClock(), includesDetail: true).run()
    #expect(deliverer.delivered == [
      DeliveryPayload(ruleName: "Hub down", firedAt: "t1", acknowledgmentRuleID: "hub-down"),
      DeliveryPayload(ruleName: "Hub down", firedAt: "t2", reminder: 1, ruleID: "hub-down", acknowledgmentRuleID: "hub-down")
    ])
  }

  @Test func withoutDetailAReminderCarriesItsNumberButNotTheRulesIdentifier() async throws {
    let source = ScriptedSource([.init(items: [
      .notification(NotificationEvent(id: "r-2", ruleID: "hub-down", ruleName: "Hub down", address: nil, firedAt: "t2", event: nil, reminder: 1))
    ])])
    let deliverer = ScriptedDeliverer()
    _ = try? await Notifier(source: source, deliverer: deliverer, state: RecordingState(), clock: RecordingClock()).run()
    #expect(deliverer.delivered == [DeliveryPayload(ruleName: "Hub down", firedAt: "t2", reminder: 1, acknowledgmentRuleID: "hub-down")])
    #expect(NotificationText(deliverer.delivered[0]).body == "Fired at t2.\nReminder 1: still going on. Acknowledge it to stop the reminders.")
  }
}
