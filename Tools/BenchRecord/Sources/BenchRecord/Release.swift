import Foundation
import InsteonDeviceCatalog

/// Something to learn from a device that no catalog entry stands for.
public struct Observation: Equatable, Sendable {
  public let name: String
  public let asks: String
  /// Only a person at the device can learn it, so skipping it holds nothing.
  public var isSkippable = false
}

extension BenchRecord {
  /// What is learned from every device before it is let go, whatever the catalog lists. They are
  /// not the catalog's items, so the report and the support record leave them out.
  public static let observations = [
    Observation(name: "observe/unlistedCommands", asks: "Every plausible command and flag value the catalog doesn't list"),
    Observation(name: "observe/controller", asks: "What it sends when each of its controls, inputs or sensors is operated, by group", isSkippable: true),
    Observation(name: "observe/responder", asks: "What it does when each group it answers is sent, and how it answers the cleanups"),
    Observation(name: "observe/linkRecords", asks: "The records it and the modem keep when linked each way"),
    Observation(name: "observe/otherEffects", asks: "What else is seen or heard")
  ]

  /// The mark that says every link the run made is gone from both sides, read back.
  public static let unlinked = "release/unlinked"

  /// The one step that says a device may be unplugged. It is refused while any catalog item,
  /// observation or waiting pull request is open, anything testable without a person at the device
  /// was skipped, or the device is still linked.
  public func release(_ name: String, head: String, pending: [PendingRun], in catalog: DeviceCatalog) throws -> String {
    let device = try device(named: name)
    try requireHead(head)
    var open = openBeforeUnlink(of: device, pending: pending, in: catalog)
    if device.marks[Self.unlinked] == nil {
      open.append("\(name): \(Self.unlinked)")
    }
    guard open.isEmpty else {
      throw BenchFailure.unresolved(open)
    }
    return leftChangedWarning(of: device, in: catalog) + "\(name) may be unplugged."
  }

  /// Forgets that a device was unlinked. A refused release means more testing, which may link it
  /// again.
  public mutating func forgetUnlink(of name: String) {
    for index in devices.indices where devices[index].name == name {
      devices[index].marks[Self.unlinked] = nil
    }
  }

  /// Everything but the unlink that holds a device, each as `DEVICE: ITEM`.
  public func openBeforeUnlink(of device: BenchDevice, pending: [PendingRun], in catalog: DeviceCatalog) -> [String] {
    let names =
      device.items(in: catalog).filter { $0.kind != .offLimits }.map(\.name) + Self.observations.map(\.name)
      + pending.filter { $0.takes(device, in: catalog) }.map(\.name)
    let skippable = Set(Self.observations.filter(\.isSkippable).map(\.name))
    return names
      .filter { name in device.marks[name].map { $0.outcome == .skipped && !skippable.contains(name) } ?? true }
      .map { "\(device.name): \($0)" }
  }

  /// Why an observation, the unlink or a waiting run can't have a mark.
  static func releaseRefusal(of name: String, _ mark: BenchMark, observations: [String]) -> String? {
    if observations.contains(name), mark.note == nil {
      return "\(name) needs a note that says what was seen."
    }
    if name == unlinked, mark.outcome != .passed {
      return "\(name) is marked only as passed, once every link is gone from both sides and read back. Never leave a link."
    }
    if name.hasPrefix(PendingRun.prefix), mark.outcome != .untestable {
      return "Run \(name) and paste its report in that pull request. Mark it here only as untestable, with why."
    }
    return nil
  }

  func leftChangedWarning(of device: BenchDevice, in catalog: DeviceCatalog) -> String {
    let changed = device.items(in: catalog).filter { Self.isLeftChanged($0, on: device) }.map { "\n  \($0.name)" }
    return changed.isEmpty ? "" : "Not put back, so tell the owner first:\(changed.joined())\n"
  }
}

/// An open pull request whose hardware test hasn't run on its head commit.
public struct PendingRun: Equatable, Sendable {
  static let prefix = "pr/"

  /// `pr/OWNER/NAME#NUMBER@COMMIT`, as a record marks it, so a mark lasts only until the pull request changes.
  public let name: String

  /// The models its "Models:" line takes, each with the firmware versions that matter. `nil` when
  /// any device may be meant: the line says `any` or can't be read.
  let models: [String]?

  /// The pull requests that wait for a run, in one page of GitHub's list of a repository's pull
  /// requests.
  public static func waiting(in page: Data, repository: String) throws -> [PendingRun] {
    try JSONDecoder().decode([Pull].self, from: page).compactMap { pull -> PendingRun? in
      let body = (pull.body ?? "").replacingOccurrences(of: "\r\n", with: "\n")
        .replacing(#/<!--(?s:.*?)-->/#, with: "")
        .replacing(#/(?ms)^(?:```|~~~).*?^(?:```|~~~)[ \t]*$/#, with: "")
      // Only a section that says a run isn't needed lets a device go: one that can't be read holds it.
      var section = body[body.startIndex..<body.startIndex]
      if let start = body.firstRange(of: #/(?m)^## Hardware test[ \t]*$/#) {
        let rest = body[start.upperBound...]
        section = rest[..<(rest.firstRange(of: #/(?m)^## /#)?.lowerBound ?? rest.endIndex)]
      }
      guard section.trimmingCharacters(in: .whitespacesAndNewlines).prefixMatch(of: #/(?i)[*_]*Needed:[ \t*_]*no\b/#) == nil else {
        return nil
      }
      let tested = section.firstMatch(of: #/(?im)^[-*][ \t]+Head commit tested:.*?\b([0-9a-f]{7,40})\b/#)
      if let commit = tested?.1.lowercased(), pull.head.sha.lowercased().hasPrefix(commit) {
        return nil
      }
      let line = section.firstMatch(of: #/(?im)^[-*][ \t]+Models:[ \t]*(.*)$/#).map { $0.1.trimmingCharacters(in: .whitespaces) } ?? ""
      // The grammar the Why job holds the line to. Anything else, `any` among it, holds every device.
      let entries = line.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
      let entry = #/([0-9A-Z]+(-[0-9A-Z]+)*|0x[0-9A-F]{2}/0x[0-9A-F]{2})( \(firmware 0x[0-9A-F]{2}(, 0x[0-9A-F]{2})*\))?/#.ignoresCase()
      let isList = line.lowercased() != "any" && entries.allSatisfy { $0.wholeMatch(of: entry) != nil }
      let models = isList ? entries : nil
      return PendingRun(name: "\(prefix)\(repository)#\(pull.number)@\(pull.head.sha.prefix(12))", models: models)
    }
  }

  func takes(_ device: BenchDevice, in catalog: DeviceCatalog) -> Bool {
    guard let models else {
      return true
    }
    // Its product's model, or its category and subcategory: the line may name it either way.
    let own = [
      String(device.modelEntry(in: catalog).prefix { $0 != " " }),
      "\(BenchRecord.hex(device.category))/\(BenchRecord.hex(device.subcategory))"
    ]
    let isDescribed = !own[0].hasPrefix("0x")
    return models.contains { entry in
      let model = String(entry.prefix { $0 != " " })
      let firmware = entry.dropFirst(model.count)
      // A product's model can't be ruled out for a device the catalog has no profile for.
      let isThis = own.contains { model.caseInsensitiveCompare($0) == .orderedSame } || (!isDescribed && !model.hasPrefix("0x"))
      return isThis
        && (firmware.isEmpty || firmware.localizedCaseInsensitiveContains(BenchRecord.hex(device.firmware)))
    }
  }

  private struct Pull: Decodable {
    struct Head: Decodable {
      let sha: String
    }

    let number: Int
    let body: String?
    let head: Head
  }
}
