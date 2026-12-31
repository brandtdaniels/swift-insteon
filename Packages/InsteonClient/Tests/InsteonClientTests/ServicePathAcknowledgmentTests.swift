import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonClient
import InsteonNetworking
import InsteonService
import Testing

private let healthy = json(#"{"version":1,"status":"ready","modem":{"connected":true,"cause":null}}"#)
private let notice = ServiceNotification(ruleID: "hub-away", ruleName: "Hub unreachable", device: nil, firedAt: Date(timeIntervalSince1970: 1_600_000_000), eventName: nil, reminder: 1)

private func connection(_ answer: HTTPResponse) -> (ClientConnection, FakeHTTPClient) {
  let http = FakeHTTPClient { request in request.url?.path == "/api/v1/health" ? healthy : answer }
  return (ClientConnection(paths: [ServicePath(name: "lan", baseURL: URL(string: "http://192.0.2.20:8080")!, token: "tok-invented", http: http)]), http)
}

@Suite("ServicePath acknowledges a notice", .timeLimit(.minutes(1)))
struct ServicePathAcknowledgmentTests {

  @Test func anAcknowledgmentNamesTheRuleAndWhenTheNoticeFiredWithTheMarkerAndNoBody() async throws {
    let (client, http) = connection(json(#"{"version":1,"acknowledged":true}"#))

    let acknowledged = try await client.acknowledge(notice)

    #expect(acknowledged)
    let request = try #require(await http.requests.last)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/api/v1/notification-rules/hub-away/acknowledgment")
    #expect(request.url?.query == "noticedAt=2020-09-13T12:26:40Z")
    #expect(request.value(forHTTPHeaderField: "X-Insteon-Request") == "1")
    #expect(request.httpBody == nil)
  }

  @Test func nothingToAcknowledgeIsFalse() async throws {
    let (client, _) = connection(json(#"{"version":1,"acknowledged":false}"#))

    #expect(try await client.acknowledge(notice) == false)
  }

  @Test func aRuleIdentifierThatCannotNameARouteSendsNothing() async throws {
    let (client, http) = connection(json(#"{"version":1,"acknowledged":true}"#))
    let odd = ServiceNotification(ruleID: "../scenes", ruleName: "Odd", device: nil, firedAt: notice.firedAt, eventName: nil, reminder: 0)

    await #expect(throws: ConnectionError.invalidNotificationRule) { _ = try await client.acknowledge(odd) }
    #expect(await http.requests.allSatisfy { $0.httpMethod != "POST" })
  }

  @Test func anAnswerThatCannotBeReadIsABadResponseAndIsNotSentAgain() async throws {
    let (client, http) = connection(json("{}"))

    await #expect(throws: ConnectionError.badResponse(path: "lan")) { _ = try await client.acknowledge(notice) }
    #expect(await http.requests.filter { $0.httpMethod == "POST" }.count == 1)
  }

}
