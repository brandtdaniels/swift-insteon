import Foundation
import InsteonPluginKit

/// The tools an assistant has, each one a call to the service's HTTP API.
///
/// It holds no device logic: what a device is, what it can do and whether a command is allowed
/// are all the service's answers. It sends a command once and never repeats one.
public struct DeviceTools: Sendable {
  private let service: ServiceClient

  /// Creates the tools over a service.
  public init(service: ServiceClient) {
    self.service = service
  }

  private static let deviceSchema = #"{"type":"object","properties":{"device":{"type":"string","description":"The device's name, \"room name\" or address, as list_devices gives it."}},"required":["device"],"additionalProperties":false}"#

  static let all = [
    MCPTool(
      name: "list_devices",
      description: "Lists the Insteon devices with their names and rooms, from the service's cache. It asks no device.",
      inputSchema: #"{"type":"object","properties":{},"additionalProperties":false}"#,
      readOnly: true
    ),
    MCPTool(name: "get_state", description: "Asks one device for its current state.", inputSchema: deviceSchema, readOnly: true),
    MCPTool(
      name: "turn_on",
      description: "Turns one device on. level is a brightness in percent, only for a device with canDim true.",
      inputSchema: #"{"type":"object","properties":{"device":{"type":"string","description":"The device's name, \"room name\" or address, as list_devices gives it."},"level":{"type":"integer","minimum":1,"maximum":100}},"required":["device"],"additionalProperties":false}"#,
      readOnly: false
    ),
    MCPTool(name: "turn_off", description: "Turns one device off.", inputSchema: deviceSchema, readOnly: false)
  ]

  func call(_ name: String, arguments: [String: Any]) async -> MCPToolResult {
    // A misspelled argument must not be dropped: "brightness" ignored would turn a device fully on.
    let accepted: Set<String> = name == "list_devices" ? [] : name == "turn_on" ? ["device", "level"] : ["device"]
    if let other = arguments.keys.filter({ !accepted.contains($0) }).sorted().first {
      return MCPToolResult("\(name) takes no argument \"\(other)\". Nothing was sent.", isError: true)
    }
    do {
      switch name {
      case "list_devices": return try await list()
      case "get_state": return try await command(["action": "status"], arguments: arguments)
      case "turn_off": return try await command(["action": "off"], arguments: arguments)
      default:
        var body: [String: Any] = ["action": "on"]
        if let level = arguments["level"] {
          guard !Self.isBoolean(level), let percent = level as? Int, (1...100).contains(percent) else {
            return MCPToolResult("level must be a whole number from 1 through 100. Nothing was sent.", isError: true)
          }
          body["levelPercent"] = percent
        }
        return try await command(body, arguments: arguments)
      }
    } catch let failure as PluginError {
      return MCPToolResult(failure.description + " Nothing was sent.", isError: true)
    } catch {
      return MCPToolResult("The request failed. Nothing was sent.", isError: true)
    }
  }

  /// JSON's `true` reads as the number 1, which would dim a light to 1 percent.
  private static func isBoolean(_ value: Any) -> Bool {
    let data = try? JSONSerialization.data(withJSONObject: [value])
    return data == Data("[true]".utf8) || data == Data("[false]".utf8)
  }

  private struct Device: Decodable {
    let address: String
    let name: String?
    let room: String?
    let productName: String?
    let canTurnOnAndOff: Bool
    let canDim: Bool
    let isIdentified: Bool
    let lastAnsweredAt: String?
  }

  private struct DeviceList: Decodable {
    let devices: [Device]
    let stale: Bool
  }

  private func devices() async throws -> DeviceList {
    let response = try await service.send("GET", "/api/v1/devices")
    if let failure = response.failure { throw failure }
    guard let list = try? JSONDecoder().decode(DeviceList.self, from: response.body) else { throw PluginError.malformedResponse }
    return list
  }

  private func list() async throws -> MCPToolResult {
    let list = try await devices()
    // A modem can hold records for devices long gone: leave out those nobody named or heard from.
    let shown = list.devices.filter { $0.name != nil || $0.isIdentified || $0.lastAnsweredAt != nil }
    let entries: [[String: Any]] = shown.map { device in
      var entry: [String: Any] = ["address": device.address, "canTurnOnAndOff": device.canTurnOnAndOff, "canDim": device.canDim]
      entry["name"] = device.name
      entry["room"] = device.room
      entry["product"] = device.productName
      return entry
    }
    return MCPToolResult(Self.json(["devices": entries, "stale": list.stale]))
  }

  private func command(_ body: [String: Any], arguments: [String: Any]) async throws -> MCPToolResult {
    guard let wanted = arguments["device"] as? String else {
      return MCPToolResult("device is required. Nothing was sent.", isError: true)
    }
    let matches = Self.matches(wanted, in: try await devices().devices)
    guard let device = matches.first else {
      // What was asked for isn't repeated: it may be an address, which error text doesn't carry.
      return MCPToolResult("No device has that name or address. Use list_devices for them. Nothing was sent.", isError: true)
    }
    guard matches.count == 1 else {
      // No address in error text: list_devices has them.
      let choices = matches.map { [$0.room, $0.name].compactMap { $0 }.joined(separator: " ") }
      return MCPToolResult("\"\(wanted)\" names more than one device: \(choices.joined(separator: ", ")). Ask which one, and give its room and name, or its address from list_devices. Nothing was sent.", isError: true)
    }
    let reads = body["action"] as? String == "status"
    let response: ServiceClient.Response
    do {
      response = try await service.send("POST", "/api/v1/devices/\(device.address)/commands", body: Data(Self.json(body).utf8))
    } catch {
      return MCPToolResult("The service didn't answer." + (reads ? "" : Self.unknownOutcome), isError: true)
    }
    let answer = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
    if let failure = response.failure {
      let message = answer?["message"] as? String ?? failure.description
      // `sent: false` means a repeat is safe, not that the radio stayed quiet, so the service's
      // message stands as it is.
      let ending = answer?["sent"] as? Bool == false || reads ? "" : Self.unknownOutcome
      return MCPToolResult(message + ending, isError: true)
    }
    guard let answer else { return MCPToolResult("The service's answer couldn't be read." + (reads ? "" : Self.unknownOutcome), isError: true) }
    var result: [String: Any] = ["device": device.name ?? device.address, "outcome": answer["outcome"] ?? "unknown"]
    result["status"] = answer["status"]
    result["linkRepair"] = answer["linkRepair"]
    if !reads { result["note"] = "The device acknowledged the command. Its state wasn't read back." }
    return MCPToolResult(Self.json(result))
  }

  private static let unknownOutcome = " The command may have reached the device. Don't send it again; use get_state first."

  /// An address or a name, or a room and a name, without regard to case.
  private static func matches(_ wanted: String, in devices: [Device]) -> [Device] {
    let key = wanted.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let byAddress = devices.filter { $0.address.lowercased() == key }
    if !byAddress.isEmpty { return byAddress }
    return devices.filter { device in
      guard let name = device.name?.lowercased() else { return false }
      return name == key || device.room.map { $0.lowercased() + " " + name == key } == true
    }
  }

  private static func json(_ object: [String: Any]) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }
}
