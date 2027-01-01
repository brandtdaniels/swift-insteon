import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import InsteonProtocol
import InsteonService
import Testing
@testable import InsteonHTTP

/// A person names a device on its card, and every client can read the name.
@Suite(.timeLimit(.minutes(1)))
struct DeviceNamingTests {
  private let password = "0123456789abcdef0123456789abcdef"
  private var basic: String { "Basic " + Data(("insteon:" + password).utf8).base64EncodedString() }
  private var headers: HTTPFields { [.authorization: basic, .contentType: "application/json", HTTPField.Name("X-Insteon-Request")!: "1"] }

  private func app(_ service: FakeService) throws -> some ApplicationProtocol {
    Application(responder: makeInsteonRouter(service: service, authentication: try HTTPAuthentication(password: password)).buildResponder())
  }

  private func formKey(_ html: String) throws -> String {
    let start = try #require(html.range(of: "name=\"formKey\" value=\""))
    return String(html[start.upperBound...].prefix { $0 != "\"" })
  }

  @Test func theAPIStoresANameAndRoom() async throws {
    let service = FakeService()
    try await app(service).test(.router) { client in
      let response = try await client.execute(uri: "/api/v1/devices/1A.2B.3C/label", method: .put, headers: headers, body: ByteBuffer(string: #"{"name":"Tree","room":"Den"}"#))
      #expect(response.status == .ok)
    }
    #expect(await service.labels == [try #require(DeviceLabel(name: "Tree", room: "Den"))])
  }

  @Test func theAPIRefusesAnotherFieldAndALongName() async throws {
    let service = FakeService()
    try await app(service).test(.router) { client in
      for body in [#"{"title":"Tree"}"#, "{\"name\":\"" + String(repeating: "a", count: 65) + "\"}"] {
        let response = try await client.execute(uri: "/api/v1/devices/1A.2B.3C/label", method: .put, headers: headers, body: ByteBuffer(string: body))
        #expect(response.status == .badRequest)
        #expect(String(buffer: response.body).contains("invalidDeviceName"))
      }
    }
    #expect(await service.labels.isEmpty)
  }

  @Test func theCardsFormStoresTheNameAndNeedsTheFormKey() async throws {
    let service = FakeService()
    try await app(service).test(.router) { client in
      let page = String(buffer: try await client.execute(uri: "/", method: .get, headers: [.authorization: basic]).body)
      #expect(page.contains("Name this device"))
      let key = try formKey(page)
      let form: HTTPFields = [.authorization: basic, .contentType: "application/x-www-form-urlencoded"]
      let saved = try await client.execute(uri: "/devices/1A.2B.3C/label", method: .post, headers: form, body: ByteBuffer(string: "name=Tree+lights&room=&formKey=" + key))
      #expect(saved.status == .seeOther)
      #expect(saved.headers[.location] == "/#device-1A.2B.3C")
      let forged = try await client.execute(uri: "/devices/1A.2B.3C/label", method: .post, headers: form, body: ByteBuffer(string: "name=Other&formKey=no"))
      #expect(forged.headers[.location]?.contains("error=expiredForm") == true)
    }
    #expect(await service.labels == [try #require(DeviceLabel(name: "Tree lights", room: nil))])
  }

  @Test func aNamedCardShowsItsNameRoomAndWhatItIs() {
    let device = ServiceDevice(address: InsteonAddress(0x1A, 0x2B, 0x3C), productName: "Example Lamp", canTurnOnAndOff: true, canDim: false, value: nil, lastAnsweredAt: nil, isIdentified: true, name: "<Tree>", room: "Den")
    let card = HTMLRenderer.card(device, formKey: "key")
    #expect(card.contains("<h3>&lt;Tree&gt;</h3>"))
    #expect(card.contains("<p>Den</p>Example Lamp <code>"))
    #expect(card.contains("Rename"))
  }
}
