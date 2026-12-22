import Foundation
import InsteonDeviceCatalog

/// What a bench run did with one item.
public struct BenchMark: Codable, Equatable {
  public enum Outcome: String, Codable, CaseIterable, Sendable {
    /// Tested, and the device did what the catalog says.
    case passed

    /// Tested, and the device did something else.
    case differed

    /// Could be tested and wasn't.
    case skipped

    /// Can't be tested on this bench.
    case untestable
  }

  public var outcome: Outcome

  /// The reason, which every outcome but `passed` needs.
  public var note: String?

  /// Whether the setting was put back and read back.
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

  public var devices: [BenchDevice] = []

  public init(commit: String, repository: String, catalog: String) {
    self.commit = commit
    self.repository = repository
    self.catalog = catalog
  }

  public mutating func add(_ device: BenchDevice) throws {
    try PublicText.check(device.name, as: "The device's name")
    guard !devices.contains(where: { $0.name == device.name }) else {
      throw BenchFailure.refused("The record already has a device named \(device.name).")
    }
    devices.append(device)
  }

  public func device(named name: String) throws -> BenchDevice {
    devices[try index(of: name)]
  }

  /// Marks items of a device, or none of them if any can't have the mark.
  public mutating func mark(_ names: [String], of device: String, as mark: BenchMark, in catalog: DeviceCatalog) throws {
    let index = try index(of: device)
    let items = devices[index].items(in: catalog)

    if let note = mark.note {
      try PublicText.check(note, as: "The note")
    } else if mark.outcome != .passed {
      throw BenchFailure.refused("An item marked \(mark.outcome.rawValue) needs a note that says why.")
    }

    for name in names {
      guard let item = items.first(where: { $0.name == name }) else {
        throw BenchFailure.refused("\(device) has no item \(name).")
      }
      guard item.kind != .offLimits else {
        throw BenchFailure.refused("\(name) is off limits: a run never sends it, and it needs no mark.")
      }
      guard item.kind != .setting || mark.outcome != .passed || mark.putBack else {
        throw BenchFailure.refused("\(name) is a setting: put it back, read it back, then mark it with --put-back.")
      }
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

  /// How to unlink a device, refused while any of its items is unresolved.
  public func unlinkStep(for name: String, in catalog: DeviceCatalog) throws -> String {
    try requireResolved([device(named: name)], in: catalog)
    return """
      Every item of \(name) is marked. Once the owner agrees that nothing else is wanted from it, unlink it:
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
    guard head == commit else {
      throw BenchFailure.refused("The run tested \(commit) and the head is \(head). A run on another commit doesn't count.")
    }
    try PublicText.check(result, as: "The result")
    try PublicText.check(left, as: "The state")
    try requireResolved(devices, in: catalog)

    let identities = devices.map {
      "\($0.name) (category \(Self.hex($0.category)), subcategory \(Self.hex($0.subcategory)), firmware \(Self.hex($0.firmware)))"
    }
    var lines = [
      "Needed: yes",
      "",
      "- Head commit tested: \(commit)",
      "- Devices and firmware: \(identities.joined(separator: "; "))",
      "- Plan and result: \(result)"
    ]
    for device in devices {
      lines += Self.coverage(of: device, items: device.items(in: catalog))
    }
    lines.append("- State the devices were left in: \(left)")
    return lines.joined(separator: "\n")
  }

  private static func coverage(of device: BenchDevice, items: [BenchItem]) -> [String] {
    let marked = items.compactMap { item in device.marks[item.name].map { (name: item.name, mark: $0) } }
    let offLimits = items.filter { $0.kind == .offLimits }.map { "`\($0.name)`" }
    let counts = BenchMark.Outcome.allCases.map { outcome in
      "\(marked.filter { $0.mark.outcome == outcome }.count) \(outcome.rawValue)"
    }

    var lines = ["  - \(device.name): \(counts.joined(separator: ", ")), \(offLimits.count) off limits"]
    for (name, mark) in marked where mark.outcome != .passed {
      lines.append("    - `\(name)` \(mark.outcome.rawValue): \(mark.note ?? "")")
    }
    if !offLimits.isEmpty {
      lines.append("    - Off limits, never sent: \(offLimits.joined(separator: ", "))")
    }
    return lines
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

  private static func hex(_ byte: UInt8) -> String {
    "0x" + String(format: "%02X", Int(byte))
  }
}
