import Foundation
import Hummingbird
import HTTPTypes

/// The sign-in page and the session cookie it hands a browser, so a password manager can save the
/// password and the browser stays signed in.
struct BrowserSignIn: Sendable {
  /// The cookie that carries the session.
  static let cookie = "insteon_session"
  /// How long a session lasts: one year.
  static let lifetime: TimeInterval = 365 * 86_400

  let authentication: any HTTPAuthenticating
  let now: @Sendable () -> Date

  /// Whether the request carries a session that is still good.
  func isSignedIn(_ request: Request) -> Bool {
    guard let signing = authentication as? any HTTPSigningIn, let header = request.headers[.cookie] else { return false }
    let prefix = Self.cookie + "="
    return header.split(separator: ";").contains { pair in
      let pair = pair.trimmingCharacters(in: .whitespaces)
      return pair.hasPrefix(prefix) && signing.accepts(session: String(pair.dropFirst(prefix.count)), at: now())
    }
  }

  func page(_ request: Request) -> Response {
    let failed = request.uri.queryParameters["error"] != nil
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: HTMLRenderer.signIn(failed: failed))))
  }

  func signIn(_ request: Request) async throws -> Response {
    guard HTTPBody.mediaType(request) == "application/x-www-form-urlencoded" else { throw HTTPInputError.unsupportedMedia }
    let fields = BrowserFormProtection.fields(try await HTTPBody.read(request)) ?? [:]
    guard let signing = authentication as? any HTTPSigningIn,
          let session = signing.session(username: fields["username"] ?? "", password: fields["password"] ?? "", expires: now().addingTimeInterval(Self.lifetime)) else {
      return Response(status: .seeOther, headers: [.location: "/login?error=1"])
    }
    return redirect("/", cookie: session, maxAge: Int(Self.lifetime))
  }

  /// Makes this browser forget its session.
  func signOut() -> Response {
    redirect("/login", cookie: "", maxAge: 0)
  }

  /// No `Secure` attribute: the service speaks plain HTTP on this computer or over a private network.
  private func redirect(_ location: String, cookie: String, maxAge: Int) -> Response {
    var headers: HTTPFields = [.location: location]
    headers[.setCookie] = Self.cookie + "=" + cookie + "; Path=/; Max-Age=" + String(maxAge) + "; HttpOnly; SameSite=Strict"
    return Response(status: .seeOther, headers: headers)
  }
}
