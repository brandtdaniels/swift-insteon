// MARK: - The commands of broadcasts

extension CommandDefinition {

  /// Identifies a device that can respond: its SET button was held, or it answers ID Request. Every
  /// device sends this or SET Button Pressed Controller.
  public static let setButtonPressedResponder = CommandDefinition(
    name: "setButtonPressedResponder",
    title: "SET Button Pressed Responder",
    type: .broadcast,
    command1: 0x01,
    toAddress: .identity,
    requirement: .someDevices
  )

  /// Identifies a device that only controls, which the Insteon Developer's Guide requires of such a
  /// device.
  public static let setButtonPressedController = CommandDefinition(
    name: "setButtonPressedController",
    title: "SET Button Pressed Controller",
    type: .broadcast,
    command1: 0x02,
    toAddress: .identity,
    requirement: .someDevices
  )

  /// Says in cmd2 which powerline phase a dual-band device is on, to devices in radio range.
  public static let testPowerlinePhase = CommandDefinition(
    name: "testPowerlinePhase",
    title: "Test Powerline Phase",
    type: .broadcast,
    command1: 0x03,
    toAddress: .identity
  )

  /// Shows which devices are in radio range of an i3 device. It has the cmd1 and cmd2 of Test
  /// Powerline Phase; its To address, `00.00.00`, tells it apart, which no device has shown.
  public static let testRadio = CommandDefinition(
    name: "testRadio",
    title: "Test RF",
    type: .broadcast,
    command1: 0x03,
    command2: 0x00,
    toAddress: .zero,
    certainty: .inferred,
    sources: [.i3DeveloperDocumentation]
  )

  /// Shows that a battery-powered device still works; cmd2 is its battery level. The
  /// Insteon Developer's Guide requires it of one handheld controller.
  public static let heartbeat = CommandDefinition(
    name: "heartbeat",
    title: "Heartbeat",
    type: .broadcast,
    command1: 0x04,
    toAddress: .identity,
    categories: [0x00],
    requirement: .someDevices
  )

  /// Says that a device's status changed, once an operating flag enables it.
  public static let statusChanged = CommandDefinition(
    name: "statusChanged",
    title: "Device Status Changed",
    type: .broadcast,
    command1: 0x27,
    toAddress: .identity
  )

  /// Reports where a SALad program being debugged is. Only devices that run SALad need it.
  public static let saladDebugReport = CommandDefinition(
    name: "saladDebugReport",
    title: "SALad Debug Report",
    type: .broadcast,
    command1: 0x49,
    requirement: .someDevices
  )

  /// Says what the checksum of an i3 device's ALL-Link database is.
  public static let databaseChecksum = CommandDefinition(
    name: "databaseChecksum",
    title: "Database Checksum",
    type: .broadcast,
    command1: 0x3A,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Every command defined for a broadcast.
  static let broadcast: [CommandDefinition] = [
    .setButtonPressedResponder,
    .setButtonPressedController,
    .testPowerlinePhase,
    .testRadio,
    .heartbeat,
    .statusChanged,
    .saladDebugReport,
    .databaseChecksum,
  ]

}
