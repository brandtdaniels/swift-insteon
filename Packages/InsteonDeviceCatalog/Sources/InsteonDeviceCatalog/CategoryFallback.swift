import InsteonProtocol

/// The group type and standard commands a device gets from its category when the catalog's
/// profile gives no group types, as the Insteon Developer's Guide gives them for lighting
/// control: one group, group 1, that dims or switches, controlled with Light On, Light Off and
/// Light Status Request.
///
/// Code that controls a device reads this instead of deciding from the category itself:
///
/// ```swift
/// guard let fallback = CategoryFallback(for: description.category) else {
///   return // The category says nothing about how to control the device.
/// }
///
/// fallback.groupType.actions // On and Off
/// ```
public struct CategoryFallback: Hashable, Sendable {

  /// The type of the device's one group.
  public let groupType: GroupType

  /// The standard commands the group type's actions and state name.
  public let standardCommands: [DeviceStandardCommand]

  /// The fallback for a category, as ``GroupType/Kind/fallback(for:)`` gives its kind.
  ///
  /// - Parameter category: The category the device reported.
  /// - Returns: `nil` for a category that isn't dimmable or switched lighting control.
  public init?(for category: DeviceCategory) {

    switch GroupType.Kind.fallback(for: category) {
    case .dimmer?:
      self.init(groupType: Self.dimmer, standardCommands: Self.dimmerCommands)
    case .relay?:
      self.init(groupType: Self.relay, standardCommands: Self.relayCommands)
    default:
      return nil
    }

  }

  private init(groupType: GroupType, standardCommands: [DeviceStandardCommand]) {

    self.groupType = groupType
    self.standardCommands = standardCommands

  }

  /// The name of the action that turns the group on, as code that controls a device names it.
  private static let onAction: SettingName = "on"

  /// The name of the action that turns the group off, as code that controls a device names it.
  private static let offAction: SettingName = "off"

  private static let lightOn: SettingName = "lightOn"

  private static let lightOff: SettingName = "lightOff"

  private static let readStatus: SettingName = "readStatus"

  /// Light On, with the level in cmd2.
  private static let lightOnCommand = DeviceStandardCommand(
    name: lightOn,
    summary: "Turns the load on to the level in cmd2.",
    command1: StandardDirectCommand.on(level: 0xFF).command.command1,
    command2: .parameter(MessageField(name: "onLevel", summary: "The level to go to.", location: .command2, range: 0...255))
  )

  /// Light Off.
  private static let lightOffCommand = DeviceStandardCommand(
    name: lightOff,
    summary: "Turns the load off.",
    command1: StandardDirectCommand.off.command.command1,
    command2: .fixed(StandardDirectCommand.off.command.command2)
  )

  /// Light Status Request, whose acknowledgment carries the level in cmd2.
  private static func readStatusCommand(reply: MessageField) -> DeviceStandardCommand {

    DeviceStandardCommand(
      name: readStatus,
      summary: "Reads the load's level.",
      command1: StandardDirectCommand.statusRequest().command.command1,
      command2: .fixed(StandardDirectCommand.statusRequest().command.command2),
      reply: reply
    )

  }

  private static let dimmerCommands: [DeviceStandardCommand] = [
    lightOnCommand,
    lightOffCommand,
    readStatusCommand(reply: MessageField(
      name: "onLevel",
      summary: "The load's level.",
      location: .command2,
      kind: .number(isSigned: false, scale: 100.0 / 255.0, unit: .percent)
    ))
  ]

  private static let relayCommands: [DeviceStandardCommand] = [
    lightOnCommand,
    lightOffCommand,
    readStatusCommand(reply: MessageField(name: "onLevel", summary: "0x00 when off.", location: .command2))
  ]

  /// A load that dims.
  private static let dimmer = GroupType(
    name: "light",
    label: "Light",
    kind: .dimmer,
    state: GroupType.State(command: readStatus),
    actions: [
      GroupType.Action(name: onAction, label: "On", command: lightOn),
      GroupType.Action(name: offAction, label: "Off", command: lightOff)
    ]
  )

  /// A load switched on and off.
  private static let relay = GroupType(
    name: "load",
    label: "Load",
    kind: .relay,
    state: GroupType.State(
      command: readStatus,
      ranges: [
        GroupType.State.Range(values: 0x00...0x00, label: "Off"),
        GroupType.State.Range(values: 0x01...0xFF, label: "On")
      ]
    ),
    actions: [
      GroupType.Action(name: onAction, label: "On", command: lightOn, value: 0xFF),
      GroupType.Action(name: offAction, label: "Off", command: lightOff)
    ]
  )

}

extension GroupType.Kind {

  /// The kind to assume for a device's main group when the catalog doesn't give one, from the
  /// device's category.
  ///
  /// - Parameter category: The category the device reported.
  /// - Returns: ``GroupType/Kind/dimmer`` for dimmable lighting control, `0x01`,
  ///   ``GroupType/Kind/relay`` for switched lighting control, `0x02`, and otherwise `nil`.
  public static func fallback(for category: DeviceCategory) -> GroupType.Kind? {

    switch category {
    case .dimmableLightingControl:
      return .dimmer
    case .switchedLightingControl:
      return .relay
    default:
      return nil
    }

  }

}

extension DeviceDescription {

  /// Whether the device is a light or a switched load that takes its state as its on-level
  /// when it links as a responder, so turning it fully on with Light On first is safe and
  /// makes the link turn it fully on.
  ///
  /// It's `true` only when the catalog has a profile for the identity and the category is
  /// dimmable lighting control, `0x01`, or switched lighting control, `0x02`. Light On
  /// switches any other device's load too, such as an I/O module's relay wired to a garage
  /// door, a lock or a valve, so those are `false`, and so is a device the catalog doesn't
  /// have. A group's kind doesn't tell them apart, since an I/O module's outputs are relays
  /// too. A device that isn't turned on first links with whatever on-level it captures.
  public var setsOnLevelFromLoadWhenLinked: Bool {

    guard profile != nil else {

      return false

    }

    return category == .dimmableLightingControl || category == .switchedLightingControl

  }

}
