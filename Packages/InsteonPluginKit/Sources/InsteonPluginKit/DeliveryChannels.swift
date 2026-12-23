#if os(macOS) || os(Linux)
import Foundation

/// One configured delivery channel: its name, which names its state file, and its deliverer.
public struct DeliveryChannel: Sendable {
  /// `ntfy` or `email`.
  public let name: String
  /// What delivers to it.
  public let deliverer: any Deliverer
}

/// Reads which delivery channels are configured from environment variables.
///
/// Each channel is on when its first variable is set, and every channel that is on gets every
/// notification. Nothing here is paid for or needs an account with this project:
///
/// - ntfy: `INSTEON_NTFY_TOPIC` (required), `INSTEON_NTFY_SERVER` (`https://ntfy.sh` by default),
///   `INSTEON_NTFY_TOKEN` (for a server or topic that needs one), `INSTEON_NTFY_PRIORITY` (1 through 5, 4 by default),
///   `INSTEON_NTFY_REPLY_TOPIC` (a second topic, which puts an Acknowledge button on a notice that repeats).
/// - email: `INSTEON_MAIL_SERVER` (`smtps://host:465` or `smtp://host:587`), `INSTEON_MAIL_USERNAME`,
///   `INSTEON_MAIL_PASSWORD`, `INSTEON_MAIL_FROM`, `INSTEON_MAIL_TO` (addresses separated by commas),
///   and `INSTEON_CURL` (`/usr/bin/curl` by default).
public enum DeliveryChannels {
  /// Why the configuration can't be used. A description names the variable and never its value.
  public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
    /// No channel is configured.
    case none
    /// The variable is missing or holds something the channel can't use.
    case invalid(variable: String, reason: String)

    public var description: String {
      switch self {
      case .none: "No delivery channel is configured. Set INSTEON_NTFY_TOPIC, INSTEON_MAIL_SERVER, or both."
      case let .invalid(variable, reason): variable + ": " + reason
      }
    }
  }

  /// The channels the environment configures, ntfy first.
  public static func configured(
    by environment: [String: String],
    sender: any HTTPSending = URLSessionSender(),
    runner: any ProgramRunning = ProcessRunner(),
    offersAcknowledgment: @escaping @Sendable (String) async -> Bool = { _ in true }
  ) throws(Problem) -> [DeliveryChannel] {
    var channels: [DeliveryChannel] = []
    if let topic = value("INSTEON_NTFY_TOPIC", environment) {
      guard NtfyDeliverer.isValidTopic(topic) else {
        throw .invalid(variable: "INSTEON_NTFY_TOPIC", reason: "use 1 through 64 letters, digits, - and _; make it long and random on a public server.")
      }
      let serverText = value("INSTEON_NTFY_SERVER", environment) ?? "https://ntfy.sh"
      guard let server = URL(string: serverText), server.scheme == "https", server.host != nil else {
        throw .invalid(variable: "INSTEON_NTFY_SERVER", reason: "must be an https address.")
      }
      var priority = 4
      if let text = value("INSTEON_NTFY_PRIORITY", environment) {
        guard let number = Int(text), NtfyDeliverer.priorities.contains(number) else {
          throw .invalid(variable: "INSTEON_NTFY_PRIORITY", reason: "must be 1 through 5.")
        }
        priority = number
      }
      let accessToken = value("INSTEON_NTFY_TOKEN", environment)
      if let accessToken, accessToken.unicodeScalars.contains(where: { CharacterSet.controlCharacters.union(.whitespaces).contains($0) }) {
        throw .invalid(variable: "INSTEON_NTFY_TOKEN", reason: "must hold no spaces or control characters.")
      }
      var button: AcknowledgmentButton?
      if let replyTopic = value("INSTEON_NTFY_REPLY_TOPIC", environment) {
        guard NtfyDeliverer.isValidTopic(replyTopic), replyTopic != topic else {
          throw .invalid(variable: "INSTEON_NTFY_REPLY_TOPIC", reason: "use a second long random name of letters, digits, - and _, not the alert topic.")
        }
        button = AcknowledgmentButton(replyTopic: replyTopic, offers: offersAcknowledgment)
      }
      let deliverer = NtfyDeliverer(server: server, topic: topic, accessToken: accessToken, priority: priority, sender: sender, button: button)
      channels.append(DeliveryChannel(name: "ntfy", deliverer: deliverer))
    }
    if let serverText = value("INSTEON_MAIL_SERVER", environment) {
      guard let server = URL(string: serverText) else { throw .invalid(variable: "INSTEON_MAIL_SERVER", reason: MailSettings.Problem.server.description) }
      let settings: MailSettings
      do {
        settings = try MailSettings(
          server: server,
          username: value("INSTEON_MAIL_USERNAME", environment) ?? "",
          password: environment["INSTEON_MAIL_PASSWORD"] ?? "",
          from: value("INSTEON_MAIL_FROM", environment) ?? "",
          to: (value("INSTEON_MAIL_TO", environment) ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        )
      } catch {
        let variable = switch error {
        case .server: "INSTEON_MAIL_SERVER"
        case .account: "INSTEON_MAIL_USERNAME and INSTEON_MAIL_PASSWORD"
        case .address: "INSTEON_MAIL_FROM and INSTEON_MAIL_TO"
        case .noRecipient: "INSTEON_MAIL_TO"
        }
        throw .invalid(variable: variable, reason: error.description)
      }
      let curl = value("INSTEON_CURL", environment) ?? "/usr/bin/curl"
      guard curl.hasPrefix("/") else { throw .invalid(variable: "INSTEON_CURL", reason: "must be an absolute path.") }
      channels.append(DeliveryChannel(name: "email", deliverer: EmailDeliverer(settings: settings, curl: curl, runner: runner)))
    }
    guard !channels.isEmpty else { throw .none }
    return channels
  }

  private static func value(_ name: String, _ environment: [String: String]) -> String? {
    guard let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    return value
  }
}
#endif
