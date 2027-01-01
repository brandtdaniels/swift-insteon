// MARK: - The commands of standard-length direct messages

extension CommandDefinition {

  /// Tells a responder to join the sender's group, during SET button linking.
  public static let assignToAllLinkGroup = CommandDefinition(
    name: "assignToAllLinkGroup",
    title: "Assign to ALL-Link Group",
    type: .standardDirect,
    command1: 0x01,
    requirement: .allDevices,
    minimumEngine: .i1
  )

  /// Tells a responder to leave the sender's group.
  public static let deleteFromAllLinkGroup = CommandDefinition(
    name: "deleteFromAllLinkGroup",
    title: "Delete from ALL-Link Group",
    type: .standardDirect,
    command1: 0x02,
    requirement: .allDevices,
    minimumEngine: .i1
  )

  /// Asks for the device's product data. The Insteon Developer's Guide requires it of devices made
  /// after February 1, 2007, and not every device answers.
  public static let productDataRequest = CommandDefinition(
    name: "productDataRequest",
    title: "Product Data Request",
    type: .standardDirect,
    command1: 0x03,
    command2: 0x00,
    requirement: .someDevices,
    isSeenOnHardware: true
  )

  /// Asks for the username that FX Commands are matched by. Only devices that take FX Commands need
  /// it.
  public static let fxUsernameRequest = CommandDefinition(
    name: "fxUsernameRequest",
    title: "FX Username Request",
    type: .standardDirect,
    command1: 0x03,
    command2: 0x01,
    requirement: .someDevices
  )

  /// Asks for the text that describes the device.
  public static let deviceTextStringRequest = CommandDefinition(
    name: "deviceTextStringRequest",
    title: "Device Text String Request",
    type: .standardDirect,
    command1: 0x03,
    command2: 0x02
  )

  /// Takes the device out of linking or unlinking mode. The Insteon Developer's Guide reserves cmd1
  /// `0x08`, and later documents disagree on which devices take it; the library sends it from i2.
  public static let exitLinkingMode = CommandDefinition(
    name: "exitLinkingMode",
    title: "Exit Linking Mode",
    type: .standardDirect,
    command1: 0x08,
    command2: 0x00,
    minimumEngine: .i2,
    certainty: .conflicting,
    sources: [.i3DeveloperDocumentation, .developersGuide]
  )

  /// Puts the device into linking mode for a group, as holding its SET button does. i1 devices
  /// don't take it.
  public static let enterLinkingMode = CommandDefinition(
    name: "enterLinkingMode",
    title: "Enter Linking Mode",
    type: .standardDirect,
    command1: 0x09,
    requirement: .allDevices,
    minimumEngine: .i2,
    isSeenOnHardware: true,
    sources: [.developersGuide, .i2csDeveloperNotes]
  )

  /// Puts the device into unlinking mode for a group. i1 devices don't take it.
  public static let enterUnlinkingMode = CommandDefinition(
    name: "enterUnlinkingMode",
    title: "Enter Unlinking Mode",
    type: .standardDirect,
    command1: 0x0A,
    requirement: .allDevices,
    minimumEngine: .i2,
    isSeenOnHardware: true
  )

  /// Asks which Insteon engine the device runs; the acknowledgment's cmd2 names it.
  public static let getEngineVersion = CommandDefinition(
    name: "getEngineVersion",
    title: "Get Insteon Engine Version",
    type: .standardDirect,
    command1: 0x0D,
    command2: 0x00,
    requirement: .allDevices,
    minimumEngine: .i1,
    isSeenOnHardware: true,
    sources: [.developersGuide, .i2csDeveloperNotes]
  )

  /// Checks that the device answers.
  public static let ping = CommandDefinition(
    name: "ping",
    title: "Ping",
    type: .standardDirect,
    command1: 0x0F,
    command2: 0x00,
    requirement: .allDevices,
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Asks the device to identify itself with a SET Button Pressed broadcast.
  public static let idRequest = CommandDefinition(
    name: "idRequest",
    title: "ID Request",
    type: .standardDirect,
    command1: 0x10,
    command2: 0x00,
    requirement: .allDevices,
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Turns a light on, at the level in cmd2 and its saved ramp rate if it dims.
  public static let lightOn = CommandDefinition(
    name: "lightOn",
    title: "Light On",
    type: .standardDirect,
    command1: 0x11,
    categories: [0x01, 0x02],
    requirement: .category,
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Turns a light on at once.
  public static let lightOnFast = CommandDefinition(
    name: "lightOnFast",
    title: "Light On Fast",
    type: .standardDirect,
    command1: 0x12,
    categories: [0x01, 0x02],
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Turns a light off, at its saved ramp rate if it dims.
  public static let lightOff = CommandDefinition(
    name: "lightOff",
    title: "Light Off",
    type: .standardDirect,
    command1: 0x13,
    categories: [0x01, 0x02],
    requirement: .category,
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Turns a light off at once.
  public static let lightOffFast = CommandDefinition(
    name: "lightOffFast",
    title: "Light Off Fast",
    type: .standardDirect,
    command1: 0x14,
    categories: [0x01, 0x02],
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Brightens a light by one of its 32 steps.
  public static let lightBrightenOneStep = CommandDefinition(
    name: "lightBrightenOneStep",
    title: "Light Brighten One Step",
    type: .standardDirect,
    command1: 0x15,
    categories: [0x01],
    requirement: .category,
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Dims a light by one of its 32 steps.
  public static let lightDimOneStep = CommandDefinition(
    name: "lightDimOneStep",
    title: "Light Dim One Step",
    type: .standardDirect,
    command1: 0x16,
    categories: [0x01],
    requirement: .category,
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Starts brightening or dimming a light; cmd2 is the direction.
  public static let lightStartManualChange = CommandDefinition(
    name: "lightStartManualChange",
    title: "Light Start Manual Change",
    type: .standardDirect,
    command1: 0x17,
    categories: [0x01],
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Stops a manual change.
  public static let lightStopManualChange = CommandDefinition(
    name: "lightStopManualChange",
    title: "Light Stop Manual Change",
    type: .standardDirect,
    command1: 0x18,
    categories: [0x01],
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Asks for a light's level. Some products answer with other states when cmd2 isn't `0x00`.
  public static let lightStatusRequest = CommandDefinition(
    name: "lightStatusRequest",
    title: "Light Status Request",
    type: .standardDirect,
    command1: 0x19,
    categories: [0x01, 0x02],
    minimumEngine: .i1,
    isSeenOnHardware: true
  )

  /// Asks for the flags cmd2 names. What each flag means depends on the product.
  public static let getOperatingFlags = CommandDefinition(
    name: "getOperatingFlags",
    title: "Get Operating Flags",
    type: .standardDirect,
    command1: 0x1F,
    categories: [0x00, 0x01, 0x02],
    minimumEngine: .i2,
    isSeenOnHardware: true
  )

  /// Alters the flag cmd2 names. What each value means depends on the product.
  public static let setOperatingFlags = CommandDefinition(
    name: "setOperatingFlags",
    title: "Set Operating Flags",
    type: .standardDirect,
    command1: 0x20,
    categories: [0x00, 0x01, 0x02],
    minimumEngine: .i2,
    isSeenOnHardware: true
  )

  /// Sets a light to a level at the next zero crossing.
  public static let lightInstantChange = CommandDefinition(
    name: "lightInstantChange",
    title: "Light Instant Change",
    type: .standardDirect,
    command1: 0x21,
    categories: [0x01],
    isSeenOnHardware: true
  )

  /// Says that a light was turned off by hand.
  public static let lightManuallyTurnedOff = CommandDefinition(
    name: "lightManuallyTurnedOff",
    title: "Light Manually Turned Off",
    type: .standardDirect,
    command1: 0x22,
    categories: [0x01, 0x02]
  )

  /// Says that a light was turned on by hand.
  public static let lightManuallyTurnedOn = CommandDefinition(
    name: "lightManuallyTurnedOn",
    title: "Light Manually Turned On",
    type: .standardDirect,
    command1: 0x23,
    categories: [0x01, 0x02]
  )

  /// Makes a keypad read values that were poked into its memory.
  public static let rereadInitValues = CommandDefinition(
    name: "rereadInitValues",
    title: "Reread Init Values",
    type: .standardDirect,
    command1: 0x24,
    categories: [0x01, 0x02],
    isDeprecated: true
  )

  /// Makes the device act as if its SET button were tapped; cmd2 is once or twice.
  public static let remoteSetButtonTap = CommandDefinition(
    name: "remoteSetButtonTap",
    title: "Remote SET Button Tap",
    type: .standardDirect,
    command1: 0x25,
    categories: [0x01]
  )

  /// Updates the lights of a companion switch to a level.
  public static let lightSetStatus = CommandDefinition(
    name: "lightSetStatus",
    title: "Light Set Status",
    type: .standardDirect,
    command1: 0x27,
    categories: [0x01]
  )

  /// Sets the high byte of the memory address to peek or poke.
  public static let setAddressMSB = CommandDefinition(
    name: "setAddressMSB",
    title: "Set Address MSB",
    type: .standardDirect,
    command1: 0x28,
    isDeprecated: true
  )

  /// Writes one byte to the address set before.
  public static let pokeOneByte = CommandDefinition(
    name: "pokeOneByte",
    title: "Poke One Byte",
    type: .standardDirect,
    command1: 0x29,
    isDeprecated: true
  )

  /// Reads one byte of memory; cmd2 is the low byte of its address.
  public static let peekOneByte = CommandDefinition(
    name: "peekOneByte",
    title: "Peek One Byte",
    type: .standardDirect,
    command1: 0x2B,
    isDeprecated: true
  )

  /// Reads one byte of a tabletop controller's internal memory.
  public static let peekOneByteInternal = CommandDefinition(
    name: "peekOneByteInternal",
    title: "Peek One Byte Internal",
    type: .standardDirect,
    command1: 0x2C,
    isDeprecated: true
  )

  /// Writes one byte of a tabletop controller's internal memory.
  public static let pokeOneByteInternal = CommandDefinition(
    name: "pokeOneByteInternal",
    title: "Poke One Byte Internal",
    type: .standardDirect,
    command1: 0x2D,
    isDeprecated: true
  )

  /// Turns a light on at the level and ramp rate that share cmd2.
  public static let lightOnAtRampRate = CommandDefinition(
    name: "lightOnAtRampRate",
    title: "Light On at Ramp Rate",
    type: .standardDirect,
    command1: 0x2E,
    categories: [0x01],
    isSeenOnHardware: true
  )

  /// Turns a light off at the ramp rate in cmd2. The Insteon Developer's Guide reserves cmd1
  /// `0x2F`.
  public static let lightOffAtRampRate = CommandDefinition(
    name: "lightOffAtRampRate",
    title: "Light Off at Ramp Rate",
    type: .standardDirect,
    command1: 0x2F,
    categories: [0x01, 0x02, 0x0E],
    isSeenOnHardware: true,
    certainty: .conflicting,
    sources: [.shutterDeveloperNotes, .developersGuide]
  )

  /// Makes the device beep, if it has a beeper. The Insteon Developer's Guide reserves cmd1 `0x30`.
  public static let beep = CommandDefinition(
    name: "beep",
    title: "Beep",
    type: .standardDirect,
    command1: 0x30,
    isSeenOnHardware: true,
    certainty: .conflicting,
    sources: [.i3DeveloperDocumentation, .shutterDeveloperNotes, .developersGuide]
  )

  /// Opens the valve in cmd2.
  public static let sprinklerValveOn = CommandDefinition(
    name: "sprinklerValveOn",
    title: "Sprinkler Valve On",
    type: .standardDirect,
    command1: 0x40,
    categories: [0x04]
  )

  /// Closes the valve in cmd2.
  public static let sprinklerValveOff = CommandDefinition(
    name: "sprinklerValveOff",
    title: "Sprinkler Valve Off",
    type: .standardDirect,
    command1: 0x41,
    categories: [0x04]
  )

  /// Starts the program in cmd2.
  public static let sprinklerProgramOn = CommandDefinition(
    name: "sprinklerProgramOn",
    title: "Sprinkler Program On",
    type: .standardDirect,
    command1: 0x42,
    categories: [0x04]
  )

  /// Stops the program in cmd2.
  public static let sprinklerProgramOff = CommandDefinition(
    name: "sprinklerProgramOff",
    title: "Sprinkler Program Off",
    type: .standardDirect,
    command1: 0x43,
    categories: [0x04]
  )

  /// Carries out the subcommand in cmd2, such as Get Valve Status.
  public static let sprinklerControl = CommandDefinition(
    name: "sprinklerControl",
    title: "Sprinkler Control",
    type: .standardDirect,
    command1: 0x44,
    categories: [0x04]
  )

  /// Starts or stops flashing the device's LED.
  public static let flashLED = CommandDefinition(
    name: "flashLED",
    title: "Flash LED",
    type: .standardDirect,
    command1: 0x45,
    categories: [0x01, 0x02]
  )

  /// Asks for the program in cmd2.
  public static let sprinklerGetProgramRequest = CommandDefinition(
    name: "sprinklerGetProgramRequest",
    title: "Sprinkler Get Program Request",
    type: .standardDirect,
    command1: 0x45,
    categories: [0x04]
  )

  /// Turns on the output in cmd2.
  public static let ioOutputOn = CommandDefinition(
    name: "ioOutputOn",
    title: "I/O Output On",
    type: .standardDirect,
    command1: 0x45,
    categories: [0x07]
  )

  /// Turns off the output in cmd2.
  public static let ioOutputOff = CommandDefinition(
    name: "ioOutputOff",
    title: "I/O Output Off",
    type: .standardDirect,
    command1: 0x46,
    categories: [0x07]
  )

  /// Asks for the alarm data.
  public static let ioAlarmDataRequest = CommandDefinition(
    name: "ioAlarmDataRequest",
    title: "I/O Alarm Data Request",
    type: .standardDirect,
    command1: 0x47,
    command2: 0x00,
    categories: [0x07]
  )

  /// Writes cmd2 to the output port.
  public static let ioWriteOutputPort = CommandDefinition(
    name: "ioWriteOutputPort",
    title: "I/O Write Output Port",
    type: .standardDirect,
    command1: 0x48,
    categories: [0x07]
  )

  /// Reads the input port; the acknowledgment's cmd2 holds it.
  public static let ioReadInputPort = CommandDefinition(
    name: "ioReadInputPort",
    title: "I/O Read Input Port",
    type: .standardDirect,
    command1: 0x49,
    command2: 0x00,
    categories: [0x07]
  )

  /// Reads the sensor in cmd2.
  public static let ioGetSensorValue = CommandDefinition(
    name: "ioGetSensorValue",
    title: "I/O Get Sensor Value",
    type: .standardDirect,
    command1: 0x4A,
    categories: [0x07]
  )

  /// Sets sensor 1's nominal value to cmd2.
  public static let ioSetSensor1NominalValue = CommandDefinition(
    name: "ioSetSensor1NominalValue",
    title: "I/O Set Sensor 1 Nominal Value",
    type: .standardDirect,
    command1: 0x4B,
    categories: [0x07]
  )

  /// Gives how far from nominal a sensor's alarm is; the sensor and the distance share cmd2.
  public static let ioGetSensorAlarmDelta = CommandDefinition(
    name: "ioGetSensorAlarmDelta",
    title: "I/O Get Sensor Alarm Delta",
    type: .standardDirect,
    command1: 0x4C,
    categories: [0x07]
  )

  /// Tells a controller that a fan's state changed.
  public static let fanStatusReport = CommandDefinition(
    name: "fanStatusReport",
    title: "Fan Status Report",
    type: .standardDirect,
    command1: 0x4C,
    categories: [0x05]
  )

  /// Writes cmd2 to the configuration port.
  public static let ioWriteConfigurationPort = CommandDefinition(
    name: "ioWriteConfigurationPort",
    title: "I/O Write Configuration Port",
    type: .standardDirect,
    command1: 0x4D,
    categories: [0x07]
  )

  /// Reads the configuration port; the acknowledgment's cmd2 holds it.
  public static let ioReadConfigurationPort = CommandDefinition(
    name: "ioReadConfigurationPort",
    title: "I/O Read Configuration Port",
    type: .standardDirect,
    command1: 0x4E,
    command2: 0x00,
    categories: [0x07]
  )

  /// Carries out the subcommand in cmd2, such as Status Request.
  public static let ioModuleControl = CommandDefinition(
    name: "ioModuleControl",
    title: "I/O Module Control",
    type: .standardDirect,
    command1: 0x4F,
    categories: [0x07]
  )

  /// Turns on the pool device in cmd2.
  public static let poolDeviceOn = CommandDefinition(
    name: "poolDeviceOn",
    title: "Pool Device On",
    type: .standardDirect,
    command1: 0x50,
    categories: [0x06]
  )

  /// Turns off the pool device in cmd2, or all of them.
  public static let poolDeviceOff = CommandDefinition(
    name: "poolDeviceOff",
    title: "Pool Device Off",
    type: .standardDirect,
    command1: 0x51,
    categories: [0x06]
  )

  /// Raises the temperature setting by half of cmd2.
  public static let poolTemperatureUp = CommandDefinition(
    name: "poolTemperatureUp",
    title: "Pool Temperature Up",
    type: .standardDirect,
    command1: 0x52,
    categories: [0x06]
  )

  /// Lowers the temperature setting by half of cmd2.
  public static let poolTemperatureDown = CommandDefinition(
    name: "poolTemperatureDown",
    title: "Pool Temperature Down",
    type: .standardDirect,
    command1: 0x53,
    categories: [0x06]
  )

  /// Carries out the subcommand in cmd2, such as Get Pool Mode.
  public static let poolControl = CommandDefinition(
    name: "poolControl",
    title: "Pool Control",
    type: .standardDirect,
    command1: 0x54,
    categories: [0x06]
  )

  /// Moves a door as cmd2 says, such as Raise Door.
  public static let doorMove = CommandDefinition(
    name: "doorMove",
    title: "Door Move",
    type: .standardDirect,
    command1: 0x58,
    categories: [0x0F]
  )

  /// Gives a door's state in cmd2.
  public static let doorStatusReport = CommandDefinition(
    name: "doorStatusReport",
    title: "Door Status Report",
    type: .standardDirect,
    command1: 0x59,
    categories: [0x0F]
  )

  /// Moves a window covering as cmd2 says, such as Open.
  public static let windowCovering = CommandDefinition(
    name: "windowCovering",
    title: "Window Covering",
    type: .standardDirect,
    command1: 0x60,
    categories: [0x0E]
  )

  /// Moves a window covering to the position in cmd2, from `0x00` closed to `0xFF` open.
  public static let windowCoveringPosition = CommandDefinition(
    name: "windowCoveringPosition",
    title: "Window Covering Position",
    type: .standardDirect,
    command1: 0x61,
    categories: [0x0E]
  )

  /// Raises the temperature setting by half of cmd2.
  public static let thermostatTemperatureUp = CommandDefinition(
    name: "thermostatTemperatureUp",
    title: "Thermostat Temperature Up",
    type: .standardDirect,
    command1: 0x68,
    categories: [0x05]
  )

  /// Lowers the temperature setting by half of cmd2.
  public static let thermostatTemperatureDown = CommandDefinition(
    name: "thermostatTemperatureDown",
    title: "Thermostat Temperature Down",
    type: .standardDirect,
    command1: 0x69,
    categories: [0x05]
  )

  /// Reads a zone's temperature, setpoint, deadband or humidity.
  public static let thermostatGetZoneInformation = CommandDefinition(
    name: "thermostatGetZoneInformation",
    title: "Thermostat Get Zone Information",
    type: .standardDirect,
    command1: 0x6A,
    categories: [0x05]
  )

  /// Carries out the subcommand in cmd2, such as Get Thermostat Mode.
  public static let thermostatControl = CommandDefinition(
    name: "thermostatControl",
    title: "Thermostat Control",
    type: .standardDirect,
    command1: 0x6B,
    categories: [0x05]
  )

  /// Sets the cool setpoint to half of cmd2.
  public static let thermostatSetCoolSetpoint = CommandDefinition(
    name: "thermostatSetCoolSetpoint",
    title: "Thermostat Set Cool Setpoint",
    type: .standardDirect,
    command1: 0x6C,
    categories: [0x05]
  )

  /// Sets the heat setpoint to half of cmd2.
  public static let thermostatSetHeatSetpoint = CommandDefinition(
    name: "thermostatSetHeatSetpoint",
    title: "Thermostat Set Heat Setpoint",
    type: .standardDirect,
    command1: 0x6D,
    categories: [0x05]
  )

  /// Says in cmd2 whether there is a leak, or how the battery is.
  public static let leakDetectorAnnounce = CommandDefinition(
    name: "leakDetectorAnnounce",
    title: "Leak Detector Announce",
    type: .standardDirect,
    command1: 0x70,
    categories: [0x09]
  )

  /// Lets companion switches follow a switch that another companion controls.
  public static let assignToCompanionGroup = CommandDefinition(
    name: "assignToCompanionGroup",
    title: "Assign to Companion Group",
    type: .standardDirect,
    command1: 0x81,
    categories: [0x01],
    isDeprecated: true
  )

  /// Puts an i3 device into the mode that sets up its group.
  public static let enterGroupMode = CommandDefinition(
    name: "enterGroupMode",
    title: "Enter Group Mode",
    type: .standardDirect,
    command1: 0x0B,
    command2: 0x00,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Asks how many cleanups failed after the last press.
  public static let getSuccessReport = CommandDefinition(
    name: "getSuccessReport",
    title: "Get Success Report",
    type: .standardDirect,
    command1: 0x31,
    command2: 0x00,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Turns on the group in cmd2 as a group command would.
  public static let directGroupOn = CommandDefinition(
    name: "directGroupOn",
    title: "Direct Group On",
    type: .standardDirect,
    command1: 0x32,
    categories: [0x01, 0x02],
    sources: [.i3DeveloperDocumentation, .outletDeveloperNotes]
  )

  /// Turns off the group in cmd2 as a group command would.
  public static let directGroupOff = CommandDefinition(
    name: "directGroupOff",
    title: "Direct Group Off",
    type: .standardDirect,
    command1: 0x33,
    categories: [0x01, 0x02],
    sources: [.i3DeveloperDocumentation, .outletDeveloperNotes]
  )

  /// Turns the load on at the level and ramp rate that share cmd2.
  public static let rampRateOn = CommandDefinition(
    name: "rampRateOn",
    title: "Ramp Rate On",
    type: .standardDirect,
    command1: 0x34,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Turns the load off at the ramp rate in cmd2. The document's formula and its example disagree
  /// on how the ramp rate is written.
  public static let rampRateOff = CommandDefinition(
    name: "rampRateOff",
    title: "Ramp Rate Off",
    type: .standardDirect,
    command1: 0x35,
    categories: [0x01],
    certainty: .conflicting,
    sources: [.i3DeveloperDocumentation]
  )

  /// Brightens or dims the load by the amount in cmd2. The document's text and its example disagree
  /// on how the sign is written.
  public static let relativeBrightenDim = CommandDefinition(
    name: "relativeBrightenDim",
    title: "Brt/Dim (Relative)",
    type: .standardDirect,
    command1: 0x38,
    categories: [0x01],
    certainty: .conflicting,
    sources: [.i3DeveloperDocumentation]
  )

  /// Turns the load on to the percentage in cmd2 of the way from the minimum on-level to the
  /// maximum.
  public static let onPercentage = CommandDefinition(
    name: "onPercentage",
    title: "On (Percentage)",
    type: .standardDirect,
    command1: 0x39,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Sets night mode.
  public static let nightModeOn = CommandDefinition(
    name: "nightModeOn",
    title: "Night Mode On",
    type: .standardDirect,
    command1: 0x3B,
    command2: 0x00,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Clears night mode. The document's table gives cmd1 `0x3B`; its heading and example give
  /// `0x3C`.
  public static let nightModeOff = CommandDefinition(
    name: "nightModeOff",
    title: "Night Mode Off",
    type: .standardDirect,
    command1: 0x3C,
    command2: 0x00,
    categories: [0x01],
    certainty: .conflicting,
    sources: [.i3DeveloperDocumentation]
  )

  /// Clears a power meter's energy count and log.
  public static let resetAccumulatedEnergy = CommandDefinition(
    name: "resetAccumulatedEnergy",
    title: "Reset Accumulated Energy",
    type: .standardDirect,
    command1: 0x80,
    categories: [0x09],
    sources: [.meterDeveloperNotes]
  )

  /// Every command defined for a standard-length direct message.
  static let standardDirect: [CommandDefinition] = [
    .assignToAllLinkGroup,
    .deleteFromAllLinkGroup,
    .productDataRequest,
    .fxUsernameRequest,
    .deviceTextStringRequest,
    .exitLinkingMode,
    .enterLinkingMode,
    .enterUnlinkingMode,
    .getEngineVersion,
    .ping,
    .idRequest,
    .lightOn,
    .lightOnFast,
    .lightOff,
    .lightOffFast,
    .lightBrightenOneStep,
    .lightDimOneStep,
    .lightStartManualChange,
    .lightStopManualChange,
    .lightStatusRequest,
    .getOperatingFlags,
    .setOperatingFlags,
    .lightInstantChange,
    .lightManuallyTurnedOff,
    .lightManuallyTurnedOn,
    .rereadInitValues,
    .remoteSetButtonTap,
    .lightSetStatus,
    .setAddressMSB,
    .pokeOneByte,
    .peekOneByte,
    .peekOneByteInternal,
    .pokeOneByteInternal,
    .lightOnAtRampRate,
    .lightOffAtRampRate,
    .beep,
    .sprinklerValveOn,
    .sprinklerValveOff,
    .sprinklerProgramOn,
    .sprinklerProgramOff,
    .sprinklerControl,
    .flashLED,
    .sprinklerGetProgramRequest,
    .ioOutputOn,
    .ioOutputOff,
    .ioAlarmDataRequest,
    .ioWriteOutputPort,
    .ioReadInputPort,
    .ioGetSensorValue,
    .ioSetSensor1NominalValue,
    .ioGetSensorAlarmDelta,
    .fanStatusReport,
    .ioWriteConfigurationPort,
    .ioReadConfigurationPort,
    .ioModuleControl,
    .poolDeviceOn,
    .poolDeviceOff,
    .poolTemperatureUp,
    .poolTemperatureDown,
    .poolControl,
    .doorMove,
    .doorStatusReport,
    .windowCovering,
    .windowCoveringPosition,
    .thermostatTemperatureUp,
    .thermostatTemperatureDown,
    .thermostatGetZoneInformation,
    .thermostatControl,
    .thermostatSetCoolSetpoint,
    .thermostatSetHeatSetpoint,
    .leakDetectorAnnounce,
    .assignToCompanionGroup,
    .enterGroupMode,
    .getSuccessReport,
    .directGroupOn,
    .directGroupOff,
    .rampRateOn,
    .rampRateOff,
    .relativeBrightenDim,
    .onPercentage,
    .nightModeOn,
    .nightModeOff,
    .resetAccumulatedEnergy,
  ]

}
