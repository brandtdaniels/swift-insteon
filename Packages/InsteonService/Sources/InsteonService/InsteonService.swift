import Foundation
import InsteonCore
import InsteonDeviceCatalog
import InsteonModem
import InsteonNotifications
import InsteonProtocol

/// One persistent Insteon network's operations, monitoring and snapshot policy.
///
/// The service has no authentication, HTTP, HTML or wire-format responsibilities. Its one
/// admission gate applies to every operation that talks to hardware or saves the snapshot, for
/// all callers, regardless of transport. Reads of the cache never take it.
///
/// A service made with an opener owns the modem connection. While it runs it opens the modem,
/// reads its ALL-Link database, and monitors it. When the Hub or modem goes away, it keeps
/// serving the cached device list, refuses commands with
/// ``ServiceControlError/modemUnavailable(_:)`` before anything is sent, tells subscribers, and
/// opens the connection again after a capped, jittered delay. A command is never repeated by a
/// reconnection. A service made with a network leaves the connection to its host.
public actor InsteonService: InsteonServiceAPI {
  /// When a link repair last came to nothing, per device, until a command to it succeeds.
  private var unrepairable: [InsteonAddress: Date] = [:]
  /// How long a repair that came to nothing isn't tried again.
  private static let repairCooldown: TimeInterval = 600
  private var network: any ServedNetwork
  private let opener: any ServedNetworkOpening
  private let reconnect: ReconnectPolicy
  private let clock: any Clock<Duration>
  private let silenceClock: any Clock<Duration>
  private let now: @Sendable () -> Date
  private let jitter: @Sendable () -> Double
  private let throughHub: Bool
  private let persistence: (any SnapshotPersisting)?
  private var busy = false
  /// Whether a new device is being asked what it is, behind a connection.
  private var identifying = false
  /// Wakes the operation waiting for that device's answer, and the asking waiting for the operation.
  private var identificationEnded: AsyncStream<Void>.Continuation?
  private var gateReleased: AsyncStream<Void>.Continuation?
  private var running = false
  private var subscriptions: [WeakCommandSubscription] = []
  private let runID: String
  private var sequence: UInt64 = 0
  private var retained: [(sequence: UInt64, event: ServiceEvent)] = []
  private var connection: ModemConnectionState
  private var hasConnected: Bool
  private var lastExchange: Date?
  private var lastPoll: Date?
  private var lastDeviceAnswer: Date?
  /// The devices that didn't answer the last thing asked of them and haven't been heard from since.
  private var unanswered: Set<InsteonAddress> = []
  private var informationUpdated: Date?
  private var attemptConnected = false
  private let notificationPersistence: (any NotificationRulePersisting)?
  private var ruleBook: NotificationRuleBook?
  private let notificationStatePersistence: (any NotificationStatePersisting)?
  private let namePersistence: (any DeviceNamePersisting)?
  /// The names, once read from where they are kept.
  private var storedLabels: [InsteonAddress: DeviceLabel]?
  private var namesAreBeingEdited = false
  private var waitingToEditNames: [CheckedContinuation<Void, Never>] = []
  private var rulesAreBeingEdited = false
  private var waitingToEditRules: [CheckedContinuation<Void, Never>] = []
  private let scheduling: ScheduleConfiguration
  private let tuning: ServiceTuning
  private let tuningSources: [String: TuningSource]
  private var scheduler: Scheduler?
  private var hubClock: (reported: String, readAt: Date)?
  /// Whether ``beginShutdown()`` has been called.
  private var shuttingDown = false
  /// How to cancel each read of the hardware in flight, by an identifier for the read.
  private var readsInFlight: [UUID: @Sendable () -> Void] = [:]
  /// Why the last refresh left each device unread. It lives in memory: the saved snapshot keeps
  /// no reason, so a restart reports ``BackupUnreadableReason/notCached`` until the next refresh.
  private var unreadReasons: [InsteonAddress: BackupUnreadableReason] = [:]
  /// The membership plans a client could apply, newest last, each with when it expires. They live in
  /// memory: a restart forgets them.
  private var openPlans: [(plan: SceneMembershipPlan, expiresAt: Date)] = []
  /// Why a plan the service made is closed, so a client that comes back to it is told which. Newest last, and
  /// bounded: a plan older than the list is unknown.
  private var closedPlans: [(id: String, scene: UInt8, reason: PlanClosure)] = []

  /// Why a plan is closed.
  private enum PlanClosure {
    /// Five minutes passed, or newer plans pushed it out.
    case expired
    /// It was applied, so it is used.
    case spent
    /// A database differs from what it was made from, so it can't be applied. Nothing was written.
    case stale
    /// It has a refusal or no steps, so it never could be applied.
    case notApplicable
  }

  /// The plans for adding and removing devices a client could apply. They live in memory: a restart forgets them.
  private var linkPlans = LinkPlanStore()

  /// How long the service keeps a membership plan.
  static let planLifetime: TimeInterval = 300
  /// How many membership plans the service keeps at once. The oldest goes first.
  static let maximumOpenPlans = 8
  /// How many closed plans the service remembers, so it can say why a plan is closed.
  static let maximumClosedPlans = 64

  /// How many of the newest events the service keeps for a client to resume from. Memory is
  /// bounded by this count; nothing is kept on disk, and a restart forgets every event.
  public static let retainedEventCount = 256

  /// The latest snapshot outcome, independent of any device acknowledgment or reading.
  public private(set) var persistenceOutcome: PersistenceOutcome

  /// Creates a service for a network whose connection the host keeps open, and an optional
  /// persistence policy. The run ends if that connection does. `tuning` and `tuningSources` are as for
  /// ``init(network:opener:persistence:snapshotSavedAt:reconnect:clock:now:jitter:throughHub:runID:notificationRules:scheduling:tuning:tuningSources:silenceClock:names:notificationState:)``.
  public init(network: DeviceNetwork, persistence: (any SnapshotPersisting)? = nil, clock: any Clock<Duration> = ContinuousClock(), now: @escaping @Sendable () -> Date = { Date() }, runID: String? = nil, scheduling: ScheduleConfiguration = ScheduleConfiguration(), tuning: ServiceTuning = .standard, tuningSources: [String: TuningSource] = [:], silenceClock: any Clock<Duration> = ContinuousClock(), names: (any DeviceNamePersisting)? = nil) {
    self.init(network: network, opener: FixedNetworkOpener(network: network), persistence: persistence, snapshotSavedAt: nil, reconnect: .never, clock: clock, now: now, jitter: { 0 }, isConnected: true, runID: runID, scheduling: scheduling, tuning: tuning, tuningSources: tuningSources, silenceClock: silenceClock, names: names)
  }

  /// Creates a service that opens and reopens its own modem connection.
  ///
  /// - Parameters:
  ///   - network: What the service serves until the first connection succeeds, such as
  ///     `DeviceNetwork/offline(catalog:snapshot:hub:)` over the saved snapshot.
  ///   - opener: Opens each connection.
  ///   - persistence: Where snapshots are saved, if anywhere.
  ///   - snapshotSavedAt: When the saved snapshot was written, if known.
  ///   - reconnect: How long to wait between attempts.
  ///   - clock: Times the waits between attempts.
  ///   - now: The current time.
  ///   - jitter: Random numbers from 0 up to, not including, 1 for the delay's jitter.
  ///   - runID: Names this run in event ids. Defaults to a random token, so every start has its own.
  ///   - throughHub: Whether the modem is reached through a Hub. A modem that doesn't answer is then
  ///     reported as ``ModemUnavailability/hubUnreachable``, because the Hub is what to check.
  ///   - notificationRules: Where the notification rules are kept, if anywhere. Without it they last as long as the service.
  ///   - scheduling: The network's time zone and location and where schedules and timers are kept. Schedules and timers run on `clock` and `now`.
  ///   - tuning: How long scene runs wait. Check it with ``ServiceTuning/validated()`` first; the service uses it as given.
  ///   - tuningSources: Where each tuning value came from, by name such as `scenes.echoWaitMs`, for health. A value with no entry is a default.
  ///   - silenceClock: Times the checks for devices that have gone silent. It is its own clock so a test that moves `clock` to drive reconnects doesn't also drive these.
  ///   - names: Where device names are kept, if anywhere. Without it they last as long as the service.
  ///   - notificationState: Where what the rules remember is kept, such as an acknowledgment and when each sensor
  ///     was last heard from. Without it a restart forgets.
  public init(
    network: DeviceNetwork,
    opener: any ServedNetworkOpening,
    persistence: (any SnapshotPersisting)? = nil,
    snapshotSavedAt: Date? = nil,
    reconnect: ReconnectPolicy = .standard,
    clock: any Clock<Duration> = ContinuousClock(),
    now: @escaping @Sendable () -> Date = { Date() },
    jitter: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
    throughHub: Bool = false,
    runID: String? = nil,
    notificationRules: (any NotificationRulePersisting)? = nil,
    scheduling: ScheduleConfiguration = ScheduleConfiguration(),
    tuning: ServiceTuning = .standard,
    tuningSources: [String: TuningSource] = [:],
    silenceClock: any Clock<Duration> = ContinuousClock(),
    names: (any DeviceNamePersisting)? = nil,
    notificationState: (any NotificationStatePersisting)? = nil
  ) {
    self.init(network: network, opener: opener, persistence: persistence, snapshotSavedAt: snapshotSavedAt, reconnect: reconnect, clock: clock, now: now, jitter: jitter, isConnected: false, throughHub: throughHub, runID: runID, notificationRules: notificationRules, scheduling: scheduling, tuning: tuning, tuningSources: tuningSources, silenceClock: silenceClock, names: names, notificationState: notificationState)
  }

  private init(
    network: DeviceNetwork,
    opener: any ServedNetworkOpening,
    persistence: (any SnapshotPersisting)?,
    snapshotSavedAt: Date?,
    reconnect: ReconnectPolicy,
    clock: any Clock<Duration>,
    now: @escaping @Sendable () -> Date,
    jitter: @escaping @Sendable () -> Double,
    isConnected: Bool,
    throughHub: Bool = false,
    runID: String? = nil,
    notificationRules: (any NotificationRulePersisting)? = nil,
    scheduling: ScheduleConfiguration = ScheduleConfiguration(),
    tuning: ServiceTuning = .standard,
    tuningSources: [String: TuningSource] = [:],
    silenceClock: any Clock<Duration> = ContinuousClock(),
    names: (any DeviceNamePersisting)? = nil,
    notificationState: (any NotificationStatePersisting)? = nil
  ) {
    self.namePersistence = names
    self.silenceClock = silenceClock
    self.tuning = tuning
    self.tuningSources = tuningSources
    self.scheduling = scheduling
    self.notificationPersistence = notificationRules
    self.notificationStatePersistence = notificationState
    self.network = ModemServedNetwork(network: network)
    self.opener = opener
    self.reconnect = reconnect
    self.clock = clock
    self.now = now
    self.jitter = jitter
    self.throughHub = throughHub
    self.runID = runID ?? Self.randomRunID()
    self.persistence = persistence
    self.persistenceOutcome = persistence == nil ? .notConfigured : .notAttempted
    self.connection = isConnected ? .connected : .unavailable(.connecting)
    self.hasConnected = isConnected
    self.informationUpdated = snapshotSavedAt
  }

  /// Lists cached devices, without asking hardware, whether or not the modem is connected.
  /// Unidentified devices have no switching controls until identified.
  ///
  /// A read never takes the admission gate: it answers from the cache while an operation is in
  /// flight, and it never makes an operation refuse.
  public func devices() async throws -> [ServiceDevice] {
    let network = network
    let snapshot = await network.snapshot()
    // Names that can't be read leave the list without them; naming a device reports the failure.
    let labels = (try? await labels()) ?? [:]
    var result: [ServiceDevice] = []
    for address in Self.addresses(in: snapshot) {
      let known = await network.registeredDevice(address)
      let capabilities = known == nil ? nil : try await network.operations(of: address).capabilities()
      result.append(ServiceDevice(address: address, productName: capabilities?.productName, canTurnOnAndOff: capabilities?.canTurnOnAndOff ?? false, canDim: capabilities?.canDim ?? false, value: snapshot.devices[address]?.level, lastAnsweredAt: snapshot.devices[address]?.lastSeen, isIdentified: known != nil, name: labels[address]?.name, room: labels[address]?.room))
    }
    return result
  }

  /// Names a known device. See ``DeviceNaming/setLabel(_:for:)``. It never takes the admission gate,
  /// because nothing goes to hardware.
  public func setLabel(_ label: DeviceLabel, for address: InsteonAddress) async throws {
    let network = network
    guard Self.addresses(in: await network.snapshot()).contains(address) else { throw ServiceControlError.unknownDevice }
    // One rename at a time: each save writes every name, so two at once could lose one.
    if namesAreBeingEdited { await withCheckedContinuation { waitingToEditNames.append($0) } } else { namesAreBeingEdited = true }
    // The next waiter inherits the turn, so a new caller can't slip in between.
    defer { if waitingToEditNames.isEmpty { namesAreBeingEdited = false } else { waitingToEditNames.removeFirst().resume() } }
    var changed = try await labels()
    let previous = changed[address]
    changed[address] = label.isEmpty ? nil : label
    do { try await namePersistence?.save(changed) }
    catch { throw DeviceNameError.notSaved }
    storedLabels = changed
    if changed[address] != previous { publish(.labelChanged(address)) }
  }

  /// The names a person gave. See ``DeviceNaming/deviceLabels()``.
  public func deviceLabels() async throws -> [InsteonAddress: DeviceLabel] {
    try await labels()
  }

  private func labels() async throws -> [InsteonAddress: DeviceLabel] {
    if let storedLabels { return storedLabels }
    let loaded: [InsteonAddress: DeviceLabel]
    do { loaded = try await namePersistence?.load() ?? [:] }
    catch { throw DeviceNameError.notSaved }
    // Another call may have read and changed them while this one waited.
    if let storedLabels { return storedLabels }
    storedLabels = loaded
    return loaded
  }

  /// A backup of what the service has cached, without asking hardware and without taking the
  /// admission gate, whether or not the modem is connected.
  public func networkBackup() async -> NetworkBackup {
    let network = network
    let backup = await NetworkBackupReader.backup(from: await network.snapshot(), modem: await network.modemIdentity(), catalog: await network.catalog(), createdAt: now())
    // The names a person gave, so a backup doesn't lose them. The format has no field for a room.
    let labels = (try? await labels()) ?? [:]
    let devices = backup.devices.map { device in
      var device = device
      if let address = InsteonAddress(device.address.description), let name = labels[address]?.name { device.name = name }
      return device
    }
    return NetworkBackup(createdAt: backup.createdAt, source: backup.source, modem: backup.modem, devices: devices)
  }

  /// The scenes of the network, from the ALL-Link databases the service has cached, without asking
  /// hardware and without taking the admission gate, whether or not the modem is connected.
  public func scenes() async -> SceneListing {
    await listing()
  }

  public func unusedSceneNumber() async -> UInt8? {
    await networkBackup().unusedSceneNumber
  }

  public func sceneDevices(_ number: UInt8) async -> SceneDevices {
    await networkBackup().sceneDevices(number)
  }

  /// The listing of the cached databases, with the reason the last refresh left each unreadable
  /// device unread in place of "not cached".
  private func listing() async -> SceneListing {
    var listing = SceneListing(await networkBackup()).withoutModemOnlyGroups()
    for address in listing.unreadable where listing.unreadableReasons[address] == .notCached {
      if let reason = unreadReasons[address] { listing.unreadableReasons[address] = reason }
    }
    return listing
  }

  /// Reads the ALL-Link databases of the modem and of each device from the hardware, saves a
  /// checkpoint, and lists the scenes from what was read. Nothing is written to the modem or to a
  /// device.
  ///
  /// It takes the admission gate the way ``execute(_:)`` does and holds it for the whole read, so
  /// another operation is refused as ``ServiceControlError/busy`` and nothing is queued. While
  /// the modem isn't connected it throws ``ServiceControlError/modemUnavailable(_:)`` before
  /// sending anything. A device that doesn't answer is listed as unreadable. A refresh that fails
  /// partway saves a checkpoint of what it read, then throws the original error.
  public func refreshScenes(device: InsteonAddress? = nil) async throws -> SceneListing {
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    do {
      let network = network
      let reasons = try await cancelableRead { try await network.refreshDatabases(only: device) }
      if let device { unreadReasons[device] = reasons[device] } else { unreadReasons = reasons }
    } catch {
      // What was read before the failure is already in the cache, so it is saved too.
      lastExchange = now()
      _ = await persist()
      throw error
    }
    lastExchange = now()
    _ = await persist()
    return await listing()
  }

  /// Runs one read of the hardware so ``beginShutdown()`` can cancel it, so a read that waits on
  /// the modem for a device that doesn't answer ends when the service is asked to stop.
  ///
  /// - Throws: `CancellationError` when the service is shutting down, when the caller is canceled, or
  ///   when ``beginShutdown()`` cancels the read; otherwise what `read` throws.
  private func cancelableRead<Value: Sendable>(_ read: @escaping @Sendable () async throws -> Value) async throws -> Value {
    if shuttingDown { throw CancellationError() }
    let (stop, requestStop) = AsyncStream<Void>.makeStream()
    let id = UUID()
    readsInFlight[id] = { requestStop.yield() }
    defer { readsInFlight[id] = nil }
    // The read and a watcher for the stop run side by side. The stop cancels the read, which then ends
    // with `CancellationError` at the next wait on the modem or a device.
    return try await withThrowingTaskGroup(of: Value?.self) { group in
      group.addTask { try await read() }
      group.addTask {
        for await _ in stop { return nil }
        return nil
      }
      defer { group.cancelAll() }
      while let result = try await group.next() {
        if let value = result { return value }
        // The stop came first: cancel the read, and wait for it to end.
        group.cancelAll()
      }
      throw CancellationError()
    }
  }

  /// Stops the service taking on work and cancels each read of the hardware in flight, a refresh of
  /// the scenes or a read of a device's settings, so the server can stop within a bounded time. A
  /// read that was canceled keeps what it had read before it stopped, saves nothing else and
  /// publishes no event, and every later read throws `CancellationError`. An operation that writes
  /// finishes on its own: cutting one short could leave a device's database half written.
  public func beginShutdown() {
    shuttingDown = true
    for cancel in readsInFlight.values { cancel() }
  }

  /// Runs a scene the modem controls. It takes the admission gate the way ``execute(_:)`` does, checks the
  /// scene against the listing the service holds, and sends the group once. A run that fails is never
  /// repeated, and publishes no event.
  public func runScene(_ command: SceneCommand) async throws -> SceneReceipt {
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    guard let scene = await listing().scenes.first(where: { $0.number == command.number && $0.isWritable }) else { throw ServiceControlError.unknownScene }
    guard !scene.members.isEmpty else { throw ServiceControlError.sceneEmpty }
    // A run that went out has the count of the modem's controller records in its result. A failure has no
    // result, so the listing's members stand in, each device once. A responder the listing could not read is
    // not in it, so the two counts can differ.
    let listedMembers = Set(scene.members.map(\.address)).count
    let result: SceneResult
    do {
      let wait = AllLinkCleanupWait(echo: tuning.scenes.echoWait, quietPeriod: tuning.scenes.cleanupQuietPeriod, cap: tuning.scenes.cleanupCap)
      result = try await network.runScene(group: AllLinkGroupNumber(rawValue: command.number), turningOn: command.action == .on, wait: wait)
    } catch let ModemError.rejected(refused) {
      // The modem refused the command, so nothing went out.
      throw ModemError.rejected(refused)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      // The command may have gone out and the modem stopped answering, so the members may have changed.
      // Say so, so a client reads them again, and save what the service knows. The failure is still the answer.
      lastExchange = now()
      let saved = await persist()
      let unknown = SceneReceipt(scene: command.number, action: command.action, acknowledged: [], unacknowledged: [], isComplete: false, responderCount: listedMembers, persistence: saved)
      publish(.scene(SceneRun(number: command.number, name: nil, source: .api, action: command.action, receipt: unknown, firedAt: now())))
      throw error
    }
    for member in result.acknowledged { deviceAnswered(member) }
    lastExchange = now()
    let saved = await persist()
    let receipt = SceneReceipt(scene: command.number, action: command.action, acknowledged: result.acknowledged, unacknowledged: result.unacknowledged, isComplete: result.isComplete, responderCount: result.responderCount, persistence: saved, statusReportAfter: result.statusReportAfter, failureReportedAfter: result.failureReportedAfter)
    // No suspension between publishing and releasing admission in defer, as for a device command.
    publish(.scene(SceneRun(number: command.number, name: nil, source: .api, action: command.action, receipt: receipt, firedAt: now())))
    return receipt
  }

  public func planSceneMembership(_ change: SceneMembershipChange) async throws -> SceneMembershipPlanReceipt {
    let network = network
    guard network.servesDatabases else { throw ServiceControlError.databasesUnavailable }
    let backup = await networkBackup()
    // A group a device controls is read only. A number nothing controls is a scene to create.
    let scenes = SceneListing(backup).scenes.filter { $0.number == change.scene }
    if !scenes.isEmpty, !scenes.contains(where: \.isWritable) { throw ServiceControlError.unknownScene }
    var registered: [InsteonAddress: RegisteredDevice] = [:]
    for address in change.additions.map(\.device) + change.removals.map(\.device) {
      if let device = await network.registeredDevice(address) { registered[address] = device }
    }
    var modemLinkData: ModemLinkData?
    if let modem = await network.modemIdentity(), let identity = modem.identity {
      modemLinkData = await network.catalog()?.profile(category: identity.category, subcategory: identity.subcategory, firmwareVersion: identity.firmwareVersion)?.modemLinkData
    }
    let plan = SceneMembershipPlanner.plan(change, from: backup, devices: registered, modemLinkData: modemLinkData)
    let expiresAt = now().addingTimeInterval(Self.planLifetime)
    keepOpenPlans(adding: plan.isApplicable ? (plan, expiresAt) : nil)
    if !plan.isApplicable { close(plan, as: .notApplicable) }
    return SceneMembershipPlanReceipt(plan: plan, expiresAt: expiresAt)
  }

  public func planLink(_ change: LinkChange) async throws -> LinkPlanReceipt {
    let network = network
    guard network.servesDatabases else { throw ServiceControlError.databasesUnavailable }
    var backup = await networkBackup()
    // A device the last refresh could not read says why, in place of "not cached".
    if let held = backup.devices.first(where: { $0.address == change.device }), held.unreadable?.reason == .notCached, let reason = unreadReasons[change.device] {
      var devices = backup.devices.filter { $0.address != change.device }
      var replaced = held
      replaced.unreadable = BackupUnreadable(reason: reason, detail: held.unreadable?.detail)
      devices.append(replaced)
      backup = NetworkBackup(createdAt: backup.createdAt, source: backup.source, modem: backup.modem, devices: devices)
    }
    let registered = await network.registeredDevice(change.device)
    var modemLinkData: ModemLinkData?
    if let modem = await network.modemIdentity(), let identity = modem.identity {
      modemLinkData = await network.catalog()?.profile(category: identity.category, subcategory: identity.subcategory, firmwareVersion: identity.firmwareVersion)?.modemLinkData
    }
    let plan = try LinkPlan.planned(change, from: backup, registered: registered, modemLinkData: modemLinkData)
    let moment = now()
    let expiresAt = moment.addingTimeInterval(Self.planLifetime)
    // A plan with a refusal or no steps has no identifier and is not kept: there is nothing to apply.
    if plan.isApplicable { keepLinkPlan(plan, expiresAt: expiresAt) }
    return LinkPlanReceipt(plan: plan, expiresAt: expiresAt)
  }

  /// Keeps a link plan a client could apply until it expires.
  func keepLinkPlan(_ plan: LinkPlan, expiresAt: Date) {
    linkPlans.keep(plan, expiresAt: expiresAt, now: now())
  }

  public func applyLink(planId: String, consent: DatabaseLinkConsent) async throws -> LinkApplication {
    let network = network
    // Consent is judged first, so a request that never agreed to the writes learns nothing about the plans the service
    // holds (not that one expired, was used or was never made) or about the modem. It is never implied by who asks. A
    // plan's identifier is its fingerprint, so whether the consent names it needs no plan.
    guard consent.writeLinkRecords, !consent.readFingerprint.isEmpty else { throw ServiceControlError.consentRequired }
    guard consent.readFingerprint == planId else { throw ServiceControlError.consentMismatch }
    guard network.servesDatabases else { throw ServiceControlError.databasesUnavailable }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    guard let plan = linkPlans.open(planId, now: now()) else {
      switch linkPlans.closure(of: planId) {
      case .expired?: throw ServiceControlError.planExpired
      case .spent?: throw ServiceControlError.planAlreadyApplied
      case .stale?: throw ServiceControlError.planStale
      case .notApplicable?: throw ServiceControlError.planNotApplicable
      case nil: throw ServiceControlError.unknownPlan
      }
    }
    guard let core = plan.databasePlan else { throw ServiceControlError.planNotApplicable }
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    // The connection may have dropped while the gate waited.
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    let result: DatabaseLinkResult
    var interruption: LinkApplication.Interruption?
    do {
      result = try await network.applyLink(core, consent: consent)
    } catch let interrupted as DatabaseLinkInterrupted {
      result = interrupted.result
      // A step that was only read leaves the databases as they were; the plan is as usable as before the request.
      guard result.steps.contains(where: { $0.outcome != .notReached }) else { throw interrupted.cause }
      interruption = interrupted.cause is CancellationError ? .canceled : .failed(Self.detail(of: interrupted.cause, isDone: result.steps.map(\.outcome.isDone)))
    } catch DatabaseLinkRefusal.changedSincePlanned, DatabaseLinkRefusal.damagedRecords, DatabaseLinkRefusal.noEndOfDatabase {
      // Nothing was written, and the databases are not as the plan read them, so the plan can't be applied. Asking
      // again says so again, not that the plan was applied.
      linkPlans.close(planId, as: .stale)
      throw ServiceControlError.planStale
    } catch DatabaseLinkRefusal.unexpectedDatabaseLayout {
      // Nothing was sent. The plan stays open: the refusal says only that this copy of it doesn't fit.
      throw ServiceControlError.planNotApplicable
    } catch DatabaseLinkConsentRefusal.consentRequired {
      throw ServiceControlError.consentRequired
    }
    // A step was tried, so the plan is used and its steps are never repeated by the service.
    linkPlans.close(planId, as: .spent)
    lastExchange = now()
    // The coordinator forgot the network's copies of the databases the steps changed and read them again, and says
    // whether it could. A device that rejects the modem once its last record is gone is expected not to be read.
    let reload = result.cacheReload
    let saved = await persist()
    let application = LinkApplication(change: plan.change, planId: planId, result: result, interruption: interruption, persistence: saved, isCacheReloaded: reload?.isReloaded ?? true, expectedUnreadable: reload?.expectedUnreadable ?? [])
    // No suspension between publishing and releasing admission in defer, as for a device command.
    publish(.linkChanged(LinkChanged(device: plan.change.device, source: .api, outcome: application.outcome, stepsMade: result.madeSteps.count, stepsNotMade: result.unmadeSteps.count, firedAt: now())))
    return application
  }

  /// The link plan with this identifier, if the service still keeps it: one it made less than five
  /// minutes ago that could be applied.
  func openLinkPlan(_ id: String) -> LinkPlan? {
    linkPlans.open(id, now: now())
  }

  /// The plan with this identifier, if the service still keeps it: one it made less than five minutes
  /// ago that could be applied.
  func openSceneMembershipPlan(_ id: String) -> SceneMembershipPlan? {
    keepOpenPlans(adding: nil)
    return openPlans.first { $0.plan.id == id }?.plan
  }

  /// Drops the plans that expired and the oldest beyond the limit, then keeps `added`. A plan made
  /// again takes its place as the newest, with its new expiry.
  private func keepOpenPlans(adding added: (SceneMembershipPlan, Date)?) {
    let moment = now()
    for plan in openPlans where plan.expiresAt <= moment { close(plan.plan, as: .expired) }
    openPlans.removeAll { $0.expiresAt <= moment }
    if let added {
      openPlans.removeAll { $0.plan.id == added.0.id }
      closedPlans.removeAll { $0.id == added.0.id }
      openPlans.append((added.0, added.1))
      if openPlans.count > Self.maximumOpenPlans {
        // Closing a plan drops it from the open plans, so the oldest beyond the limit are closed and no more.
        for dropped in openPlans.prefix(openPlans.count - Self.maximumOpenPlans) { close(dropped.plan, as: .expired) }
      }
    }
  }

  /// Remembers why a plan is closed, and drops it from the open plans.
  private func close(_ plan: SceneMembershipPlan, as reason: PlanClosure) {
    openPlans.removeAll { $0.plan.id == plan.id }
    closedPlans.removeAll { $0.id == plan.id }
    closedPlans.append((plan.id, plan.scene, reason))
    if closedPlans.count > Self.maximumClosedPlans { closedPlans.removeFirst(closedPlans.count - Self.maximumClosedPlans) }
  }

  public func applySceneMembership(scene: UInt8, planId: String, consent: DatabaseLinkConsent) async throws -> SceneMembershipApplication {
    let network = network
    // Consent is judged first, so a request that never agreed to the writes learns nothing about the plans the service
    // holds or about the modem. It is never implied by who asks. A plan's identifier is its fingerprint.
    guard consent.writeLinkRecords, !consent.readFingerprint.isEmpty else { throw ServiceControlError.consentRequired }
    guard consent.readFingerprint == planId else { throw ServiceControlError.consentMismatch }
    guard network.servesDatabases else { throw ServiceControlError.databasesUnavailable }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    keepOpenPlans(adding: nil)
    guard let plan = openPlans.first(where: { $0.plan.id == planId && $0.plan.scene == scene })?.plan else {
      switch closedPlans.first(where: { $0.id == planId && $0.scene == scene })?.reason {
      case .expired?: throw ServiceControlError.planExpired
      case .spent?: throw ServiceControlError.planAlreadyApplied
      case .stale?: throw ServiceControlError.planStale
      case .notApplicable?: throw ServiceControlError.planNotApplicable
      case nil: throw ServiceControlError.unknownPlan
      }
    }
    // The coordinator judges the consent again, so no front end can skip it.
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    // The connection may have dropped while the gate waited.
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    let result: SceneMembershipResult
    var interruption: SceneMembershipApplication.Interruption?
    do {
      result = try await network.applySceneMembership(plan, consent: consent)
    } catch let interrupted as SceneMembershipInterrupted {
      result = interrupted.result
      // Steps that only read leave the databases as they were, and the service refuses as it would before the gate.
      guard result.steps.contains(where: { $0.outcome != .notReached }) else {
        if case SceneMembershipRefusal.planStale = interrupted.cause {
          close(plan, as: .stale)
          throw ServiceControlError.planStale
        }
        // The plan is still open: nothing was written, so the same consent applies it again.
        throw interrupted.cause
      }
      interruption = interrupted.cause is CancellationError ? .canceled : .failed(Self.detail(of: interrupted.cause, isDone: result.steps.map(\.outcome.isDone)))
    } catch SceneMembershipRefusal.planStale {
      // Nothing was written, and the databases are not as the plan read them, so the plan can't be applied. Asking
      // again says so again, not that the plan was applied.
      close(plan, as: .stale)
      throw ServiceControlError.planStale
    } catch SceneMembershipRefusal.unexpectedDatabaseLayout {
      // Nothing was sent. The plan stays open: the refusal says only that this copy of it doesn't fit.
      throw ServiceControlError.planNotApplicable
    } catch SceneMembershipRefusal.notApplicable, SceneMembershipRefusal.wouldOverwriteRecord {
      close(plan, as: .notApplicable)
      throw ServiceControlError.planNotApplicable
    } catch SceneMembershipRefusal.deviceNotAnswering {
      // Nothing was written, so the plan stays open and the same consent applies it again.
      throw ServiceControlError.deviceNotAnswering
    } catch SceneMembershipRefusal.consentRequired {
      throw ServiceControlError.consentRequired
    } catch SceneMembershipRefusal.consentMismatch {
      throw ServiceControlError.consentMismatch
    }
    // A step was tried, so the plan is used and its steps are never repeated by the service.
    close(plan, as: .spent)
    lastExchange = now()
    // The coordinator forgot the network's copies of the databases the steps changed and read them again, and says
    // whether it could. A device that rejects the modem once its last record is gone is expected not to be read.
    let reload = result.cacheReload
    let isReloaded = reload?.isReloaded ?? true
    let saved = await persist()
    let application = SceneMembershipApplication(scene: plan.scene, planId: plan.id, result: result, interruption: interruption, persistence: saved, isCacheReloaded: isReloaded, expectedUnreadable: reload?.expectedUnreadable ?? [])
    // No suspension between publishing and releasing admission in defer, as for a device command.
    publish(.sceneChanged(SceneChanged(number: plan.scene, source: .api, outcome: application.outcome, stepsMade: result.madeSteps.count, stepsNotMade: result.unmadeSteps.count, firedAt: now())))
    return application
  }

  /// Why the steps of a link or scene apply stopped, from the typed cause, naming the step by its number and no device,
  /// address or credential.
  ///
  /// - Parameters:
  ///   - cause: What stopped the steps.
  ///   - isDone: Whether each step of the plan was made, in order.
  private static func detail(of cause: any Error, isDone: [Bool]) -> String {
    let total = isDone.count
    let made = isDone.filter { $0 }.count
    // The step that stopped is the first one not made.
    let number = (isDone.firstIndex(of: false) ?? max(total - 1, 0)) + 1
    let counts = "\(made) of \(total) steps were made"
    if cause is DatabaseLinkSlotChanged || cause is SceneMembershipSlotChanged {
      return "A slot that step \(number) writes changed after \(counts). Step \(number) and the steps after it were not made, and nothing was undone."
    }
    return "Step \(number) stopped after \(counts) because \(InsteonErrorDescription.scrubbedReason(for: cause)). Nothing was undone."
  }

  /// What a scene member's link data bytes mean, from the catalog and the identity the service
  /// has recorded for the device, without asking hardware.
  public func meaning(ofMemberData data: [UInt8], of device: InsteonAddress, group: UInt8) async -> LinkDataMeaning? {
    await network.registeredDevice(device)?.info.meaning(ofResponderData: data, group: group)
  }

  /// Executes an operation through InsteonCore and preserves its result if persistence fails.
  /// While the modem isn't connected it throws ``ServiceControlError/modemUnavailable(_:)``
  /// before sending anything. A device that refuses as not linked, and that the modem holds records for, is linked
  /// again and asked once more. A device that isn't identified or isn't linked to the modem throws
  /// ``ServiceControlError/notIdentified`` or ``ServiceControlError/notLinked``. No other failed
  /// operation is repeated.
  ///
  /// An address the service hasn't heard of is ``ServiceControlError/unknownDevice``, except to identify
  /// it with ``ServiceCommand/mayAddDevice`` on a network that gives out its databases: a device that
  /// answers joins the list, so it can then be read and planned.
  public func execute(_ command: ServiceCommand) async throws -> CommandReceipt {
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    let network = network
    let isKnown = Self.addresses(in: await network.snapshot()).contains(command.address)
    guard isKnown || (command.action == .identify && command.mayAddDevice && network.servesDatabases) else { throw ServiceControlError.unknownDevice }
    if let level = command.levelPercent, command.action != .on || !(0...100).contains(level) { throw ServiceControlError.invalidLevel }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    let device = network.operations(of: command.address)
    let outcome: CommandReceipt.Outcome
    let status: DeviceStatus?
    var linkRepair: ApplyOutcome?
    do {
      do {
        (outcome, status) = try await perform(command, on: device, of: network)
      } catch where command.action != .identify && Self.isNotLinked(error) {
        // The device refused the command, so it did nothing and asking once more repeats nothing.
        guard let restored = try await repairLink(to: command.address, on: network) else { throw error }
        linkRepair = restored.isComplete ? .applied : .incomplete
        // Reported after the command is asked again, and whatever comes of it, since the links are written.
        do {
          try Task.checkCancellation()
          (outcome, status) = try await perform(command, on: device, of: network)
        } catch {
          if Self.isNotLinked(error) { unrepairable[command.address] = now() }
          await report(restored, of: command.address, on: network)
          throw error
        }
        await report(restored, of: command.address, on: network)
      }
      unrepairable[command.address] = nil
    } catch DeviceControlError.notLinked {
      throw ServiceControlError.notLinked
    } catch DeviceControlError.notIdentified {
      throw ServiceControlError.notIdentified
    } catch let ModemError.deviceRejected(_, reason) where reason == .notLinked {
      deviceAnswered(command.address)
      throw ServiceControlError.notLinked
    } catch let ModemError.deviceTimedOut(address) {
      // An address that isn't listed is no device of the network's to count as silent.
      if isKnown { unanswered.insert(command.address) }
      throw ModemError.deviceTimedOut(address)
    } catch let ModemError.deviceRejected(address, reason) {
      deviceAnswered(command.address)
      throw ModemError.deviceRejected(address, reason)
    }
    // A Hub Pro identifies a device from its own records, which says nothing about whether it answers.
    if command.action != .identify || network.servesDatabases { deviceAnswered(command.address) }
    lastExchange = now()
    let saved = await persist()
    let receipt = CommandReceipt(address: command.address, outcome: outcome, status: status, persistence: saved, linkRepair: linkRepair)
    // No suspension between publishing and releasing admission in defer. A subscriber
    // can query the updated cache as soon as its actor call is served.
    publish(.commandCompleted(command, receipt))
    return receipt
  }

  /// Carries out a command once.
  private func perform(_ command: ServiceCommand, on device: any DeviceOperating, of network: any ServedNetwork) async throws -> (CommandReceipt.Outcome, DeviceStatus?) {
    switch command.action {
    case .identify:
      try await network.identifyDevice(command.address)
      return (.read, nil)
    case .status:
      do {
        return (.read, try await device.status())
      } catch ModemError.deviceTimedOut {
        // A device that never reported what it is and doesn't answer a read has no identity to act on.
        if await network.registeredDevice(command.address) == nil {
          unanswered.insert(command.address)
          throw ServiceControlError.notIdentified
        }
        throw ModemError.deviceTimedOut(command.address)
      }
    case .on, .off:
      let capabilities = try await device.capabilities()
      guard capabilities.isIdentified else { throw ServiceControlError.notIdentified }
      guard capabilities.canTurnOnAndOff else { throw ServiceControlError.unsupportedControl }
      if command.levelPercent != nil, !capabilities.canDim { throw ServiceControlError.invalidLevel }
      if command.action == .on { _ = try await device.turnOn(level: command.levelPercent) }
      else { try await device.turnOff() }
      return (.acknowledged, nil)
    }
  }

  private static func isNotLinked(_ error: any Error) -> Bool {
    if case DeviceControlError.notLinked = error { return true }
    if case ModemError.deviceRejected(_, .notLinked) = error { return true }
    return false
  }

  /// Makes a refusing device's links to the modem again, when the modem still holds records for it. One that comes to
  /// nothing isn't tried again for ``repairCooldown``, so a device that can't be repaired doesn't hold up every command.
  ///
  /// - Returns: What was made, when a link was, so the command is worth asking once more.
  private func repairLink(to address: InsteonAddress, on network: any ServedNetwork) async throws -> ModemLinkRestoration? {
    guard network.servesDatabases else { return nil }
    if let tried = unrepairable[address], now().timeIntervalSince(tried) < Self.repairCooldown { return nil }
    let restored: ModemLinkRestoration?
    do {
      restored = try await network.restoreModemLink(address)
    } catch is CancellationError {
      throw CancellationError()
    } catch let error as ModemError {
      // Only what the device did says it can't be repaired. The modem's and the connection's failures may pass.
      switch error {
      case .deviceRejected, .deviceTimedOut: unrepairable[address] = now()
      case .connectionClosed: throw error
      default: break
      }
      return nil
    } catch {
      unrepairable[address] = now()
      return nil
    }
    guard let restored, restored.linksMade > 0 else {
      unrepairable[address] = now()
      return nil
    }
    return restored
  }

  /// Reads the repaired device's database again, saves, and says what was made.
  private func report(_ restored: ModemLinkRestoration, of address: InsteonAddress, on network: any ServedNetwork) async {
    // The copy of the device's database was forgotten when it was written. A read that fails leaves it unread.
    _ = try? await network.refreshDatabases(only: address)
    lastExchange = now()
    _ = await persist()
    publish(.linkChanged(LinkChanged(device: address, source: .repair, outcome: restored.isComplete ? .applied : .incomplete, stepsMade: restored.linksMade, stepsNotMade: restored.linksNotMade, firedAt: now())))
  }

  // MARK: Device settings

  public func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettingsListing {
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    let network = network
    guard Self.addresses(in: await network.snapshot()).contains(address) else { throw ServiceControlError.unknownDevice }
    guard network.servesSettings else { throw ServiceControlError.settingsUnavailable }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    let listing: DeviceSettingsListing
    var answered = false
    do {
      let reading = try await cancelableRead { try await network.readSettings(of: address) }
      answered = reading.deviceAnswered
      // A product with no setting to ask about sends nothing, so there is no answer to judge.
      let asked: Bool? = reading.entries.isEmpty && !answered ? nil : answered
      if asked == false { unanswered.insert(address) }
      listing = DeviceSettingsListing(address: address, productName: reading.productName, entries: reading.entries, deviceAnswered: asked)
    } catch let DeviceSettingError.settingsAbsent(product) {
      // The catalog knows the product and describes no setting for it, which is an answer.
      listing = DeviceSettingsListing(address: address, productName: product, entries: [])
    } catch {
      throw Self.refusal(of: error)
    }
    // A device that answered nothing says nothing about the link, so it is neither marked nor saved. Any reply proves
    // it, even one the catalog gives no text for.
    if answered {
      deviceAnswered(address)
      lastExchange = now()
      _ = await persist()
    }
    return listing
  }

  public func writeDeviceSetting(_ request: DeviceSettingRequest) async throws -> DeviceSettingReceipt {
    guard !busy else { throw ServiceControlError.busy }
    try await holdGate()
    defer { releaseGate() }
    let network = network
    guard Self.addresses(in: await network.snapshot()).contains(request.address) else { throw ServiceControlError.unknownDevice }
    guard network.servesSettings else { throw ServiceControlError.settingsUnavailable }
    if case let .unavailable(cause) = connection { throw ServiceControlError.modemUnavailable(cause) }
    // The catalog's own key, so what is sent, answered, remembered and published never carries the caller's spelling.
    guard let registered = await network.registeredDevice(request.address) else { throw ServiceControlError.notIdentified }
    guard
      let catalog = await network.catalog(),
      let commands = catalog.commandSet(category: registered.identity.category, subcategory: registered.identity.subcategory, firmwareVersion: registered.identity.firmwareVersion),
      let item = commands.settingItems.first(where: { $0.name.rawValue == request.key })
    else { throw ServiceControlError.unknownSetting }
    let key = item.name.rawValue
    // The listing's own word on whether the setting can be written, judged before the value, so the refusal matches what
    // the listing says.
    let listed = DeviceSettingsReading(productName: nil, commandSet: commands, items: [item], operatingFlags: [:], values: [:], buttons: [0x01])
    guard listed.entries.first?.setting.isWritable == true else { throw ServiceControlError.settingNotWritable }
    let outcome: DeviceSettingReceipt.Outcome
    let before: String?
    let requested: String
    let reported: String?
    var others: [DeviceSettingReceipt.AlsoChanged] = []
    let sending = SendMark()
    do {
      let change = try await network.writeSetting(of: request.address, key: key, to: request.value, button: request.button, beforeSending: { await sending.mark() })
      outcome = change.isConfirmed ? .applied : .appliedUnverified
      before = change.before; requested = change.requested; reported = change.after
      others = change.changedSettings.map { DeviceSettingReceipt.AlsoChanged(key: $0.setting.key, label: $0.setting.label, button: $0.button, before: $0.before, after: $0.after) }
    } catch let DeviceSettingError.notChanged(_, asked, found) {
      // The device answered, with another value: that is the result, not a failure to report.
      outcome = .notChanged; before = nil; requested = asked; reported = found
    } catch {
      if case ModemError.deviceTimedOut = error { unanswered.insert(request.address) }
      if case ModemError.deviceRejected = error { deviceAnswered(request.address) }
      if await sending.isMarked, Self.mayHaveReachedTheDevice(error) {
        // The write may have gone out and nothing says what came of it: say so, so a client reads the setting again.
        // The device answered nothing, so the exchange is not marked and nothing is saved.
        publish(.settingChanged(SettingChanged(device: request.address, key: key, button: request.button, source: .api, outcome: .unknown, firedAt: now())))
      }
      throw Self.refusal(of: error)
    }
    deviceAnswered(request.address)
    lastExchange = now()
    let saved = await persist()
    let receipt = DeviceSettingReceipt(address: request.address, key: key, button: request.button, outcome: outcome, before: before, requested: requested, reported: reported, alsoChanged: others, persistence: saved)
    // No suspension between publishing and releasing admission in defer, as for a device command.
    publish(.settingChanged(SettingChanged(device: request.address, key: key, button: request.button, source: .api, outcome: SettingChanged.Outcome(outcome), firedAt: now())))
    return receipt
  }

  /// Whether a failure after the write was attempted leaves it unknown that it went out: not the modem's or the device's
  /// own refusal, which changed nothing. A failure before the write was attempted is never asked.
  private static func mayHaveReachedTheDevice(_ error: any Error) -> Bool {
    // A refusal of the send path is local: nothing left.
    if error is ServiceControlError || error is DeviceControlError || error is DeviceSettingError || error is SendRefusal { return false }
    if case ModemError.rejected = error { return false }
    if case ModemError.deviceRejected = error { return false }
    return true
  }

  /// What the service throws for an error the settings code threw: a refusal the catalog or the value caused becomes the
  /// service's own, and anything else, such as the modem's error, passes through.
  private static func refusal(of error: any Error) -> any Error {
    if let error = error as? DeviceSettingError, let refusal = error.serviceError { return refusal }
    if case DeviceControlError.noSuchGroup = error { return ServiceControlError.settingValueRefused }
    return error
  }

  /// Saves a snapshot through the same admission gate as operations. Storage failure is data.
  public func checkpoint() async throws -> PersistenceOutcome {
    guard !busy else { throw ServiceControlError.busy }
    busy = true
    defer { releaseGate() }
    return await persist()
  }

  // MARK: Notification rules

  /// The rules, in the order they were added.
  ///
  /// - Throws: ``NotificationRuleError/notSaved`` when the stored rules can't be read.
  public func notificationRules() async throws -> [ServiceNotificationRule] {
    try await loadNotificationRules()
    return ruleBook?.rules ?? []
  }

  /// Validates a rule and stores it, so it applies to the next device report.
  ///
  /// A rule with the identifier of an existing one replaces it, and keeps its cooldown running when the trigger
  /// is the same. The rules are saved before they change, so a failure to save changes nothing.
  ///
  /// - Throws: ``NotificationRuleError``.
  public func putNotificationRule(_ rule: ServiceNotificationRule) async throws {
    try await loadNotificationRules()
    try await editingRules {
      let rule = try await validated(rule)
      var updated = ruleBook ?? NotificationRuleBook()
      guard updated.contains(rule.id) || updated.rules.count < ServiceNotificationRule.maximumCount else { throw NotificationRuleError.limitReached }
      updated.put(rule)
      let intervals = await heartbeatIntervals(for: updated)
      try await save(updated)
      // Apply the edit to the book as it is now: what the service heard while it waited stays.
      var live = ruleBook ?? NotificationRuleBook()
      live.put(rule)
      live.syncSilenceWatches(at: now(), intervals: intervals)
      ruleBook = live
      saveNotificationState()
    }
  }

  /// Removes a rule, which stops firing at once.
  ///
  /// - Throws: ``NotificationRuleError/unknownRule`` when no rule has the identifier.
  public func removeNotificationRule(id: String) async throws {
    try await loadNotificationRules()
    try await editingRules {
      var updated = ruleBook ?? NotificationRuleBook()
      guard updated.contains(id) else { throw NotificationRuleError.unknownRule }
      updated.remove(id)
      let intervals = await heartbeatIntervals(for: updated)
      try await save(updated)
      var live = ruleBook ?? NotificationRuleBook()
      live.remove(id)
      live.syncSilenceWatches(at: now(), intervals: intervals)
      ruleBook = live
      saveNotificationState()
    }
  }

  /// Acknowledges a rule that repeats until acknowledged, which stops its reminders until the next outage.
  ///
  /// - Returns: Whether the rule had notified of the current outage. `false`, when the modem is connected or the
  ///   rule hasn't notified yet, changes nothing.
  /// - Throws: ``NotificationRuleError/unknownRule`` when no rule has the identifier.
  public func acknowledgeNotificationRule(id: String, noticedAt: Date? = nil) async throws -> Bool {
    try await loadNotificationRules()
    guard ruleBook?.contains(id) == true else { throw NotificationRuleError.unknownRule }
    let acknowledged = ruleBook?.acknowledge(id, noticedAt: noticedAt) ?? false
    if acknowledged {
      // Kept before the answer, so a server stopped right after it still knows.
      saveNotificationState()
    }
    return acknowledged
  }

  /// Reads the stored rules once. Until it succeeds, the service has no rules and refuses to change them.
  public func loadNotificationRules() async throws {
    guard ruleBook == nil else { return }
    let stored: [ServiceNotificationRule]?
    do { stored = try await notificationPersistence?.load() } catch { throw NotificationRuleError.notSaved }
    var book = NotificationRuleBook(rules: stored ?? [])
    book.syncSilenceWatches(at: now(), intervals: await heartbeatIntervals(for: book))
    // Memory that can't be read starts over: a repeated notice is better than rules that are off.
    let state = (try? await notificationStatePersistence?.load()) ?? nil
    if let state { book.restore(state, at: now()) }
    // An outage that began before the rules were read, and that no earlier run kept, counts from now: the service
    // can't say when it began. One an earlier run kept is over if the modem is connected.
    if case .unavailable = connection { book.noteModemUnavailable(at: now()) }
    if case .connected = connection { book.noteModemConnected(at: now()) }
    if ruleBook == nil { ruleBook = book }
  }

  /// Keeps what the rules remember for the next run. The write is made here, on the actor, so writes land in the
  /// order the rules changed and an answer that follows one means it is kept. A failure is the store's to report.
  private func saveNotificationState() {
    guard let store = notificationStatePersistence, let book = ruleBook else { return }
    try? store.save(book.state(at: now()))
  }

  private func save(_ book: NotificationRuleBook) async throws {
    do { try await notificationPersistence?.save(book.rules) } catch { throw NotificationRuleError.notSaved }
  }

  /// Runs a change to the rules alone, so two changes never start from the same rules and lose one of them.
  private func editingRules<Result>(_ work: () async throws -> Result) async rethrows -> Result {
    if rulesAreBeingEdited { await withCheckedContinuation { waitingToEditRules.append($0) } } else { rulesAreBeingEdited = true }
    // The next waiter inherits the turn, so a new caller can't slip in between.
    defer { if waitingToEditRules.isEmpty { rulesAreBeingEdited = false } else { waitingToEditRules.removeFirst().resume() } }
    return try await work()
  }

  private func validated(_ rule: ServiceNotificationRule) async throws -> ServiceNotificationRule {
    var rule = rule
    let limit = ServiceNotificationRule.longestTextLength
    guard (1...limit).contains(rule.id.count), rule.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else { throw NotificationRuleError.invalidRule }
    rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...limit).contains(rule.name.count), !rule.name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw NotificationRuleError.invalidRule }
    guard (0...ServiceNotificationRule.longestCooldownSeconds).contains(rule.cooldownSeconds) else { throw NotificationRuleError.invalidRule }
    if rule.repeatSeconds != 0 {
      guard case .modemUnavailable = rule.trigger,
            (ServiceNotificationRule.shortestRepeatSeconds...ServiceNotificationRule.longestRepeatSeconds).contains(rule.repeatSeconds) else { throw NotificationRuleError.invalidRule }
    }
    switch rule.trigger {
    case let .event(name, _):
      guard (1...limit).contains(name.count), name.first?.isLowercase == true, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw NotificationRuleError.invalidRule }
    case let .groupCommand(_, group, _):
      guard (1...255).contains(group) else { throw NotificationRuleError.invalidRule }
    case .silence:
      break
    case let .modemUnavailable(seconds):
      guard (ServiceNotificationRule.shortestOutageSeconds...ServiceNotificationRule.longestOutageSeconds).contains(seconds) else { throw NotificationRuleError.invalidRule }
    }
    // A stored rule keeps its trigger, so it can be renamed or turned off whatever has changed about its device.
    if ruleBook?.rules.contains(where: { $0.id == rule.id && $0.trigger == rule.trigger }) == true { return rule }
    let network = network
    if let device = rule.trigger.device, !Self.addresses(in: await network.snapshot()).contains(device) { throw NotificationRuleError.unknownDevice }
    if case let .silence(device) = rule.trigger, await reportingInterval(of: device, in: network) == nil { throw NotificationRuleError.silenceNotWatchable }
    if case let .event(name, device) = rule.trigger, let names = await eventNames(of: device, in: network), !names.contains(name) { throw NotificationRuleError.invalidRule }
    return rule
  }

  /// The events the catalog says a device's product reports, or `nil` when the catalog has no profile for the device.
  private func eventNames(of device: InsteonAddress, in network: any ServedNetwork) async -> Set<String>? {
    guard let identity = await network.registeredDevice(device)?.identity, let catalog = await network.catalog(),
          let profile = catalog.profile(category: identity.category, subcategory: identity.subcategory, firmwareVersion: identity.firmwareVersion) else { return nil }
    var names: Set<String> = []
    for case let .groupEvents(events) in profile.capabilities { names.formUnion(events.map(\.event.rawValue)) }
    return names
  }

  /// How often the catalog says a device's product sends a heartbeat, or `nil` when it sends none, its profile
  /// gives no interval, or the catalog has no profile for it.
  private func reportingInterval(of device: InsteonAddress, in network: any ServedNetwork) async -> Duration? {
    guard let identity = await network.registeredDevice(device)?.identity, let catalog = await network.catalog() else { return nil }
    let profile = catalog.profile(category: identity.category, subcategory: identity.subcategory, firmwareVersion: identity.firmwareVersion)
    for case let .heartbeat(_, interval) in profile?.capabilities ?? [] { return interval }
    return nil
  }

  /// The heartbeat interval of each device a silence rule names, where the catalog gives one.
  private func heartbeatIntervals(for book: NotificationRuleBook) async -> [InsteonAddress: Duration] {
    var intervals: [InsteonAddress: Duration] = [:]
    let network = network
    for rule in book.rules {
      guard case let .silence(device) = rule.trigger, let interval = await reportingInterval(of: device, in: network) else { continue }
      intervals[device] = interval
    }
    return intervals
  }

  /// Starts watching a device whose interval has become known since its rule was read, such as one identified since.
  private func watchNewlyKnownDevices() async {
    guard let book = ruleBook, !book.unwatched.isEmpty else { return }
    let intervals = await heartbeatIntervals(for: book)
    ruleBook?.startWatching(intervals)
  }

  /// The silence rules that can't fire, because the catalog doesn't say how often their device sends a heartbeat.
  public func unwatchedNotificationRules() async throws -> Set<String> {
    try await loadNotificationRules()
    await watchNewlyKnownDevices()
    return ruleBook?.unwatched ?? []
  }

  /// How often the service looks for devices that have gone silent. A silence is three heartbeat intervals of
  /// about a day each, so a few minutes of delay in saying so costs nothing. The wait runs on its own clock and the
  /// silence is measured on the wall clock, which differ only when the host sleeps or its clock is set: the next
  /// check then reports what the wall clock says.
  static let silenceCheckInterval: Duration = .seconds(300)

  private func watchForSilence() async throws {
    while true {
      try await silenceClock.sleep(for: Self.silenceCheckInterval)
      await watchNewlyKnownDevices()
      checkForSilence()
      checkForOutage()
      // Even with nothing new, this moves on the time up to which the service has listened.
      if ruleBook?.rules.isEmpty == false { saveNotificationState() }
    }
  }

  /// Looks for silent devices, only while the modem is connected: nothing can be heard while it is away.
  private func checkForSilence() {
    guard case .connected = connection, var book = ruleBook, !book.rules.isEmpty else { return }
    let fired = book.notificationsForSilence(at: now())
    ruleBook = book
    if !fired.isEmpty { saveNotificationState() }
    for notification in fired { publish(.notification(notification)) }
  }

  /// Looks for an outage that has lasted as long as a rule says, while the modem is away.
  private func checkForOutage() {
    guard case .unavailable = connection, var book = ruleBook, !book.rules.isEmpty else { return }
    let fired = book.notificationsForOutage(at: now())
    ruleBook = book
    if !fired.isEmpty { saveNotificationState() }
    for notification in fired { publish(.notification(notification)) }
  }

  private func evaluateNotificationRules(for event: DeviceMonitorEvent) {
    guard var book = ruleBook, !book.rules.isEmpty, let event = DeviceEvent(event) else { return }
    let fired = book.notifications(for: event, at: now())
    ruleBook = book
    if !fired.isEmpty { saveNotificationState() }
    for notification in fired { publish(.notification(notification)) }
  }

  // MARK: Schedules and timers

  /// The scheduler, made on first use. It reaches back to the service through weak references, so
  /// neither keeps the other alive.
  private func schedulerInstance() -> Scheduler {
    if let scheduler { return scheduler }
    let host = ScheduleHost(
      devices: { [weak self] in try await self?.devices() ?? [] },
      execute: { [weak self] command in
        guard let self else { throw CancellationError() }
        return try await self.execute(command)
      },
      publish: { [weak self] run in await self?.publishSchedule(run) }
    )
    let made = Scheduler(configuration: scheduling, now: now, host: host)
    scheduler = made
    return made
  }

  /// The schedules, in the order they were added, each with its next run.
  ///
  /// - Throws: ``ScheduleError/notSaved`` when the stored schedules can't be read.
  public func schedules() async throws -> [ScheduleEntry] {
    try await schedulerInstance().schedules()
  }

  /// Validates a schedule against the cached devices and the network's place, stores it, and works out its next
  /// run, so it takes effect without a restart. A schedule with the identifier of an existing one replaces it
  /// and keeps nothing of its last run.
  ///
  /// - Throws: ``ScheduleError``.
  public func putSchedule(_ schedule: ServiceSchedule) async throws -> ScheduleEntry {
    try await schedulerInstance().putSchedule(schedule)
  }

  /// Removes a schedule, which stops at once.
  ///
  /// - Throws: ``ScheduleError/unknownSchedule`` when no schedule has the identifier.
  public func removeSchedule(id: String) async throws {
    try await schedulerInstance().removeSchedule(id: id)
  }

  /// The timers that haven't fired, in the order they were added.
  public func timers() async throws -> [TimerEntry] {
    try await schedulerInstance().timers()
  }

  /// Starts a timer, or restarts the timer with its identifier.
  ///
  /// - Throws: ``ScheduleError``.
  public func putTimer(_ timer: ServiceTimer) async throws -> TimerEntry {
    try await schedulerInstance().putTimer(timer)
  }

  /// Cancels a timer.
  ///
  /// - Throws: ``ScheduleError/unknownTimer`` when no timer has the identifier.
  public func removeTimer(id: String) async throws {
    try await schedulerInstance().removeTimer(id: id)
  }

  /// The time zone clock times are read in. See ``ScheduleManaging/scheduleTimeZone()``.
  public func scheduleTimeZone() async -> TimeZone? {
    let scheduler = schedulerInstance()
    // Reading the schedules loads the stored settings, which may name the zone.
    _ = try? await scheduler.schedules()
    return await scheduler.homeTimeZone
  }

  private func publishSchedule(_ run: ScheduleRun) {
    publish(.schedule(run))
  }

  private func healthNotes() async -> [ServiceHealthNote] {
    let scheduler = schedulerInstance()
    var notes = await scheduler.notes
    if let hubClock, let zone = await scheduler.homeTimeZone, let seconds = HubClockDrift.seconds(reported: hubClock.reported, in: zone, at: hubClock.readAt) {
      notes.append(.hubClockDrift(seconds: seconds))
    }
    return notes
  }

  /// Reports readiness, the modem's state, and the times of the last hardware exchange, the last
  /// answered poll and the last confirmation of the cached device information. It sends nothing
  /// to hardware and doesn't take the admission gate.
  public func health() async -> ServiceHealth {
    let readiness: ServiceHealth.Readiness
    switch connection {
    case .connected: readiness = .ready
    case .unavailable: readiness = hasConnected ? .degraded : .starting
    }
    // Only devices the network still lists are counted.
    let listed = unanswered.isEmpty ? [] : unanswered.intersection(Self.addresses(in: await network.snapshot()))
    return ServiceHealth(readiness: readiness, modem: connection, lastHardwareExchange: lastExchange, lastPoll: lastPoll, lastDeviceAnswer: lastDeviceAnswer, unansweredDevices: listed.count, deviceInformationUpdated: informationUpdated, persistence: persistenceOutcome, checkedAt: now(), notes: await healthNotes(), tuning: tuning.entries(sources: tuningSources))
  }

  /// Subscribes to typed events. Each subscription is iterated by one caller task. A subscriber
  /// that arrives while the modem is unreachable is told so first.
  public func events() async -> ServiceEvents {
    subscriptions.removeAll { $0.value == nil }
    let subscription = CommandEventSubscription()
    if case let .unavailable(cause) = connection, cause != .connecting {
      _ = subscription.publish(.event(.modemUnavailable(cause), currentCursor))
    }
    subscriptions.append(WeakCommandSubscription(value: subscription))
    return ServiceEvents(subscription: subscription)
  }

  /// Subscribes to numbered events, resuming from `cursor`.
  ///
  /// With no cursor, the subscription starts at the call with the run's current position, and a subscriber that arrives while the
  /// modem is unreachable is told so first, at the run's current number. With a cursor of this
  /// run whose missed events are still kept (the newest ``retainedEventCount``), the subscription
  /// starts with them, in order, then continues with live events. With any other cursor it starts
  /// with a gap saying why and the run's current position, then the modem's state if it is
  /// unreachable, then live events. Events and the replay are delivered without a gap between
  /// them: the service admits one call at a time.
  ///
  /// - Parameter cursor: The last position the client saw.
  public func sequencedEvents(after cursor: EventCursor? = nil) async -> SequencedEvents {
    subscriptions.removeAll { $0.value == nil }
    var backlog: [SequencedItem] = []
    var announce = true
    if cursor == nil { backlog.append(.position(currentCursor)) }
    if let cursor {
      switch coverage(of: cursor) {
      case let .covered(missed):
        backlog = missed.map { .event($0.event, EventCursor(runID: runID, sequence: $0.sequence)) }
        announce = false
      case let .gap(reason):
        backlog = [.gap(reason, current: currentCursor)]
      }
    }
    if announce, case let .unavailable(cause) = connection, cause != .connecting {
      backlog.append(.event(.modemUnavailable(cause), currentCursor))
    }
    let subscription = CommandEventSubscription(capacity: 64 + backlog.count)
    for item in backlog { _ = subscription.publish(item) }
    subscriptions.append(WeakCommandSubscription(value: subscription))
    return SequencedEvents(subscription: subscription)
  }

  private var currentCursor: EventCursor { EventCursor(runID: runID, sequence: sequence) }

  private enum Coverage {
    case covered([(sequence: UInt64, event: ServiceEvent)])
    case gap(EventGapReason)
  }

  private func coverage(of cursor: EventCursor) -> Coverage {
    guard cursor.runID == runID else { return .gap(.otherRun) }
    guard cursor.sequence <= sequence else { return .gap(.ahead) }
    let missed = retained.filter { $0.sequence > cursor.sequence }
    // Everything after the cursor is kept when the oldest kept event follows it directly, or none is missed.
    guard UInt64(missed.count) == sequence - cursor.sequence else { return .gap(.tooOld) }
    return .covered(missed)
  }

  private static func randomRunID() -> String {
    String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16))
  }

  /// Keeps the modem connected and monitored while a host body runs, then checkpoints on
  /// shutdown. The body can host HTTP or any other adapter. No server framework is required.
  ///
  /// A service made with an opener starts the body at once, serving the cached device list
  /// while it connects, and keeps reconnecting until the body ends. A configuration error ends
  /// the run. A service made with a network ends the run when its connection ends.
  public func run(_ body: @escaping @Sendable () async throws -> Void) async throws -> PersistenceOutcome {
    guard !running else { throw ServiceLifecycleError.alreadyRunning }
    running = true
    defer { running = false }
    // Read the rules first, so an outage that starts the run is counted even if the modem never answers.
    try? await loadNotificationRules()
    do {
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await body() }
        group.addTask { try await self.maintainConnection() }
        let scheduler = self.schedulerInstance()
        group.addTask { await scheduler.run() }
        group.addTask { try await self.watchForSilence() }
        defer { group.cancelAll() }
        _ = try await group.next()
      }
    } catch {
      saveNotificationState()
      _ = try? await checkpoint()
      throw error
    }
    saveNotificationState()
    return try await checkpoint()
  }

  private func maintainConnection() async throws {
    var failures = 0
    while true {
      try Task.checkCancellation()
      attemptConnected = false
      var failure: any Error = ServiceLifecycleError.connectionEnded
      do {
        let snapshot = await network.snapshot()
        try await opener.withServedNetwork(snapshot: snapshot, onPollSucceeded: { await self.pollSucceeded() }) { candidate in try await self.serve(candidate) }
      } catch {
        failure = error
      }
      try Task.checkCancellation()
      guard reconnect.reconnects else { throw failure }
      let cause: ModemUnavailability
      switch ConnectionFailure(failure) {
      case .fatal: throw (failure as? ConnectionRefusal)?.underlying ?? failure
      case let .retry(reason): cause = throughHub && reason == .modemUnreachable ? .hubUnreachable : reason
      }
      noteUnavailable(cause)
      failures = attemptConnected ? 1 : failures + 1
      try await clock.sleep(for: reconnect.delay(afterFailures: failures, cause: cause, unit: jitter()))
    }
  }

  /// Prepares one connection's network, serves it, and monitors it until the connection ends.
  /// The network replaces the previous one only after the modem answers and its ALL-Link
  /// database is read, so the cached list stays whole while connecting.
  private func serve(_ candidate: any ServedNetwork) async throws {
    try await candidate.prepare()
    // A rules file that can't be read leaves the rules off; changing them reports why.
    try? await loadNotificationRules()
    // Subscribe before announcing the connection so nothing heard from then on is missed.
    let changes = try await candidate.changes()
    // A Hub that reports its clock lets the service say when it differs; the service never sets it.
    hubClock = await candidate.reportedLocalTime().map { ($0, now()) }
    await connected(to: candidate)
    // Behind the events, so what devices report is heard meanwhile.
    async let _: Void = identifyNewDevices(on: candidate)
    switch changes {
    case let .heard(events):
      for await event in events {
        try Task.checkCancellation()
        heard(event)
      }
    case let .polled(events):
      // A polled change comes from the Hub's own records, so it says nothing about whether the device answers.
      for try await event in events {
        try Task.checkCancellation()
        heard(event, fromDevice: false)
      }
    }
    try Task.checkCancellation()
  }

  /// The listed devices that haven't said what they are, such as one linked while the service was stopped. A network that
  /// gives out no databases has only its own records to identify one from.
  private func unidentified(on network: any ServedNetwork) async -> [InsteonAddress] {
    guard network.servesDatabases else { return [] }
    var found: [InsteonAddress] = []
    for address in Self.addresses(in: await network.snapshot()) {
      if await network.registeredDevice(address) == nil { found.append(address) }
    }
    return found
  }

  /// Takes the admission gate, which the caller has found free. A question already on its way to a new device is
  /// answered first, so the operation's messages don't cross it.
  private func holdGate() async throws {
    busy = true
    guard identifying else { return }
    let (ended, continuation) = AsyncStream<Void>.makeStream()
    identificationEnded = continuation
    for await _ in ended {}
    // A canceled caller's wait ends early, and it sends nothing.
    if Task.isCancelled {
      releaseGate()
      throw CancellationError()
    }
  }

  private func releaseGate() {
    busy = false
    gateReleased?.finish()
  }

  private func finishIdentifying() {
    identifying = false
    identificationEnded?.finish()
  }

  /// Asks each new device what it is once a connection is up, one at a time, which changes nothing on it. It never holds
  /// the admission gate, so nothing is refused for it: it waits while an operation does. A device that doesn't answer stays
  /// listed as unidentified until the next connection.
  private func identifyNewDevices(on candidate: any ServedNetwork) async {
    for address in await unidentified(on: candidate) {
      while busy, !Task.isCancelled {
        let (released, continuation) = AsyncStream<Void>.makeStream()
        gateReleased = continuation
        for await _ in released {}
      }
      guard !shuttingDown, !Task.isCancelled else { break }
      identifying = true
      // The operation may have identified it.
      guard await candidate.registeredDevice(address) == nil else {
        finishIdentifying()
        continue
      }
      var lost = false
      do {
        try await cancelableRead { try await candidate.identifyDevice(address) }
        // A device can answer without saying what it is, as an i2CS device that isn't linked does.
        deviceAnswered(address)
        lastExchange = now()
      } catch ModemError.deviceTimedOut {
        unanswered.insert(address)
      } catch ModemError.deviceRejected {
        deviceAnswered(address)
      } catch {
        // Anything else is the modem's or the connection's trouble, which the next device would meet too.
        lost = true
      }
      // Saved while an operation still waits, so no later save is overtaken by this one.
      if !lost {
        if let device = await candidate.registeredDevice(address) {
          publish(.identified(address, productName: device.info.displayName))
        }
        _ = await persist()
      }
      finishIdentifying()
      if lost { break }
    }
  }

  private func deviceAnswered(_ address: InsteonAddress) {
    lastDeviceAnswer = now()
    unanswered.remove(address)
  }

  private func heard(_ event: DeviceMonitorEvent, fromDevice: Bool = true) {
    lastExchange = now()
    if let sender = event.sender {
      if fromDevice { deviceAnswered(sender) }
      ruleBook?.heard(from: sender, at: now())
    }
    if let event = ServiceEvent(event) { publish(event) }
    evaluateNotificationRules(for: event)
  }

  private func pollSucceeded() {
    lastPoll = now()
  }

  private func connected(to candidate: any ServedNetwork) async {
    network = candidate
    connection = .connected
    hasConnected = true
    attemptConnected = true
    ruleBook?.noteModemConnected(at: now())
    saveNotificationState()
    lastExchange = now()
    informationUpdated = now()
    publish(.modemReconnected)
    _ = await persist()
  }

  private func noteUnavailable(_ cause: ModemUnavailability) {
    let state = ModemConnectionState.unavailable(cause)
    ruleBook?.noteModemUnavailable(at: now())
    guard connection != state else { return }
    connection = state
    saveNotificationState()
    publish(.modemUnavailable(cause))
  }

  private func publish(_ event: ServiceEvent) {
    sequence += 1
    retained.append((sequence, event))
    if retained.count > Self.retainedEventCount { retained.removeFirst(retained.count - Self.retainedEventCount) }
    let item = SequencedItem.event(event, currentCursor)
    subscriptions.removeAll { entry in
      guard let subscription = entry.value else { return true }
      return !subscription.publish(item)
    }
  }

  private func persist() async -> PersistenceOutcome {
    guard let persistence else { return .notConfigured }
    let outcome = await persistence.save(await network.snapshot())
    persistenceOutcome = outcome
    return outcome
  }

  private static func addresses(in snapshot: NetworkSnapshot) -> [InsteonAddress] {
    let linked = snapshot.modemDatabase?.filter { $0.flags.contains(.inUse) }.map { $0.address } ?? []
    return Set(snapshot.registry.identities.keys).union(snapshot.devices.keys).union(linked).sorted { $0.description < $1.description }
  }
}

/// Whether the message that writes a setting was about to be sent, so a failure before it is a plain failure.
private actor SendMark {
  private(set) var isMarked = false
  func mark() { isMarked = true }
}

private extension DeviceMonitorEvent {
  /// The device the event came from, for the events that come from one.
  var sender: InsteonAddress? {
    switch self {
    case let .identified(address, _), let .heartbeat(address, _), let .heartbeatBroadcast(address, _), let .statusChanged(address): address
    case let .setButtonPressed(press): press.device
    case let .groupCommand(command): command.device
    case let .message(summary): summary.sender
    case .modem, .rawMessage, .rawReply: nil
    }
  }
}
