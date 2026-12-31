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

  /// Whether a removal also takes the device out of the scenes the modem controls, in the same plan and with the
  /// same consent. Without it, a removal of a device that is in scenes is refused and lists them. It changes
  /// nothing for an addition, or for a removal of a device that is in no scene.
  public var cascade: Bool

  /// Creates a change.
  public init(action: Action, device: InsteonAddress, method: Method, cascade: Bool = false) {
    self.action = action
    self.device = device
    self.method = method
    self.cascade = cascade
  }
}

/// A scene a device is in, as a removal's plan reports it: the scene's number and what the plan does about it, and
/// never an address.
public struct LinkPlanScene: Hashable, Sendable {

  /// What the device is in the scene.
  public enum Role: String, Hashable, Sendable, CaseIterable {
    /// The device answers the scene.
    case member
    /// The device starts the scene, and other devices answer it.
    case source
  }

  /// Who controls the scene.
  public enum Controller: String, Hashable, Sendable, CaseIterable {
    /// The modem controls it, so the service can change its members.
    case modem
    /// A device controls it, so the service can read it and can't change it.
    case device
  }

  /// The scene's ALL-Link group, from 1 through 254.
  public var number: UInt8

  /// What the device is in the scene.
  public var role: Role

  /// Who controls the scene.
  public var controlledBy: Controller

  /// Whether the plan removes the device from the scene: the removal cascades and the modem controls the scene.
  public var isRemoved: Bool

  /// Creates a scene.
  public init(number: UInt8, role: Role, controlledBy: Controller, isRemoved: Bool) {
    self.number = number
    self.role = role
    self.controlledBy = controlledBy
    self.isRemoved = isRemoved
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
    /// The step removes the device's last responder record of the modem. An i2CS device rejects the modem from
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
    /// The device is still in scenes, and the request didn't ask to remove it from them. Nothing is planned: ask again
    /// with `cascade`, or take the device out of the scenes first. ``LinkPlan/scenes`` lists them.
    case deviceInScenes
    /// The removal of the device from a scene the modem controls was refused, so the cascade is refused whole. The
    /// detail names the scene and the scene planner's reason.
    case sceneRemovalRefused
    /// The plan removes the device from the scenes the modem controls that ``LinkPlan/scenes`` marks removed, with
    /// the records of the unlink.
    case removesFromScenes
    /// A database was not read whole, so the device may be in scenes ``LinkPlan/scenes`` doesn't list. The list says what the
    /// databases the service holds show, and the removal also takes the device out of scenes it doesn't list. Its `device`
    /// is `nil` and means the listing as a whole, not the modem.
    case scenesMayBeIncomplete
    /// The catalog gives no links between the device and a Hub, so ``LinkPlan/scenes`` may list the device's own link as a
    /// scene.
    case scenesMayIncludeHubLink
    /// The device is still in scenes a device controls, or controls scenes that other devices answer, which the plan
    /// leaves as they are: the service doesn't change another device's scenes.
    case scenesLeftInPlace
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

  /// For a removal, the scenes the device is in, in the order of their numbers: empty for an addition and for a device in
  /// no scene. A refusal for ``LinkPlanFinding/Code/deviceInScenes`` lists them all, and a cascade marks the ones it removes.
  public var scenes: [LinkPlanScene]

  /// Whether the plan writes nothing.
  public var isEmpty: Bool { steps.isEmpty }

  /// Whether the plan has steps and no refusal.
  public var isApplicable: Bool { !steps.isEmpty && refusals.isEmpty }

  /// The consent applying the plan needs, or `nil` when the plan can't be applied.
  public var requiredConsent: DatabaseLinkConsent? {
    guard isApplicable, let id else { return nil }
    return DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: id)
  }

  init(change: LinkChange, id: String?, steps: [LinkPlanStep], devices: [LinkPlanDevice], warnings: [LinkPlanFinding], refusals: [LinkPlanFinding], linksInPlace: [LinkRecord], orphans: [LinkRecord], databasePlan: DatabaseLinkPlan? = nil, scenes: [LinkPlanScene] = []) {
    self.change = change
    self.id = id
    self.steps = steps
    self.devices = devices
    self.warnings = warnings
    self.refusals = refusals
    self.linksInPlace = linksInPlace
    self.orphans = orphans
    self.databasePlan = databasePlan
    self.scenes = scenes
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
    let engine: InsteonEngine? = (held?.engine).map(InsteonEngine.init) ?? registered?.info.engine
    var fact = LinkPlanDevice(address: change.device, product: registered?.info.displayName, engine: engine, acceptsRemoteWrite: false)
    let direction: DatabaseLinkDirection = change.action == .add ? .link : .unlink

    let core: DatabaseLinkPlan
    do {
      core = try DatabaseLinkPlanner.plan(direction, device: change.device, from: backup, registered: registered, modemLinkData: modemLinkData)
    } catch is DatabaseLinkRefusal {
      let reasons = DatabaseLinkPlanner.refusals(direction, device: change.device, from: backup, registered: registered, modemLinkData: modemLinkData)
      return LinkPlan(change: change, id: nil, steps: [], devices: [fact], warnings: [], refusals: reasons.map(Self.finding), linksInPlace: [], orphans: [])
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

    var scenes: [LinkPlanScene] = []
    // A removal that writes nothing has nothing to guard.
    if direction == .unlink, !steps.isEmpty {
      let found = SceneListing(backup).scenes(of: change.device, hubControlledGroups: registered?.hubControlledGroups, modem: backup.modem?.address, modemRecords: backup.modem?.allLinkDatabase)
      scenes = found.scenes.map { (scene: DeviceScene) -> LinkPlanScene in
        let role: LinkPlanScene.Role
        switch scene.role {
        case .member: role = .member
        case .source: role = .source
        }
        let controller: LinkPlanScene.Controller
        switch scene.controller {
        case .modem: controller = .modem
        case .device: controller = .device
        }
        return LinkPlanScene(number: scene.number, role: role, controlledBy: controller, isRemoved: false)
      }
      for gap in found.gaps {
        switch gap {
        case .linksNotDescribed:
          warnings.append(LinkPlanFinding(code: .scenesMayIncludeHubLink, device: change.device, detail: "The catalog gives no links between the device and a Hub, so the plan can't tell the device's own link from a scene. A group the modem controls that the device is in is listed as a scene and may be that link."))
        case .listingIncomplete:
          warnings.append(LinkPlanFinding(code: .scenesMayBeIncomplete, device: nil, detail: "A database was not read whole, so the device may be in scenes this plan doesn't list. The removal also takes the device out of every scene it holds a record of the modem for, including scenes whose controllers could not be read and so are not listed. Refresh the scenes first."))
        }
      }
      let isDescribed = !found.gaps.contains(.linksNotDescribed)
      if !scenes.isEmpty {
        guard change.cascade else {
          let detail = "The device is in \(Self.describe(scenes.map(\.number))). Removing it from the network takes it out of the ones the modem controls and leaves the others. Ask again with cascade to remove it, or take it out of the scenes first."
          return LinkPlan(change: change, id: nil, steps: [], devices: [fact], warnings: warnings, refusals: [LinkPlanFinding(code: .deviceInScenes, device: change.device, detail: detail)], linksInPlace: [], orphans: [], scenes: scenes)
        }
        // The scene planner's removal of the device from each scene the modem controls, which the unlink's steps must contain.
        for index in scenes.indices where scenes[index].role == .member && scenes[index].controlledBy == .modem {
          // A device the catalog doesn't describe can't be planned for by the scene planner, so its scenes are removed with the
          // records of its links and not checked against it.
          if isDescribed, let reason = Self.sceneRemovalRefusal(scenes[index].number, of: change.device, in: steps, from: backup, registered: registered, modemLinkData: modemLinkData) {
            let detail = "Removing the device from scene \(scenes[index].number) is refused: \(reason)"
            return LinkPlan(change: change, id: nil, steps: [], devices: [fact], warnings: warnings, refusals: [LinkPlanFinding(code: .sceneRemovalRefused, device: change.device, detail: detail)], linksInPlace: [], orphans: [], scenes: scenes)
          }
          scenes[index].isRemoved = true
        }
        let removed = scenes.filter(\.isRemoved).map(\.number)
        let left = scenes.filter { !$0.isRemoved }.map(\.number)
        if !removed.isEmpty {
          let unchecked = isDescribed ? "" : " The scenes could not be checked, because the catalog gives no links for the device."
          warnings.append(LinkPlanFinding(code: .removesFromScenes, device: change.device, detail: "The plan takes the device out of \(Self.describe(removed)). Its records for them are among the records of its links with the modem that the steps remove.\(unchecked)"))
        }
        if !left.isEmpty {
          warnings.append(LinkPlanFinding(code: .scenesLeftInPlace, device: change.device, detail: "The device stays in \(Self.describe(left)), which another device controls or the device itself controls. The plan changes no other device's records."))
        }
      }
    }

    return LinkPlan(change: change, id: steps.isEmpty ? nil : core.fingerprint, steps: steps, devices: [fact], warnings: warnings, refusals: [], linksInPlace: core.linksInPlace, orphans: core.orphans, databasePlan: core, scenes: scenes)
  }

  /// "1 scene: 3" or "2 scenes: 3, 5".
  private static func describe(_ numbers: [UInt8]) -> String {
    "\(numbers.count) \(numbers.count == 1 ? "scene" : "scenes"): \(numbers.map(String.init).joined(separator: ", "))"
  }

  /// Why the scene planner's removal of the device from a scene can't be one with the unlink's steps, or `nil` when it can:
  /// the scene planner refuses it, finds nothing to remove, or makes a step the unlink doesn't.
  static func sceneRemovalRefusal(_ scene: UInt8, of device: InsteonAddress, in steps: [LinkPlanStep], from backup: NetworkBackup, registered: RegisteredDevice?, modemLinkData: ModemLinkData?) -> String? {
    guard let change = SceneMembershipChange(scene: scene, additions: [], removals: [.init(device: device)]) else { return "it isn't a scene." }
    let plan = SceneMembershipPlanner.plan(change, from: backup, devices: registered.map { [device: $0] } ?? [:], modemLinkData: modemLinkData)
    if let refusal = plan.refusals.first { return "the scene planner says \(refusal.code.rawValue)." }
    guard !plan.steps.isEmpty else { return "the scene planner finds no record to remove." }
    for step in plan.steps {
      let covered = steps.contains { (linked: LinkPlanStep) -> Bool in
        linked.kind.rawValue == step.kind.rawValue && linked.target == step.endpoint && linked.record.group == step.record.group && linked.record.address == step.record.address
          && linked.record.isController == step.record.isController && linked.record.memoryAddress == step.record.memoryAddress
      }
      if !covered { return "a record it removes is not among the steps that unlink the device." }
    }
    return nil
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
