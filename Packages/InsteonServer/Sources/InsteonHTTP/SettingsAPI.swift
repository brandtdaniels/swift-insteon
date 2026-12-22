import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService
import Logging

/// Reading a device's settings and changing one. Reading needs the `control` scope, since it asks the device, and
/// writing needs the `admin` scope, since it changes what the device does; the authentication middleware has already
/// enforced both. A write also needs the request marker.
struct SettingsAPI<Service: DeviceSettingsManaging>: Sendable {
  let service: Service
  let logger: Logger
  let idempotency: IdempotencyStore
  let now: @Sendable () -> Date

  init(service: Service, logger: Logger, idempotency: IdempotencyStore = IdempotencyStore(), now: @escaping @Sendable () -> Date = { Date() }) {
    self.service = service
    self.logger = logger
    self.idempotency = idempotency
    self.now = now
  }

  /// Reads the settings the catalog lists for a device, with the value the device reports for each.
  func list(address: String?) async throws -> Response {
    guard let address, let address = InsteonAddress(address) else { throw HTTPInputError.invalidAddress }
    let start = now()
    let listing: DeviceSettingsListing
    do {
      listing = try await service.deviceSettings(of: address)
    } catch {
      // A read changes nothing, so a failure is classified as a read: safe to repeat.
      throw CommandFailure(action: .status, underlying: error)
    }
    // No address is logged: the counts say what the read came to.
    logger.debug("device settings read", metadata: ["settings": "\(listing.entries.count)", "reported": "\(listing.entries.filter { $0.text != nil }.count)", "seconds": "\(now().timeIntervalSince(start))"])
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return Response(status: .ok, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(bytes: try encoder.encode(DeviceSettingsDTO(listing)))))
  }

  /// Changes one setting. With an `Idempotency-Key`, a repeat of the same write returns the recorded answer and
  /// sends nothing, and only an answer that may have reached the device is recorded.
  func write(_ request: Request, address: String?, key: String?, requestID: String) async throws -> Response {
    guard HTTPBody.mediaType(request) == "application/json" else { throw HTTPInputError.unsupportedMedia }
    try HTTPBody.requireMarker(request)
    guard let address, let address = InsteonAddress(address) else { throw HTTPInputError.invalidAddress }
    guard let key, SettingInput.isKey(key) else { throw SettingInputError.invalidSetting }
    let body = try SettingWriteBody(try await HTTPBody.read(request))
    let idempotencyKey = try IdempotencyKey(header: request.headers[values: .idempotencyKey])
    let change = DeviceSettingRequest(address: address, key: key, value: body.value, button: body.button)
    guard let idempotencyKey else { return try Self.response(await perform(change, requestID: requestID)) }
    let (outcome, replayed) = try await idempotency.perform(scope: .gateway, key: idempotencyKey.value, fingerprint: Self.fingerprint(change)) { await perform(change, requestID: requestID) }
    var response = try Self.response(outcome, replayed: replayed)
    if replayed { response.headers[.idempotentReplay] = "true" }
    return response
  }

  private func perform(_ change: DeviceSettingRequest, requestID: String) async -> IdempotentOutcome {
    let start = now()
    do {
      let receipt = try await service.writeDeviceSetting(change)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      // No address is logged: the outcome and the counts say what the write came to.
      let metadata: Logger.Metadata = ["outcome": "\(DeviceSettingOutcomeName(receipt.outcome).rawValue)", "alsoChanged": "\(receipt.alsoChanged.count)", "seconds": "\(now().timeIntervalSince(start))"]
      switch receipt.outcome {
      case .applied: logger.info("device setting written", metadata: metadata)
      case .appliedUnverified: logger.warning("device setting written without confirmation", metadata: metadata)
      case .notChanged: logger.warning("device setting not changed", metadata: metadata)
      }
      // A write the device answered with another value is recorded like a success: it was sent, so a repeat must not send it.
      return .response(receipt.outcome == .notChanged ? .badGateway : .ok, try encoder.encode(DeviceSettingWriteDTO(receipt, requestID: requestID)))
    } catch {
      // A write changes a device, so a failure is classified as a control.
      let failure = HTTPFailure(CommandFailure(action: .on, underlying: error))
      logger.debug("device setting refused", metadata: ["code": "\(failure.code.rawValue)", "seconds": "\(now().timeIntervalSince(start))"])
      return .failure(failure)
    }
  }

  /// Names a write by the device, the setting, the value and the button, not by how the request spelled it.
  private static func fingerprint(_ change: DeviceSettingRequest) -> String {
    SecureDigest.of("PUT\n/api/v1/devices/\(change.address)/settings/\(change.key)\n\(change.button ?? SettingInput.firstButton)\n\(change.value)").map { String(format: "%02x", $0) }.joined()
  }

  private static func response(_ outcome: IdempotentOutcome, replayed: Bool = false) throws -> Response {
    switch outcome {
    case let .response(status, body): Response(status: status, headers: [.contentType: "application/json"], body: .init(byteBuffer: ByteBuffer(bytes: body)))
    case let .failure(failure): throw OutcomeFailure(failure: failure, replayed: replayed)
    }
  }
}

/// A setting's key, value or button that is not one the route takes.
enum SettingInputError: Error { case invalidSetting }

enum SettingInput {
  /// The longest value a request carries, in characters.
  static let longestValue = 64

  /// The longest setting key, in characters.
  static let longestKey = 64

  /// The button a write is for when the request names none, as InsteonCore takes it.
  static let firstButton = 1

  /// The bytes a key starts with, and the ones it goes on with besides these, as ASCII ranges.
  private static let letters: [ClosedRange<UInt8>] = [UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z")]
  private static let digits: ClosedRange<UInt8> = UInt8(ascii: "0")...UInt8(ascii: "9")
  private static let punctuation: [UInt8] = [UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-")]

  /// A setting's key as the catalog writes it: a letter, then letters, digits, `.`, `_` and `-`, up to ``longestKey``
  /// bytes in all. The description's pattern is made from the same ranges the check below walks, and means the whole
  /// text: a key never holds a line break or any other byte outside them, whatever a regular expression engine does
  /// with `$`.
  static let keyPattern: String = {
    func text(_ ranges: [ClosedRange<UInt8>]) -> String { ranges.map { "\(Character(Unicode.Scalar($0.lowerBound)))-\(Character(Unicode.Scalar($0.upperBound)))" }.joined() }
    let first = text(letters)
    let rest = first + text([digits]) + String(punctuation.map { Character(Unicode.Scalar($0)) }.filter { $0 != "-" }) + (punctuation.contains(UInt8(ascii: "-")) ? "-" : "")
    return "^[\(first)][\(rest)]{0,\(longestKey - 1)}$"
  }()

  /// Whether the text is a key, byte by byte.
  static func isKey(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    guard (1...longestKey).contains(bytes.count), let first = bytes.first, isLetter(first) else { return false }
    return bytes.dropFirst().allSatisfy { isLetter($0) || digits.contains($0) || punctuation.contains($0) }
  }

  private static func isLetter(_ byte: UInt8) -> Bool { letters.contains { $0.contains(byte) } }
}

/// The body of a setting write: a `value` and, for a setting that is per button, a `button`, and nothing else.
struct SettingWriteBody {
  let value: String
  let button: Int?

  init(_ data: Data) throws {
    guard
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      Set(object.keys).isSubset(of: ["value", "button"]),
      let value = object["value"] as? String,
      (1...SettingInput.longestValue).contains(value.count),
      !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
      value == value.trimmingCharacters(in: .whitespaces)
    else { throw SettingInputError.invalidSetting }
    self.value = value
    if let raw = object["button"] {
      // A JSON number that is a whole number from 1 through 255, and not a boolean.
      guard let number = raw as? NSNumber, String(cString: number.objCType) != "c", number.doubleValue == Double(number.intValue), (1...255).contains(number.intValue) else { throw SettingInputError.invalidSetting }
      self.button = number.intValue
    } else {
      button = nil
    }
  }
}
