import Foundation
import InsteonPluginKit

/// A dead man's switch: pings an outside check-in monitor while the service is up and connected to its modem.
let help = """
Usage: insteon-health-ping [--service URL] [--interval SECONDS]

Reads GET /api/v1/health once a check, and pings an outside check-in monitor when the service is
ready and connected to its Hub or modem. When the service stops, the computer loses power or its
network, or the Hub stays away, the pings stop and the monitor alerts you. Any monitor that
alerts when a check-in URL goes quiet works, such as a free Healthchecks project or a
self-hosted Uptime Kuma push monitor. Set the monitor's period to the interval and give it
some grace.

--service URL        The service's address (default: http://127.0.0.1:8080).
--interval SECONDS   The time between checks, 60 through 86400 (default: 300).

The token is read from the INSTEON_PLUGIN_TOKEN environment variable. A read client is enough.
The monitor's check-in address is read from INSTEON_HEALTH_PING_URL and must be https. Treat it
as a secret: anyone who has it can ping in your place. Progress goes to standard error and never
includes the token or the address.
"""

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(2)
}

struct Options {
  var service = "http://127.0.0.1:8080", interval = 300

  init(_ words: [String]) {
    var arguments = words.makeIterator()
    while let argument = arguments.next() {
      switch argument {
      case "--help": print(help); exit(0)
      case "--service", "--interval":
        guard let value = arguments.next() else { fail("\(argument) needs a value.\n\n" + help) }
        if argument == "--service" {
          service = value
        } else {
          guard let seconds = Int(value), (60...86_400).contains(seconds) else { fail("--interval must be a whole number of seconds, 60 through 86400.") }
          interval = seconds
        }
      default: fail(help)
      }
    }
  }
}

let options = Options(Array(CommandLine.arguments.dropFirst()))
guard let url = URL(string: options.service), url.scheme == "http" || url.scheme == "https", url.host != nil else { fail("--service must be an http or https address.") }
let environment = ProcessInfo.processInfo.environment
guard let token = environment["INSTEON_PLUGIN_TOKEN"], !token.isEmpty else {
  fail("Set INSTEON_PLUGIN_TOKEN to a read client's token.")
}
guard let pingText = environment["INSTEON_HEALTH_PING_URL"], let pingURL = URL(string: pingText), pingURL.scheme == "https", pingURL.host != nil else {
  fail("Set INSTEON_HEALTH_PING_URL to the monitor's https check-in address.")
}

func note(_ report: HealthPingReport) {
  let text: String
  switch report {
  case .pinged: text = "the service is ready; pinged the monitor"
  case let .pingFailed(error): text = "the service is ready, but the ping failed: \(error) The next check tries again."
  case let .withheld(status, cause): text = "the service is \(status)" + (cause.map { " (\($0))" } ?? "") + "; no ping sent"
  case let .pollStale(age): text = "the Hub hasn't answered a poll for \(age) seconds; no ping sent"
  case let .serviceUnavailable(error): text = "\(error) No ping sent."
  }
  FileHandle.standardError.write(Data((text + "\n").utf8))
}

let healthPing = HealthPing(
  source: ServiceHealthSource(service: ServiceClient(baseURL: url, token: token)),
  pinger: HTTPPinger(url: pingURL),
  interval: .seconds(options.interval),
  report: note
)
let status: Int32 = await withTaskGroup(of: Int32.self) { group in
  group.addTask {
    do {
      try await healthPing.run()
      return 0
    } catch is CancellationError {
      return 0
    } catch {
      FileHandle.standardError.write(Data("The health ping stopped: \(error)\n".utf8))
      return 1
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
