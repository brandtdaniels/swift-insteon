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
