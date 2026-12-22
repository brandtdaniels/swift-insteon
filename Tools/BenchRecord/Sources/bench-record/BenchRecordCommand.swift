import ArgumentParser
import BenchRecord
import Foundation
import InsteonDeviceCatalog

@main
struct BenchRecordCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "bench-record",
    abstract: "Keeps the record of a bench run, and refuses the unlink step and the report while anything is untested.",
    subcommands: [Start.self, Add.self, List.self, Mark.self, Unlink.self, Report.self]
  )
}

struct RecordOptions: ParsableArguments {
  @Option(help: "The run's record, a file outside any git repository.")
  var record: String

  var file: RecordFile {
    RecordFile(url: URL(fileURLWithPath: record))
  }
}

extension BenchRecord {
  func loadCatalog() throws -> DeviceCatalog {
    try DeviceCatalog(json: Data(contentsOf: URL(fileURLWithPath: catalog)))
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

struct Start: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Starts a record for the repository's head commit.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The repository under test. The current directory by default.")
  var root = "."

  @Option(help: "The catalog.json the items come from. The copy bundled in the repository by default.")
  var catalog: String?

  func run() throws {
    let repository = try git(["rev-parse", "--show-toplevel"], in: root)
    guard try git(["status", "--porcelain", "--untracked-files=no"], in: repository).isEmpty else {
      throw BenchFailure.refused("The working tree has changes, so a build of it isn't the head commit. Commit them first.")
    }
    let bundled = "\(repository)/Packages/InsteonDeviceCatalog/Sources/InsteonDeviceCatalog/Resources/catalog.json"
    let record = BenchRecord(
      commit: try git(["rev-parse", "HEAD"], in: repository),
      repository: repository,
      catalog: catalog.map { URL(fileURLWithPath: $0).path } ?? bundled
    )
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

  func run() throws {
    var record = try options.file.read()
    let added = BenchDevice(name: device, category: category, subcategory: subcategory, firmware: firmware)
    try record.add(added)
    let items = added.items(in: try record.loadCatalog())
    try options.file.write(record)
    print("Added \(device): \(items.filter { $0.kind != .offLimits }.count) items to mark.")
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
        if open, mark != nil || item.kind == .offLimits {
          continue
        }
        let state = item.kind == .offLimits ? "off limits, never send it" : mark?.outcome.rawValue ?? "open"
        print("  \(item.name)\(item.kind == .setting ? " (setting)" : ""): \(state)")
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

  @Option(help: "What the run did with the items.")
  var outcome: BenchMark.Outcome

  @Option(help: "Why, for every outcome but passed. It goes in the pull request.")
  var note: String?

  @Flag(help: "The setting was put back and read back.")
  var putBack = false

  @Argument(help: "The items, as list names them.")
  var items: [String]

  func run() throws {
    var record = try options.file.read()
    let catalog = try record.loadCatalog()
    try record.mark(items, of: device, as: BenchMark(outcome: outcome, note: note, putBack: putBack), in: catalog)
    try options.file.write(record)
    print("Marked \(items.count) \(outcome.rawValue). \(record.unresolved(of: [try record.device(named: device)], in: catalog).count) open on \(device).")
  }
}

struct Unlink: ParsableCommand {
  static let configuration = CommandConfiguration(abstract: "Prints how to unlink a device, once every item of it is marked.")

  @OptionGroup var options: RecordOptions

  @Option(help: "The device's name in the record.")
  var device: String

  func run() throws {
    let record = try options.file.read()
    print(try record.unlinkStep(for: device, in: record.loadCatalog()))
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
    let head = try git(["rev-parse", "HEAD"], in: record.repository)
    print(try record.report(head: head, result: result, left: left, in: record.loadCatalog()))
  }
}
