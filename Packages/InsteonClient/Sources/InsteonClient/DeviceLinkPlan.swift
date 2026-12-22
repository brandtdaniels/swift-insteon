import Foundation
import InsteonProtocol

/// What a client asks the service to do with a device's links to the modem.
public enum DeviceLinkAction: Equatable, Sendable {
  /// Link the device to the modem, by writing the ALL-Link records the catalog gives it.
  case add
  /// Remove every link between the device and the modem.
  case remove

  /// Refuses a cascade for an addition, as the service does: an addition removes nothing to cascade to.
  ///
  /// - Throws: ``ConnectionError/invalidLinkRequest``.
  func checkCascade(_ cascade: Bool) throws {
    if self == .add, cascade { throw ConnectionError.invalidLinkRequest }
  }
}

/// What a client grants before the service writes a link plan's ALL-Link records.
///
/// A person gives it by confirming what the plan would write. It names the plan by its fingerprint, so
/// consent to one plan is never taken for another, and the `admin` scope never stands for it.
public struct DeviceLinkConsent: Equatable, Sendable {

  /// Whether the client agrees to the writes.
  public let writeLinkRecords: Bool

  /// The fingerprint of the plan the client was shown, which is the plan's ``DeviceLinkPlan/id``.
  public let readFingerprint: String

  /// Creates a consent.
  ///
  /// - Parameters:
  ///   - writeLinkRecords: Whether the client agrees to the writes.
  ///   - readFingerprint: The fingerprint of the plan it was shown.
  public init(writeLinkRecords: Bool, readFingerprint: String) {
    self.writeLinkRecords = writeLinkRecords
    self.readFingerprint = readFingerprint
  }
}

/// What adding a device to the network or removing it would write, as the service plans it from the
/// ALL-Link databases it holds and the Insteon device catalog. A plan writes nothing and sends nothing.
///
/// A plan is applicable when it has steps and no refusal. The service keeps an applicable plan in memory
/// until ``expiresAt``, and a restart forgets it. A plan that isn't applicable has no ``id`` and no
/// ``consent``: nothing can be applied.
public struct DeviceLinkPlan: Equatable, Sendable {

  /// Whose database a step writes to.
  public typealias Target = SceneMembershipPlan.Target

  /// Whether a step writes a record or removes one.
  public typealias Effect = SceneMembershipPlan.Effect

  /// A record a step leaves, or a record that is already in place.
  public typealias Record = SceneMembershipPlan.Record

  /// A device the plan names, and whether it takes a remote write.
  public typealias Device = SceneMembershipPlan.Device

  /// What the plan does with the device.
  public enum Action: Equatable, Sendable {
    /// The plan links the device to the modem.
    case add
    /// The plan removes the links between the device and the modem.
    case remove
    /// An action the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "add": self = .add
      case "remove": self = .remove
      default: self = .other(name)
      }
    }
  }

  /// What a step writes.
  public enum StepKind: Equatable, Sendable {
    /// Writes the device's responder record of a link.
    case addDeviceRecord
    /// Writes the record that marks the end of the device's database one slot lower.
    case markEndOfDatabase
    /// Adds the modem's controller record for the device.
    case addModemRecord
    /// Clears the device's record of a link with the modem.
    case removeDeviceRecord
    /// Clears a record of the device's that names a device the modem doesn't know.
    case removeOrphanRecord
    /// Deletes the modem's record of a link with the device.
    case removeModemRecord
    /// A kind the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "addDeviceRecord": self = .addDeviceRecord
      case "markEndOfDatabase": self = .markEndOfDatabase
      case "addModemRecord": self = .addModemRecord
      case "removeDeviceRecord": self = .removeDeviceRecord
      case "removeOrphanRecord": self = .removeOrphanRecord
      case "removeModemRecord": self = .removeModemRecord
      default: self = .other(name)
      }
    }
  }

  /// What else can go wrong with a step beyond a write that doesn't read back.
  public enum Risk: Equatable, Sendable {
    /// The step moves the end of the device's database down one slot.
    case movesEndOfDatabase
    /// The step removes a record of a link between the device and the modem.
    case removesLink
    /// The step removes the device's last responder record of the modem, so the device rejects the modem from then on and the
    /// write can't be read back.
    case rejectsModemOnceUnlinked
    /// A risk the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "movesEndOfDatabase": self = .movesEndOfDatabase
      case "removesLink": self = .removesLink
      case "rejectsModemOnceUnlinked": self = .rejectsModemOnceUnlinked
      default: self = .other(name)
      }
    }
  }

  /// A scene the device is in, listed by its number alone: the plan names no other device.
  public struct Scene: Equatable, Sendable {
    /// What the device is in the scene.
    public enum Role: Equatable, Sendable {
      /// The device answers the scene.
      case member
      /// The device starts the scene, and other devices answer it.
      case source
      /// A role the service names that this library has no case for, kept as the service wrote it.
      case other(String)

      init(_ name: String) {
        switch name {
        case "member": self = .member
        case "source": self = .source
        default: self = .other(name)
        }
      }
    }

    /// Who controls the scene.
    public enum Controller: Equatable, Sendable {
      /// The modem controls it, so a cascade can take the device out of it.
      case modem
      /// Another device controls it. The service reads it and does not change it, so a cascade leaves it.
      case device
      /// A controller the service names that this library has no case for, kept as the service wrote it.
      case other(String)

      init(_ name: String) {
        switch name {
        case "modem": self = .modem
        case "device": self = .device
        default: self = .other(name)
        }
      }
    }

    /// The scene's number, from 1 through 254 as the service gives it. A number outside that is kept as the service sent it, from 0 through 255.
    public let number: Int
    /// What the device is in the scene.
    public let role: Role
    /// Who controls the scene.
    public let controlledBy: Controller
    /// Whether the plan takes the device out of the scene.
    public let isRemoved: Bool

    /// Creates a scene.
    public init(number: Int, role: Role, controlledBy: Controller, isRemoved: Bool) {
      self.number = number
      self.role = role
      self.controlledBy = controlledBy
      self.isRemoved = isRemoved
    }
  }

  /// One write, in the order the service would make it.
  public struct Step: Equatable, Sendable {
    /// The step's place in the order, from 1.
    public let order: Int
    /// What the step writes.
    public let kind: StepKind
    /// Whose database the step writes to.
    public let target: Target
    /// Whether the step writes a record or removes one.
    public let effect: Effect
    /// The record as the step leaves it. For a removal, the record that goes.
    public let record: Record
    /// What else can go wrong with the step.
    public let risks: [Risk]

    /// Creates a step.
    public init(order: Int, kind: StepKind, target: Target, effect: Effect, record: Record, risks: [Risk]) {
      self.order = order
      self.kind = kind
      self.target = target
      self.effect = effect
      self.record = record
      self.risks = risks
    }
  }

  /// Something a plan says about a device or the modem: a warning, or the reason the plan can't be applied.
  public struct Finding: Equatable, Sendable {
    /// What the finding says.
    public enum Code: Equatable, Sendable {
      /// The device holds every record of the links the catalog gives, so no step is planned.
      case alreadyLinked
      /// Some of the records the links need are in place, and the plan adds the others.
      case partlyLinked
      /// The device and the modem hold no record of a link with each other, so no step is planned.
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
      /// The service holds no copy of the database the plan needs. A `nil` device is the modem's.
      case databaseNotCached
      /// The cached database isn't laid out as a plan assumes, so nothing is written over it.
      case unexpectedDatabaseLayout
      /// A step would write over a record in use.
      case wouldOverwriteRecord
      /// A database changed since the plan was made.
      case changedSincePlanned
      /// A removal of a device that is in scenes was asked without a cascade, so nothing is planned. ``DeviceLinkPlan/scenes``
      /// lists them: a person chooses to take the device out of them first or to ask again with a cascade.
      case deviceInScenes
      /// The device could not be taken out of a scene the modem controls, so a cascaded removal is refused whole.
      case sceneRemovalRefused
      /// The plan takes the device out of the scenes the modem controls that ``DeviceLinkPlan/scenes`` marks removed.
      case removesFromScenes
      /// A database was not read whole, so the device may be in scenes the list doesn't show, and a removal takes it out
      /// of those too. The finding has no device: it is about the list as a whole.
      case scenesMayBeIncomplete
      /// The catalog gives no links between the device and a Hub, so the list may show the device's own link as a scene.
      case scenesMayIncludeHubLink
      /// The device is in scenes another device controls, or controls scenes other devices answer, which the plan leaves as
      /// they are. The device stays in them until it is taken out at the controlling device.
      case scenesLeftInPlace
      /// A code the service names that this library has no case for, kept as the service wrote it.
      case other(String)

      init(_ name: String) {
        switch name {
        case "alreadyLinked": self = .alreadyLinked
        case "partlyLinked": self = .partlyLinked
        case "notLinked": self = .notLinked
        case "removesEveryLink": self = .removesEveryLink
        case "orphansLeftInPlace": self = .orphansLeftInPlace
        case "notIdentified": self = .notIdentified
        case "notInCatalog": self = .notInCatalog
        case "noCatalogLinks": self = .noCatalogLinks
        case "undescribedLinkData": self = .undescribedLinkData
        case "unknownLinkDataByte": self = .unknownLinkDataByte
        case "unsupportedEngine": self = .unsupportedEngine
        case "rejectsModem": self = .rejectsModem
        case "damagedRecords": self = .damagedRecords
        case "noEndOfDatabase": self = .noEndOfDatabase
        case "databaseFull": self = .databaseFull
        case "databaseNotCached": self = .databaseNotCached
        case "unexpectedDatabaseLayout": self = .unexpectedDatabaseLayout
        case "wouldOverwriteRecord": self = .wouldOverwriteRecord
        case "changedSincePlanned": self = .changedSincePlanned
        case "deviceInScenes": self = .deviceInScenes
        case "sceneRemovalRefused": self = .sceneRemovalRefused
        case "removesFromScenes": self = .removesFromScenes
        case "scenesMayBeIncomplete": self = .scenesMayBeIncomplete
        case "scenesMayIncludeHubLink": self = .scenesMayIncludeHubLink
        case "scenesLeftInPlace": self = .scenesLeftInPlace
        default: self = .other(name)
        }
      }
    }

    /// What the finding says.
    public let code: Code
    /// The device it is about, or `nil` for the modem.
    public let device: InsteonAddress?
    /// A sentence that says more, or `nil`.
    public let detail: String?

    /// Creates a finding.
    public init(code: Code, device: InsteonAddress?, detail: String?) {
      self.code = code
      self.device = device
      self.detail = detail
    }
  }

  /// What the plan does with the device.
  public let action: Action

  /// The device.
  public let device: InsteonAddress

  /// The plan's identifier, a SHA-256 of the steps and the records they were made from, or `nil` for a plan with a
  /// refusal or no steps, which nothing can apply.
  public let id: String?

  /// When the service forgets the plan, five minutes after it made it.
  public let expiresAt: Date

  /// Whether the plan has steps and no refusal.
  public let isApplicable: Bool

  /// Whether the plan writes nothing.
  public let isEmpty: Bool

  /// The writes, in the order the service would make them.
  public let steps: [Step]

  /// The device the plan names.
  public let devices: [Device]

  /// The records of the links already in place, which the plan leaves as they are.
  public let linksInPlace: [Record]

  /// The device's records that name a device the modem doesn't know. A removal lists them and leaves them.
  public let orphans: [Record]

  /// The scenes the device is in, by number, in the order of their numbers. A removal that would write lists them; an addition
  /// and a device in no scene have none. A list is what the service's cached databases show: when it warns
  /// ``Finding/Code/scenesMayBeIncomplete``, an empty list is no promise that the device is in no scene.
  public let scenes: [Scene]

  /// What the plan notes without refusing.
  public let warnings: [Finding]

  /// Why the plan can't be applied.
  public let refusals: [Finding]

  /// The consent applying the plan takes, or `nil` when the plan can't be applied. A client gives it only after a
  /// person confirms what the steps write.
  public let consent: DeviceLinkConsent?

  /// Creates a plan.
  public init(
    action: Action, device: InsteonAddress, id: String?, expiresAt: Date, isApplicable: Bool, isEmpty: Bool, steps: [Step], devices: [Device],
    linksInPlace: [Record], orphans: [Record], scenes: [Scene] = [], warnings: [Finding], refusals: [Finding], consent: DeviceLinkConsent?
  ) {
    self.action = action
    self.device = device
    self.id = id
    self.expiresAt = expiresAt
    self.isApplicable = isApplicable
    self.isEmpty = isEmpty
    self.steps = steps
    self.devices = devices
    self.linksInPlace = linksInPlace
    self.orphans = orphans
    self.scenes = scenes
    self.warnings = warnings
    self.refusals = refusals
    self.consent = consent
  }
}
