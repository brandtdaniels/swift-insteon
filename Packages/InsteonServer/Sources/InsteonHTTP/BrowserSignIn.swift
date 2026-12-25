import Foundation
import Hummingbird
import HTTPTypes

/// The sign-in page and the session cookie it hands a browser, so a password manager can save the
/// password and the browser stays signed in.
struct BrowserSignIn: Sendable {
  /// The cookie that carries the session, named for the port the browser asked: a browser keeps one
  /// set of cookies for a host, whatever the port, so two services on a host mustn't share a name.
  static func cookie(_ request: Request) -> String {
    let port = request.head.authority?.split(separator: ":").last.flatMap { Int($0) }
    return "insteon_session" + (port.map { "_" + String($0) } ?? "")
  }
  /// How long a session lasts: one year.
  static let lifetime: TimeInterval = 365 * 86_400

  let authentication: any HTTPAuthenticating
  let now: @Sendable () -> Date

  /// Whether a browser can sign in at all with this service's authentication.
  var isAvailable: Bool { authentication is any HTTPSigningIn }

  /// The value of this service's cookie, good or not. A browser that sends one has been here before.
  func session(_ request: Request) -> String? {
    guard let header = request.headers[.cookie] else { return nil }
    let prefix = Self.cookie(request) + "="
    return header.split(separator: ";").lazy
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .first { $0.hasPrefix(prefix) }
      .map { String($0.dropFirst(prefix.count)) }
  }

  /// Whether the request carries a session that is still good.
  func isSignedIn(_ request: Request) -> Bool {
    guard let signing = authentication as? any HTTPSigningIn, let session = session(request) else { return false }
    return signing.accepts(session: session, at: now())
  }

  func page(_ request: Request) -> Response {
    if isSignedIn(request) { return Response(status: .seeOther, headers: [.location: "/"]) }
    let failed = request.uri.queryParameters["error"] != nil
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: HTMLRenderer.signIn(failed: failed))))
  }

  func signIn(_ request: Request) async throws -> Response {
    guard HTTPBody.mediaType(request) == "application/x-www-form-urlencoded" else { throw HTTPInputError.unsupportedMedia }
    let fields = BrowserFormProtection.fields(try await HTTPBody.read(request)) ?? [:]
    guard let signing = authentication as? any HTTPSigningIn,
          let session = signing.session(username: fields["username"] ?? "", password: fields["password"] ?? "", expires: now().addingTimeInterval(Self.lifetime)) else {
      return Response(status: .seeOther, headers: [.location: Self.failed]).logged(as: .authenticationFailed)
    }
    return redirect("/", setting: session, for: request)
  }

  /// Where a wrong user name or password is sent.
  static let failed = "/login?error=1"

  /// What the cookie holds once this browser signed out. A browser that typed the password into its own
  /// password box before may keep sending it, so while this is held that header counts for nothing.
  static let signedOut = "signed-out"

  /// Whether this browser signed out and has not signed in since.
  /// Never so where a browser can't sign in again, or it could not come back.
  func isSignedOut(_ request: Request) -> Bool { isAvailable && session(request) == Self.signedOut }

  /// Makes this browser forget its session. The cookie stays, holding no session, so later requests
  /// still say a browser sent them. Another site's form has neither the cookie nor the page's form key,
  /// and changes nothing. So does a page from before a restart, whose key is stale: it goes back
  /// to the page, which carries a new one. Where a browser can't sign in, it has no session to forget, and
  /// goes back to the page too.
  func signOut(_ request: Request, fromPage: Bool) -> Response {
    guard isAvailable, fromPage || session(request) != nil else {
      let back = Response(status: .seeOther, headers: [.location: "/"])
      return isAvailable ? back.logged(as: .formKeyInvalid) : back
    }
    return redirect("/login", setting: Self.signedOut, for: request)
  }

  /// No `Secure` attribute: the service speaks plain HTTP on this computer or over a private network.
  private func redirect(_ location: String, setting value: String, for request: Request) -> Response {
    var headers: HTTPFields = [.location: location]
    headers[.setCookie] = Self.cookie(request) + "=" + value + "; Path=/; Max-Age=" + String(Int(Self.lifetime)) + "; HttpOnly; SameSite=Lax"
    return Response(status: .seeOther, headers: headers)
  }
}
