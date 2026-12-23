import Foundation

/// A tool an assistant can call, as `tools/list` describes it.
public struct MCPTool: Sendable {
  let name: String
  let description: String
  let inputSchema: String
  let readOnly: Bool
}

/// What a tool call came to: text for the assistant, and whether the call failed.
public struct MCPToolResult: Sendable, Equatable {
  /// What the assistant reads.
  public let text: String
  /// Whether the call did not do what it asked for.
  public let isError: Bool

  /// Creates a result.
  public init(_ text: String, isError: Bool = false) {
    self.text = text
    self.isError = isError
  }
}

/// The Model Context Protocol over one line of JSON-RPC at a time, as its stdio transport sends it.
///
/// It answers the `initialize` handshake, `ping`, `tools/list` and `tools/call`. A client of a newer
/// revision, which has no handshake, is told a method is unknown and falls back to it.
public struct MCPServer: Sendable {
  /// The protocol revisions this server answers to, newest first. 2025-03-26 is not one: it asks a
  /// server to take batches.
  static let versions = ["2025-11-25", "2025-06-18", "2024-11-05"]

  private let tools: DeviceTools

  /// Creates a server over the tools.
  public init(tools: DeviceTools) {
    self.tools = tools
  }

  /// The line that answers `line`, or `nil` for a notification, which takes no answer.
  public func answer(_ line: String) async -> String? {
    guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8), options: .fragmentsAllowed)) else {
      return Self.failure(id: NSNull(), code: -32700, message: "Parse error")
    }
    guard let request = message as? [String: Any], let method = request["method"] as? String else {
      return Self.failure(id: NSNull(), code: -32600, message: "Invalid request")
    }
    guard let id = request["id"] else { return nil }
    let parameters = request["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
      let asked = parameters["protocolVersion"] as? String ?? ""
      return Self.success(id: id, result: [
        "protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0],
        "capabilities": ["tools": [String: Any]()],
        "serverInfo": ["name": "insteon", "version": "0.1.0"]
      ])
    case "ping":
      return Self.success(id: id, result: [:])
    case "tools/list":
      return Self.success(id: id, result: ["tools": DeviceTools.all.map(Self.description)])
    case "tools/call":
      guard let name = parameters["name"] as? String, DeviceTools.all.contains(where: { $0.name == name }) else {
        return Self.failure(id: id, code: -32602, message: "Unknown tool")
      }
      let result = await tools.call(name, arguments: parameters["arguments"] as? [String: Any] ?? [:])
      return Self.success(id: id, result: ["content": [["type": "text", "text": result.text]], "isError": result.isError])
    default:
      return Self.failure(id: id, code: -32601, message: "Method not found")
    }
  }

  private static func description(_ tool: MCPTool) -> [String: Any] {
    [
      "name": tool.name,
      "description": tool.description,
      "inputSchema": (try? JSONSerialization.jsonObject(with: Data(tool.inputSchema.utf8))) ?? [String: Any](),
      "annotations": ["readOnlyHint": tool.readOnly]
    ]
  }

  private static func success(id: Any, result: [String: Any]) -> String {
    line(["jsonrpc": "2.0", "id": id, "result": result])
  }

  private static func failure(id: Any, code: Int, message: String) -> String {
    line(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
  }

  /// One object as one line: without `.prettyPrinted`, JSON holds no newline.
  private static func line(_ object: [String: Any]) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }
}
