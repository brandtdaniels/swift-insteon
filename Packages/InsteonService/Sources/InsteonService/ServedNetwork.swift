import InsteonCore
import InsteonDeviceCatalog
import InsteonHubClient
import InsteonModem
import InsteonProtocol

/// The network of one connection, as the service reaches it: what it knows, how its devices are
/// operated, and what changes on it.
///
/// A modem's `DeviceNetwork` and a Hub Pro's `HubProNetwork` both serve this way, so the
/// service's gate, cache, events and reconnection are the same for either.
public protocol ServedNetwork: Sendable {

  /// What the network knows, to save.
  func snapshot() async -> NetworkSnapshot

  /// The device at an address, if its identity is recorded.
  func registeredDevice(_ address: InsteonAddress) async -> RegisteredDevice?

  /// The catalog devices are described with.
  func catalog() async -> DeviceCatalog?

  /// The operations of a device. Creating them sends nothing.
  func operations(of address: InsteonAddress) -> any DeviceOperating

  /// Asks a device for its identity and records it.
  func identifyDevice(_ address: InsteonAddress) async throws

  /// The modem's address and the identity it reported, or `nil` when neither is known. It sends
  /// nothing.
  func modemIdentity() async -> (address: InsteonAddress, identity: ReportedIdentity?)?
  /// Makes the reads a connection starts with, so a connection that can't be used fails here.
  func prepare() async throws

  /// Subscribes to what changes on the network. The sequence ends with the error that ends the
  /// connection, if one does.
  func changes() async throws -> NetworkChanges

  /// Reads the ALL-Link databases of the modem and of each device the network knows, and keeps
  /// them in what ``snapshot()`` returns. It only reads. A device that doesn't answer stays
  /// unread and doesn't fail the refresh.
  ///
  /// - Returns: Why each device left unread was left unread.
  ///
  /// With `device`, only the modem's database and that device's are read.
  ///
  /// - Throws: ``ServiceControlError/unknownDevice`` for a `device` the network doesn't name,
  ///   ``ServiceControlError/databasesUnavailable`` for a network that doesn't give out
  ///   its databases, `CancellationError` when canceled, and the modem's error when the
  ///   connection is lost.
  func refreshDatabases(only device: InsteonAddress?) async throws -> [InsteonAddress: BackupUnreadableReason]

  /// Sends one of the modem's scenes Light On or Light Off and waits for the modem's ALL-Link cleanups.
  ///
  /// - Throws: ``ServiceControlError/databasesUnavailable`` for a network whose modem can't run a
  ///   scene, as a Hub Pro's can't, `CancellationError` when canceled, and the modem's error when
  ///   it rejects the command or stops answering.
  func runScene(group: AllLinkGroupNumber, turningOn: Bool, wait: AllLinkCleanupWait) async throws -> SceneResult

  /// Carries out a scene membership plan: reads the databases from the devices, writes each step, reads each back and
  /// reads the databases again. See `DeviceLinkingCoordinator.apply(_:consent:)` for a scene membership plan.
  ///
  /// - Throws: ``ServiceControlError/databasesUnavailable`` for a network that takes no database writes, as a Hub
  ///   Pro's doesn't, and what `DeviceLinkingCoordinator.apply(_:consent:)` throws.
  func applySceneMembership(_ plan: SceneMembershipPlan, consent: DatabaseLinkConsent) async throws -> SceneMembershipResult

  /// Carries out a link plan: reads the databases from the devices, checks each slot before it is written, writes each
  /// step, reads each back and reads the databases again. See `DeviceLinkingCoordinator.apply(_:consent:)` for a link plan.
  ///
  /// - Throws: ``ServiceControlError/databasesUnavailable`` for a network that takes no database writes, as a Hub
  ///   Pro's doesn't, and what `DeviceLinkingCoordinator.apply(_:consent:)` throws.
  func applyLink(_ plan: DatabaseLinkPlan, consent: DatabaseLinkConsent) async throws -> DatabaseLinkResult

  /// Makes again the links the modem holds records for and a device has lost. See
  /// `DeviceLinkingCoordinator.restoreModemLink(_:)`.
  ///
  /// - Returns: What was made, or `nil` when nothing was sent, as for a Hub Pro.
  func restoreModemLink(_ address: InsteonAddress) async throws -> ModemLinkRestoration?

  /// Whether the network gives out its ALL-Link databases: a modem's does, a Hub Pro's doesn't. It
  /// sends nothing.
  var servesDatabases: Bool { get }

  /// Whether the network gives out device settings: a modem's does, a Hub Pro's doesn't. It sends nothing.
  var servesSettings: Bool { get }

  /// Reads a device's settings the catalog describes from the device.
  ///
  /// - Throws: ``ServiceControlError/settingsUnavailable`` for a network that gives out none, `DeviceSettingError`
  ///   when the settings aren't known, and the modem's error.
  func readSettings(of address: InsteonAddress) async throws -> DeviceSettingsReading

  /// Writes one of a device's settings and reads it back. See `Device.writeSetting(_:to:button:beforeSending:)`, whose
  /// `beforeSending` is called just before the write is sent.
  ///
  /// - Throws: ``ServiceControlError/settingsUnavailable`` for a network that gives out none, `DeviceSettingError`
  ///   for a setting or value the device doesn't take, and the modem's error.
  func writeSetting(of address: InsteonAddress, key: String, to text: String, button: Int?, beforeSending: @Sendable () async -> Void) async throws -> DeviceSettingChange

  /// The local time the Hub reported when the connection opened, as it wrote it, or `nil` for a
  /// connection that doesn't report one. Reading it changes nothing on the Hub.
  func reportedLocalTime() async -> String?

}

extension ServedNetwork {

  func reportedLocalTime() async -> String? { nil }

  func restoreModemLink(_ address: InsteonAddress) async throws -> ModemLinkRestoration? { nil }

}

extension ServedNetwork {
  /// A network that doesn't know its modem's address.
  public func modemIdentity() async -> (address: InsteonAddress, identity: ReportedIdentity?)? { nil }
}

/// What changes on a network, as the connection delivers it.
public enum NetworkChanges: Sendable {

  /// Events the modem hears, which end when the connection does.
  case heard(AsyncStream<DeviceMonitorEvent>)

  /// Events from polling, which end with the error of a poll that fails.
  case polled(AsyncThrowingStream<DeviceMonitorEvent, any Error>)

}

/// A modem's network, served.
struct ModemServedNetwork: ServedNetwork {

  let network: DeviceNetwork

  var servesDatabases: Bool { true }

  var servesSettings: Bool { true }

  func readSettings(of address: InsteonAddress) async throws -> DeviceSettingsReading {
    try await network.device(address).readSettings()
  }

  func writeSetting(of address: InsteonAddress, key: String, to text: String, button: Int?, beforeSending: @Sendable () async -> Void) async throws -> DeviceSettingChange {
    try await network.device(address).writeSetting(key, to: text, button: button, beforeSending: beforeSending)
  }

  func snapshot() async -> NetworkSnapshot { await network.snapshot() }

  func registeredDevice(_ address: InsteonAddress) async -> RegisteredDevice? { await network.registry.device(address) }

  func catalog() async -> DeviceCatalog? { await network.registry.catalog }

  func operations(of address: InsteonAddress) -> any DeviceOperating { ModemDeviceOperations(network.device(address)) }

  func identifyDevice(_ address: InsteonAddress) async throws { _ = try await network.identify(address) }

  func modemIdentity() async -> (address: InsteonAddress, identity: ReportedIdentity?)? {
    if let info = await network.knownModemInfo {
      return (info.address, ReportedIdentity(category: info.category, subcategory: info.subcategory, firmwareVersion: info.firmwareVersion))
    }
    return await network.hubLocation?.insteonID.map { ($0, nil) }
  }
  func prepare() async throws {
    _ = try await network.modemInfo()
    _ = try await network.modemDatabase()
  }

  func changes() async throws -> NetworkChanges { .heard(await network.monitor.changes()) }

  func runScene(group: AllLinkGroupNumber, turningOn: Bool, wait: AllLinkCleanupWait) async throws -> SceneResult {
    try await network.run(ModemScene(group: group), turningOn: turningOn, wait: wait)
  }

  func applySceneMembership(_ plan: SceneMembershipPlan, consent: DatabaseLinkConsent) async throws -> SceneMembershipResult {
    try await network.linking.apply(plan, consent: consent)
  }

  func applyLink(_ plan: DatabaseLinkPlan, consent: DatabaseLinkConsent) async throws -> DatabaseLinkResult {
    try await network.linking.apply(plan, consent: consent)
  }

  func restoreModemLink(_ address: InsteonAddress) async throws -> ModemLinkRestoration? {
    try await network.linking.restoreModemLink(address)
  }

  func refreshDatabases(only device: InsteonAddress?) async throws -> [InsteonAddress: BackupUnreadableReason] {
    let info = try await network.modemInfo()
    let entries = try await network.modemDatabase()
    // The devices a cached backup lists: the ones the registry and the device states know, and the
    // ones the modem's records name, except the modem.
    let snapshot = await network.snapshot()
    var addresses = Set(snapshot.registry.identities.keys).union(snapshot.devices.keys)
    for entry in entries where entry.record.isInUse { addresses.insert(entry.record.address) }
    addresses.remove(info.address)
    if let device {
      guard addresses.contains(device) else { throw ServiceControlError.unknownDevice }
      addresses = [device]
    }
    var unread: [InsteonAddress: BackupUnreadableReason] = [:]
    for address in addresses.sorted(by: { $0.bytes.lexicographicallyPrecedes($1.bytes) }) {
      try Task.checkCancellation()
      unread[address] = try await readDatabase(of: address)
    }
    return unread
  }

  /// Reads one device's database, again once if it arrives damaged. A device whose engine isn't known is asked for it
  /// first, since only an i2CS device sends checksums. A device that doesn't answer,
  /// turns the modem away, whose request the modem refuses or doesn't echo, or whose database
  /// arrives damaged twice (the cache keeps no damaged copy) is left unread. Only cancellation
  /// and a lost connection end the refresh. Each device is asked once, so a device that doesn't
  /// answer costs the modem's own time out once.
  ///
  /// - Returns: Why the device was left unread, or `nil` when it was read.
  private func readDatabase(of address: InsteonAddress) async throws -> BackupUnreadableReason? {
    do {
      // Only an i2CS device sends checksums to check, so a device whose engine isn't known is asked first.
      // A device that doesn't answer the engine request is read as it was before, checking every record.
      if await network.state(of: address)?.engine == nil {
        do { _ = try await network.identify(address) } catch is CancellationError { throw CancellationError() } catch ModemError.connectionClosed { throw ModemError.connectionClosed } catch {}
      }
      var database = try await network.allLinkDatabase(of: address)
      if !database.hasIntactChecksums {
        // A damaged reading isn't kept, so asking again reads the device again.
        database = try await network.allLinkDatabase(of: address)
      }
      return database.hasIntactChecksums ? nil : .damagedRecords
    } catch is CancellationError {
      throw CancellationError()
    } catch ModemError.connectionClosed {
      throw ModemError.connectionClosed
    } catch ModemError.deviceTimedOut, ModemError.timedOut {
      return .noAnswer
    } catch ModemError.deviceRejected {
      return .rejectedModem
    } catch is ModemError {
      return .failed
    } catch is ModemStoppedEchoing {
      // The modem is reachable but still busy with a device that doesn't answer.
      return .modemStoppedEchoing
    } catch is HubStoppedAnswering {
      // The same, as the Hub reports it: it answered before and then stopped on this device.
      return .hubStoppedAnswering
    }
  }
}

/// A Hub Pro's network, served.
struct HubProServedNetwork: ServedNetwork {

  var servesDatabases: Bool { false }

  var servesSettings: Bool { false }

  func readSettings(of address: InsteonAddress) async throws -> DeviceSettingsReading { throw ServiceControlError.settingsUnavailable }

  func writeSetting(of address: InsteonAddress, key: String, to text: String, button: Int?, beforeSending: @Sendable () async -> Void) async throws -> DeviceSettingChange { throw ServiceControlError.settingsUnavailable }

  let network: HubProNetwork

  func snapshot() async -> NetworkSnapshot { await network.snapshot() }

  func registeredDevice(_ address: InsteonAddress) async -> RegisteredDevice? { await network.registry.device(address) }

  func catalog() async -> DeviceCatalog? { await network.registry.catalog }

  func operations(of address: InsteonAddress) -> any DeviceOperating { network.device(address) }

  func identifyDevice(_ address: InsteonAddress) async throws { try await network.identify(address) }

  func modemIdentity() async -> (address: InsteonAddress, identity: ReportedIdentity?)? {
    await network.listing().first(where: \.isModem).map { ($0.address, nil) }
  }
  func prepare() async throws {}

  func changes() async throws -> NetworkChanges { .polled(network.changes()) }

  func refreshDatabases(only device: InsteonAddress?) async throws -> [InsteonAddress: BackupUnreadableReason] { throw ServiceControlError.databasesUnavailable }

  func applySceneMembership(_ plan: SceneMembershipPlan, consent: DatabaseLinkConsent) async throws -> SceneMembershipResult { throw ServiceControlError.databasesUnavailable }

  func applyLink(_ plan: DatabaseLinkPlan, consent: DatabaseLinkConsent) async throws -> DatabaseLinkResult { throw ServiceControlError.databasesUnavailable }

  func runScene(group: AllLinkGroupNumber, turningOn: Bool, wait: AllLinkCleanupWait) async throws -> SceneResult { throw ServiceControlError.databasesUnavailable }

  func reportedLocalTime() async -> String? { await network.reportedTime }

}
