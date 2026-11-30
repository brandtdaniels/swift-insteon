import Foundation
import InsteonCore
import InsteonDeviceCatalog
import InsteonLinking
import InsteonProtocol

/// A device a client asks the service to add to the network or remove from it.
public struct LinkChange: Hashable, Sendable {

  /// What the client wants done to the device.
  public enum Action: String, Hashable, Sendable, CaseIterable {
    /// Link the device to the modem.
    case add
    /// Remove every link between the device and the modem.
    case remove
  }

  /// How the links are made or removed.
  public enum Method: String, Hashable, Sendable, CaseIterable {
    /// By writing the ALL-Link records of the device and the modem directly: a device that answers the
    /// modem and whose database can be read and written remotely.
    case database
  }

  /// What to do.
  public var action: Action

  /// The device.
  public var device: InsteonAddress

  /// How.
  public var method: Method

  /// Creates a change.
  public init(action: Action, device: InsteonAddress, method: Method) {
    self.action = action
    self.device = device
    self.method = method
  }
}

/// One write a ``LinkPlan`` would make.
public struct LinkPlanStep: Hashable, Sendable {

  /// What can go wrong with a step beyond a write that doesn't read back.
  public enum Risk: String, Hashable, Sendable, CaseIterable {
    /// The step moves the end of the device's database down one slot.
    case movesEndOfDatabase
    /// The step removes a record of a link between the device and the modem.
    case removesLink
    /// The step removes the device's last record of the modem. An i2CS device rejects the modem from
    /// then on, so the write can't be read back.
    case rejectsModemOnceUnlinked
  }

  /// What the step writes.
  public var kind: DatabaseLinkStep.Kind

  /// Whose database the record is in: the modem's or the device's.
  public var target: LinkEndpoint

  /// The record as the step leaves it, at its memory address for a device. A record a step removes is
  /// not in use.
  public var record: LinkRecord

  /// What can go wrong with the step.
  public var risks: [Risk]

  /// Whether the step removes a record: deletes it from the modem or clears it in the device.
  public var isRemoval: Bool {
    switch kind {
    case .removeDeviceRecord, .removeOrphanRecord, .removeModemRecord: true
    case .addDeviceRecord, .markEndOfDatabase, .addModemRecord: false
    }
  }
}

/// Something a plan says about the device that a client should see: a warning, or the reason the plan
/// can't be applied.
public struct LinkPlanFinding: Hashable, Sendable {

  /// What the finding says.
  public enum Code: String, Hashable, Sendable, CaseIterable {
    /// The device is linked as the catalog says already, so no step is planned.
    case alreadyLinked
    /// Some of the records the link needs are in place, and the plan adds the others.
    case partlyLinked
    /// The device holds no record of a link with the modem, and the modem holds none for the device, so
    /// no step is planned.
    case notLinked
    /// The plan removes every record of a link between the device and the modem.
    case removesEveryLink
    /// The device holds records that name a device the modem doesn't know, and the plan leaves them.
    case orphansLeftInPlace
    /// The service holds no identity for the device, so the catalog can't say how to link it.
    case notIdentified
    /// The catalog doesn't describe the identity the device reported.
    case notInCatalog
    /// The catalog gives no links between the device and a Hub.
    case noCatalogLinks
    /// The catalog doesn't say what the data bytes of the device's responder record hold.
    case undescribedLinkData
    /// The catalog names a data byte of the responder record without a value to write.
    case unknownLinkDataByte
    /// The device's engine takes no database writes, or the catalog doesn't confirm that it does.
    case unsupportedEngine
    /// The device runs i2CS and rejects the modem, so it rejects database writes too.
    case rejectsModem
    /// Records of the device's database failed their checksum.
    case damagedRecords
    /// The device's database ends without the record that marks its end.
    case noEndOfDatabase
    /// The device's database has no room for the records.
    case databaseFull
    /// The service holds no copy of the database the plan needs.
    case databaseNotCached
    /// The cached database isn't laid out as a plan assumes. Nothing is planned over it.
    case unexpectedDatabaseLayout
    /// A step would write over a record in use.
    case wouldOverwriteRecord
    /// A database changed since the plan was made.
    case changedSincePlanned
  }

  /// What the finding says.
  public var code: Code

  /// The device it's about, or `nil` for the modem.
  public var device: InsteonAddress?

  /// A sentence that says more, or `nil`.
  public var detail: String?

  /// Creates a finding.
  public init(code: Code, device: InsteonAddress?, detail: String? = nil) {
    self.code = code
    self.device = device
    self.detail = detail
  }
}

/// What the catalog and the cache say about the device a plan names.
public struct LinkPlanDevice: Hashable, Sendable {

  /// The device.
  public var address: InsteonAddress

  /// The product's name for a person, or `nil` when the catalog doesn't have the device.
  public var product: String?

  /// The engine the device runs, as the service recorded it or the catalog says, or `nil`.
  public var engine: InsteonEngine?

  /// Whether the plan could be made: the device takes a remote write of its ALL-Link database.
  public var acceptsRemoteWrite: Bool
}

/// What adding a device to the network or removing it would write, from the ALL-Link databases the
/// service holds and the Insteon device catalog. A plan is made without sending anything.
///
/// The steps are in the order they would be made: for an addition the device's records and the
/// modem's, for a removal the modem's records first and the device's last, so an i2CS device keeps the
/// record it needs until its last write. Applying a plan takes consent that names it: ``requiredConsent``.
public struct LinkPlan: Hashable, Sendable {

  /// What the client asked for.
  public var change: LinkChange

  /// The plan's name: the fingerprint of the plan the core planner made, as `sha256:` and 64 hexadecimal
  /// digits, or `nil` for a plan with a refusal or no steps, which nothing can apply. The same change on the same databases gives the
  /// same identifier, and databases that differ give another.
  public var id: String?

  /// The writes, in the order they would be made.
  public var steps: [LinkPlanStep]

  /// The device, with whether it takes a remote write.
  public var devices: [LinkPlanDevice]

  /// What the plan notes without refusing.
  public var warnings: [LinkPlanFinding]

  /// Why the plan can't be applied.
  public var refusals: [LinkPlanFinding]

  /// The records of the links already in place, which the plan leaves as they are.
  public var linksInPlace: [LinkRecord]

  /// The device's records that name a device the modem doesn't know. A removal lists them and leaves them.
  public var orphans: [LinkRecord]

  /// The core plan the steps come from, or `nil` for a plan that could not be made.
  public var databasePlan: DatabaseLinkPlan?

  /// Whether the plan writes nothing.
  public var isEmpty: Bool { steps.isEmpty }

  /// Whether the plan has steps and no refusal.
  public var isApplicable: Bool { !steps.isEmpty && refusals.isEmpty }

  /// The consent applying the plan needs, or `nil` when the plan can't be applied.
  public var requiredConsent: DatabaseLinkConsent? {
    guard isApplicable, let id else { return nil }
    return DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: id)
  }

  init(change: LinkChange, id: String?, steps: [LinkPlanStep], devices: [LinkPlanDevice], warnings: [LinkPlanFinding], refusals: [LinkPlanFinding], linksInPlace: [LinkRecord], orphans: [LinkRecord], databasePlan: DatabaseLinkPlan? = nil) {
    self.change = change
    self.id = id
    self.steps = steps
    self.devices = devices
    self.warnings = warnings
    self.refusals = refusals
    self.linksInPlace = linksInPlace
    self.orphans = orphans
    self.databasePlan = databasePlan
  }

  /// Plans the change from the ALL-Link databases and identities a service holds, and sends nothing.
  ///
  /// A copy that is missing, a device the service holds no identity for, or one the catalog says can't take
  /// a remote write is a refusal in the plan, not an error.
  ///
  /// - Parameters:
  ///   - change: The device and what to do with it.
  ///   - backup: What the service has cached.
  ///   - registered: The device, if the service recorded an identity for it, with what the catalog says about it.
  ///   - modemLinkData: What the records the modem writes hold, from the catalog's profile of the modem.
  /// - Returns: The plan.
  /// - Throws: An error the core planner throws other than a `DatabaseLinkRefusal`, which the plan carries.
  public static func planned(_ change: LinkChange, from backup: NetworkBackup, registered: RegisteredDevice?, modemLinkData: ModemLinkData?) throws -> LinkPlan {
    let held = backup.devices.first { $0.address == change.device }
    let engine: InsteonEngine? = (held?.engine).map { (engine: BackupEngine) -> InsteonEngine in
      switch engine {
      case .i1: .i1
      case .i2: .i2
      case .i2cs: .i2cs
      }
    } ?? registered?.info.engine
    var fact = LinkPlanDevice(address: change.device, product: registered?.info.displayName, engine: engine, acceptsRemoteWrite: false)
    let direction: DatabaseLinkDirection = change.action == .add ? .link : .unlink

    let core: DatabaseLinkPlan
    do {
      core = try DatabaseLinkPlanner.plan(direction, device: change.device, from: backup, registered: registered, modemLinkData: modemLinkData)
    } catch let refusal as DatabaseLinkRefusal {
      return LinkPlan(change: change, id: nil, steps: [], devices: [fact], warnings: [], refusals: [Self.finding(refusal)], linksInPlace: [], orphans: [])
    }
    fact.acceptsRemoteWrite = true

    let lastDeviceRemoval = core.steps.lastIndex { $0.kind == .removeDeviceRecord }
    var steps: [LinkPlanStep] = []
    for (index, step) in core.steps.enumerated() {
      var risks: [LinkPlanStep.Risk] = []
      if step.kind == .markEndOfDatabase { risks.append(.movesEndOfDatabase) }
      if step.kind == .removeDeviceRecord || step.kind == .removeModemRecord { risks.append(.removesLink) }
      if core.rejectsModemOnceUnlinked, index == lastDeviceRemoval { risks.append(.rejectsModemOnceUnlinked) }
      steps.append(LinkPlanStep(kind: step.kind, target: step.isDeviceStep ? .device(change.device) : .modem, record: step.record, risks: risks))
    }

    var warnings: [LinkPlanFinding] = []
    switch direction {
    case .link:
      if steps.isEmpty {
        warnings.append(LinkPlanFinding(code: .alreadyLinked, device: change.device, detail: "The device holds every record of the links the catalog gives, and so does the modem."))
      } else if !core.linksInPlace.isEmpty {
        warnings.append(LinkPlanFinding(code: .partlyLinked, device: change.device, detail: "\(core.linksInPlace.count) of the records the links need are in place. The plan adds the others."))
      }
    case .unlink:
      if steps.isEmpty {
        warnings.append(LinkPlanFinding(code: .notLinked, device: change.device, detail: "The device holds no record of a link with the modem, and the modem holds none for the device."))
      } else {
        let modemSteps = steps.filter { $0.target == .modem }.count
        warnings.append(LinkPlanFinding(code: .removesEveryLink, device: change.device, detail: "\(modemSteps) of the modem's records and \(steps.count - modemSteps) of the device's records of links between them are removed."))
      }
      if !core.orphans.isEmpty {
        warnings.append(LinkPlanFinding(code: .orphansLeftInPlace, device: change.device, detail: "\(core.orphans.count) of the device's records name a device the modem doesn't know. The plan leaves them."))
      }
    }

    return LinkPlan(change: change, id: steps.isEmpty ? nil : core.fingerprint, steps: steps, devices: [fact], warnings: warnings, refusals: [], linksInPlace: core.linksInPlace, orphans: core.orphans, databasePlan: core)
  }

  private static func finding(_ refusal: DatabaseLinkRefusal) -> LinkPlanFinding {
    let detail = refusal.description
    switch refusal {
    case let .notIdentified(device): return LinkPlanFinding(code: .notIdentified, device: device, detail: detail)
    case let .notInCatalog(device): return LinkPlanFinding(code: .notInCatalog, device: device, detail: detail)
    case let .noCatalogLinks(device): return LinkPlanFinding(code: .noCatalogLinks, device: device, detail: detail)
    case let .undescribedLinkData(device, _): return LinkPlanFinding(code: .undescribedLinkData, device: device, detail: detail)
    case let .unknownLinkDataByte(device, _): return LinkPlanFinding(code: .unknownLinkDataByte, device: device, detail: detail)
    case let .unsupportedEngine(device, _): return LinkPlanFinding(code: .unsupportedEngine, device: device, detail: detail)
    case let .rejectsModem(device): return LinkPlanFinding(code: .rejectsModem, device: device, detail: detail)
    case let .damagedRecords(device, _), let .damagedCopy(device): return LinkPlanFinding(code: .damagedRecords, device: device, detail: detail)
    case let .noEndOfDatabase(device): return LinkPlanFinding(code: .noEndOfDatabase, device: device, detail: detail)
    case let .databaseFull(device, _, _): return LinkPlanFinding(code: .databaseFull, device: device, detail: detail)
    case let .databaseNotCached(device): return LinkPlanFinding(code: .databaseNotCached, device: device, detail: detail)
    case let .unexpectedDatabaseLayout(device): return LinkPlanFinding(code: .unexpectedDatabaseLayout, device: device, detail: detail)
    case let .wouldOverwriteRecord(device, _): return LinkPlanFinding(code: .wouldOverwriteRecord, device: device, detail: detail)
    case let .changedSincePlanned(device): return LinkPlanFinding(code: .changedSincePlanned, device: device, detail: detail)
    }
  }
}

/// A plan for adding or removing a device and when the service stops keeping it.
public struct LinkPlanReceipt: Equatable, Sendable {
  /// What adding or removing the device would write. A plan with a refusal can't be applied.
  public let plan: LinkPlan
  /// When the service drops the plan from memory: five minutes after it was made.
  public let expiresAt: Date

  /// Creates a receipt.
  public init(plan: LinkPlan, expiresAt: Date) {
    self.plan = plan
    self.expiresAt = expiresAt
  }
}

/// The plans the service holds for devices to add or remove: open ones with when they expire, and why a
/// plan that was closed is closed. It lives in memory, so a restart forgets it.
struct LinkPlanStore {

  /// Why a plan is closed.
  enum Closure: Equatable {
    /// Five minutes passed, or newer plans pushed it out.
    case expired
    /// It has a refusal or no steps, so it never could be applied.
    case notApplicable
    /// It was applied and a step was tried, so it is used.
    case spent
    /// A database differs from what it was made from, so it can't be applied. Nothing was written.
    case stale
  }

  /// How many plans the service keeps at once. The oldest goes first.
  static let maximumOpenPlans = 8
  /// How many closed plans the service remembers, so it can say why a plan is closed.
  static let maximumClosedPlans = 64

  private var openPlans: [(plan: LinkPlan, id: String, expiresAt: Date)] = []
  private var closedPlans: [(id: String, reason: Closure)] = []

  /// Keeps a plan that could be applied until `expiresAt`. A plan made again takes its place as the
  /// newest, with its new expiry.
  mutating func keep(_ plan: LinkPlan, expiresAt: Date, now: Date) {
    guard let id = plan.id else { return }
    expire(at: now)
    openPlans.removeAll { $0.id == id }
    closedPlans.removeAll { $0.id == id }
    openPlans.append((plan, id, expiresAt))
    if openPlans.count > Self.maximumOpenPlans {
      // Closing a plan drops it from the open plans, so the oldest beyond the limit are closed and no more.
      for dropped in openPlans.prefix(openPlans.count - Self.maximumOpenPlans) { close(dropped.id, as: .expired) }
    }
  }

  /// The plan with this identifier, if it is open at `now`.
  mutating func open(_ id: String, now: Date) -> LinkPlan? {
    expire(at: now)
    return openPlans.first { $0.id == id }?.plan
  }

  /// Why the plan with this identifier is closed, or `nil` when it is open or was never made.
  func closure(of id: String) -> Closure? {
    closedPlans.first { $0.id == id }?.reason
  }

  /// Closes a plan, whether or not it is open, and remembers why.
  mutating func close(_ id: String, as reason: Closure) {
    openPlans.removeAll { $0.id == id }
    closedPlans.removeAll { $0.id == id }
    closedPlans.append((id, reason))
    if closedPlans.count > Self.maximumClosedPlans { closedPlans.removeFirst(closedPlans.count - Self.maximumClosedPlans) }
  }

  private mutating func expire(at now: Date) {
    for plan in openPlans where plan.expiresAt <= now { close(plan.id, as: .expired) }
  }
}
