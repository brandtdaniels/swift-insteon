import Foundation
import InsteonCLISupport
import InsteonConfiguration
import InsteonCore

/// `insteon discover`: finds Hubs on the local network, and with Insteon Connect when asked.
///
/// The reusable parts, running local and Insteon Connect discovery, stopping at the first Hub,
/// merging duplicates, and the password policy for confirming a Hub, live in InsteonCore's
/// `HubSearch`, and the order of the searches and when they fail in InsteonCLISupport's
/// `HubDiscovery`. This command is the progress and prompts, and the output around them.
enum DiscoverCommand {

  /// A Hub as `--json` prints it. The identity is left out when it isn't known.
  struct FoundHub: Encodable {

    let host: String

    let port: Int

    var insteonID: String?

    /// How the Hub was found: `local`, `insteonConnect` or both.
    var foundBy: [String]

    var category: String?

    var subcategory: String?

    var firmwareVersion: String?

    var unitType: String?

    /// The Hub's own firmware as Insteon's service prints it, when asked.
    var firmware: String?

    var product: String?

    /// `hub`, or `hubPro` for a Hub Pro, which the command lists but can't control.
    var kind: String

  }

  /// How often the local search says it's still going.
  private static let progressInterval: Duration = .seconds(5)

  static func run(_ options: DiscoverOptions, envFilePath: String?, hubName: String? = nil, printsJSON: Bool) async throws {

    // Read before searching, so a missing user name or password stops the command at once.
    let environment: [String: String]? = try options.identifiesHubs
      ? CommandSession.loadEnvironment(explicitPath: envFilePath, hubName: hubName)
      : nil
    let credentials: HubCredentials? = try environment.map { try HubCredentials(environment: $0) }

    // Without a person to ask before each Hub is sent the password, it's sent only to the one
    // Hub named.
    try options.checkIdentifying(readsFromTerminal: Terminal.readsFromTerminal)

    let names = ProductNames()
    // The ports and models of a Hub Pro's interface come from the catalog, so a catalog that
    // gives none finds none.
    let search = HubSearch(hubProPorts: names.catalog?.hubProPorts ?? [], hubProModels: names.catalog?.hubProModels ?? [])
    var hubs: [HubCandidate] = try await HubDiscovery.search(
      options,
      insteonConnect: { () async throws -> [HubCandidate] in try await search.insteonConnectHubs() },
      insteonStage: { () async throws -> [HubCandidate] in try await search.insteonStageHubs() },
      localNetwork: { (stoppingAtFirst: Bool) async throws -> [HubCandidate] in try await searchLocalNetwork(search, stoppingAtFirst: stoppingAtFirst) },
      merge: { (hub: HubCandidate, hubs: inout [HubCandidate]) -> Void in HubSearch.merge(hub, into: &hubs) },
      note: Output.note,
      message: Names.message(for:)
    )

    if let credentials, let environment {

      try await identifyHubs(&hubs, search: search, target: options.identifyTarget, credentials: credentials, environment: environment)

    }

    let found = hubs.map { foundHub($0, names: names) }

    if printsJSON {

      try Output.json(found)

      return

    }

    guard !found.isEmpty else {

      Output.line("No Hubs found.")

      return

    }

    let sources: [DiscoveredHub] = zip(found, hubs).map { (hub: FoundHub, candidate: HubCandidate) -> DiscoveredHub in

      DiscoveredHub(
        product: hub.product ?? hub.unitType,
        host: hub.host,
        port: hub.port,
        insteonID: hub.insteonID,
        foundBy: hub.foundBy.compactMap { DiscoveryMethod(rawValue: $0)?.label },
        isHubPro: candidate.isHubPro
      )

    }

    for line in hubFileLines(sources) {

      Output.line(line)

    }

    if let note = HubText.candidateNote(options) {

      Output.note(note)

    }

    for note in HubText.hubProNote(settings: hubs.filter(\.isHubPro).map(\.hubProSettings)) {

      Output.note(note)

    }

  }

  /// The lines that list the Hubs and say where to save each one's settings and how to use it by
  /// name, or that it's already saved.
  private static func hubFileLines(_ hubs: [DiscoveredHub]) -> [String] {

    let environment = ProcessInfo.processInfo.environment
    let files = HubFiles(store: LocalHubFiles(), environment: environment)
    let saved: [SavedHubFile] = files.listing().entries.compactMap { (entry: HubListing.Entry) -> SavedHubFile? in

      guard let name = entry.name, let address = entry.address, entry.problem == nil else {

        return nil

      }

      return SavedHubFile(name: name, address: address)

    }

    return DiscoverText.lines(for: hubs, directory: files.hubsDirectory, home: environment["HOME"], saved: saved)

  }

  /// Searches the local network, saying how it's going on standard error, and stops at the
  /// first Hub when asked to.
  private static func searchLocalNetwork(_ search: HubSearch, stoppingAtFirst: Bool) async throws -> [HubCandidate] {

    let addressCount = try? search.searchableAddressCount()

    Output.note(
      "Searching \(addressCount.map { Wording.count($0, "address", plural: "addresses") } ?? "the addresses") on the local network"
        + (stoppingAtFirst ? ", stopping at the first Hub..." : "; this can take a minute...")
    )

    let interval = progressInterval
    let progress = Task {

      let clock = ContinuousClock()
      let start = clock.now

      while true {

        try await Task.sleep(for: interval)

        Output.note("Still searching, \(start.duration(to: clock.now).components.seconds) seconds so far...")

      }

    }

    defer { progress.cancel() }

    let found = try await search.searchLocalNetwork(stoppingAtFirstHub: stoppingAtFirst) { (hub: HubCandidate) -> Void in

      Output.note("Found a Hub at \(hub.host):\(hub.port)")

    }

    if found.stoppedAtFirstHub {

      Output.note("Stopped at the first Hub; 'insteon discover --all' searches every address.")

    }

    return found.hubs

  }

  /// Asks the Hubs found for Get IM Info, with the Hub's user name and password: only the Hub
  /// named, or else each Hub on the Hub's port that the person agrees to send them to.
  ///
  /// Asking stops at the first Hub that rejects the credentials, so they aren't tried on the
  /// rest. The policy for where the credentials go lives in InsteonCore's `HubSearch`; this
  /// asks the person and prints what came of each candidate.
  private static func identifyHubs(
    _ hubs: inout [HubCandidate],
    search: HubSearch,
    target: HubAddress?,
    credentials: HubCredentials,
    environment: [String: String]
  ) async throws {

    if let target {

      let index: Int? = hubs.firstIndex { target.matches(host: $0.host, port: $0.port) }

      guard let index else {

        Output.note(HubText.notFound(target))

        return

      }

      // Refused before anything is sent while the server, or another command, drives this Hub.
      let claim = try CommandSession.takeClaim(.hub(host: hubs[index].host, port: hubs[index].port), environment: environment)
      defer { claim?.release() }

      let outcome = try await search.identify(hubs[index], user: credentials.user, password: credentials.password)
      report(outcome, for: hubs[index])

      if case let .identified(info) = outcome {

        hubs[index].record(info)

      }

      return

    }

    // Each Hub's claim is taken after the person agrees and held only while it's asked, so a
    // Hub the server, or another command, drives is left out and isn't polled.
    let claim = HubIdentificationClaim(environment: environment, note: Output.note)

    if !hubs.isEmpty {

      Output.note("Identifying a Hub sends it the Hub's user name and password, unencrypted. Answer y only for a Hub you trust.")

    }

    let results = try await search.identify(
      hubs,
      user: credentials.user,
      password: credentials.password,
      sendsCredentials: { (hub: HubCandidate) async throws -> Bool in

        let address = "\(hub.host):\(hub.port)"

        await claim.release()

        guard try await Terminal.confirm("Send the Hub's credentials to \(address) to identify it? [y/N]") else {

          return false

        }

        return await claim.take(host: hub.host, port: hub.port)

      },
      onResult: { (hub: HubCandidate, outcome: HubIdentification) -> Void in

        report(outcome, for: hub)

      }
    )

    await claim.release()

    for (hub, outcome) in results {

      let asked = HubAddress(host: hub.host, port: hub.port)

      if case let .identified(info) = outcome, let index = hubs.firstIndex(where: { asked.matches(host: $0.host, port: $0.port) }) {

        hubs[index].record(info)

      }

    }

    if let note = HubText.identificationStopped(results.map(\.outcome)) {

      Output.note(note)

    }

  }

  /// Prints what came of asking a candidate for Get IM Info, without its credentials.
  private static func report(_ outcome: HubIdentification, for hub: HubCandidate) {

    if let note = HubText.identification(outcome, host: hub.host, port: hub.port, message: Names.message(for:)) {

      Output.note(note)

    }

  }

  /// A found Hub as `--json` and the table show it, naming its product from the catalog.
  private static func foundHub(_ hub: HubCandidate, names: ProductNames) -> FoundHub {

    var product: String?

    if let category = hub.category, let subcategory = hub.subcategory {

      product = names.name(category: category, subcategory: subcategory, firmwareVersion: hub.firmwareVersion)

    }

    // A Hub Pro the catalog doesn't name is still named as one.
    if product == nil, hub.isHubPro {

      product = HubText.hubProName

    }

    return FoundHub(
      host: hub.host,
      port: hub.port,
      insteonID: hub.insteonID.map { "\($0)" },
      foundBy: foundByRawValues(hub.foundBy),
      category: hub.category.map { "\($0)" },
      subcategory: hub.subcategory.map { "\($0)" },
      firmwareVersion: hub.firmwareVersion.map { "\($0)" },
      unitType: hub.unitType,
      firmware: hub.firmware,
      product: product,
      kind: hub.kind.rawValue
    )

  }

  /// The ways a Hub was found, as the raw values the `--json` and table output use, with Insteon
  /// Connect before the local network when both found it.
  private static func foundByRawValues(_ sources: Set<HubSource>) -> [String] {

    [HubSource.insteonConnect, .insteonStage, .bonjour, .localNetwork]
      .filter(sources.contains)
      .map { method(for: $0).rawValue }

  }

  /// The command's name for a discovery source.
  private static func method(for source: HubSource) -> DiscoveryMethod {

    switch source {
    case .localNetwork: .local
    case .insteonConnect: .insteonConnect
    case .insteonStage: .insteonStage
    case .bonjour: .bonjour
    }

  }

}
