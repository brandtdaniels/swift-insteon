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
let channels: [DeliveryChannel]
do {
  channels = try DeliveryChannels.configured(by: environment)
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

let service = ServiceClient(baseURL: url, token: token)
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
