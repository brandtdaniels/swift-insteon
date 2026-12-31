import InsteonDeviceCatalog
import InsteonProtocol

/// One thing a device's bench run tests: a standard read, or an entry of its command set.
public struct BenchItem: Equatable {
  /// How a run treats the item, which the catalog's effects and guards decide.
  public enum Kind: Equatable {
    /// Test it. It leaves no setting to put back.
    case test

    /// Test it, then put back what it changed, a setting or a link, and read it back.
    case setting

    /// Never send it: the catalog calls it destructive, guards it, or gives an effect this
    /// package doesn't know.
    case offLimits
  }

  /// The entry's section and name, such as `flag/NAME`. A section keeps apart two entries that
  /// share a name.
  public let name: String
  public let kind: Kind

  /// Flags the item's write also carries that the catalog guards: a run writes them as it read them.
  public var guardedFlags: [String] = []

  /// Whether the catalog gives a way to write the entry and guards it, so a run only reads it.
  public var isWriteGuarded = false

  /// The reads any device may answer, each with the command that asks, so one the command set
  /// lists itself isn't an item twice.
  static let standardReads: [(name: String, command1: UInt8, command2: UInt8)] = [
    ("read/engineVersion", 0x0D, 0x00),
    ("read/idRequest", 0x10, 0x00),
    ("read/productData", 0x03, 0x00),
    ("read/ping", 0x0F, 0x00),
    ("read/status", 0x19, 0x00),
    ("read/allLinkDatabase", 0x2F, 0x00)
  ]

  /// The items of a command set.
  static func items(of commands: CommandSet) -> [BenchItem] {
    var items = commands.settingItems.map { setting -> BenchItem in
      switch setting.source {
      case let .flag(flag):
        // A guarded flag can cut the device off or lock it, so a run reads it and never writes it.
        let isWritten = flag.writeGuard == nil && commands.isWritable(setting)
        return BenchItem(name: "flag/\(flag.name)", kind: isWritten ? .setting : .test, isWriteGuarded: flag.writeGuard != nil)
      case let .reading(reading):
        return BenchItem(name: "reading/\(reading.name)", kind: .test)
      case let .value(value):
        let isWritten = commands.isWritable(setting)
        let guarded = commands.flagsHeld(by: value).filter { $0.writeGuard != nil }.map(\.name.rawValue)
        return BenchItem(name: "value/\(value.name)", kind: isWritten ? .setting : .test, guardedFlags: isWritten ? guarded : [])
      }
    }

    // A write of a value the extended Get doesn't return has no `value/` item to stand for it.
    if let settings = commands.extendedSettings {
      items += settings.writes
        .filter { write in write.bytes.contains { settings.value(named: $0.value) == nil } }
        .map { BenchItem(name: "write/\($0.name)", kind: .setting) }
    }

    items += commands.flagCommands.map { BenchItem(name: "flagCommand/\($0.name)", kind: kind(of: $0.effect, $0.sendGuard)) }
    items += commands.standardCommands.map { BenchItem(name: "command/\($0.name)", kind: kind(of: $0.effect, $0.sendGuard)) }
    items += commands.extendedCommands.map { command in
      let guarded = command.parameters.flatMap { parameter -> [String] in
        guard case let .flags(bits) = parameter.kind else {
          return []
        }
        return bits.filter { $0.writeGuard != nil }.map(\.name.rawValue)
      }
      return BenchItem(name: "extended/\(command.name)", kind: kind(of: command.effect, command.sendGuard), guardedFlags: guarded)
    }
    items += commands.serialCommands.map { BenchItem(name: "serial/\($0.name)", kind: kind(of: $0.effect, $0.sendGuard)) }
    return items
  }

  private static func kind(of effect: CommandEffect?, _ guarded: CommandGuard?) -> Kind {
    guard guarded == nil, let effect, effect.strictness != .destructive else {
      return .offLimits
    }
    return effect == .configuration || effect == .link ? .setting : .test
  }
}

extension BenchDevice {
  /// The command set the catalog gives the identity and firmware version the device reported.
  public func commands(in catalog: DeviceCatalog) -> CommandSet? {
    catalog.commandSet(
      category: DeviceCategory(rawValue: category),
      subcategory: DeviceSubcategory(rawValue: subcategory),
      firmwareVersion: FirmwareVersion(rawValue: firmware)
    )
  }

  /// The device as a "Models:" line names it: its product's model, or else its category and
  /// subcategory, with its firmware.
  func modelEntry(in catalog: DeviceCatalog) -> String {
    let profile = catalog.profile(
      category: DeviceCategory(rawValue: category),
      subcategory: DeviceSubcategory(rawValue: subcategory),
      firmwareVersion: FirmwareVersion(rawValue: firmware)
    )
    let model = profile?.model.rawValue ?? "\(BenchRecord.hex(category))/\(BenchRecord.hex(subcategory))"
    return "\(model) (firmware \(BenchRecord.hex(firmware)))"
  }

  /// Everything a run tests on the device: the standard reads, then what the catalog lists for it.
  public func items(in catalog: DeviceCatalog) -> [BenchItem] {
    let commands = commands(in: catalog)
    let fallback = catalog.categoryFallback(for: DeviceCategory(rawValue: category))?.standardCommands ?? []
    let standard = commands?.standardCommands ?? fallback

    let reads = BenchItem.standardReads
      .filter { read in !standard.contains { $0.command1 == read.command1 && $0.command2 == .fixed(read.command2) } }
      .map { BenchItem(name: $0.name, kind: .test) }
    // The fallback's commands are the lighting control the package sends a device without a
    // command set, so a run tests them.
    return reads + (commands.map(BenchItem.items(of:)) ?? fallback.map { BenchItem(name: "command/\($0.name)", kind: .test) })
  }
}
