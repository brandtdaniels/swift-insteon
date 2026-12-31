import Foundation
import InsteonPluginKit

/// The notifier: follows the service's events and delivers each notification to every configured channel.
let help = """
Usage: insteon-notifier --state-directory PATH [--service URL] [--include-detail]

Follows GET /api/v1/events and delivers each `notification` event once to every configured
channel: a push through ntfy, an email, or both. Each channel keeps its own place in the
stream, so a channel that is down catches up when it is back and the others don't wait for it.

--state-directory PATH  Where each channel's state file is kept (ntfy.json, email.json).
--service URL           The service's address (default: http://127.0.0.1:8080).
--include-detail        Add the device and the event to each message. Off by default, so a
                        message carries only the rule's name and the time.

Configuration is read from the environment; keep it in a protected environment file:

INSTEON_PLUGIN_TOKEN    A read client's token.

ntfy (on when INSTEON_NTFY_TOPIC is set):
INSTEON_NTFY_TOPIC      The topic your phone's ntfy app subscribes to. On a public server the
                        name is the only protection: make it long and random.
INSTEON_NTFY_SERVER     https://ntfy.sh by default, or a server you host.
INSTEON_NTFY_TOKEN      An access token, for a server or topic that needs one.
INSTEON_NTFY_PRIORITY   1 through 5 (default 4, high).
INSTEON_NTFY_REPLY_TOPIC
                        A second long random topic. A notice that repeats then carries an Acknowledge
                        button, which publishes there. Needs INSTEON_ACK_TOKEN. Whoever knows the alert
                        topic can read this one from the button and stop an outage's reminders. The button also
                        carries the rule's identifier through ntfy, with or without --include-detail.
INSTEON_ACK_TOKEN       A control client's token, used only to acknowledge.

email (on when INSTEON_MAIL_SERVER is set; sent with curl):
INSTEON_MAIL_SERVER     smtps://host:465, or smtp://host:587 (STARTTLS is required).
INSTEON_MAIL_USERNAME   The account's user name.
INSTEON_MAIL_PASSWORD   Its password, usually an app password.
INSTEON_MAIL_FROM       The sender's address.
INSTEON_MAIL_TO         The recipients, separated by commas.
INSTEON_CURL            The curl program (default: /usr/bin/curl).

Progress goes to standard error and never includes a token, a password, the topic or an address.
"""

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(2)
}

struct Options {
  var service = "http://127.0.0.1:8080", stateDirectory: String?, includesDetail = false

  init(_ words: [String]) {
    var arguments = words.makeIterator()
    while let argument = arguments.next() {
      switch argument {
      case "--help": print(help); exit(0)
      case "--include-detail": includesDetail = true
      case "--state-directory", "--service":
        guard let value = arguments.next() else { fail("\(argument) needs a value.\n\n" + help) }
        if argument == "--service" { service = value } else { stateDirectory = value }
      default: fail(help)
      }
    }
  }
}

let options = Options(Array(CommandLine.arguments.dropFirst()))
guard let stateDirectory = options.stateDirectory else { fail(help) }
guard let url = URL(string: options.service), url.scheme == "http" || url.scheme == "https", url.host != nil else { fail("--service must be an http or https address.") }
let environment = ProcessInfo.processInfo.environment
guard let token = environment["INSTEON_PLUGIN_TOKEN"], !token.isEmpty else {
  fail("Set INSTEON_PLUGIN_TOKEN to a read client's token.")
}
let service = ServiceClient(baseURL: url, token: token)
let replyTopic = environment["INSTEON_NTFY_REPLY_TOPIC"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
let ackToken = environment["INSTEON_ACK_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
let ntfyToken = environment["INSTEON_NTFY_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
guard replyTopic.isEmpty == ackToken.isEmpty else { fail("Set INSTEON_NTFY_REPLY_TOPIC and INSTEON_ACK_TOKEN together, or neither.") }
let channels: [DeliveryChannel]
do {
  channels = try DeliveryChannels.configured(by: environment, offersAcknowledgment: { await ServiceAcknowledger.repeats(ruleID: $0, asking: service) })
} catch {
  fail(error.description)
}

@Sendable func note(_ channel: String, _ report: NotifierReport) {
  let text: String
  switch report {
  case .connected: text = "following the service's events"
  case let .delivered(id): text = "delivered \(id)"
  case let .deliveryFailed(id, attempt, reason): text = "delivery of \(id) failed (attempt \(attempt)): \(reason) Retrying."
  case let .undeliverable(id, reason): text = "\(id) can't be delivered: \(reason) Skipped it; check the settings."
  case .disconnected: text = "disconnected; reconnecting"
  case let .gap(rules): text = "notifications may have been missed and can't be replayed" + (rules.map { " (the service holds \($0) rules)" } ?? "")
  }
  FileHandle.standardError.write(Data((channel + ": " + text + "\n").utf8))
}

if !replyTopic.isEmpty, !channels.contains(where: { $0.name == "ntfy" }) { fail("INSTEON_NTFY_REPLY_TOPIC needs INSTEON_NTFY_TOPIC.") }
var listener: AcknowledgmentListener?
if !replyTopic.isEmpty {
  let server = URL(string: environment["INSTEON_NTFY_SERVER"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? URL(string: "https://ntfy.sh")!
  let confirmer = channels.lazy.compactMap { $0.deliverer as? NtfyDeliverer }.first
  listener = AcknowledgmentListener(
    source: NtfyReplySource(server: server, topic: replyTopic, accessToken: ntfyToken.isEmpty ? nil : ntfyToken),
    service: ServiceAcknowledger(service: ServiceClient(baseURL: url, token: ackToken)),
    report: { report in
      let text = switch report {
      case let .acknowledged(id): "acknowledged \(id)"
      case let .nothingToAcknowledge(id): "nothing to acknowledge for \(id)"
      case let .failed(id, reason): "could not acknowledge \(id): \(reason)"
      case let .stale(id): "ignored an old tap for \(id); check this computer's clock if the tap was just now"
      case .tokenRefused: "the service refuses INSTEON_ACK_TOKEN, so the Acknowledge button won't work"
      case .replyTopicUnreadable: "the reply topic can't be read, so the Acknowledge button won't work"
      case let .checkUnanswered(check): "can't yet tell whether the \(check) works for the Acknowledge button; still asking"
      case let .disconnected(reason): "disconnected: \(reason) Reconnecting."
      }
      FileHandle.standardError.write(Data(("acknowledgments: " + text + "\n").utf8))
    },
    answer: { answer in
      do {
        try await confirmer?.confirm(answer)
      } catch {
        FileHandle.standardError.write(Data("acknowledgments: the answer push failed\n".utf8))
        throw error
      }
    }
  )
}
let directory = URL(fileURLWithPath: stateDirectory, isDirectory: true)
let status: Int32 = await withTaskGroup(of: Int32.self) { group in
  for channel in channels {
    let notifier = Notifier(
      source: ServiceEventSource(service: service),
      deliverer: channel.deliverer,
      state: FileNotifierState(url: directory.appendingPathComponent(channel.name + ".json")),
      includesDetail: options.includesDetail,
      report: { note(channel.name, $0) }
    )
    group.addTask {
      do {
        try await notifier.run()
        return 0
      } catch is CancellationError {
        return 0
      } catch {
        FileHandle.standardError.write(Data((channel.name + ": the notifier stopped: \(error)\n").utf8))
        return 1
      }
    }
  }
  if let listener {
    group.addTask {
      async let checked: Void? = try? listener.check()
      try? await listener.run()
      _ = await checked
      return 0
    }
  }
  group.addTask {
    await TerminationSignal.received()
    return 0
  }
  let first = await group.next() ?? 1
  group.cancelAll()
  while await group.next() != nil {}
  return first
}
exit(status)
