#if os(macOS) || os(Linux)
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Where and how to send mail: a mail server you have an account on, such as your email provider's
/// SMTP submission server with an app password.
public struct MailSettings: Sendable, Equatable {
  /// The server, `smtps://host:465` (TLS from the start) or `smtp://host:587` (STARTTLS, which is required).
  public let server: URL
  /// The account's user name.
  public let username: String
  /// The account's password, usually an app password.
  public let password: String
  /// The sender's address.
  public let from: String
  /// The recipients' addresses.
  public let to: [String]

  /// Why settings can't be used. A description never carries the password.
  public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
    /// The server isn't an `smtps://` or `smtp://` address with a host.
    case server
    /// The user name or password is empty, or holds a control character.
    case account
    /// An address is empty, holds a space, a control character, `<`, `>`, `,` or `"`, or has no `@`.
    case address
    /// There is no recipient.
    case noRecipient

    public var description: String {
      switch self {
      case .server: "The mail server must be an smtps:// or smtp:// address."
      case .account: "The mail account's user name and password must be set, without control characters."
      case .address: "A mail address isn't a plain address such as name@example.org."
      case .noRecipient: "Name at least one recipient."
      }
    }
  }

  /// Creates settings, and refuses ones that could not be sent safely.
  public init(server: URL, username: String, password: String, from: String, to: [String]) throws(Problem) {
    guard ["smtps", "smtp"].contains(server.scheme), let host = server.host, !host.isEmpty else { throw .server }
    guard Self.isPlain(username, allowingSpaces: false), Self.isPlain(password, allowingSpaces: true) else { throw .account }
    guard !to.isEmpty else { throw .noRecipient }
    guard ([from] + to).allSatisfy(Self.isAddress) else { throw .address }
    self.server = server
    self.username = username
    self.password = password
    self.from = from
    self.to = to
  }

  private static func isPlain(_ text: String, allowingSpaces: Bool) -> Bool {
    !text.isEmpty && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || (!allowingSpaces && $0 == " ") }
  }

  static func isAddress(_ address: String) -> Bool {
    let forbidden = CharacterSet.controlCharacters.union(.whitespaces).union(CharacterSet(charactersIn: "<>,\"\\"))
    guard !address.unicodeScalars.contains(where: forbidden.contains) else { return false }
    let parts = address.split(separator: "@", omittingEmptySubsequences: false)
    return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty
  }
}

/// Runs a program with input, for a deliverer that a test gives a fake.
public protocol ProgramRunning: Sendable {
  /// Runs the program at `path` with `arguments`, writes `input` to its standard input, and returns its exit status.
  func run(_ path: String, arguments: [String], input: Data) async throws -> Int32
}

/// Runs a program as a child process. Its output is discarded, so nothing it prints reaches a log.
public struct ProcessRunner: ProgramRunning {
  /// Creates a runner.
  public init() {}

  public func run(_ path: String, arguments: [String], input: Data) async throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let stdin = Pipe()
    process.standardInput = stdin
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    return try await withCheckedThrowingContinuation { continuation in
      process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
      do {
        try process.run()
      } catch {
        process.terminationHandler = nil
        continuation.resume(throwing: DeliveryError.mailFailed(status: 127))
        return
      }
      // A program that exits before reading its input must not stop this one with SIGPIPE.
      signal(SIGPIPE, SIG_IGN)
      try? stdin.fileHandleForWriting.write(contentsOf: input)
      try? stdin.fileHandleForWriting.close()
    }
  }
}

/// Sends each notification as a plain text email through a mail server, with `curl`.
///
/// `curl` speaks SMTP with TLS on macOS and Linux alike, so the plugin needs no mail library. Its
/// settings, the password among them, go to `curl` on its standard input, never on its command line or
/// in a file, so another user can't read them from the process list. The message goes in a temporary
/// file readable only by the current user, removed after the send. TLS is
/// required: `smtp://` upgrades with STARTTLS or fails. The subject is the rule's name.
public struct EmailDeliverer: Deliverer, CustomStringConvertible, CustomDebugStringConvertible {
  private let settings: MailSettings
  private let curl: String
  private let runner: any ProgramRunning
  private let timeZone: TimeZone
  private let now: @Sendable () -> Date

  /// Creates a deliverer.
  /// - Parameters:
  ///   - settings: The mail server, account and addresses.
  ///   - curl: The `curl` program; `/usr/bin/curl` by default.
  ///   - runner: What runs it.
  ///   - timeZone: The time zone the message's time is shown in; the computer's own by default.
  ///   - now: The time a message's `Date` header carries.
  public init(settings: MailSettings, curl: String = "/usr/bin/curl", runner: any ProgramRunning = ProcessRunner(), timeZone: TimeZone = .current, now: @escaping @Sendable () -> Date = Date.init) {
    self.settings = settings
    self.curl = curl
    self.runner = runner
    self.timeZone = timeZone
    self.now = now
  }

  public var description: String { "EmailDeliverer" }
  public var debugDescription: String { description }

  /// The message for one payload, with CRLF line endings.
  func message(for payload: DeliveryPayload) -> String {
    let text = NotificationText(payload, timeZone: timeZone)
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.timeZone = TimeZone(identifier: "UTC")
    date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
    let headers = [
      "From: " + settings.from,
      "To: " + settings.to.joined(separator: ", "),
      "Subject: " + Self.encodedHeader(text.title),
      "Date: " + date.string(from: now()),
      "MIME-Version: 1.0",
      "Content-Type: text/plain; charset=utf-8",
      "Content-Transfer-Encoding: 8bit"
    ]
    // A body line that is a lone "." is safe: curl escapes the SMTP dot itself.
    return (headers + [""] + text.body.components(separatedBy: "\n")).joined(separator: "\r\n") + "\r\n"
  }

  /// A header value as ASCII: as it is when it is printable ASCII, otherwise as an RFC 2047 encoded word.
  static func encodedHeader(_ value: String) -> String {
    if value.unicodeScalars.allSatisfy({ (" "..."~").contains($0) }) { return value }
    return "=?UTF-8?B?" + Data(value.utf8).base64EncodedString() + "?="
  }

  /// `curl`'s settings, read from its standard input before the message.
  func configuration() -> String {
    var lines = [
      "url = " + Self.quoted(settings.server.absoluteString),
      "user = " + Self.quoted(settings.username + ":" + settings.password),
      "mail-from = " + Self.quoted(settings.from)
    ]
    lines += settings.to.map { "mail-rcpt = " + Self.quoted($0) }
    lines += ["ssl-reqd", "silent", "show-error", "max-time = 60"]
    return lines.joined(separator: "\n") + "\n"
  }

  /// A value in a `curl` configuration file, quoted, with `\` and `"` escaped.
  static func quoted(_ value: String) -> String {
    "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
  }

  public func deliver(_ payload: DeliveryPayload) async throws {
    // curl reads no .curlrc (-q, which counts only as the first argument), where a setting such as
    // `insecure` would turn off the certificate check. It reads its settings from standard input (-K -), so the password is never on a command line
    // or in a file. The message, which holds no secret, goes in a file readable only by this user.
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("insteon-mail-" + UUID().uuidString + ".eml")
    // Created new and 0600 in one step, so no other user can open it before it holds the message.
    let descriptor = open(file.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
    guard descriptor >= 0 else { throw DeliveryError.mailFailed(status: 73) }
    defer { try? FileManager.default.removeItem(at: file) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: Data(message(for: payload).utf8))
      try handle.close()
    } catch {
      throw DeliveryError.mailFailed(status: 74)
    }
    let input = configuration() + "upload-file = " + Self.quoted(file.path) + "\n"
    let status = try await runner.run(curl, arguments: ["-q", "-K", "-"], input: Data(input.utf8))
    guard status == 0 else { throw DeliveryError.mailFailed(status: status) }
  }
}
#endif
