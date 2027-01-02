import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonCore
import InsteonService
import Testing
@testable import InsteonHTTP

/// A person sees how the server is doing and signs out.
@Suite(.timeLimit(.minutes(1)))
struct ServerWebsiteTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }

  private func health(_ modem: ModemConnectionState, unanswered: Int = 0, persistence: PersistenceOutcome = .saved) -> ServiceHealth {
    ServiceHealth(readiness: .ready, modem: modem, lastHardwareExchange: nil, unansweredDevices: unanswered, deviceInformationUpdated: nil, persistence: persistence, checkedAt: Date(timeIntervalSince1970: 1_800_000_000))
  }

  @Test func theTabShowsTheConnectionAndSignOut() async throws {
    let app = Application(responder: makeInsteonRouter(service: FakeService(), authentication: try HTTPAuthentication(password: password)).buildResponder())
    try await app.test(.router) { client in
      let response = try await client.execute(uri: "/settings", method: .get, headers: [.authorization: basic])
      let html = String(buffer: response.body)
      #expect(response.status == .ok)
      #expect(html.contains("action=\"/logout\""))
      #expect(html.contains("<a href=\"/settings\" aria-current=\"page\">Settings</a>"))
    }
  }

  @Test func aModemThatIsAwaySaysWhyAndSilentDevicesAreCounted() {
    let html = HTMLRenderer.server(health(.unavailable(.hubUnreachable), unanswered: 2, persistence: .failed), timeZone: TimeZone(identifier: "America/Denver"), formKey: "key")
    #expect(html.contains("The Hub is unreachable."))
    #expect(html.contains("2 devices didn&#39;t answer"))
    #expect(html.contains("America/Denver"))
    #expect(html.contains("could not be saved"))
  }

  @Test func schedulesThatCannotBeReadSayNoneRun() {
    let html = HTMLRenderer.server(health(.connected), timeZone: TimeZone(identifier: "America/Denver"), schedulesRead: false, formKey: "key")
    #expect(html.contains("so none run"))
    #expect(!html.contains("used for schedules"))
  }

  @Test func aHealthyServerSaysSo() {
    let html = HTMLRenderer.server(health(.connected), timeZone: nil, formKey: "key")
    #expect(html.contains("Connected"))
    #expect(!html.contains("didn&#39;t answer"))
    #expect(html.contains("isn&#39;t available"))
  }
}
