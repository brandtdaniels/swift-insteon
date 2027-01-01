// MARK: - The commands of extended-length direct messages

extension CommandDefinition {

  /// Answers Product Data Request with the product key, category and subcategory. Required of
  /// devices made after February 1, 2007.
  public static let productDataResponse = CommandDefinition(
    name: "productDataResponse",
    title: "Product Data Response",
    type: .extendedDirect,
    command1: 0x03,
    command2: 0x00,
    requirement: .someDevices,
    isSeenOnHardware: true
  )

  /// Answers FX Username Request. Only devices that take FX Commands need it.
  public static let fxUsernameResponse = CommandDefinition(
    name: "fxUsernameResponse",
    title: "FX Username Response",
    type: .extendedDirect,
    command1: 0x03,
    command2: 0x01,
    requirement: .someDevices
  )

  /// Answers Device Text String Request.
  public static let deviceTextStringResponse = CommandDefinition(
    name: "deviceTextStringResponse",
    title: "Device Text String Response",
    type: .extendedDirect,
    command1: 0x03,
    command2: 0x02
  )

  /// Sets the text that describes the device.
  public static let setDeviceTextString = CommandDefinition(
    name: "setDeviceTextString",
    title: "Set Device Text String",
    type: .extendedDirect,
    command1: 0x03,
    command2: 0x03
  )

  /// Sets the direct command a responder carries out in place of an ALL-Link alias command.
  public static let setAllLinkCommandAlias = CommandDefinition(
    name: "setAllLinkCommandAlias",
    title: "Set ALL-Link Command Alias",
    type: .extendedDirect,
    command1: 0x03,
    command2: 0x04
  )

  /// Carries D1 through D14 of an extended substitute, after Set ALL-Link Command Alias.
  public static let setAllLinkCommandAliasExtendedData = CommandDefinition(
    name: "setAllLinkCommandAliasExtendedData",
    title: "Set ALL-Link Command Alias Extended Data",
    type: .extendedDirect,
    command1: 0x03,
    command2: 0x05
  )

  /// Moves a block of memory; cmd2 says which part of the transfer a message is.
  public static let blockDataTransfer = CommandDefinition(
    name: "blockDataTransfer",
    title: "Block Data Transfer",
    type: .extendedDirect,
    command1: 0x2A
  )

  /// Reads or writes the settings its user data names. What each means depends on the product. The
  /// Insteon Developer's Guide defines cmd2 `0x00`.
  public static let extendedSetGet = CommandDefinition(
    name: "extendedSetGet",
    title: "Extended Set/Get",
    type: .extendedDirect,
    command1: 0x2E,
    categories: [0x00, 0x01, 0x02],
    minimumEngine: .i2,
    isSeenOnHardware: true
  )

  /// Reads or writes a record of the device's ALL-Link database, or carries one in answer. D2 says
  /// which. The Insteon Developer's Guide requires it of i2 devices.
  public static let readWriteAllLinkDatabase = CommandDefinition(
    name: "readWriteAllLinkDatabase",
    title: "Read/Write ALL-Link Database",
    type: .extendedDirect,
    command1: 0x2F,
    command2: 0x00,
    requirement: .someDevices,
    minimumEngine: .i2,
    isSeenOnHardware: true
  )

  /// Makes the device send an ALL-Link command to one of its groups.
  public static let triggerAllLinkCommand = CommandDefinition(
    name: "triggerAllLinkCommand",
    title: "Trigger ALL-Link Command",
    type: .extendedDirect,
    command1: 0x30,
    command2: 0x00,
    categories: [0x01, 0x02],
    minimumEngine: .i2
  )

  /// Writes the program in cmd2.
  public static let setSprinklerProgram = CommandDefinition(
    name: "setSprinklerProgram",
    title: "Set Sprinkler Program",
    type: .extendedDirect,
    command1: 0x40,
    categories: [0x04]
  )

  /// Answers Sprinkler Get Program Request.
  public static let sprinklerGetProgramResponse = CommandDefinition(
    name: "sprinklerGetProgramResponse",
    title: "Sprinkler Get Program Response",
    type: .extendedDirect,
    command1: 0x41,
    categories: [0x04]
  )

  /// Sets the nominal value of the sensor in cmd2.
  public static let ioSetSensorNominal = CommandDefinition(
    name: "ioSetSensorNominal",
    title: "I/O Set Sensor Nominal",
    type: .extendedDirect,
    command1: 0x4B,
    categories: [0x07]
  )

  /// Answers I/O Alarm Data Request.
  public static let ioAlarmDataResponse = CommandDefinition(
    name: "ioAlarmDataResponse",
    title: "I/O Alarm Data Response",
    type: .extendedDirect,
    command1: 0x4C,
    command2: 0x00,
    categories: [0x07]
  )

  /// Sets a pool device's temperature.
  public static let poolSetDeviceTemperature = CommandDefinition(
    name: "poolSetDeviceTemperature",
    title: "Pool Set Device Temperature",
    type: .extendedDirect,
    command1: 0x50,
    command2: 0x00,
    categories: [0x06]
  )

  /// Sets a pool device's hysteresis.
  public static let poolSetDeviceHysteresis = CommandDefinition(
    name: "poolSetDeviceHysteresis",
    title: "Pool Set Device Hysteresis",
    type: .extendedDirect,
    command1: 0x50,
    command2: 0x01,
    categories: [0x06]
  )

  /// Raises the temperature setting of the zone in cmd2.
  public static let thermostatZoneTemperatureUp = CommandDefinition(
    name: "thermostatZoneTemperatureUp",
    title: "Thermostat Zone Temperature Up",
    type: .extendedDirect,
    command1: 0x68,
    categories: [0x05]
  )

  /// Lowers the temperature setting of the zone in cmd2.
  public static let thermostatZoneTemperatureDown = CommandDefinition(
    name: "thermostatZoneTemperatureDown",
    title: "Thermostat Zone Temperature Down",
    type: .extendedDirect,
    command1: 0x69,
    categories: [0x05]
  )

  /// Sets the cool setpoint and deadband of the zone in cmd2.
  public static let thermostatSetZoneCoolSetpoint = CommandDefinition(
    name: "thermostatSetZoneCoolSetpoint",
    title: "Thermostat Set Zone Cool Setpoint",
    type: .extendedDirect,
    command1: 0x6C,
    categories: [0x05]
  )

  /// Sets the heat setpoint and deadband of the zone in cmd2.
  public static let thermostatSetZoneHeatSetpoint = CommandDefinition(
    name: "thermostatSetZoneHeatSetpoint",
    title: "Thermostat Set Zone Heat Setpoint",
    type: .extendedDirect,
    command1: 0x6D,
    categories: [0x05]
  )

  /// Light On with user data, where D1 selects the load of a product that has two.
  public static let extendedLightOn = CommandDefinition(
    name: "extendedLightOn",
    title: "Light On",
    type: .extendedDirect,
    command1: 0x11,
    categories: [0x01, 0x02],
    sources: [.fanLincDeveloperNotes, .outletDeveloperNotes]
  )

  /// Light Off with user data, where D1 selects the load of a product that has two.
  public static let extendedLightOff = CommandDefinition(
    name: "extendedLightOff",
    title: "Light Off",
    type: .extendedDirect,
    command1: 0x13,
    categories: [0x01, 0x02],
    sources: [.fanLincDeveloperNotes, .outletDeveloperNotes]
  )

  /// Set Operating Flags with user data, which carries a checksum. What each value of cmd2 means
  /// depends on the product.
  public static let extendedSetOperatingFlags = CommandDefinition(
    name: "extendedSetOperatingFlags",
    title: "Set Operating Flags",
    type: .extendedDirect,
    command1: 0x20,
    sources: [.i3DeveloperDocumentation, .sirenDeveloperNotes, .thermostatDeveloperNotes, .wirelessThermostatDeveloperNotes]
  )

  /// Resets every property to its factory value. The document's heading gives cmd1 `0x34`; its
  /// table and example give `0x36`.
  public static let factoryReset = CommandDefinition(
    name: "factoryReset",
    title: "Factory Reset",
    type: .extendedDirect,
    command1: 0x36,
    command2: 0x00,
    categories: [0x01],
    certainty: .conflicting,
    sources: [.i3DeveloperDocumentation]
  )

  /// Reads or writes which meter an energy display shows in each of its groups. It has the cmd1 of
  /// Read/Write ALL-Link Database, and no part in that database.
  public static let meterID = CommandDefinition(
    name: "meterID",
    title: "Meter ID",
    type: .extendedDirect,
    command1: 0x2F,
    command2: 0x01,
    categories: [0x09],
    sources: [.energyDisplayDeveloperNotes]
  )

  /// Sets how long each output of an input and output module stays on.
  public static let setOutputTimers = CommandDefinition(
    name: "setOutputTimers",
    title: "Set Output Timers",
    type: .extendedDirect,
    command1: 0x4D,
    command2: 0x00,
    categories: [0x07],
    sources: [.ezioAdvancedDetails]
  )

  /// Asks a power meter for its power and energy.
  public static let getMeterStatus = CommandDefinition(
    name: "getMeterStatus",
    title: "Get iMeter Status",
    type: .extendedDirect,
    command1: 0x82,
    command2: 0x00,
    categories: [0x09],
    sources: [.meterDeveloperNotes]
  )

  /// Every command defined for an extended-length direct message.
  static let extendedDirect: [CommandDefinition] = [
    .productDataResponse,
    .fxUsernameResponse,
    .deviceTextStringResponse,
    .setDeviceTextString,
    .setAllLinkCommandAlias,
    .setAllLinkCommandAliasExtendedData,
    .blockDataTransfer,
    .extendedSetGet,
    .readWriteAllLinkDatabase,
    .triggerAllLinkCommand,
    .setSprinklerProgram,
    .sprinklerGetProgramResponse,
    .ioSetSensorNominal,
    .ioAlarmDataResponse,
    .poolSetDeviceTemperature,
    .poolSetDeviceHysteresis,
    .thermostatZoneTemperatureUp,
    .thermostatZoneTemperatureDown,
    .thermostatSetZoneCoolSetpoint,
    .thermostatSetZoneHeatSetpoint,
    .extendedLightOn,
    .extendedLightOff,
    .extendedSetOperatingFlags,
    .factoryReset,
    .meterID,
    .setOutputTimers,
    .getMeterStatus,
  ]

}
