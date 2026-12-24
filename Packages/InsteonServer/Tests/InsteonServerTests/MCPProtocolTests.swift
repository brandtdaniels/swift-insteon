import Foundation
import InsteonMCP
import InsteonPluginKit
import Testing

/// The protocol's own answers, and the tools with no service there to ask.
@Suite(.timeLimit(.minutes(1)))
struct MCPProtocolTests {
  private func server() throws -> MCPServer {
    let url = try #require(URL(string: "http://127.0.0.1:\(try FreePort.unused())"))
    return MCPServer(tools: DeviceTools(service: ServiceClient(baseURL: url, token: "invented")))
  }

  private func answer(_ line: String) async throws -> [String: Any] {
    let reply = try #require(await server().answer(line))
    #expect(!reply.contains("\n"))
    let parsed = try JSONSerialization.jsonObject(with: Data(reply.utf8))
    return try #require(parsed as? [String: Any])
  }

  private func errorCode(_ line: String) async throws -> Int? {
    (try await answer(line)["error"] as? [String: Any])?["code"] as? Int
  }

  @Test func anUnknownRevisionIsAnsweredWithTheNewestOneServed() async throws {
    let hello = try await answer(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2030-01-01"}}"#)
    #expect((hello["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
  }

  @Test func aPingIsAnsweredWithTheRequestsID() async throws {
    let pong = try await answer(#"{"jsonrpc":"2.0","id":"p-1","method":"ping"}"#)
    #expect(pong["id"] as? String == "p-1" && pong["result"] != nil)
  }

  @Test(arguments: ["[]", "7", #"{"jsonrpc":"2.0","id":1}"#])
  func whatIsNotOneRequestIsInvalid(_ line: String) async throws {
    #expect(try await errorCode(line) == -32600)
  }

  @Test func anUnknownToolIsRefused() async throws {
    #expect(try await errorCode(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"unlock"}}"#) == -32602)
  }

  @Test(arguments: ["list_devices", "turn_on"])
  func aServiceThatIsNotThereIsReportedAndNothingWasSent(_ tool: String) async throws {
    let arguments = tool == "turn_on" ? #"{"device":"Lamp"}"# : "{}"
    let reply = try await answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":""# + tool + #"","arguments":"# + arguments + "}}")
    let result = try #require(reply["result"] as? [String: Any])
    let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String
    #expect(result["isError"] as? Bool == true)
    #expect(text == "The service didn't answer. Nothing was sent.")
  }
}
