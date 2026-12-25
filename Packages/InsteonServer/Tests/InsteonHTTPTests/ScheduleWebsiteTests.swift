import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonProtocol
import InsteonScheduling
import InsteonService
import Testing
@testable import InsteonHTTP

/// A person makes and removes schedules on a page of the service's own.
@Suite(.timeLimit(.minutes(1)))
struct ScheduleWebsiteTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }
  private var form: HTTPFields { [.authorization: basic, .contentType: "application/x-www-form-urlencoded"] }

  private func app(_ service: FakeService) throws -> some ApplicationProtocol {
    Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder())
  }

  private func formKey(_ html: String) throws -> String {
    let start = try #require(html.range(of: "name=\"formKey\" value=\""))
    return String(html[start.upperBound...].prefix { $0 != "\"" })
  }

  @Test func theFormAddsASunsetScheduleThePageThenListsAndRemoves() async throws {
    let service = FakeService()
    try await app(service).test(.router) { client in
      let empty = String(buffer: try await client.execute(uri: "/schedules", method: .get, headers: [.authorization: basic]).body)
      #expect(empty.contains("No schedules yet."))
      let key = try formKey(empty)
      let added = try await client.execute(uri: "/schedules", method: .post, headers: form, body: ByteBuffer(string: "id=web-1&device=1A.2B.3C&action=on&kind=sunset&offsetMinutes=-15&time=&levelPercent=&mon=1&tue=1&formKey=" + key))
      #expect(added.status == .seeOther)
      #expect(added.headers[.location] == "/schedules")
      let again = try await client.execute(uri: "/schedules", method: .post, headers: form, body: ByteBuffer(string: "id=web-1&device=1A.2B.3C&action=on&kind=sunset&offsetMinutes=-15&mon=1&tue=1&formKey=" + key))
      #expect(again.headers[.location] == "/schedules")
      #expect(await service.storedSchedules.count == 1)
      let schedule = try #require(await service.storedSchedules.first)
      #expect(schedule.when.time == .sunset(offset: .seconds(-900)))
      #expect(schedule.when.weekdays == [.monday, .tuesday])
      #expect(schedule.action == ScheduledAction(device: InsteonAddress(0x1A, 0x2B, 0x3C), kind: .on(levelPercent: nil)))
      #expect(schedule.catchUp)

      let listed = String(buffer: try await client.execute(uri: "/schedules", method: .get, headers: [.authorization: basic]).body)
      #expect(listed.contains("15 minutes before sunset, Mon, Tue"))
      let removed = try await client.execute(uri: "/schedules/" + schedule.id + "/delete", method: .post, headers: form, body: ByteBuffer(string: "formKey=" + key))
      #expect(removed.headers[.location] == "/schedules")
      #expect(await service.storedSchedules.isEmpty)
    }
  }

  @Test func aFormWithoutThePagesKeyStoresNothingAndSaysWhy() async throws {
    let service = FakeService()
    try await app(service).test(.router) { client in
      let response = try await client.execute(uri: "/schedules", method: .post, headers: form, body: ByteBuffer(string: "device=1A.2B.3C&action=off&kind=clock&time=23%3A00&formKey=no"))
      #expect(response.headers[.location] == "/schedules?error=formKeyInvalid")
    }
    #expect(await service.storedSchedules.isEmpty)
  }

  @Test func aMissingTimeZoneIsSaidInsteadOfNamingTheComputersOwn() async throws {
    let service = FakeService()
    await service.loseTimeZone()
    try await app(service).test(.router) { client in
      let page = String(buffer: try await client.execute(uri: "/schedules", method: .get, headers: [.authorization: basic]).body)
      #expect(page.contains("time zone isn&#39;t available"))
      #expect(!page.contains("Times are in"))
    }
  }

  @Test func aClockTimeIsReadFromTheTimeField() throws {
    let schedule = try ScheduleWebsite<FakeService>.schedule(["device": "1A.2B.3C", "action": "off", "kind": "clock", "time": "23:00", "fri": "1"], id: "web-1")
    #expect(schedule.when.time == .clock(hour: 23, minute: 0))
    #expect(schedule.action.kind == .off)
  }

  @Test(arguments: [["action": "off", "kind": "clock", "time": "23:00"], ["device": "1A.2B.3C", "action": "off", "kind": "clock"], ["device": "1A.2B.3C", "action": "on", "kind": "sunset", "offsetMinutes": "-9223372036854775808"], ["device": "1A.2B.3C", "action": "on", "kind": "sunset", "time": "23:00"]])
  func anIncompleteOrImpossibleFormIsNoSchedule(fields: [String: String]) {
    #expect(throws: (any Error).self) { try ScheduleWebsite<FakeService>.schedule(fields, id: "web-1") }
  }
}
