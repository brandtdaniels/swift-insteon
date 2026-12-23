import Crypto
import Foundation

/// The HTTP authentication role, independent of device operations and routing.
public protocol HTTPAuthenticating: Sendable {
  /// Decides whether the supplied Authorization header is accepted.
  func authorizes(_ header: String?) -> Bool
  /// The WWW-Authenticate challenge to send when authentication fails.
  var challenge: String { get }
}

/// Signing in from a browser, which keeps a session instead of sending the password each time.
public protocol HTTPSigningIn: HTTPAuthenticating {
  /// A session for this user name and password, or `nil` when they are wrong. It ends at `expires`.
  func session(username: String, password: String, expires: Date) -> String?
  /// Whether `session` is one this service made that hasn't ended at `now`.
  func accepts(session: String, at now: Date) -> Bool
}

/// HTTP Basic authentication with a server password separate from the Hub's credentials.
public struct HTTPAuthentication: HTTPSigningIn {
  private let expected: [UInt8]

  /// Validates a password without constructing a device service. Use 32 through 1024 random bytes.
  public init(password: String) throws {
    guard (32...1024).contains(password.utf8.count), !password.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw HTTPAuthenticationError.weakPassword }
    let credential = Data(("insteon:" + password).utf8).base64EncodedString()
    expected = SecureDigest.of(credential)
  }

  /// Accepts the fixed user name insteon and configured password, without retaining its plaintext.
  public func authorizes(_ header: String?) -> Bool {
    guard let header, header.utf8.count <= 4096 else { return false }
    // RFC 9110, "HTTP Semantics", section 11.1: auth-scheme is case-insensitive,
    // followed by one or more spaces. Only the credential is compared as secret data.
    let parts = header.split(separator: " ", omittingEmptySubsequences: true)
    guard parts.count == 2, parts[0].lowercased() == "basic" else { return false }
    return SecureDigest.matches(SecureDigest.of(String(parts[1])), expected)
  }

  /// A session is its end and a code only this password makes for it, so it outlasts a restart of the
  /// service and ends when the password changes. Nothing is stored.
  public func session(username: String, password: String, expires: Date) -> String? {
    guard authorizes("Basic " + Data((username + ":" + password).utf8).base64EncodedString()) else { return nil }
    let end = Int(expires.timeIntervalSince1970)
    return String(end) + "." + code(for: end)
  }

  /// Accepts a session made with this password that hasn't ended.
  public func accepts(session: String, at now: Date) -> Bool {
    let parts = session.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2, let end = Int(parts[0]), Double(end) > now.timeIntervalSince1970 else { return false }
    return SecureDigest.matches(SecureDigest.of(String(parts[1])), SecureDigest.of(code(for: end)))
  }

  private func code(for end: Int) -> String {
    let code = HMAC<SHA256>.authenticationCode(for: Data(("insteon-session:" + String(end)).utf8), using: SymmetricKey(data: expected))
    return Data(code).base64EncodedString()
  }

  /// The browser's authentication challenge.
  public var challenge: String { "Basic realm=\"Insteon service\", charset=\"UTF-8\"" }
}

/// Invalid HTTP authentication configuration.
public enum HTTPAuthenticationError: Error {
  /// The password is too short, too long or contains control characters.
  case weakPassword
}

enum SecureDigest {
  static func of(_ value: String) -> [UInt8] { Array(SHA256.hash(data: Data(value.utf8))) }
  static func matches(_ left: [UInt8], _ right: [UInt8]) -> Bool {
    guard left.count == right.count else { return false }
    var difference: UInt8 = 0
    for index in left.indices { difference |= left[index] ^ right[index] }
    return difference == 0
  }
}
