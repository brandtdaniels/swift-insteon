import Foundation
import InsteonDeviceCatalog

/// What a bench run did with one item.
public struct BenchMark: Codable, Equatable {
  public enum Outcome: String, Codable, CaseIterable, Sendable {
    /// Tested, and the device did what the catalog says.
    case passed

    /// Tested, and the device did something else, didn't answer, or what it did couldn't be
    /// confirmed.
    case differed

    /// Could be tested and wasn't: nothing was sent.
    case skipped

    /// Can't be tested on this bench: nothing was sent.
    case untestable

    /// Sent to a device that was reached, which refused it or did nothing with it. A device
    /// that didn't answer is ``differed``.
    case unsupported
  }

  public var outcome: Outcome

  /// The reason, which every outcome but `passed` needs.
  public var note: String?

  /// Whether what the test changed was put back and read back.
  public var putBack: Bool

  public init(outcome: Outcome, note: String? = nil, putBack: Bool = false) {
    self.outcome = outcome
    self.note = note
    self.putBack = putBack
  }
}

/// A device on the bench, named by its structure and never by its address.
public struct BenchDevice: Codable, Equatable {
  public var name: String
  public var category: UInt8
  public var subcategory: UInt8
  public var firmware: UInt8

  /// The marks, by item name.
  public var marks: [String: BenchMark] = [:]

  public init(name: String, category: UInt8, subcategory: UInt8, firmware: UInt8) {
    self.name = name
    self.category = category
    self.subcategory = subcategory
    self.firmware = firmware
  }
}

/// The record of one bench run: the commit it tests, its devices and what was done with each item.
///
/// The record holds the marks and not the items: they come from the catalog each time, so an
/// item can't go missing from the record.
public struct BenchRecord: Codable, Equatable {
  /// The commit the run tests.
  public var commit: String

  /// The path of the repository the commit is in.
  public var repository: String

  /// The path of the catalog the items come from.
  public var catalog: String

  /// The digest of the catalog when the run started, so a changed one is refused.
  public var catalogDigest: String

  public var devices: [BenchDevice] = []

  public init(commit: String, repository: String, catalog: String, catalogDigest: String) {
    self.commit = commit
    self.repository = repository
    self.catalog = catalog
    self.catalogDigest = catalogDigest
  }

  /// Adds a device.
  ///
  /// - Parameter undescribed: Whether the catalog is known to have no command set for the device.
  ///   Without it such a device is refused, since a mistyped identity looks the same.
  public mutating func add(_ device: BenchDevice, undescribed: Bool = false, in catalog: DeviceCatalog) throws {
    try PublicText.check(device.name, as: "The device's name")
    guard undescribed || device.commands(in: catalog) != nil else {
      throw BenchFailure.refused("The catalog has no command set for that identity and firmware version. Check them against ID Request. If they're right, add the device with --undescribed.")
    }
    guard !devices.contains(where: { $0.name == device.name }) else {
      throw BenchFailure.refused("The record already has a device named \(device.name).")
    }
    devices.append(device)
  }

  public func device(named name: String) throws -> BenchDevice {
    devices[try index(of: name)]
  }

  /// Marks items of a device, or none of them if any can't have the mark.
  ///
  /// - Parameter replacing: Whether an item marked before may get another mark.
  public mutating func mark(_ names: [String], of device: String, as mark: BenchMark, replacing: Bool = false, in catalog: DeviceCatalog) throws {
    let index = try index(of: device)
    let items = devices[index].items(in: catalog)
    let observed = Self.observations.map(\.name)

    if let note = mark.note {
      try PublicText.check(note, as: "The note")
    } else if mark.outcome != .passed {
      throw BenchFailure.refused("An item marked \(mark.outcome.rawValue) needs a note that says why.")
    }

    for name in names {
      if let refusal = Self.releaseRefusal(of: name, mark, observations: observed) {
        throw BenchFailure.refused(refusal)
      }
      let item = items.first { $0.name == name }
      guard item != nil || observed.contains(name) || name == Self.unlinked || name.hasPrefix(PendingRun.prefix) else {
        throw BenchFailure.refused("\(device) has no item \(name).")
      }
      guard item?.kind != .offLimits else {
        throw BenchFailure.refused("\(name) is off limits: a run never sends it, and it needs no mark.")
      }
      guard item?.kind != .setting || mark.outcome != .passed || mark.putBack else {
        throw BenchFailure.refused("\(name) changes the device: put back what it changed, read it back, then mark it with --put-back.")
      }
      if let earlier = devices[index].marks[name], !replacing {
        throw BenchFailure.refused("\(name) is marked \(earlier.outcome.rawValue) already. Give --replace to mark it again.")
      }
    }

    // More testing may have linked the device again, so the unlink is said anew after it.
    if !names.contains(Self.unlinked) {
      devices[index].marks[Self.unlinked] = nil
    }
    for name in names {
      devices[index].marks[name] = mark
    }
  }

  /// The items of the devices that nobody has marked, each as `DEVICE: ITEM`.
  public func unresolved(of devices: [BenchDevice], in catalog: DeviceCatalog) -> [String] {
    devices.flatMap { device in
      device.items(in: catalog)
        .filter { $0.kind != .offLimits && device.marks[$0.name] == nil }
        .map { "\(device.name): \($0.name)" }
    }
  }

  /// How to unlink a device, refused while anything ``release(_:pending:in:)`` asks for but the
  /// unlink is open, or when the head isn't the commit the run tests, since the run would have to
  /// be repeated.
  public func unlinkStep(for name: String, head: String, pending: [PendingRun], in catalog: DeviceCatalog) throws -> String {
    let device = try device(named: name)
    try requireHead(head)
    try requireNothingOpen(openBeforeUnlink(of: device, pending: pending, in: catalog))

    return leftChangedWarning(of: device, in: catalog) + """
      Nothing is open on \(name). Unlink it, read both sides back, then mark \(Self.unlinked) and run release:
        insteon unlink ADDRESS --all
      """
  }

  /// The pull request template's Hardware test section, refused while any item of any device is
  /// unresolved or when the head isn't the commit the run tested.
  ///
  /// - Parameters:
  ///   - head: The repository's head commit when the report is made.
  ///   - result: The plan of the change's own test and what came of it.
  ///   - left: The state the devices were left in.
  public func report(head: String, result: String, left: String, in catalog: DeviceCatalog) throws -> String {
    guard !devices.isEmpty else {
      throw BenchFailure.refused("The record has no device.")
    }
    try requireHead(head)
    try PublicText.check(result, as: "The result")
    try PublicText.check(left, as: "The state")
    try requireResolved(devices, in: catalog)

    let identities = devices.map {
      "\($0.name) (category \(Self.hex($0.category)), subcategory \(Self.hex($0.subcategory)), firmware \(Self.hex($0.firmware)))"
    }
    var lines = [
      "Needed: yes",
      "",
      "- Models: \(devices.map { $0.modelEntry(in: catalog) }.joined(separator: "; "))",
      "- Head commit tested: \(commit)",
      "- Devices and firmware: \(identities.joined(separator: "; "))",
      "- Plan and result: \(result)"
    ]
    for device in devices {
      lines += Self.coverage(of: device, items: device.items(in: catalog))
      if device.commands(in: catalog) == nil {
        lines.append("    - The catalog has no command set for it, so only standard commands were listed")
      }
    }
    lines.append("- State the devices were left in: \(left)")
    return lines.joined(separator: "\n")
  }

  /// The catalog's `commandSupport` record of one device's firmware version, as JSON, refused
  /// while any item of the device is unmarked or when the head isn't the commit the run tested.
  ///
  /// Only a passed item is supported. An item that differed, was skipped, couldn't be tested or
  /// is off limits is not tested, with why.
  ///
  /// - Parameters:
  ///   - observedWith: What sent the commands, such as a Hub and its modem firmware.
  public func support(for name: String, observedWith: String, head: String, in catalog: DeviceCatalog) throws -> String {
    let device = try device(named: name)
    try requireHead(head)
    try PublicText.check(observedWith, as: "What sent the commands")
    try requireResolved([device], in: catalog)

    var record = SupportRecord(
      category: Self.hex(device.category), subcategory: Self.hex(device.subcategory), firmware: Self.hex(device.firmware), observedWith: observedWith)

    for item in device.items(in: catalog) {
      guard let mark = device.marks[item.name] else {
        record.notTested.append(.init(item: item.name, reason: "Never sent: the catalog calls it destructive, guards it or gives an effect the run doesn't know."))
        continue
      }

      switch mark.outcome {
      case .passed where item.isWriteGuarded:
        record.notTested.append(.init(item: item.name, reason: "Only read: the catalog guards its write, so a run never sends it."))
      case .passed:
        record.supported.append(item.name)
      case .unsupported:
        record.notSupported.append(.init(item: item.name, reason: mark.note ?? ""))
      case .differed, .skipped, .untestable:
        record.notTested.append(.init(item: item.name, reason: "\(mark.outcome.rawValue): \(mark.note ?? "")"))
      }
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return String(decoding: try encoder.encode(record), as: UTF8.self)
  }

  /// A record as the catalog's schema has it.
  private struct SupportRecord: Encodable {
    struct Result: Encodable {
      var item: String
      var reason: String
    }

    var category: String
    var subcategory: String
    var firmware: String
    var observedWith: String
    var supported: [String] = []
    var notSupported: [Result] = []
    var notTested: [Result] = []
  }

  private static func coverage(of device: BenchDevice, items: [BenchItem]) -> [String] {
    let marked = items.compactMap { item in device.marks[item.name].map { (item: item, mark: $0) } }
    let offLimits = items.filter { $0.kind == .offLimits }.map { "`\($0.name)`" }
    let counts = BenchMark.Outcome.allCases.map { outcome in
      "\(marked.filter { $0.mark.outcome == outcome }.count) \(outcome.rawValue)"
    }

    var lines = ["  - \(device.name): \(counts.joined(separator: ", ")), \(offLimits.count) off limits"]
    for (item, mark) in marked where mark.outcome != .passed {
      let changed = isLeftChanged(item, on: device) ? ", not put back" : ""
      lines.append("    - `\(item.name)` \(mark.outcome.rawValue)\(changed): \(mark.note ?? "")")
    }
    if !offLimits.isEmpty {
      lines.append("    - Off limits, never sent: \(offLimits.joined(separator: ", "))")
    }
    return lines
  }

  /// Whether a test changed the device and nobody put it back.
  static func isLeftChanged(_ item: BenchItem, on device: BenchDevice) -> Bool {
    guard item.kind == .setting, let mark = device.marks[item.name] else {
      return false
    }
    return mark.outcome == .differed && !mark.putBack
  }

  func requireHead(_ head: String) throws {
    guard head == commit else {
      throw BenchFailure.refused("The run tested \(commit) and the head is \(head). A run on another commit doesn't count.")
    }
  }

  private func requireNothingOpen(_ open: [String]) throws {
    guard open.isEmpty else {
      throw BenchFailure.unresolved(open)
    }
  }

  private func requireResolved(_ devices: [BenchDevice], in catalog: DeviceCatalog) throws {
    let open = unresolved(of: devices, in: catalog)
    guard open.isEmpty else {
      throw BenchFailure.unresolved(open)
    }
  }

  private func index(of name: String) throws -> Int {
    guard let index = devices.firstIndex(where: { $0.name == name }) else {
      throw BenchFailure.refused("The record has no device named \(name).")
    }
    return index
  }

  static func hex(_ byte: UInt8) -> String {
    "0x" + String(format: "%02X", Int(byte))
  }
}
