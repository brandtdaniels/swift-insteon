import Testing
import InsteonCLISupport
import InsteonCore
import InsteonDeviceCatalog
import InsteonProtocol

/// A made-up dimmer's settings, whose names and values no real product's are.
enum ExampleSettings {

  static let pressTone = OperatingFlag(
    name: "pressTone",
    summary: "Buttons beep.",
    query: 0x00,
    bit: 0x20,
    on: 0x0A,
    off: 0x0B,
    label: "Tone on button press",
    section: .buttons,
    defaultValue: false
  )

  static let loadDetect = OperatingFlag(name: "loadDetect", summary: "Load detect.", query: 0x00, bit: 0x01, label: "Load detect", section: .load)

  static let radioMute = OperatingFlag(
    name: "radioMute",
    summary: "Radio mute.",
    query: 0x05,
    bit: 0x40,
    on: 0x0C,
    off: 0x0D,
    label: "Mute radio",
    section: .communication,
    isAdvanced: true,
    writeGuard: .keep
  )

  static let delta = OperatingReading(name: "databaseDelta", summary: "Delta.", query: 0x01, label: "ALL-Link database changes", section: .diagnostics)

  static let rampRate = SettingValue(
    name: "rampRate",
    summary: "Ramp rate.",
    position: 7,
    range: 0x00...0x1F,
    label: "Ramp rate",
    section: .load,
    defaultValue: 0x1C,
    table: "rampRate"
  )

  static let onLevel = SettingValue(name: "onLevel", summary: "On-level.", position: 8, label: "On-level", section: .load, unit: .percent, scale: 100.0 / 255.0)

  static let commands = CommandSet(
    id: "exampleDimmer",
    name: "Example Dimmer",
    summary: "A made-up dimmer.",
    operatingFlags: [pressTone, loadDetect, radioMute],
    readings: [delta],
    extendedSettings: ExtendedSettings(
      isPerButton: true,
      values: [rampRate, onLevel],
      writes: [
        SettingWrite(name: "rampRate", summary: "Ramp rate.", selector: 0x05, isPerButton: true, bytes: [.init(position: 3, value: "rampRate")]),
        SettingWrite(name: "onLevel", summary: "On-level.", selector: 0x06, isPerButton: false, bytes: [.init(position: 3, value: "onLevel")])
      ]
    ),
    valueTables: [ValueTable(name: "rampRate", entries: [.init(value: 0x1C, label: "0.5 s", duration: .milliseconds(500)), .init(value: 0x1F, label: "0.1 s", duration: .milliseconds(100))])]
  )

  /// A reading of the dimmer's settings, as `Device.readSettings(includingAdvanced:beforeReading:)`
  /// returns it.
  static func reading(
    showsAdvanced: Bool,
    operatingFlags: [OperatingFlagsRequest: UInt8] = [:],
    values: [UInt8: [SettingName: UInt8]] = [:],
    buttons: [UInt8] = [0x01]
  ) -> DeviceSettingsReading {

    DeviceSettingsReading(
      productName: "Example Dimmer 9001",
      commandSet: commands,
      items: commands.settingItems.filter { (item: SettingItem) -> Bool in showsAdvanced || !item.isAdvanced },
      operatingFlags: operatingFlags,
      values: values,
      buttons: buttons
    )

  }

}

struct DeviceSettingsTextTests {

  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)

  // MARK: - Lines

  @Test func listsSettingsBySectionWithTheirValuesAndDefaults() {

    let reading = ExampleSettings.reading(showsAdvanced: false, operatingFlags: [0x00: 0x21, 0x01: 0x07], values: [0x01: ["rampRate": 0x1F, "onLevel": 0x80]])
    let lines: [SettingLine] = SettingsText.lines(for: reading)
    let texts: [String] = lines.map { "\($0.section) | \($0.title): \($0.valueText) (\($0.notes))" }

    #expect(texts == [
      "Load | Load detect: on (read-only)",
      "Load | Ramp rate: 0.1 s (default 0.5 s, writable)",
      "Load | On-level: 50% (writable)",
      "Buttons | Tone on button press: on (default off, writable)",
      "Diagnostics | ALL-Link database changes: 7 (read-only)"
    ])
    #expect(lines.first { $0.name == "rampRate" }?.raw == "0x1F")
    #expect(reading.advancedSettingsLeftOut == 1)

  }

  @Test func marksWhatTheDeviceDidntReport() throws {

    let lines: [SettingLine] = SettingsText.lines(for: ExampleSettings.reading(showsAdvanced: true))
    let radio = try #require(lines.first { $0.name == "radioMute" })

    #expect(radio.value == nil)
    #expect(radio.valueText == "not reported")
    #expect(radio.isAdvanced)
    #expect(lines.count == 6)

  }

  @Test func showsTheRadioFlagAsReadOnlyThoughTheCatalogGivesItsCommands() throws {

    let lines: [SettingLine] = SettingsText.lines(for: ExampleSettings.reading(showsAdvanced: true, operatingFlags: [0x05: 0x00]))
    let radio = try #require(lines.first { $0.name == "radioMute" })

    #expect(radio.value == "off")
    #expect(!radio.isWritable)
    #expect(radio.notes == "read-only")

  }

  @Test func saysWhenTheCatalogIsUnsureOfASetting() throws {

    let commands = CommandSet(
      id: "unsure",
      name: "Unsure",
      summary: "A made-up device.",
      operatingFlags: [
        OperatingFlag(name: "glow", summary: "Glows.", query: 0x00, bit: 0x01, on: 0x04, off: 0x05, verification: Verification(status: .inferred), label: "Glow", section: .load),
        OperatingFlag(name: "buzz", summary: "Buzzes.", query: 0x00, bit: 0x02, on: 0x06, off: 0x07, verification: Verification(status: .conflicting), label: "Buzz", section: .load),
        OperatingFlag(name: "hum", summary: "Hums.", query: 0x00, bit: 0x04, on: 0x08, off: 0x09, label: "Hum", section: .load)
      ]
    )
    let reading = DeviceSettingsReading(
      productName: "Unsure 1",
      commandSet: commands,
      items: commands.settingItems,
      operatingFlags: [0x00: 0x00],
      values: [:],
      buttons: [0x01]
    )
    let lines: [SettingLine] = SettingsText.lines(for: reading)

    #expect(lines.map(\.notes) == ["writable, inferred", "writable, conflicting", "writable"])
    #expect(lines.map(\.isUnverified) == [true, true, false])
    #expect(lines.map(\.verification) == ["inferred", "conflicting", "documented"])

  }

  @Test func listsAPerButtonValueForEachButton() {

    let reading = ExampleSettings.reading(
      showsAdvanced: false,
      values: [0x01: ["rampRate": 0x1C, "onLevel": 0xFF], 0x02: ["rampRate": 0x1F, "onLevel": 0x00]],
      buttons: [0x01, 0x02]
    )
    let lines: [SettingLine] = SettingsText.lines(for: reading)
    let titles: [String] = lines.filter { $0.section == "Load" }.map { "\($0.title): \($0.valueText)" }

    // The on-level's write is the whole device's, so it's read from button 1 only.
    #expect(titles == ["Load detect: not reported", "Ramp rate (button 1): 0.5 s", "Ramp rate (button 2): 0.1 s", "On-level: 100%"])

  }

  @Test func saysWhatAValueTakes() {

    let rampRate = DeviceSettingInput(form: .label(examples: ["0.5 s", "0.1 s"], durationExample: "0.5s"), bytes: 0x00...0x1F)
    let onLevel = DeviceSettingInput(form: .number(unit: "percent", symbol: "%"), bytes: 0x00...0xFF)
    let mask = DeviceSettingInput(form: .buttons, bytes: 0x00...0xFF)
    let count = DeviceSettingInput(form: .range(0x01...0x0A), bytes: 0x01...0x0A)
    let byte = DeviceSettingInput(form: .byte, bytes: 0x00...0xFF)

    #expect(SettingsText.expectedInput(rampRate) == "a label such as 0.5 s, 0.1 s, or a duration such as 0.5s, or a byte from 0x00 to 0x1F")
    #expect(SettingsText.expectedInput(onLevel) == "a number in percent such as 50%, or a byte from 0x00 to 0xFF")
    #expect(SettingsText.expectedInput(mask) == "buttons such as 1,3, or none, or a byte from 0x00 to 0xFF")
    #expect(SettingsText.expectedInput(count) == "a number from 1 to 10, or a byte from 0x01 to 0x0A")
    #expect(SettingsText.expectedInput(byte) == "a byte from 0x00 to 0xFF")

    let unreadable = SettingsText.failure(.unreadableValue("bright", label: "On-level", accepts: onLevel), device: "1A.2B.3C")
    let outOfRange = SettingsText.failure(.valueOutOfRange("0x20", label: "Ramp rate", accepts: rampRate), device: "1A.2B.3C")

    #expect(unreadable == "'bright' isn't a value On-level takes: expected a number in percent such as 50%, or a byte from 0x00 to 0xFF.")
    #expect(outOfRange == "That's outside what Ramp rate takes: expected a label such as 0.5 s, 0.1 s, or a duration such as 0.5s, or a byte from 0x00 to 0x1F.")

  }

  @Test func explainsTheSettingsThatAreNeverWritten() {

    let radio: String = SettingsText.failure(.neverWritten(label: "Mute radio"), device: "1A.2B.3C")
    let lock: String = SettingsText.failure(.leavesProgrammingLocked(label: "Lockout"), device: "1A.2B.3C")

    #expect(radio == "Mute radio is never changed, since a wrong value can cut the device off from the modem.")
    #expect(lock == "Lockout is never turned on, so the device isn't left locked. Turning it off is allowed.")

  }

  @Test func explainsWhyASettingWasntWritten() {

    #expect(SettingsText.failure(.engineRejected, device: "1A.2B.3C").hasSuffix("Link it first with 'insteon link 1A.2B.3C'."))
    #expect(SettingsText.failure(.missingValue(label: "Ramp rate", other: "onLevel"), device: "1A.2B.3C")
      == "Writing Ramp rate also writes onLevel, which the device didn't report, so nothing was changed.")
    #expect(SettingsText.failure(.unwritableValue(.outOfRange("level"), label: "Ramp rate", value: "0.1 s"), device: "1A.2B.3C")
      == "The Insteon device catalog's command for Ramp rate can't take 0.1 s: it's outside what its parameter level takes, so nothing was changed.")
    #expect(SettingsText.failure(.noCommandForState(label: "Key beep", isOn: true), device: "1A.2B.3C")
      == "Key beep can't be turned on on this device: the Insteon device catalog gives no command that does it.")

  }

  @Test func saysWhatASettingChangedFromAndTo() {

    let setting = DeviceSetting(
      key: "rampRate",
      label: "Ramp rate",
      section: "Load",
      summary: "Ramp rate.",
      isAdvanced: false,
      isWritable: true,
      isPerButton: true,
      control: .choice(["0.5 s", "0.1 s"])
    )
    let confirmed = DeviceSettingChange(setting: setting, button: 2, before: "0.5 s", requested: "0.1 s", after: "0.1 s")
    let unconfirmed = DeviceSettingChange(setting: setting, button: nil, before: nil, requested: "0.1 s", after: nil)

    #expect(SettingsText.change(confirmed) == "Ramp rate (button 2): 0.5 s → 0.1 s")
    #expect(SettingsText.change(unconfirmed) == "Ramp rate: not reported → 0.1 s, not confirmed: the device didn't report the value afterward.")

  }

  // MARK: - Bytes typed in

  @Test func readsAByteWithOrWithout0x() {

    #expect(HexInput.byte("0x2E") == 0x2E)
    #expect(HexInput.byte("2e") == 0x2E)
    #expect(HexInput.byte("5") == 0x05)
    #expect(HexInput.byte("0x123") == nil)
    #expect(HexInput.byte("0x") == nil)
    #expect(HexInput.byte("zz") == nil)

  }

  @Test func readsBytesRunTogetherOrApart() {

    #expect(HexInput.bytes("0277") == [0x02, 0x77])
    #expect(HexInput.bytes("02 77 01") == [0x02, 0x77, 0x01])
    #expect(HexInput.bytes("0x02 0x77") == [0x02, 0x77])
    #expect(HexInput.bytes("027") == nil)
    #expect(HexInput.bytes("") == nil)
    #expect(HexInput.bytes("02 7G") == nil)

  }

  @Test func printsBytesAsPairs() {

    #expect(Hex.pairs([0x02, 0x77, 0x06]) == "02 77 06")

  }

}

struct ExploringArgumentTests {

  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)

  // MARK: - device ADDRESS on, off and instant

  @Test func turnsOnAndOffFast() throws {

    #expect(try Invocation.parse(["device", "1A.2B.3C", "on", "--fast"]).subcommand == .device(lamp, .onFast(levelPercent: nil)))
    #expect(try Invocation.parse(["device", "1A.2B.3C", "on", "30%", "--fast"]).subcommand == .device(lamp, .onFast(levelPercent: 30)))
    #expect(try Invocation.parse(["device", "1A.2B.3C", "off", "--fast"]).subcommand == .device(lamp, .offFast))

  }

  @Test func changesInstantly() throws {

    #expect(try Invocation.parse(["device", "1A.2B.3C", "instant", "40%"]).subcommand == .device(lamp, .instant(levelPercent: 40)))

    #expect(throws: ArgumentError.missingArgument("a level, such as 50%", subcommand: "device ADDRESS instant")) {

      try Invocation.parse(["device", "1A.2B.3C", "instant"])

    }

    #expect(throws: ArgumentError.invalidValue(option: "instant", value: "120", expected: "a level from 0 to 100, such as 50%")) {

      try Invocation.parse(["device", "1A.2B.3C", "instant", "120"])

    }

  }

  @Test func beepsADeviceOrTheModem() throws {

    #expect(try Invocation.parse(["device", "1A.2B.3C", "beep"]).subcommand == .device(lamp, .beep))
    #expect(try Invocation.parse(["beep"]).subcommand == .beep(isDouble: false))
    #expect(try Invocation.parse(["beep", "--double"]).subcommand == .beep(isDouble: true))

  }

  // MARK: - settings and set

  @Test func readsSettingsWithOrWithoutAdvancedOnes() throws {

    #expect(try Invocation.parse(["device", "1A.2B.3C", "settings"]).subcommand == .device(lamp, .settings(showsAdvanced: false)))

    let invocation = try Invocation.parse(["device", "1A.2B.3C", "settings", "--json", "--advanced"])

    #expect(invocation.subcommand == .device(lamp, .settings(showsAdvanced: true)))
    #expect(invocation.printsJSON)

  }

  @Test func setsASettingForAButton() throws {

    #expect(try Invocation.parse(["device", "1A.2B.3C", "set", "rampRate", "0.5s"]).subcommand
      == .device(lamp, .set(SettingRequest(name: "rampRate", value: "0.5s"))))
    #expect(try Invocation.parse(["device", "1A.2B.3C", "set", "rampRate", "0.5", "s", "--button", "3"]).subcommand
      == .device(lamp, .set(SettingRequest(name: "rampRate", value: "0.5 s", button: 3))))

  }

  @Test func needsASettingsNameValueAndAButtonInRange() {

    #expect(throws: ArgumentError.missingArgument("a VALUE for pressTone", subcommand: "device ADDRESS set")) {

      try Invocation.parse(["device", "1A.2B.3C", "set", "pressTone"])

    }

    #expect(throws: ArgumentError.invalidValue(option: "--button", value: "0", expected: "a button or group from 1 to 254")) {

      try Invocation.parse(["device", "1A.2B.3C", "set", "rampRate", "0x1C", "--button", "0"])

    }

  }

  // MARK: - send

  @Test func sendsAStandardOrExtendedMessage() throws {

    #expect(try Invocation.parse(["device", "1A.2B.3C", "send", "0x19", "00"]).subcommand
      == .device(lamp, .send(DirectMessageRequest(command1: 0x19, command2: 0x00))))
    #expect(try Invocation.parse(["device", "1A.2B.3C", "send", "2E", "00", "--extended", "01", "--wait", "5"]).subcommand
      == .device(lamp, .send(DirectMessageRequest(command1: 0x2E, command2: 0x00, userData: [0x01], waitSeconds: 5))))
    #expect(try Invocation.parse(["device", "1A.2B.3C", "send", "2E", "00", "--extended", "--no-checksum"]).subcommand
      == .device(lamp, .send(DirectMessageRequest(command1: 0x2E, command2: 0x00, userData: [], hasChecksum: false))))

  }

  @Test func sendsAll14DataBytesAsGiven() throws {

    let data: [String] = (1...14).map { String($0, radix: 16) }
    let invocation = try Invocation.parse(["device", "1A.2B.3C", "send", "2E", "00", "--extended"] + data)
    let userData: [UInt8] = Array(1...14)
    let expected = DirectMessageRequest(command1: 0x2E, command2: 0x00, userData: userData, hasChecksum: false)

    #expect(invocation.subcommand == .device(lamp, .send(expected)))

  }

  @Test func refusesAMalformedMessage() {

    #expect(throws: ArgumentError.missingArgument("CMD1 and CMD2, such as 0x19 0x00", subcommand: "device ADDRESS send")) {

      try Invocation.parse(["device", "1A.2B.3C", "send", "19"])

    }

    #expect(throws: ArgumentError.invalidValue(option: "CMD2", value: "0x100", expected: "a byte in hexadecimal, such as 0x2E")) {

      try Invocation.parse(["device", "1A.2B.3C", "send", "19", "0x100"])

    }

    #expect(throws: ArgumentError.invalidValue(option: "--extended", value: "0F", expected: "up to 14 bytes in hexadecimal, D1 through D14")) {

      try Invocation.parse(["device", "1A.2B.3C", "send", "2E", "00", "--extended"] + Array(repeating: "00", count: 14) + ["0F"])

    }

  }

  @Test func refusesPokeBeforeOpeningTheModem() throws {

    #expect(throws: ArgumentError.neverSent(.protected(.poke), by: .deviceSend)) {

      try Invocation.parse(["device", "1A.2B.3C", "send", "29", "00"])

    }

    // Whether a protected Set Operating Flags is sent depends on the device's command set, so
    // the network decides; Set Address MSB writes nothing.
    #expect(try Invocation.parse(["device", "1A.2B.3C", "send", "20", "19"]).subcommand
      == .device(lamp, .send(DirectMessageRequest(command1: 0x20, command2: 0x19))))
    #expect(try Invocation.parse(["device", "1A.2B.3C", "send", "28", "0F"]).subcommand
      == .device(lamp, .send(DirectMessageRequest(command1: 0x28, command2: 0x0F))))

  }

  // MARK: - scene

  @Test func sendsAGroupOnOrOff() throws {

    #expect(try Invocation.parse(["scene", "3", "on"]).subcommand == .scene(group: 3, isOn: true))
    #expect(try Invocation.parse(["group", "0", "off"]).subcommand == .scene(group: 0, isOn: false))
    #expect(try Invocation.parse(["help", "group"]).subcommand == .help(topic: "scene"))

    #expect(throws: ArgumentError.invalidValue(option: "scene", value: "dim", expected: "on or off")) {

      try Invocation.parse(["scene", "3", "dim"])

    }

    #expect(throws: ArgumentError.invalidValue(option: "GROUP", value: "255", expected: "a group number from 0 to 254")) {

      try Invocation.parse(["scene", "255", "on"])

    }

  }

  // MARK: - modem send

  @Test func sendsTheModemASerialCommand() throws {

    #expect(try Invocation.parse(["modem", "send", "0277"]).subcommand == .modemSend(RawSerialRequest(bytes: [0x02, 0x77])))
    #expect(try Invocation.parse(["modem", "send", "02", "77", "01", "--wait", "2"]).subcommand
      == .modemSend(RawSerialRequest(bytes: [0x02, 0x77, 0x01], waitSeconds: 2)))
    #expect(try Invocation.parse(["modem", "send", "0267", "--force"]).subcommand == .modemSend(RawSerialRequest(bytes: [0x02, 0x67], isForced: true)))

  }

  @Test func leavesWhatAModemCommandDoesToTheModemsCommandSet() throws {

    // What these do to the modem is read from its catalog entry once the modem is open, so the
    // parser lets each through, forced or not.
    for text in ["0267", "0264FF00", "026800", "0272", "0276" + String(repeating: "00", count: 10), "0277"] {

      let bytes: [UInt8] = try #require(HexInput.bytes(text))

      #expect(try Invocation.parse(["modem", "send", text]).subcommand == .modemSend(RawSerialRequest(bytes: bytes)), "\(text)")
      #expect(try Invocation.parse(["modem", "send", text, "--force"]).subcommand == .modemSend(RawSerialRequest(bytes: bytes, isForced: true)), "\(text)")

    }

  }

  @Test func refusesAModemCommandItCantFrameWithoutForce() throws {

    #expect(throws: ArgumentError.refusedSerialCommand("0x09 isn't a serial command the package knows, so the modem's answer can't be read.")) {

      try Invocation.parse(["modem", "send", "0209"])

    }

    #expect(throws: ArgumentError.invalidValue(option: "send", value: "0360", expected: "a serial command, which starts with 02")) {

      try Invocation.parse(["modem", "send", "0360"])

    }

    #expect(throws: ArgumentError.missingArgument("an action: send", subcommand: "modem")) {

      try Invocation.parse(["modem"])

    }

    // Messages that write to a device.
    let databaseWrite: [UInt8] = [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x1F, 0x2F, 0x00] + [UInt8](repeating: 0x00, count: 14)
    let databaseRead: [UInt8] = [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x0F, 0x2F, 0x00]
    let operatingFlags: [UInt8] = [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x0F, 0x20, 0x04]
    var extendedSet: [UInt8] = [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x1F, 0x2E, 0x00] + [UInt8](repeating: 0x00, count: 14)
    extendedSet[9] = 0x06

    #expect(SerialCommandPolicy.refusal(for: databaseWrite) != nil)
    #expect(SerialCommandPolicy.refusal(for: databaseRead) != nil)
    #expect(SerialCommandPolicy.refusal(for: operatingFlags) != nil)
    #expect(SerialCommandPolicy.refusal(for: extendedSet) != nil)

    #expect(throws: ArgumentError.refusedSerialCommand(SerialCommandPolicy.refusal(for: databaseRead) ?? "")) {

      try Invocation.parse(["modem", "send", "02621A2B3C0F2F00"])

    }

    // Commands with the wrong length.
    let wrongLength: [[UInt8]] = [
      [0x02, 0x64, 0x01],
      [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x0F, 0x11],
      [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x1F, 0x2E, 0x00],
      [0x02, 0x77, 0x01, 0x00],
      [0x02, 0x60, 0x00],
      [0x02, 0x62, 0x1A]
    ]

    for bytes in wrongLength {

      #expect(SerialCommandPolicy.refusal(for: bytes) != nil, "\(bytes)")

    }

    // Commands with the right length, which are sent.
    let extendedGet: [UInt8] = [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x1F, 0x2E, 0x00] + [UInt8](repeating: 0x00, count: 14)
    let rightLength: [[UInt8]] = [
      [0x02, 0x60],
      [0x02, 0x64, 0x01, 0x00],
      [0x02, 0x62, 0x1A, 0x2B, 0x3C, 0x0F, 0x11, 0xFF],
      [0x02, 0x77],
      [0x02, 0x77, 0x01],
      [0x02, 0x73],
      [0x02, 0x7A, 0x03],
      extendedGet
    ]

    for bytes in rightLength {

      #expect(SerialCommandPolicy.refusal(for: bytes) == nil, "\(bytes)")

    }

    #expect(try Invocation.parse(["modem", "send", "02621A2B3C0F2F00", "--force"]).subcommand == .modemSend(RawSerialRequest(bytes: databaseRead, isForced: true)))

  }

  @Test func neverWritesAProtectedCommandEvenWhenForced() {

    for forcing in [[], ["--force"]] {

      #expect(throws: ArgumentError.neverSent(.protected(.setOperatingFlags0x19), by: .modemSend)) {

        try Invocation.parse(["modem", "send", "02621A2B3C0F2019"] + forcing)

      }

      #expect(throws: ArgumentError.neverSent(.protected(.setOperatingFlags0x0E), by: .modemSend)) {

        try Invocation.parse(["modem", "send", "0261", "01", "200E"] + forcing)

      }

      #expect(throws: ArgumentError.neverSent(.protected(.poke), by: .modemSend)) {

        try Invocation.parse(["modem", "send", "02621A2B3C0F29FF"] + forcing)

      }

      #expect(throws: ArgumentError.neverSent(.incompleteMessage, by: .modemSend)) {

        try Invocation.parse(["modem", "send", "02621A2B3C0F20"] + forcing)

      }

    }

  }

  @Test func wordsEveryRefusalInOneLine() {

    let refusals: [SendRefusal] = ProtectedCommand.allCases.map { (command: ProtectedCommand) -> SendRefusal in .protected(command) } + [
      .setsGuardedFlag(.setOperatingFlags0x0C, label: "Example lock", setting: true),
      .neverSentToDevice(product: "Example"),
      .writesGuardedFlags(label: "Lockout"),
      .extendedSetWithoutCommandSet,
      .notSerialCommand,
      .neverSentToModem,
      .incompleteMessage,
      .serialCommand("0x09 isn't a serial command the package knows, so the modem's answer can't be read."),
      .needsConsent(.configuration),
      .needsConsent(.destructive),
      .needsConsent(nil)
    ]

    for refusal in refusals {

      for passthrough in [SendRefusalText.Passthrough.deviceSend, .modemSend] {

        let sentence: String = SendRefusalText.sentence(refusal, from: passthrough)

        #expect(!sentence.isEmpty)
        #expect(!sentence.contains("\n"))
        #expect(sentence.hasSuffix("."))
        #expect(ArgumentError.neverSent(refusal, by: passthrough).description == sentence)

      }

    }

    // device ADDRESS send sends a protected Set Operating Flags where the catalog gives it
    // another meaning; modem send, with no device to look up, never does.
    #expect(SendRefusalText.sentence(.protected(.setOperatingFlags0x0C), from: .deviceSend).hasSuffix("insteon sends it only to a device whose catalog entry names the cmd2 for a flag or command it doesn't guard."))
    #expect(SendRefusalText.sentence(.protected(.setOperatingFlags0x0C), from: .modemSend).hasSuffix("insteon modem send has no device's catalog entry to check, so it never writes it."))
    #expect(SendRefusalText.sentence(.protected(.poke), from: .deviceSend).hasSuffix("insteon never sends it."))
    #expect(SendRefusalText.sentence(.extendedSetWithoutCommandSet, from: .deviceSend) == "Without the device's catalog entry, insteon can't tell which bits an extended Set writes, so it doesn't send one as given; run 'insteon device ADDRESS id' first, so the identity cache knows the device.")
    #expect(SendRefusalText.sentence(.serialCommand("Reset."), from: .modemSend).hasSuffix("Pass --force to send it anyway."))
    #expect(SendRefusalText.sentence(.needsConsent(.configuration), from: .modemSend) == "The modem's catalog entry describes this command as one that changes a setting the modem keeps; pass --force to send it.")
    #expect(SendRefusalText.sentence(.needsConsent(.destructive), from: .modemSend) == "The modem's catalog entry describes this command as one that removes or overwrites ALL-Link records, memory or counters, restores factory settings, or leaves the modem unable to communicate with its host; pass --force to send it.")
    #expect(SendRefusalText.sentence(.needsConsent(nil), from: .modemSend) == "No entry of the modem's catalog describes this command, or the catalog has no entry for the modem; pass --force to send it.")

  }

  @Test func explainsTheNewErrorsInOneLine() {

    let errors: [ArgumentError] = [
      .missingArgument("a VALUE", subcommand: "device ADDRESS set"),
      .refusedSerialCommand("0x09 isn't a serial command the package knows, so the modem's answer can't be read.")
    ]

    for error in errors {

      #expect(!error.description.isEmpty)
      #expect(!error.description.contains("\n"))

    }

  }

}
