/// One command of the Insteon protocol, defined once: its name, its bytes, the categories its
/// number belongs to and where that is written down.
///
/// Names, message types and categories follow the command tables of the Insteon Developer's Guide,
/// and a command missing there comes from a later Insteon document. A command number alone isn't
/// enough to name a command: one number belongs to several commands, told apart by the message's
/// type and the category of the device. cmd1 `0x45` in a standard-length direct message is
/// Flash LED for lighting, Sprinkler Get Program Request for irrigation and I/O Output On for
/// sensors and actuators.
///
/// The Insteon device catalog's `protocol/commands.json` lists the same commands for a core in any
/// language, and the definitions are tested against a copy of it.
///
/// A definition says what a command is, not which devices take it. That depends on the product
/// and its firmware, and comes from the Insteon device catalog. So do the meanings of values that
/// differ by product, such as the flags of Set Operating Flags.
///
/// FX Commands, cmd1 `0xF0` and above, aren't defined here: each maker chooses what they mean, so
/// the Insteon device catalog holds them with the products that have them.
///
/// ```swift
/// CommandDefinition.lightOn.title        // "Light On"
/// CommandDefinition.lightOn.command1     // 0x11
/// ```
public struct CommandDefinition: Hashable, Sendable {

  /// The type of message that carries a command, each with command numbers of its own.
  public enum MessageType: Hashable, Sendable {

    /// A standard-length direct message, to one device.
    case standardDirect

    /// An extended-length direct message, to one device.
    case extendedDirect

    /// An ALL-Link broadcast to a group, and the cleanups that follow it.
    case allLink

    /// A broadcast to every device in range.
    case broadcast

  }

  /// Which devices must support a command.
  public enum Requirement: Hashable, Sendable {

    /// Every device.
    case allDevices

    /// Every device that meets a condition, such as running i2, which the command's description
    /// gives.
    case someDevices

    /// Every device in the command's categories.
    case category

    /// None.
    case optional

  }

  /// How sure a definition is.
  public enum Certainty: Hashable, Sendable {

    /// An Insteon document gives it.
    case documented

    /// No document states all of it.
    case inferred

    /// Insteon's documents disagree.
    case conflicting

  }

  /// What the To address of a broadcast or an ALL-Link broadcast holds.
  public enum ToAddress: Hashable, Sendable {

    /// The sender's category, subcategory and firmware version.
    case identity

    /// `00.00.00`.
    case zero

    /// The ALL-Link group, in the low byte.
    case group

    /// The command, the member count and the group, as a Cleanup Report gives them.
    case groupReport

  }

  /// An Insteon document that defines commands.
  public enum Source: Hashable, Sendable {

    /// The Insteon Developer's Guide (2009), chapter 8, Insteon Command Set Tables.
    case developersGuide

    /// The Insteon Firmware Update i2CS Developer Notes.
    case i2csDeveloperNotes

    /// The i3 Paddle/Dial (Insteon Developer Documentation, October 2025).
    case i3DeveloperDocumentation

    /// The Micro Module Shutter Developer Notes.
    case shutterDeveloperNotes

    /// The FanLinc Developer Notes.
    case fanLincDeveloperNotes

    /// The On/Off Outlet Developer Notes.
    case outletDeveloperNotes

    /// The Siren Module Developer Notes.
    case sirenDeveloperNotes

    /// The Thermostat Developer Notes.
    case thermostatDeveloperNotes

    /// The Wireless Thermostat Developer Notes.
    case wirelessThermostatDeveloperNotes

    /// EZIOxx Advanced Details.
    case ezioAdvancedDetails

    /// The iMeter Developer Notes.
    case meterDeveloperNotes

    /// The Energy Display Developer Notes.
    case energyDisplayDeveloperNotes

  }

  /// The name for code and data to refer to, such as `lightOn`.
  public let name: String

  /// The name its document gives it, such as Light On.
  public let title: String

  /// The type of message that carries it.
  public let type: MessageType

  /// Its cmd1.
  public let command1: UInt8

  /// Its cmd2, or `nil` when cmd2 carries a value or isn't read.
  public let command2: UInt8?

  /// What the To address holds, or `nil` for a direct command and where no document says.
  public let toAddress: ToAddress?

  /// The categories its source defines it for, or `nil` for every category.
  ///
  /// A product in another category takes the command too where the product's own documents say so.
  public let categories: Set<DeviceCategory>?

  /// Which devices must support it, by the Insteon Developer's Guide.
  public let requirement: Requirement

  /// The earliest engine on which every device it's for takes it, or `nil` when that depends on
  /// the product.
  public let minimumEngine: InsteonEngine?

  /// The earliest engine that takes the standard command only as an extended one, with the same
  /// cmd1 and cmd2 and a checksum, or `nil` when none does.
  public let extendedFrom: InsteonEngine?

  /// Whether its source says not to use it.
  public let isDeprecated: Bool

  /// How sure the definition is.
  public let certainty: Certainty

  /// The documents it was checked against.
  public let sources: [Source]

  init(
    name: String,
    title: String,
    type: MessageType,
    command1: UInt8,
    command2: UInt8? = nil,
    toAddress: ToAddress? = nil,
    categories: Set<DeviceCategory>? = nil,
    requirement: Requirement = .optional,
    minimumEngine: InsteonEngine? = nil,
    extendedFrom: InsteonEngine? = nil,
    isDeprecated: Bool = false,
    certainty: Certainty = .documented,
    sources: [Source] = [.developersGuide]
  ) {

    self.name = name
    self.title = title
    self.type = type
    self.command1 = command1
    self.command2 = command2
    self.toAddress = toAddress
    self.categories = categories
    self.requirement = requirement
    self.minimumEngine = minimumEngine
    self.extendedFrom = extendedFrom
    self.isDeprecated = isDeprecated
    self.certainty = certainty
    self.sources = sources

  }

  /// Every command defined.
  public static let all = standardDirect + extendedDirect + allLink + broadcast

  /// The command's bytes, with `value` as cmd2 unless the definition fixes it.
  func command(_ value: UInt8 = 0x00) -> Command {

    Command(command1: command1, command2: command2 ?? value)

  }

}
