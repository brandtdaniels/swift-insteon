import InsteonProtocol

/// A message that belongs to Insteon itself rather than to one product family, such as Enter
/// Linking Mode or a heartbeat, as the catalog defines it.
///
/// The library encodes and reads these messages itself, so a downloaded catalog never chooses
/// what's written to a device. A test holds the library's bytes to the bundled catalog's.
///
/// ```swift
/// let catalog = try DeviceCatalog.bundled()
///
/// if let enter = catalog.message(named: "enterLinkingMode"), enter.seenOn.isEmpty {
///   print("No hardware has proven", enter.title)
/// }
/// ```
public struct ProtocolMessage: Hashable, Sendable {

  /// Who sends a message.
  public enum Sender: String, Hashable, Sendable, Decodable {

    /// Software or a controller, to devices.
    case controller

    /// A device.
    case device

  }

  /// Where a message goes.
  public enum Delivery: String, Hashable, Sendable, Decodable {

    /// To one device.
    case direct

    /// To every device in range.
    case broadcast

    /// To an ALL-Link group.
    case allLinkBroadcast

  }

  /// A device a message has been seen to work on.
  public struct SeenDevice: Hashable, Sendable {

    /// The category the device reports.
    public var category: DeviceCategory

    /// The subcategory the device reports.
    public var subcategory: DeviceSubcategory

    /// The firmware version the device reported.
    public var firmware: FirmwareVersion

  }

  /// The name code refers to the message by, such as `"enterLinkingMode"`.
  public var name: String

  /// What people call the message.
  public var title: String

  /// What the message does.
  public var summary: String

  /// Who sends it.
  public var sender: Sender

  /// Where it goes.
  public var delivery: Delivery

  /// Whether it's an extended message.
  public var isExtended: Bool

  /// Its cmd1.
  public var command1: UInt8

  /// Its cmd2 where that's fixed, or `nil` where the caller or the device gives it.
  public var command2: UInt8?

  /// The user data bytes that tell it apart from other messages with its cmd1 and cmd2.
  public var fixedBytes: [FixedUserDataByte]

  /// What it does to the device it's sent to, or `nil` for a message a device sends.
  public var effect: CommandEffect?

  /// Whether sending it twice does what sending it once does, or `nil` for a message a device
  /// sends.
  public var isIdempotent: Bool?

  /// The earliest engine on which every device takes it, or `nil` when that depends on the
  /// product.
  public var fromEngine: InsteonEngine?

  /// The earliest engine that takes the standard message only as an extended one, or `nil` if
  /// none does.
  public var extendedFrom: InsteonEngine?

  /// The devices it has been seen to work on. Empty means no hardware has proven it.
  public var seenOn: [SeenDevice]

  /// How sure the catalog is of the definition.
  public var verification: Verification

  /// The documents the definition comes from.
  public var sources: [String]

}

// MARK: - Decodable

extension ProtocolMessage: Decodable {

  private enum CodingKeys: String, CodingKey {

    case name
    case title
    case description
    case sender
    case type
    case form
    case command1
    case command2
    case fixed
    case effect
    case idempotent
    case fromEngine
    case extendedFrom
    case seenOn
    case verification
    case sources

  }

  private enum Form: String, Decodable {

    case standard
    case extended

  }

  private enum Engine: String, Decodable {

    case i1
    case i2
    case i2cs

    var engine: InsteonEngine {

      switch self {
      case .i1: .i1
      case .i2: .i2
      case .i2cs: .i2cs
      }

    }

  }

  private struct Byte: Decodable {

    let byte: Int

    let value: ProfileByte

  }

  /// Decodes a message from the catalog's JSON.
  ///
  /// - Parameter decoder: The decoder to read from.
  /// - Throws: `DecodingError` if the JSON isn't a message.
  public init(from decoder: any Decoder) throws {

    let container = try decoder.container(keyedBy: CodingKeys.self)
    let fixed = try container.decodeIfPresent([Byte].self, forKey: .fixed) ?? []

    guard fixed.allSatisfy({ (1...UserData.count).contains($0.byte) }) else {

      throw DecodingError.dataCorruptedError(forKey: .fixed, in: container, debugDescription: "User data positions are 1 through \(UserData.count).")

    }

    name = try container.decode(String.self, forKey: .name)
    title = try container.decode(String.self, forKey: .title)
    summary = try container.decode(String.self, forKey: .description)
    sender = try container.decode(Sender.self, forKey: .sender)
    delivery = try container.decode(Delivery.self, forKey: .type)
    isExtended = try container.decode(Form.self, forKey: .form) == .extended
    command1 = try container.decode(ProfileByte.self, forKey: .command1).value
    command2 = try container.decodeIfPresent(ProfileByte.self, forKey: .command2)?.value
    fixedBytes = fixed.map { FixedUserDataByte(position: $0.byte, value: $0.value.value) }
    effect = try container.decodeIfPresent(String.self, forKey: .effect).map { CommandEffect(rawValue: $0) }
    isIdempotent = try container.decodeIfPresent(Bool.self, forKey: .idempotent)
    fromEngine = try container.decodeIfPresent(Engine.self, forKey: .fromEngine)?.engine
    extendedFrom = try container.decodeIfPresent(Engine.self, forKey: .extendedFrom)?.engine
    seenOn = try container.decodeIfPresent([SeenDevice].self, forKey: .seenOn) ?? []
    verification = try container.decodeIfPresent(Verification.self, forKey: .verification) ?? .documented
    sources = try container.decode([String].self, forKey: .sources)

  }

}

extension ProtocolMessage.SeenDevice: Decodable {

  private enum CodingKeys: String, CodingKey {

    case category
    case subcategory
    case firmware

  }

  /// Decodes a device from the catalog's JSON.
  ///
  /// - Parameter decoder: The decoder to read from.
  /// - Throws: `DecodingError` if a byte isn't written as `0x` and two hexadecimal digits.
  public init(from decoder: any Decoder) throws {

    let container = try decoder.container(keyedBy: CodingKeys.self)

    category = DeviceCategory(rawValue: try container.decode(ProfileByte.self, forKey: .category).value)
    subcategory = DeviceSubcategory(rawValue: try container.decode(ProfileByte.self, forKey: .subcategory).value)
    firmware = FirmwareVersion(rawValue: try container.decode(ProfileByte.self, forKey: .firmware).value)

  }

}
