import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import Testing
@testable import InsteonHTTP

/// A person signs in on a page of the service's own, and the browser stays signed in.
@Suite(.timeLimit(.minutes(1)))
struct BrowserSignInTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func app(now: Date? = nil) throws -> some ApplicationProtocol {
    let date = now ?? start
    let router = makeInsteonRouter(service: FakeService(), authentication: try HTTPAuthentication(password: password), now: { date })
    return Application(responder: router.buildResponder())
  }

  private func form(_ password: String) -> ByteBuffer { ByteBuffer(string: "username=insteon&password=" + password) }

  private var formType: HTTPFields { [.contentType: "application/x-www-form-urlencoded"] }

  private var browser: HTTPFields { [.accept: "text/html,application/xhtml+xml"] }

  /// The cookie a right password is answered with, without its attributes.
  private func cookie() async throws -> String {
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/login", method: .post, headers: formType, body: form(password))
      return String(try #require(response.headers[.setCookie]).prefix { $0 != ";" })
    }
  }

  @Test func openingThePageWithoutSigningInShowsTheFormAndNoPasswordBox() async throws {
    try await app().test(.router) { client in
      let page = try await client.execute(uri: "/", method: .get, headers: browser)
      #expect(page.status == .seeOther)
      #expect(page.headers[.location] == "/login")
      #expect(page.headers[.wwwAuthenticate] == nil)

      let form = try await client.execute(uri: "/login", method: .get)
      #expect(form.status == .ok)
      let html = String(buffer: form.body)
      #expect(html.contains("autocomplete=\"username\""))
      #expect(html.contains("autocomplete=\"current-password\""))
    }
  }

  @Test func theRightPasswordGivesASessionThatOpensThePageAndItsReads() async throws {
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/login", method: .post, headers: formType, body: form(password))
      #expect(response.status == .seeOther)
      #expect(response.headers[.location] == "/")
      let set = try #require(response.headers[.setCookie])
      #expect(set.hasPrefix("insteon_session") && set.contains("HttpOnly") && set.contains("SameSite=Lax") && set.contains("Max-Age=31536000"))
      #expect(!set.contains(password))
    }
    let cookie = try await cookie()
    try await app().test(.router) { client in
      for path in ["/", "/api/v1/devices"] {
        let response = try await client.execute(uri: path, method: .get, headers: [.cookie: cookie])
        #expect(response.status == .ok, "\(path)")
      }
    }
  }

  /// A bookmark or a restored tab often points at the form itself.
  @Test func openingTheFormWhileSignedInGoesToThePage() async throws {
    let cookie = try await cookie()
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/login", method: .get, headers: [.cookie: cookie])
      #expect(response.status == .seeOther)
      #expect(response.headers[.location] == "/")
    }
  }

  @Test func aSignedInBrowserIsToldAnAddressIsNotFoundInsteadOfBeingAskedToSignIn() async throws {
    let cookie = try await cookie()
    try await app().test(.router) { client in
      for path in ["/nothing-here", "/api/v1/nothing-here"] {
        let response = try await client.execute(uri: path, method: .get, headers: [.cookie: cookie, .accept: "text/html"])
        #expect(response.status == .notFound, "\(path)")
      }
      let unknown = try await client.execute(uri: "/nothing-here", method: .get, headers: browser)
      #expect(unknown.status == .unauthorized)
    }
  }

  @Test func aWrongPasswordGivesNoSession() async throws {
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/login", method: .post, headers: formType, body: form("wrong"))
      #expect(response.status == .seeOther)
      #expect(response.headers[.location] == "/login?error=1")
      #expect(response.headers[.setCookie] == nil)
    }
  }

  @Test func aSessionDoesNotAuthorizeAWriteThroughTheAPI() async throws {
    let cookie = try await cookie()
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/api/v1/devices/1A.2B.3C/commands", method: .post, headers: [.cookie: cookie, .contentType: "application/json"], body: ByteBuffer(string: #"{"action":"on"}"#))
      #expect(response.status == .unauthorized)
    }
  }

  @Test func aSessionEndsAfterAYearAndAnAlteredOneIsRefused() async throws {
    let cookie = try await cookie()
    try await app(now: start.addingTimeInterval(BrowserSignIn.lifetime + 1)).test(.router) { client in
      let response = try await client.execute(uri: "/", method: .get, headers: [.cookie: cookie, .accept: "text/html"])
      #expect(response.headers[.location] == "/login")
    }
    let parts = cookie.split(separator: ".")
    let longer = String(cookie.prefix { $0 != "=" }) + "=9999999999." + String(parts[1])
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/", method: .get, headers: [.cookie: longer, .accept: "text/html"])
      #expect(response.headers[.location] == "/login")
    }
  }

  @Test func signingOutLeavesNoSessionAndNoPasswordBox() async throws {
    let cookie = try await cookie()
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/logout", method: .post, headers: [.cookie: cookie])
      #expect(response.status == .seeOther)
      let left = String(try #require(response.headers[.setCookie]).prefix { $0 != ";" })
      for path in ["/", "/api/v1/devices"] {
        let later = try await client.execute(uri: path, method: .get, headers: [.cookie: left])
        #expect(later.status == .unauthorized, "\(path)")
        #expect(later.headers[.wwwAuthenticate] == nil, "\(path)")
      }
    }
  }

  /// A browser that used its own password box keeps sending the password after it signs out.
  @Test func signingOutStopsAPasswordTheBrowserStillSends() async throws {
    let basic = "Basic " + Data(("insteon:" + password).utf8).base64EncodedString()
    try await app().test(.router) { client in
      let page = String(buffer: try await client.execute(uri: "/", method: .get, headers: [.authorization: basic]).body)
      let start = try #require(page.range(of: "name=\"formKey\" value=\""))
      let key = String(page[start.upperBound...].prefix { $0 != "\"" })
      var headers = formType
      headers[.authorization] = basic
      let out = try await client.execute(uri: "/logout", method: .post, headers: headers, body: ByteBuffer(string: "formKey=" + key))
      let left = String(try #require(out.headers[.setCookie]).prefix { $0 != ";" })
      let later = try await client.execute(uri: "/", method: .get, headers: [.cookie: left, .authorization: basic, .accept: "text/html"])
      #expect(later.headers[.location] == "/login")
      let signedIn = try await client.execute(uri: "/login", method: .post, headers: formType, body: form(password))
      let fresh = String(try #require(signedIn.headers[.setCookie]).prefix { $0 != ";" })
      let again = try await client.execute(uri: "/", method: .get, headers: [.cookie: fresh, .authorization: basic])
      #expect(again.status == .ok)
    }
  }

  /// A page from before a restart has a stale key, and must not look signed out.
  @Test func signingOutFromAnOldPageReturnsToThePage() async throws {
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/logout", method: .post, headers: formType, body: ByteBuffer(string: "formKey=old"))
      #expect(response.headers[.location] == "/")
      #expect(response.headers[.setCookie] == nil)
    }
  }

  /// A sign-out that could never be undone, or that the browser's password would undo, is not offered.
  @Test func signingOutChangesNothingWhereABrowserCannotSignIn() async throws {
    let router = makeInsteonRouter(service: FakeService(), authentication: PasswordOnly())
    try await Application(responder: router.buildResponder()).test(.router) { client in
      let response = try await client.execute(uri: "/logout", method: .post, headers: [.cookie: "insteon_session=signed-out"])
      #expect(response.headers[.location] == "/")
      #expect(response.headers[.setCookie] == nil)
      let later = try await client.execute(uri: "/", method: .get, headers: [.cookie: "insteon_session=signed-out", .authorization: "Basic yes"])
      #expect(later.status == .ok)
    }
  }

  @Test func anotherSitesSignOutChangesNothing() async throws {
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/logout", method: .post)
      #expect(response.headers[.setCookie] == nil)
    }
  }

  @Test func aSessionCountsBesideAnOldPasswordTheBrowserStillSends() async throws {
    let cookie = try await cookie()
    try await app().test(.router) { client in
      let old = "Basic " + Data("insteon:old".utf8).base64EncodedString()
      let response = try await client.execute(uri: "/", method: .get, headers: [.cookie: cookie, .authorization: old])
      #expect(response.status == .ok)
    }
  }

  @Test func aSessionOpensOnlyTheReadsThePageMakes() async throws {
    let cookie = try await cookie()
    try await app().test(.router) { client in
      let response = try await client.execute(uri: "/api/v1/schedules", method: .get, headers: [.cookie: cookie])
      #expect(response.status == .unauthorized)
    }
  }
}

/// An authentication that takes a password and can't sign a browser in.
private struct PasswordOnly: HTTPAuthenticating {
  func authorizes(_ header: String?) -> Bool { header == "Basic yes" }
  var challenge: String { "Basic" }
}
