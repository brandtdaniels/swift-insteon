import ArgumentParser
import BenchRecord
import Foundation
import InsteonDeviceCatalog

@main
struct BenchRecordCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "bench-record",
    abstract: "Keeps the record of a bench run. release alone says a device may be unplugged.",
    subcommands: [AskCommand.self, Start.self, Add.self, List.self, Mark.self, Unlink.self, Release.self, Report.self, Support.self, Live.self]
  )
}

struct RecordOptions: ParsableArguments {
  @Option(help: "The run's record, a file outside any git repository.")
  var record: String

  var file: RecordFile {
    RecordFile(url: URL(fileURLWithPath: record))
  }
}

/// Runs git in a directory and gives what it prints.
private func git(_ arguments: [String], in directory: String) throws -> String {
  let process = Process()
  let output = Pipe()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["git", "-C", directory] + arguments
  process.standardOutput = output
  try process.run()
  let data = output.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  guard process.terminationStatus == 0 else {
    throw BenchFailure.refused("git \(arguments.joined(separator: " ")) failed in \(directory).")
  }
  return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The repository's head commit, refused when the working tree isn't that commit: an untracked
/// file counts, since the Swift Package Manager builds it.
private func cleanHead(of repository: String) throws -> String {
  guard try git(["status", "--porcelain", "--untracked-files=normal"], in: repository).isEmpty else {
    throw BenchFailure.refused("The working tree has changes or untracked files, so a build of it isn't the head commit.")
  }
  return try git(["rev-parse", "HEAD"], in: repository)
}

/// The open pull requests waiting for a hardware run: this repository's and its sibling
/// repositories'. It refuses rather than leave one out when GitHub can't be read.
private func pendingRuns(of repository: String) throws -> [PendingRun] {
  let remote = try git(["remote", "get-url", "origin"], in: repository)
  let parts = remote.split { $0 == "/" || $0 == ":" }.map(String.init)
  guard parts.count >= 2 else {
    throw BenchFailure.refused("The repository's origin names no GitHub repository.")
  }
  var owner = parts[parts.count - 2]
  let own = parts[parts.count - 1].replacingOccurrences(of: ".git", with: "")
  // The repositories whose pull requests name device models.
  // A fork's pull requests are opened on the repository it was forked from.
  let repositoryData = try gitHub("repos/\(owner)/\(own)")
  if let parent = (try JSONSerialization.jsonObject(with: repositoryData) as? [String: Any])?["parent"] as? [String: Any],
    let login = (parent["owner"] as? [String: Any])?["login"] as? String
  {
    owner = login
  }
  let names = Set([own, "swift-insteon", "insteon-device-catalog"])

  return try names.sorted().flatMap { name in
    var runs: [PendingRun] = []
    var page = 1
    while true {
      let data = try gitHub("repos/\(owner)/\(name)/pulls?state=open&per_page=100&page=\(page)")
      runs += try PendingRun.waiting(in: data, repository: "\(owner)/\(name)")
      guard (try JSONSerialization.jsonObject(with: data) as? [Any])?.count == 100 else {
        return runs
      }
      page += 1
    }
  }
}

private func gitHub(_ path: String) throws -> Data {
  let process = Process()
  let output = Pipe()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["gh", "api", path]
  process.standardOutput = output
  try process.run()
  let data = output.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  guard process.terminationStatus == 0 else {
    throw BenchFailure.refused("gh couldn't list the open pull requests, so what is waiting for this device isn't known. Sign in with gh and try again.")
  }
  return data
}

struct AskCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "ask",
    abstract: "Prints the one message that asks a person for every unit and press.",
    discussion: """
      The file is JSON, kept outside the repository because it holds the units' IDs:

        {"units": [{"model": "9701", "id": "1A.2B.3C", "steps": [
          {"plugIn": true},
          {"press": "SET", "gesture": "hold", "seconds": 3},
          {"wait": 60},
          {"press": "SET", "gesture": "tap", "times": 2},
          {"powerCycle": 10}
        ]}]}

      "gesture" is "tap" or "doubleTap" with "times", or "hold" with "seconds". "also" says anything
      else in words, and asks for no press.
      """
  )

  @Argument(help: "The file of units and steps.")
  var file: String

  func run() throws {
    print(try Ask(contentsOf: URL(fileURLWithPath: file)).list())
    FileHandle.standardError.write(Data("This holds the units' IDs: send it to the person, and keep it out of pull requests.\n".utf8))
  }
}

struct Start: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Starts a record for the repository's head commit.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The repository under test. The current directory by default.")
  var root = "."

  @Option(help: "The catalog.json the items come from. The copy bundled in the repository by default.")
  var catalog: String?

  func run() throws {
    let repository = try git(["rev-parse", "--show-toplevel"], in: root)
    let commit = try cleanHead(of: repository)
    let bundled = "\(repository)/Packages/InsteonDeviceCatalog/Sources/InsteonDeviceCatalog/Resources/catalog.json"
    let path = catalog.map { URL(fileURLWithPath: $0).path } ?? bundled
    let digest = BenchRecord.digest(of: try Data(contentsOf: URL(fileURLWithPath: path)))
    let record = BenchRecord(commit: commit, repository: repository, catalog: path, catalogDigest: digest)
    _ = try record.loadCatalog()
    try options.file.create(record)
    print("Started a record for \(record.commit).")
  }
}

struct Add: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Adds a device, by the identity it reported to ID Request.")

  @OptionGroup var options: RecordOptions

  @Option(help: "What to call the device in the pull request. Not its address.")
  var device: String

  @Option(help: "The category, such as 0x01.", transform: byte)
  var category: UInt8

  @Option(help: "The subcategory, such as 0x20.", transform: byte)
  var subcategory: UInt8

  @Option(help: "The firmware version, such as 0x41.", transform: byte)
  var firmware: UInt8

  @Flag(help: "The identity is right and the catalog has no command set for it.")
  var undescribed = false

  func run() throws {
    let added = BenchDevice(name: device, category: category, subcategory: subcategory, firmware: firmware)
    try options.file.update { record in
      let catalog = try record.loadCatalog()
      try record.add(added, undescribed: undescribed, in: catalog)
      print("Adding \(device): \(record.unresolved(of: [added], in: catalog).count) items and \(BenchRecord.observations.count) observations to mark.")
      if let untested = try BenchRecord.untestedInCatalog(added, data: Data(contentsOf: URL(fileURLWithPath: record.catalog))) {
        print("The catalog records a test of this identity and firmware, with \(untested) items not tested. Ask for another unit of it only for those or for a pull request that waits for a run.")
      }
    }
  }
}

/// A byte written as `0x` and hexadecimal digits.
private func byte(_ text: String) throws -> UInt8 {
  guard text.hasPrefix("0x"), let value = UInt8(text.dropFirst(2), radix: 16) else {
    throw ValidationError("\(text) isn't a byte such as 0x41.")
  }
  return value
}

struct List: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Lists each device's items, with their marks.")

  @OptionGroup var options: RecordOptions

  @Flag(help: "Only the items nobody has marked.")
  var open = false

  func run() throws {
    let record = try options.file.read()
    let catalog = try record.loadCatalog()
    for device in record.devices {
      print("\(device.name):")
      for item in device.items(in: catalog) {
        let mark = device.marks[item.name]
        if open, mark.map({ $0.outcome != .skipped }) ?? false || item.kind == .offLimits {
          continue
        }
        let state = item.kind == .offLimits ? "off limits, never send it" : mark?.outcome.rawValue ?? "open"
        let guarded = item.guardedFlags.isEmpty ? "" : ", write as read: \(item.guardedFlags.joined(separator: " "))"
        print("  \(item.name)\(item.kind == .setting ? " (put back\(guarded))" : ""): \(state)")
      }
      let observed = BenchRecord.observations.map { ($0.name, " (\($0.asks))") } + [(BenchRecord.unlinked, "")]
      for (name, asks) in observed where !open || device.marks[name] == nil || device.marks[name]?.outcome == .skipped {
        let note = device.marks[name]?.note.map { ", \($0)" } ?? ""
        print("  \(name)\(asks): \(device.marks[name]?.outcome.rawValue ?? "open")\(note)")
      }
    }
  }
}

extension BenchMark.Outcome: ExpressibleByArgument {}

struct Mark: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Marks items of a device with what the run did.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The device's name in the record.")
  var device: String

  @Option(help: "What the run did. Use skipped or untestable only when nothing was sent, unsupported only when the device was reached and refused it or did nothing, and differed for anything not confirmed, no answer included.")
  var outcome: BenchMark.Outcome

  @Option(help: "Why, for every outcome but passed. It goes in the pull request.")
  var note: String?

  @Flag(help: "What the test changed was put back and read back.")
  var putBack = false

  @Flag(help: "Mark an item again that has a mark.")
  var replace = false

  @Argument(help: "The items, as list names them.")
  var items: [String]

  func run() throws {
    try options.file.update { record in
      let catalog = try record.loadCatalog()
      try record.mark(items, of: device, as: BenchMark(outcome: outcome, note: note, putBack: putBack), replacing: replace, in: catalog)
      print("Marking \(items.count) \(outcome.rawValue). \(record.openBeforeUnlink(of: try record.device(named: device), pending: [], in: catalog).count) open on \(device) before its unlink.")
    }
  }
}

struct Unlink: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Prints how to unlink a device, once nothing else holds it.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The device's name in the record.")
  var device: String

  func run() throws {
    let record = try options.file.read()
    let head = try cleanHead(of: record.repository)
    let pending = try pendingRuns(of: record.repository)
    print(try record.unlinkStep(for: device, head: head, pending: pending, in: record.loadCatalog()))
  }
}

struct Release: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Says whether a device may be unplugged, and what is still open when it may not.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The device's name in the record.")
  var device: String

  func run() throws {
    let record = try options.file.read()
    let head = try cleanHead(of: record.repository)
    let pending = try pendingRuns(of: record.repository)
    do {
      print(try record.release(device, head: head, pending: pending, in: record.loadCatalog()))
    } catch let failure as BenchFailure {
      // Keep the unlink when it is all that was asked for and nothing else is open.
      if case let .unresolved(open) = failure, open != ["\(device): \(BenchRecord.unlinked)"] {
        try options.file.update { $0.forgetUnlink(of: device) }
      }
      throw failure
    }
  }
}

struct Report: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Prints the pull request's Hardware test section, once every item is marked.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The plan of the change's own test, and what came of it.")
  var result: String

  @Option(help: "The state the devices were left in.")
  var left: String

  func run() throws {
    let record = try options.file.read()
    let head = try cleanHead(of: record.repository)
    print(try record.report(head: head, result: result, left: left, in: record.loadCatalog()))
  }
}

struct Support: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Prints the catalog's commandSupport record for a device, once every item of it is marked.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The device's name in the record.")
  var device: String

  @Option(help: "What sent the commands, such as a Hub and its modem firmware.")
  var observedWith: String

  func run() throws {
    let record = try options.file.read()
    let head = try cleanHead(of: record.repository)
    print(try record.support(for: device, observedWith: observedWith, head: head, in: record.loadCatalog()))
  }
}
