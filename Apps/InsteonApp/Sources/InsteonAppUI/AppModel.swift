import InsteonClient
import InsteonCore
import Foundation
import InsteonDemo
import InsteonService
import Observation

/// Which network the app runs on.
public enum NetworkChoice: Sendable {
  /// A made-up network that needs no Hub and no pairing.
  case demo
  /// A service reached through a connection.
  case paired(ClientConnection)
}

/// The network a screen calls, whichever the choice was. Both answer through the same service protocols.
public struct AppNetwork: DeviceQuerying, DeviceCommanding, SceneManaging, DeviceLinking {
  fileprivate enum Backing: Sendable {
    case demo(InsteonService, ServiceScenes<InsteonService>, ServiceLinks<InsteonService>)
    case paired(ClientConnection)
  }

  fileprivate let backing: Backing

  init(_ choice: NetworkChoice) {
    switch choice {
    case .demo:
      // One adapter for the network's life, so its record of applies by key outlives each call.
      let service = DemoNetwork.make()
      backing = .demo(service, ServiceScenes(service), ServiceLinks(service))
    case let .paired(connection): backing = .paired(connection)
    }
  }

  public func devices() async throws -> [ServiceDevice] {
    switch backing {
    case let .demo(service, _, _): try await service.devices()
    case let .paired(connection): try await connection.devices()
    }
  }

  public func execute(_ command: ServiceCommand) async throws -> CommandReceipt {
    switch backing {
    case let .demo(service, _, _): try await service.execute(command)
    case let .paired(connection): try await connection.execute(command)
    }
  }

  public func scenes() async throws -> SceneList {
    switch backing {
    case let .demo(_, scenes, _): try await scenes.scenes()
    case let .paired(connection): try await connection.scenes()
    }
  }

  public func refreshScenes() async throws -> SceneList {
    switch backing {
    case let .demo(_, scenes, _): try await scenes.refreshScenes()
    case let .paired(connection): try await connection.refreshScenes()
    }
  }

  public func runScene(_ number: Int, action: SceneAction, idempotencyKey: String?) async throws -> SceneRunReceipt {
    switch backing {
    case let .demo(_, scenes, _): try await scenes.runScene(number, action: action, idempotencyKey: idempotencyKey)
    case let .paired(connection): try await connection.runScene(number, action: action, idempotencyKey: idempotencyKey)
    }
  }
}

extension AppNetwork {
  public func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan {
    switch backing {
    case let .demo(_, scenes, _): try await scenes.planSceneMembership(scene: scene, add: add, remove: remove)
    case let .paired(connection): try await connection.planSceneMembership(scene: scene, add: add, remove: remove)
    }
  }

  public func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String?) async throws -> SceneMembershipOutcome {
    switch backing {
    case let .demo(_, scenes, _): try await scenes.applySceneMembership(scene: scene, planId: planId, consent: consent, idempotencyKey: idempotencyKey)
    case let .paired(connection): try await connection.applySceneMembership(scene: scene, planId: planId, consent: consent, idempotencyKey: idempotencyKey)
    }
  }
}

extension AppNetwork {
  public func planLink(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool) async throws -> DeviceLinkPlan {
    switch backing {
    case let .demo(_, _, links): try await links.planLink(action: action, device: device, cascade: cascade)
    case let .paired(connection): try await connection.planLink(action: action, device: device, cascade: cascade)
    }
  }

  public func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String?) async throws -> DeviceLinkOutcome {
    switch backing {
    case let .demo(_, _, links): try await links.applyLink(planId: planId, consent: consent, idempotencyKey: idempotencyKey)
    case let .paired(connection): try await connection.applyLink(planId: planId, consent: consent, idempotencyKey: idempotencyKey)
    }
  }
}

/// The app's choice of network and the screen it gives.
///
/// The launch argument `--demo` chooses the demo network, so the app runs with no Hub. With no
/// choice made, the app asks which network to use.
@MainActor
@Observable
public final class AppModel {
  /// The launch argument that chooses the demo network.
  public static let demoArgument = "--demo"

  /// The devices screen over the chosen network, or `nil` until a choice is made.
  public private(set) var devices: DevicesScreen<AppNetwork>?

  /// The scenes screen over the chosen network, or `nil` until a choice is made.
  public private(set) var scenes: ScenesScreen<AppNetwork>?

  /// A value that differs after each choice, for a view to use as its identity so it takes the new screen.
  public private(set) var identity = 0

  /// The paired network the app runs on, or `nil` on the demo and before any choice.
  public private(set) var pairedName: String?

  /// What to tell the person about pairing: why a document wasn't taken, or a saved pairing that couldn't be read.
  public private(set) var pairingNotice: String?

  private var pairedServiceID: String?
  private let store: PairingStore?
  private let connect: @Sendable (ClientPairing) -> ClientConnection

  /// Creates the model from the process's launch arguments.
  ///
  /// - Parameters:
  ///   - arguments: The launch arguments.
  ///   - store: Where the pairing is kept. With none, a pairing lasts until the app quits.
  ///   - connect: Makes the connection for a pairing.
  public init(
    arguments: [String],
    store: PairingStore? = nil,
    connect: @escaping @Sendable (ClientPairing) -> ClientConnection = { ClientConnection(pairing: $0) }
  ) {
    self.store = store
    self.connect = connect
    if arguments.contains(Self.demoArgument) { choose(.demo) }
  }

  /// Runs the app on the saved pairing, unless a network was already chosen.
  public func restore() async {
    guard devices == nil, let store else { return }
    do {
      // Another choice may have been made while the store was read.
      if let pairing = try await store.load().last, devices == nil { use(pairing) }
    } catch PairingStore.Failure.unreadable {
      pairingNotice = "The saved pairing is damaged. Pairing again replaces it."
    } catch PairingStore.Failure.unsupportedVersion {
      pairingNotice = "The pairing was saved by a newer version. Update the app."
    } catch {
      pairingNotice = "The saved pairing couldn't be read."
    }
  }

  /// Pairs with the service that showed `document` and runs the app on it, replacing any earlier pairing.
  public func pair(_ document: String) async {
    pairingNotice = nil
    let pairing: ClientPairing
    do {
      pairing = try ClientPairing(decoding: Data(document.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
    } catch ClientPairing.Failure.unsupportedVersion {
      pairingNotice = "That pairing document is from a newer version. Update the app."
      return
    } catch {
      pairingNotice = "That isn't a pairing document. Paste all of what the service showed, from { to }."
      return
    }
    guard !pairing.paths(transports: []).isEmpty else {
      pairingNotice = "That document has no address this app can reach. It needs one on the local network, or one with https."
      return
    }
    do {
      try await keep(pairing)
    } catch {
      pairingNotice = "The pairing couldn't be saved. It lasts until the app quits, so ask the service for a new document."
    }
    use(pairing)
  }

  /// Saves a pairing as the only one.
  private func keep(_ pairing: ClientPairing) async throws {
    guard let store else { return }
    try await store.discardUnreadable()
    try await store.save(pairing)
    // One left behind does no harm: the newest is the one restored, and forgetting removes them all.
    for other in (try? await store.load()) ?? [] where other.serviceID != pairing.serviceID {
      try? await store.remove(serviceID: other.serviceID)
    }
  }

  /// Forgets the paired network and every saved credential, and asks which network to use again.
  public func forget() async {
    guard pairedServiceID != nil else { return }
    do {
      if let store {
        for pairing in try await store.load() { try await store.remove(serviceID: pairing.serviceID) }
      }
    } catch {
      pairingNotice = "The pairing couldn't be removed."
      return
    }
    identity += 1
    (devices, scenes, network, pairedName, pairedServiceID, pairingNotice) = (nil, nil, nil, nil, nil, nil)
  }

  /// Puts away what was said about pairing.
  public func dismissPairingNotice() {
    pairingNotice = nil
  }

  private func use(_ pairing: ClientPairing) {
    choose(.paired(connect(pairing)))
    (pairedName, pairedServiceID) = (pairing.name, pairing.serviceID)
  }

  private var network: AppNetwork?

  /// A screen that adds or removes a device on the chosen network, or `nil` until a choice is made.
  public func linkScreen(_ action: DeviceLinkAction, device: InsteonAddress?) -> DeviceLinkScreen<AppNetwork>? {
    guard let network else { return nil }
    let devices = devices
    let scenes = scenes
    return DeviceLinkScreen(network: network, action: action, device: device) {
      await devices?.load()
      await scenes?.load()
    }
  }

  /// Runs the app on a network, replacing any earlier choice.
  public func choose(_ choice: NetworkChoice) {
    identity += 1
    (pairedName, pairedServiceID) = (nil, nil)
    let network = AppNetwork(choice)
    self.network = network
    devices = DevicesScreen(network: network)
    scenes = ScenesScreen(network: network)
  }
}
