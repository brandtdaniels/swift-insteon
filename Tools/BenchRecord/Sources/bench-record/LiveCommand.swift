import ArgumentParser
import BenchRecord
import Foundation
import InsteonCLISupport
import InsteonConfiguration
import InsteonCore

struct Live: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Runs a bench test from a plan file: reads settings, lists every step, then waits for each message.",
    discussion: """
      The plan is JSON, kept outside the repository because it holds addresses:

        {"devices": {"dimmer": "11.22.33"},
         "steps": [
           {"say": "Press the top button once", "expect": {"device": "dimmer", "group": 1, "command": "0x11"}},
           {"load": {"device": "dimmer", "level": 0}}
         ]}

      A step's "load" is switched by the run. "expect" waits for a "group" (with "command" to match one
      command; a heartbeat carries none, so leave it out to wait for one) or "setButton": true, for "seconds"
      at most (120 by default).
      """
  )

  @Option(help: "The plan file.")
  var plan: String

  @Option(help: "The Hub's address, as HOST or HOST:PORT. The environment file's by default.")
  var hub: String?

  @Option(help: "Read environment variables from PATH instead of the default file.")
  var envFile: String?

  func run() async throws {
    let plan = try LivePlan(json: try Data(contentsOf: URL(fileURLWithPath: self.plan)))
    let environment = try HubFiles(store: LocalHubFiles(), environment: ProcessInfo.processInfo.environment)
      .load(explicitPath: envFile, hubName: nil, warn: Self.note)
    let target = try ModemTarget.resolve(hub: hub, serialPath: nil, environment: environment)
    guard case let .hub(host, port) = target else { throw BenchFailure.refused("A live run needs a Hub.") }
    let location = try ModemTarget.hubLocation(host: host, port: port)
    let credentials = try HubCredentials(environment: environment)
    // Refused while the server, or another command, drives this Hub.
    let claim = try ModemClaim.take(target, holder: .command, environment: environment, warn: Self.note)
    defer { claim?.release() }

    // The copy bundled with the commit under test.
    let catalog = try ProductCatalog.load(contentsOf: ProductCatalog.bundledCatalogURL())
    do {
      try await Self.run(plan, host: host, location: location, credentials: credentials, catalog: catalog)
    } catch let failure as BenchFailure {
      throw failure
    } catch {
      // Never the error's own text, which can carry the Hub's host or a device's address.
      throw BenchFailure.refused("The session with the Hub failed: \(HubBench.words(for: error)).")
    }
  }

  private static func run(_ plan: LivePlan, host: String, location: HubLocation, credentials: HubCredentials, catalog: ProductCatalog) async throws {
    try await ModemSession.withHub(host: host, port: location.port, user: credentials.user, password: credentials.password, catalog: catalog) { session in
      let network = session.network(catalog: catalog, snapshot: NetworkSnapshot(), hub: location)
      let unseen = try await LiveRun(
        plan: plan,
        bench: HubBench(network: network),
        // Written at once, so a piped run shows each step while it waits on it.
        print: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
        ready: { readLine() != nil }
      ).run()
      guard unseen.isEmpty else {
        throw BenchFailure.refused("Not heard: step \(unseen.map(String.init).joined(separator: ", ")).")
      }
    }
  }

  private static func note(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
  }
}

/// The bench over a Hub's modem.
private struct HubBench: LiveBench {
  let network: DeviceNetwork

  func settings(of device: InsteonAddress) async throws -> [String] {
    let reading = try await Device(address: device, network: network).readSettings()
    return SettingsText.lines(for: reading).map { "\($0.title): \($0.valueText)" }
  }

  static func words(for error: any Error) -> String {
    if InsteonErrorDescription.isRejectedHubCredentials(error) { return "the Hub rejected its user name and password" }
    switch HubFailure(error) {
    case .stoppedAnswering?: return "the Hub stopped answering"
    case .unanswered?: return "the Hub did not answer"
    case nil: return "\(InsteonErrorDescription.scrubbedReason(for: error)) (\(type(of: error)))"
    }
  }

  func reason(for error: any Error) -> String {
    Self.words(for: error)
  }

  func setLoad(of device: InsteonAddress, to level: Int) async throws -> Int? {
    let target = Device(address: device, network: network)
    if level == 0 {
      _ = try await target.turnOff()
      return nil
    }
    return try await target.turnOn(level: level).ignoredLevel
  }

  func messages() async -> AsyncStream<LiveMessage> {
    let events = await network.monitor.changes()
    return AsyncStream { continuation in
      let task = Task {
        for await event in events {
          switch event {
          case let .groupCommand(command): continuation.yield(.group(command.device, group: command.group, command1: command.command1))
          case let .heartbeat(sender, group): continuation.yield(.group(sender, group: group, command1: nil))
          case let .setButtonPressed(press): continuation.yield(.setButton(press.device))
          default: continue
          }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }
}
