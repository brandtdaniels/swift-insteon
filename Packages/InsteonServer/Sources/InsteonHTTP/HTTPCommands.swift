import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService

enum HTTPInputError: Error { case invalid, invalidAddress, unsupportedMedia, missingAPIMarker, invalidFormKey, invalidName }

enum HTTPBody {
  static let limit = 8192
  static func read(_ request: Request) async throws -> Data {
    Data(try await request.body.collect(upTo: limit).readableBytesView)
  }
  /// Refuses a request that lacks the explicit API marker, so a browser page can't send it by accident.
  static func requireMarker(_ request: Request) throws {
    guard request.headers[HTTPField.Name("X-Insteon-Request")!] == "1" else { throw HTTPInputError.missingAPIMarker }
  }
  static func mediaType(_ request: Request) -> String? {
    request.headers[.contentType]?.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces).lowercased()
  }
}

/// Input decoding belongs to HTTP; domain validation remains in the service.
struct HTTPCommand: Decodable {
  enum Action: String, Decodable, CaseIterable { case identify, status, on, off }
  let action: Action
  let levelPercent: Int?

  func serviceCommand(address: String?) throws -> ServiceCommand {
    guard let address, let address = InsteonAddress(address) else { throw HTTPInputError.invalidAddress }
    let operation: ServiceCommand.Action
    switch action {
    case .identify: operation = .identify
    case .status: operation = .status
    case .on: operation = .on
    case .off: operation = .off
    }
    return ServiceCommand(address: address, action: operation, levelPercent: levelPercent)
  }

  static func json(_ request: Request) async throws -> HTTPCommand {
    guard HTTPBody.mediaType(request) == "application/json" else { throw HTTPInputError.unsupportedMedia }
    try HTTPBody.requireMarker(request)
    let data = try await HTTPBody.read(request)
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], Set(object.keys).isSubset(of: ["action", "levelPercent"]) else { throw HTTPInputError.invalid }
    return try JSONDecoder().decode(Self.self, from: data)
  }
}

/// A device's name and room as a request gives them.
enum HTTPDeviceLabel {
  private struct Input: Decodable { let name: String?; let room: String? }

  static func json(_ request: Request) async throws -> DeviceLabel {
    guard HTTPBody.mediaType(request) == "application/json" else { throw HTTPInputError.unsupportedMedia }
    try HTTPBody.requireMarker(request)
    let data = try await HTTPBody.read(request)
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], Set(object.keys).isSubset(of: ["name", "room"]),
          let input = try? JSONDecoder().decode(Input.self, from: data), let label = DeviceLabel(name: input.name, room: input.room) else { throw HTTPInputError.invalidName }
    return label
  }
}

/// Browser form parsing and cross-origin request protection, separate from authentication.
struct BrowserFormProtection: Sendable {
  let key = UUID().uuidString + UUID().uuidString

  /// A form's fields, or `nil` when the body isn't a form or names a field twice.
  static func fields(_ data: Data) -> [String: String]? {
    guard let text = String(data: data, encoding: .utf8) else { return nil }
    var fields: [String: String] = [:]
    for pair in text.split(separator: "&", omittingEmptySubsequences: false) {
      let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard parts.count == 2,
            let name = String(parts[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
            let value = String(parts[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
            fields[name] == nil else { return nil }
      fields[name] = value
    }
    return fields
  }

  /// The fields of a form that carries this run's form key and no field besides the ones allowed.
  func fields(_ request: Request, allowing names: [String]) async throws -> [String: String] {
    guard HTTPBody.mediaType(request) == "application/x-www-form-urlencoded" else { throw HTTPInputError.unsupportedMedia }
    guard let fields = Self.fields(try await HTTPBody.read(request)) else { throw HTTPInputError.invalid }
    guard let supplied = fields["formKey"], SecureDigest.matches(SecureDigest.of(supplied), SecureDigest.of(key)) else { throw HTTPInputError.invalidFormKey }
    guard Set(fields.keys).isSubset(of: names + ["formKey"]) else { throw HTTPInputError.invalid }
    return fields
  }

  func label(_ request: Request) async throws -> DeviceLabel {
    guard HTTPBody.mediaType(request) == "application/x-www-form-urlencoded" else { throw HTTPInputError.unsupportedMedia }
    guard let fields = Self.fields(try await HTTPBody.read(request)) else { throw HTTPInputError.invalid }
    guard let supplied = fields["formKey"], SecureDigest.matches(SecureDigest.of(supplied), SecureDigest.of(key)) else { throw HTTPInputError.invalidFormKey }
    guard Set(fields.keys).isSubset(of: ["name", "room", "formKey"]), let label = DeviceLabel(name: fields["name"], room: fields["room"]) else { throw HTTPInputError.invalidName }
    return label
  }

  func command(_ request: Request) async throws -> HTTPCommand {
    guard HTTPBody.mediaType(request) == "application/x-www-form-urlencoded" else { throw HTTPInputError.unsupportedMedia }
    guard let fields = Self.fields(try await HTTPBody.read(request)) else { throw HTTPInputError.invalid }
    guard let supplied = fields["formKey"], SecureDigest.matches(SecureDigest.of(supplied), SecureDigest.of(key)) else { throw HTTPInputError.invalidFormKey }
    guard Set(fields.keys).isSubset(of: ["action", "levelPercent", "formKey"]), let action = fields["action"].flatMap(HTTPCommand.Action.init(rawValue:)) else { throw HTTPInputError.invalid }
    let levelText = fields["levelPercent"].flatMap { $0.isEmpty ? nil : $0 }
    let level = levelText.flatMap(Int.init)
    guard levelText == nil || level != nil else { throw HTTPInputError.invalid }
    return HTTPCommand(action: action, levelPercent: level)
  }
}
