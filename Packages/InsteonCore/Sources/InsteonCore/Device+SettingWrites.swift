import InsteonDeviceCatalog
import InsteonLinking
import InsteonModem
import InsteonProtocol

// Writing the device's settings.
extension Device {

  func write(
    _ flag: OperatingFlag,
    item: SettingItem,
    setting: DeviceSetting,
    to text: String,
    button: UInt8?,
    description: DeviceDescription,
    commands: CommandSet,
    others: OtherSettingsCheck,
    beforeSending: @Sendable () async -> Void
  ) async throws -> DeviceSettingChange {

    if button != nil {

      throw DeviceSettingError.takesNoButton(label: item.label)

    }

    guard let state = OperatingFlag.state(parsing: text) else {

      throw DeviceSettingError.unreadableState(text, label: item.label)

    }

    if DeviceSettingSafety.setsNeverSetFlag(item, state: state) {

      throw DeviceSettingError.leavesProgrammingLocked(label: item.label)

    }

    guard let change = commands.change(for: flag, setting: state) else {

      throw DeviceSettingError.noCommandForState(label: item.label, isOn: state)

    }

    // The same bytes as a command the catalog never sends are refused by any route.
    if DeviceSettingSafety.sendsNeverSentCommand(change, in: commands) {

      throw DeviceSettingError.neverWritten(label: item.label)

    }

    let read = StandardMessage(to: address, command: flag.readCommand)
    let before: UInt8? = try await answer(read)?.command.command2
    let othersBefore: OtherSettingsCheck.Before = try await others.readBefore(isOwnReported: before != nil, knowing: before.map { (byte: UInt8) -> [OperatingFlagsRequest: UInt8] in [flag.query: byte] } ?? [:])

    switch change {
    case let .setOperatingFlags(command2):
      try await sendFlag(command2, flag: flag, description: description, commands: commands, beforeSending: beforeSending)
    case let .standardCommand(command):
      let message = StandardMessage(to: address, command: try command.command())
      await beforeSending()
      _ = try await request(message, timeout: network.requestTimeout, for: .setting(label: item.label))
    }

    let after: UInt8? = try await answer(read)?.command.command2
    let requested: String = SettingPresentation.flagText(state)
    let beforeText: String? = before.map { (byte: UInt8) -> String in SettingPresentation.flagText(byte & flag.bit != 0) }

    guard let reported = after else {

      return DeviceSettingChange(setting: setting, button: nil, before: beforeText, requested: requested, after: nil, otherSettings: Self.unconfirmed(othersBefore))

    }

    let isSet: Bool = reported & flag.bit != 0
    let reportedText: String = SettingPresentation.flagText(isSet)

    guard isSet == state else {

      throw DeviceSettingError.notChanged(title: item.label, requested: requested, reported: reportedText)

    }

    return DeviceSettingChange(
      setting: setting,
      button: nil,
      before: beforeText,
      requested: requested,
      after: reportedText,
      otherSettings: await others.compare(with: othersBefore, knowing: [flag.query: reported])
    )

  }

  /// What the other settings did across a write that isn't confirmed: they aren't read
  /// again, and a comparison that ended before the write keeps its outcome.
  private static func unconfirmed(_ before: OtherSettingsCheck.Before) -> DeviceSettingChange.OtherSettings {

    switch before {
    case .read:
      DeviceSettingChange.OtherSettings(outcome: .notConfirmed)
    case let .skipped(outcome):
      DeviceSettingChange.OtherSettings(outcome: outcome)
    }

  }

  /// Sends Set Operating Flags as the device takes it: extended with a checksum for i2CS,
  /// extended with the command repeated when the flag's `extendedWhen` flag is set, and
  /// standard otherwise.
  private func sendFlag(_ command2: UInt8, flag: OperatingFlag, description: DeviceDescription, commands: CommandSet, beforeSending: @Sendable () async -> Void) async throws {

    try await sendSetOperatingFlags(
      command2,
      extendedWhen: flag.extendedWhen,
      description: description,
      commands: commands,
      purpose: .setting(label: SettingItem(flag: flag).label),
      beforeSending: beforeSending
    )

  }

  /// Sends Set Operating Flags with a cmd2 as the device takes it: extended with a checksum
  /// for i2CS, extended with the command repeated when the `extendedWhen` flag is set, and
  /// standard otherwise.
  ///
  /// `beforeSending` is called just before the request that carries the command is handed to the send path, once the
  /// engine and any guarding flag are read. It does not say the message left: the send path can still refuse it, the
  /// request can fail before it is transmitted (the modem busy or not connected), or the task can be canceled.
  func sendSetOperatingFlags(
    _ command2: UInt8,
    extendedWhen: SettingName?,
    description: DeviceDescription,
    commands: CommandSet,
    purpose: SendPurpose,
    beforeSending: @Sendable () async -> Void
  ) async throws {

    let command = StandardDirectCommand.setOperatingFlags(flag: command2)

    // An i2CS device gets the extended form with a checksum even when the flag names an
    // extendedWhen flag: i2CS is checked first, so the guarding flag isn't read for it.
    if try await engine(description)?.has(.requiresExtendedFlagWrites) == true {

      await beforeSending()
      _ = try await request(ExtendedMessage(to: address, command: command), timeout: Modem.defaultExtendedRequestTimeout, for: purpose)

      return

    }

    if let name = extendedWhen, let guarding = commands.operatingFlag(named: name) {

      let reply: ReceivedMessage? = try await answer(StandardMessage(to: address, command: guarding.readCommand))

      if let reply, guarding.isSet(in: reply) == true {

        let userData: UserData = DeviceStandardCommand.protectedUserData(for: command.command)
        let message = ExtendedMessage(to: address, command: command, userData: userData, integrity: UnprotectedIntegrity())

        await beforeSending()
        _ = try await request(message, timeout: Modem.defaultExtendedRequestTimeout, for: purpose)

        return

      }

    }

    await beforeSending()
    _ = try await request(StandardMessage(to: address, command: command), timeout: network.requestTimeout, for: purpose)

  }

  /// The device's engine, from the catalog or else from Get Insteon Engine Version.
  private func engine(_ description: DeviceDescription) async throws -> InsteonEngine? {

    if let engine = description.engine {

      return engine

    }

    let acknowledgment: ReceivedMessage

    do {

      acknowledgment = try await request(StandardMessage(to: address, command: StandardDirectCommand.getEngineVersion), timeout: network.requestTimeout, declaring: .readOnly, for: .control(.settings))

    } catch let error as ModemError {

      guard case .deviceRejected = error else {

        throw error

      }

      throw DeviceSettingError.engineRejected

    }

    return InsteonEngine(rawValue: acknowledgment.command.command2)

  }

  func write(
    _ value: SettingValue,
    item: SettingItem,
    setting: DeviceSetting,
    to text: String,
    button: UInt8?,
    description: DeviceDescription,
    commands: CommandSet,
    others: OtherSettingsCheck,
    beforeSending: @Sendable () async -> Void
  ) async throws -> DeviceSettingChange {

    guard let settings = commands.extendedSettings, let change = commands.change(for: value) else {

      throw DeviceSettingError.readOnly(label: item.label)

    }

    let isPerButton: Bool = settings.isValuePerButton(value.name)

    if button != nil, !isPerButton {

      throw DeviceSettingError.takesNoButton(label: item.label)

    }

    let target: UInt8 = button ?? 0x01

    // Button 1 is always one, and 0x00 and 0xFF never are. A product whose buttons the catalog
    // doesn't know isn't held to any other.
    let listed: [UInt8]? = description.profile?.settingsButtons

    if target == 0x00 || target == 0xFF || (target != 0x01 && listed?.contains(target) == false) {

      throw DeviceSettingError.noSuchButton(target, label: item.label)

    }

    let raw: UInt8

    do throws(SettingInputError) {

      raw = try commands.raw(for: value, parsing: text)

    } catch {

      let accepts: DeviceSettingInput = SettingPresentation.input(for: value, in: commands)

      switch error {
      case let .unreadable(_, given):
        throw DeviceSettingError.unreadableValue(given, label: item.label, accepts: accepts)
      case .outOfRange:
        throw DeviceSettingError.valueOutOfRange(text, label: item.label, accepts: accepts)
      }

    }

    // A byte that holds operating flags writes them all, so it never sets a bit that's never
    // set, such as one that locks linking: refused before the byte is read, for every value
    // and flags parameter on the routes the write takes.
    if let bit = Self.guardedBitWritten(raw, writing: value, in: commands, current: nil, checkingKept: false) {

      throw DeviceSettingError.leavesProgrammingLocked(label: bit.label)

    }

    let before: [SettingName: UInt8]? = try await readValues(settings: settings, button: target)
    // The bytes the device reported, by where an extended Get reply holds them, which a kept
    // bit on the routes the write takes must match.
    let current: [Int: UInt8]? = before.map { (values: [SettingName: UInt8]) -> [Int: UInt8] in

      Dictionary(values.compactMap { (name: SettingName, byte: UInt8) -> (Int, UInt8)? in settings.value(named: name).map { (found: SettingValue) -> (Int, UInt8) in (found.position, byte) } }, uniquingKeysWith: { (first: UInt8, _: UInt8) -> UInt8 in first })

    }

    if let bit = Self.guardedBitWritten(raw, writing: value, in: commands, current: current, checkingKept: true) {

      throw DeviceSettingError.neverWritten(label: bit.label)

    }

    let message: ExtendedMessage

    do {

      message = try change.message(to: address, button: target, setting: value.name, to: raw, current: before ?? [:])

    } catch SettingWriteError.missingValue(let other) {

      throw DeviceSettingError.missingValue(label: item.label, other: other.rawValue)

    } catch let error as FieldError {

      throw DeviceSettingError.unwritableValue(DeviceSettingFieldProblem(error), label: item.label, value: commands.text(for: value, raw: raw))

    }

    let othersBefore: OtherSettingsCheck.Before = try await others.readBefore(isOwnReported: before != nil, values: before.map { (values: [SettingName: UInt8]) -> [UInt8: [SettingName: UInt8]] in [target: values] } ?? [:])

    // The send path checks every guarded bit on every route the message writes again, a kept
    // bit against the byte the device reported where its value is read.
    await beforeSending()
    _ = try await request(message, timeout: Modem.defaultExtendedRequestTimeout, for: .setting(label: item.label, current: current))

    let after: [SettingName: UInt8]? = try await readValues(settings: settings, button: target)
    let changedButton: Int? = isPerButton ? Int(target) : nil
    let beforeText: String? = before?[value.name].map { (byte: UInt8) -> String in commands.text(for: value, raw: byte) }
    let requested: String = commands.text(for: value, raw: raw)

    guard let reported = after?[value.name] else {

      return DeviceSettingChange(setting: setting, button: changedButton, before: beforeText, requested: requested, after: nil, otherSettings: Self.unconfirmed(othersBefore))

    }

    var written = DeviceSettingChange(setting: setting, button: changedButton, before: beforeText, requested: requested, after: requested)

    guard reported == raw else {

      throw DeviceSettingError.notChanged(title: written.title, requested: requested, reported: commands.text(for: value, raw: reported))

    }

    written.otherSettings = await others.compare(with: othersBefore, values: [target: after ?? [:]])

    return written

  }

  /// A guarded bit a value write would change as its guard forbids, on any route the write
  /// takes, as the send path decides it: a never-set bit it sets, and, when `checkingKept`, a
  /// kept bit that doesn't match the byte the device reported where its value is read.
  static func guardedBitWritten(
    _ raw: UInt8,
    writing value: SettingValue,
    in commands: CommandSet,
    current: [Int: UInt8]?,
    checkingKept: Bool
  ) -> DeviceSettingSafety.GuardedBit? {

    let guards: [DeviceSettingSafety.ByteRoute: [DeviceSettingSafety.RouteGuard]] = DeviceSettingSafety.routeGuards(in: commands)
    var routes: [DeviceSettingSafety.ByteRoute] = []

    switch commands.change(for: value) {
    case let .extendedSet(write)?:
      routes = write.bytes.filter { (byte: SettingWrite.Byte) -> Bool in byte.value == value.name }.map { (byte: SettingWrite.Byte) -> DeviceSettingSafety.ByteRoute in .extendedSet(selector: write.selector, position: byte.position) }
    case let .extendedCommand(command)?:
      let positions: [Int] = DeviceSettingSafety.parameter(of: command, for: value)?.positions ?? []

      routes = positions.map { (position: Int) -> DeviceSettingSafety.ByteRoute in .extendedCommand(command.command, DeviceSettingSafety.keyBytes(of: command), position: position) }
    case nil:
      break
    }

    for route in routes {

      for guardOnRoute in guards[route] ?? [] {

        for bit in guardOnRoute.bits {

          switch bit.rule {
          case .neverSet where raw & bit.mask != 0:
            return bit
          case .keep where checkingKept:
            guard let position = guardOnRoute.readPosition, let reported = current?[position], reported & bit.mask == raw & bit.mask else {

              return bit

            }
          default:
            break
          }

        }

      }

    }

    return nil

  }

}
