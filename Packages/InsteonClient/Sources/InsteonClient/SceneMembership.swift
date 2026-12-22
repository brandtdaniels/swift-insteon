import Foundation
import InsteonProtocol
import InsteonService

/// A device to add to a scene, with what its responder record holds.
///
/// The on-level and the ramp rate are the bytes of the ALL-Link record. A byte left out is the
/// service's default: full on and 0.5 s.
public struct SceneMembershipAddition: Equatable, Sendable {

  /// The device.
  public let device: InsteonAddress

  /// The on-level byte, from 0 through 255, or `nil` for the service's default.
  public let onLevel: UInt8?

  /// The ramp rate byte, or `nil` for the service's default.
  public let rampRate: UInt8?

  /// The device's own group that answers the scene, from 1 through 255, such as one button of a
  /// keypad, or `nil` for its main group.
  public let group: Int?

  /// Creates an addition.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - onLevel: The on-level byte, or `nil` for the service's default.
  ///   - rampRate: The ramp rate byte, or `nil` for the service's default.
  ///   - group: The device's own group, or `nil` for its main group.
  public init(device: InsteonAddress, onLevel: UInt8? = nil, rampRate: UInt8? = nil, group: Int? = nil) {
    self.device = device
    self.onLevel = onLevel
    self.rampRate = rampRate
    self.group = group
  }

  /// Creates an addition whose on-level is a percentage of full, as the nearest byte with halves rounded up:
  /// `(percent * 255 + 50) / 100`, so 0 is 0, 1 is 3, 50 is 128, 99 is 252 and 100 is 255.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - onLevelPercent: The on-level, from 0 through 100 percent. A value outside that range is
  ///     held to it.
  ///   - rampRate: The ramp rate byte, or `nil` for the service's default.
  ///   - group: The device's own group, or `nil` for its main group.
  public init(device: InsteonAddress, onLevelPercent: Int, rampRate: UInt8? = nil, group: Int? = nil) {
    let percent = Swift.min(Swift.max(onLevelPercent, 0), 100)
    self.init(device: device, onLevel: UInt8((percent * 255 + 50) / 100), rampRate: rampRate, group: group)
  }
}

/// A device to remove from a scene.
public struct SceneMembershipRemoval: Equatable, Sendable {

  /// The device.
  public let device: InsteonAddress

  /// The device's own group to remove, or `nil` for every record the device has in the scene.
  public let group: Int?

  /// Creates a removal.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - group: The device's own group, or `nil` for all of them.
  public init(device: InsteonAddress, group: Int? = nil) {
    self.device = device
    self.group = group
  }
}

/// What a client grants before the service writes a plan's ALL-Link records.
///
/// A person gives it by confirming what the plan would write. It names the plan by its fingerprint,
/// so consent to one plan is never taken for another, and the `admin` scope never stands for it.
public struct SceneMembershipConsent: Equatable, Sendable {

  /// Whether the client agrees to the writes.
  public let writeLinkRecords: Bool

  /// The fingerprint of the plan the client was shown, from ``SceneMembershipPlan/consent``.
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

/// What adding and removing a scene's members would write, as the service plans it from the
/// ALL-Link databases it holds. A plan writes nothing and sends nothing.
///
/// A plan is applicable when it has steps and no refusal. The service keeps it in memory until
/// ``expiresAt``, and a restart forgets it.
public struct SceneMembershipPlan: Equatable, Sendable {

  /// Whose database a step writes to.
  public enum Target: Equatable, Sendable {
    /// The modem's ALL-Link database.
    case modem
    /// A device's ALL-Link database.
    case device(InsteonAddress)
  }

  /// Whether a step writes a record or removes one.
  public enum Effect: Equatable, Sendable {
    /// The step adds or changes a record.
    case write
    /// The step removes a record.
    case delete
  }

  /// A record a step leaves, or a record found.
  public struct Record: Equatable, Sendable {
    /// Whether the record's owner controls the linked device or responds to it.
    public enum Role: Equatable, Sendable {
      /// The owner controls the linked device.
      case controller
      /// The owner responds to the linked device.
      case responder
    }

    /// Whether the record is a controller's or a responder's.
    public let role: Role
    /// The ALL-Link group, the scene's number for a scene's record.
    public let group: Int
    /// The other device of the link.
    public let address: InsteonAddress
    /// Data 1 through Data 3.
    public let data: [UInt8]
    /// Where the record is in a device's database, or `nil` for the modem's.
    public let memoryAddress: Int?

    /// Creates a record.
    public init(role: Role, group: Int, address: InsteonAddress, data: [UInt8], memoryAddress: Int?) {
      self.role = role
      self.group = group
      self.address = address
      self.data = data
      self.memoryAddress = memoryAddress
    }
  }

  /// What a step writes.
  public enum StepKind: Equatable, Sendable {
    /// Writes the device's responder record for the scene.
    case addDeviceRecord
    /// Writes the record that marks the end of the device's database one slot lower.
    case markEndOfDatabase
    /// Adds the modem's controller record for the device.
    case addModemRecord
    /// Rewrites a record in use in place.
    case updateDeviceRecord
    /// Deletes the modem's controller record for the device.
    case removeModemRecord
    /// Clears the device's responder record for the scene.
    case removeDeviceRecord
    /// A kind the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "addDeviceRecord": self = .addDeviceRecord
      case "markEndOfDatabase": self = .markEndOfDatabase
      case "addModemRecord": self = .addModemRecord
      case "updateDeviceRecord": self = .updateDeviceRecord
      case "removeModemRecord": self = .removeModemRecord
      case "removeDeviceRecord": self = .removeDeviceRecord
      default: self = .other(name)
      }
    }
  }

  /// What else can go wrong with a step beyond a write that doesn't read back.
  public enum Risk: Equatable, Sendable {
    /// The step moves the end of the device's database down one slot.
    case movesEndOfDatabase
    /// The step removes the device's last responder record of the modem, so the device rejects the modem from then on and the
    /// write can't be read back.
    case rejectsModemOnceUnlinked
    /// A risk the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "movesEndOfDatabase": self = .movesEndOfDatabase
      case "rejectsModemOnceUnlinked": self = .rejectsModemOnceUnlinked
      default: self = .other(name)
      }
    }
  }

  /// What the catalog says one data byte of a member's record is.
  public struct DataField: Equatable, Sendable {
    /// Which data byte of the record it is, from 1 through 3.
    public let position: Int
    /// The catalog's name for the byte, such as `onLevel`.
    public let name: String
    /// A name for a person, when the catalog has one.
    public let label: String?
    /// The byte's value.
    public let value: UInt8
    /// The catalog's name for the value, when it has one.
    public let valueName: String?
    /// Whether the byte names the member's own group.
    public let isPerGroup: Bool

    /// Creates a field.
    public init(position: Int, name: String, label: String?, value: UInt8, valueName: String?, isPerGroup: Bool) {
      self.position = position
      self.name = name
      self.label = label
      self.value = value
      self.valueName = valueName
      self.isPerGroup = isPerGroup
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
    /// Whether the step rewrites a record in use in place.
    public let updatesInPlace: Bool
    /// What else can go wrong with the step.
    public let risks: [Risk]
    /// What the catalog says each data byte of a member's responder record is, or empty when it doesn't describe them.
    /// A client names what it writes from these and never from the record's layout.
    public let dataFields: [DataField]

    /// Creates a step.
    public init(order: Int, kind: StepKind, target: Target, effect: Effect, record: Record, updatesInPlace: Bool, risks: [Risk], dataFields: [DataField] = []) {
      self.dataFields = dataFields
      self.order = order
      self.kind = kind
      self.target = target
      self.effect = effect
      self.record = record
      self.updatesInPlace = updatesInPlace
      self.risks = risks
    }
  }

  /// A device the change names, and whether it takes a remote write.
  public struct Device: Equatable, Sendable {
    /// The device.
    public let address: InsteonAddress
    /// The product's name for a person, or `nil` when the catalog doesn't have the device.
    public let product: String?
    /// The engine the device runs (`i1`, `i2` or `i2cs`), or `nil` when it isn't known.
    public let engine: String?
    /// Whether the device takes a remote write of its ALL-Link database.
    public let acceptsRemoteWrite: Bool

    /// Creates a device.
    public init(address: InsteonAddress, product: String?, engine: String?, acceptsRemoteWrite: Bool) {
      self.address = address
      self.product = product
      self.engine = engine
      self.acceptsRemoteWrite = acceptsRemoteWrite
    }
  }

  /// Something a plan says about a device or the modem: a warning, or the reason the plan can't be applied.
  public struct Finding: Equatable, Sendable {
    /// What the finding says.
    public enum Code: Equatable, Sendable {
      /// The device is a member with the record asked for, so no step is planned.
      case alreadyMember
      /// The device isn't a member of the scene it is removed from, so no step is planned.
      case notAMember
      /// Only half of the device's link was in place, and the plan adds the other half.
      case halfLinkCompleted
      /// The catalog says nothing about a data byte, so the plan writes 0x00 for it. What the device keeps there is
      /// unverified.
      case unverifiedLinkData
      /// The service holds no copy of the ALL-Link database, so refresh the scenes. A `nil` device is the modem's.
      case databaseNotCached
      /// The catalog doesn't give the device the group asked for.
      case unknownGroup
      /// The change names the same device and group twice.
      case duplicateEntry
      /// The change adds a device and removes it.
      case addedAndRemoved
      /// The device reported no identity, so the catalog can't say what its record holds.
      case notIdentified
      /// The catalog doesn't describe the device.
      case notInCatalog
      /// The device's engine takes no database writes, or the catalog doesn't confirm that it does.
      case unsupportedEngine
      /// The device runs i2CS and rejects the modem, so it rejects database writes too.
      case rejectsModem
      /// Records of the device's database failed their checksum.
      case damagedRecords
      /// The device's database ends without the record that marks its end.
      case noEndOfDatabase
      /// The device's database has no room for the record.
      case databaseFull
      /// The cached database isn't laid out as a plan assumes, so nothing is written over it.
      case unexpectedDatabaseLayout
      /// The device's group doesn't respond to a controller's commands.
      case groupCannotRespond
      /// The catalog doesn't say what the data bytes of the device's responder record hold.
      case undescribedLinkData
      /// The catalog names a data byte without a value to write.
      case unknownLinkDataByte
      /// A value was asked for a data byte the device doesn't have, or one the catalog fixes.
      case valueNotTaken
      /// A value is outside the range the catalog gives the data byte.
      case valueOutOfRange
      /// The step rewrites a record in use, which isn't made until it has been tried on hardware.
      case notYetSupported
      /// A code the service names that this library has no case for, kept as the service wrote it.
      case other(String)

      init(_ name: String) {
        switch name {
        case "alreadyMember": self = .alreadyMember
        case "notAMember": self = .notAMember
        case "halfLinkCompleted": self = .halfLinkCompleted
        case "unverifiedLinkData": self = .unverifiedLinkData
        case "databaseNotCached": self = .databaseNotCached
        case "unknownGroup": self = .unknownGroup
        case "duplicateEntry": self = .duplicateEntry
        case "addedAndRemoved": self = .addedAndRemoved
        case "notIdentified": self = .notIdentified
        case "notInCatalog": self = .notInCatalog
        case "unsupportedEngine": self = .unsupportedEngine
        case "rejectsModem": self = .rejectsModem
        case "damagedRecords": self = .damagedRecords
        case "noEndOfDatabase": self = .noEndOfDatabase
        case "databaseFull": self = .databaseFull
        case "unexpectedDatabaseLayout": self = .unexpectedDatabaseLayout
        case "groupCannotRespond": self = .groupCannotRespond
        case "undescribedLinkData": self = .undescribedLinkData
        case "unknownLinkDataByte": self = .unknownLinkDataByte
        case "valueNotTaken": self = .valueNotTaken
        case "valueOutOfRange": self = .valueOutOfRange
        case "notYetSupported": self = .notYetSupported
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

  /// The scene's ALL-Link group.
  public let scene: Int

  /// The plan's identifier, a SHA-256 of the steps and the records they were made from.
  public let id: String

  /// What consent names: the same value as ``id``, so consent to one plan is never taken for another.
  public var fingerprint: String { id }

  /// When the service forgets the plan, five minutes after it made it.
  public let expiresAt: Date

  /// Whether the plan has steps and no refusal.
  public let isApplicable: Bool

  /// Whether the plan writes nothing.
  public let isEmpty: Bool

  /// The writes, in the order the service would make them.
  public let steps: [Step]

  /// The devices the change names.
  public let devices: [Device]

  /// What the plan notes without refusing.
  public let warnings: [Finding]

  /// Why the plan can't be applied.
  public let refusals: [Finding]

  /// The consent applying the plan takes, or `nil` when the plan can't be applied. A client gives it only after a
  /// person confirms what the steps write.
  public let consent: SceneMembershipConsent?

  /// Creates a plan.
  public init(
    scene: Int, id: String, expiresAt: Date, isApplicable: Bool, isEmpty: Bool, steps: [Step], devices: [Device],
    warnings: [Finding], refusals: [Finding], consent: SceneMembershipConsent?
  ) {
    self.scene = scene
    self.id = id
    self.expiresAt = expiresAt
    self.isApplicable = isApplicable
    self.isEmpty = isEmpty
    self.steps = steps
    self.devices = devices
    self.warnings = warnings
    self.refusals = refusals
    self.consent = consent
  }
}

/// What applying a plan did: each step's outcome and what reading the databases again found.
public struct SceneMembershipOutcome: Equatable, Sendable {

  /// What the apply came to.
  public enum Result: Equatable, Sendable {
    /// Every step was made and both databases read back as planned.
    case applied
    /// Every step was made and no record differs, but reading the databases again didn't finish, so what was
    /// written isn't confirmed. Refresh the scenes and check.
    case appliedUnverified
    /// A step failed or wasn't reached, or a record read back differently. The steps before the first failure stay
    /// written, and nothing was undone. Refresh the scenes and plan again.
    case incomplete
    /// A result the service names that this library has no case for, kept as the service wrote it. Records may have
    /// been written, so read the scenes again.
    case other(String)
  }

  /// What became of one step.
  public enum StepOutcome: Equatable, Sendable {
    /// The record read back as written.
    case written
    /// The record read back differently once and was written again, then read back as written.
    case writtenOnRetry
    /// The step removed an i2CS device's last responder record of the modem, so the device rejects the modem and the record can't
    /// be read back.
    case unverifiable
    /// The record read back differently after it was written twice.
    case notWritten
    /// The device or the modem rejected the write.
    case rejected
    /// The device or the modem didn't answer, so it isn't known whether the record was written.
    case unanswered
    /// An earlier step failed, so nothing was written for this one.
    case notReached
    /// An outcome the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    /// Whether the step did what it was meant to.
    public var isDone: Bool {
      switch self {
      case .written, .writtenOnRetry, .unverifiable: true
      case .notWritten, .rejected, .unanswered, .notReached, .other: false
      }
    }

    init(_ name: String) {
      switch name {
      case "written": self = .written
      case "writtenOnRetry": self = .writtenOnRetry
      case "unverifiable": self = .unverifiable
      case "notWritten": self = .notWritten
      case "rejected": self = .rejected
      case "unanswered": self = .unanswered
      case "notReached": self = .notReached
      default: self = .other(name)
      }
    }
  }

  /// One step of the plan and what became of it.
  public struct Step: Equatable, Sendable {
    /// The step's place in the order, from 1.
    public let order: Int
    /// What the step writes.
    public let kind: SceneMembershipPlan.StepKind
    /// Whose database the step writes to.
    public let target: SceneMembershipPlan.Target
    /// Whether the step writes a record or removes one.
    public let effect: SceneMembershipPlan.Effect
    /// The record as the step leaves it.
    public let record: SceneMembershipPlan.Record
    /// What became of the step.
    public let outcome: StepOutcome

    /// Creates a step.
    public init(order: Int, kind: SceneMembershipPlan.StepKind, target: SceneMembershipPlan.Target, effect: SceneMembershipPlan.Effect, record: SceneMembershipPlan.Record, outcome: StepOutcome) {
      self.order = order
      self.kind = kind
      self.target = target
      self.effect = effect
      self.record = record
      self.outcome = outcome
    }
  }

  /// A record the final read found other than the steps should have left.
  public struct Mismatch: Equatable, Sendable {
    /// Whose database it is in.
    public let target: SceneMembershipPlan.Target
    /// Where the record is in a device's database, or `nil` for the modem's.
    public let memoryAddress: Int?
    /// The record the steps should have left, or `nil` for none.
    public let expected: SceneMembershipPlan.Record?
    /// The record found, or `nil` for none.
    public let found: SceneMembershipPlan.Record?

    /// Creates a mismatch.
    public init(target: SceneMembershipPlan.Target, memoryAddress: Int?, expected: SceneMembershipPlan.Record?, found: SceneMembershipPlan.Record?) {
      self.target = target
      self.memoryAddress = memoryAddress
      self.expected = expected
      self.found = found
    }
  }

  /// What reading a device's database again found.
  public enum Check: Equatable, Sendable {
    /// The database was read and compared.
    case checked
    /// The device rejects the modem once its last responder record of it is removed, so its database can't be read again.
    case rejectsModemAfterUnlinking
    /// The device didn't answer, so its database wasn't compared.
    case unanswered
    /// The device's database wasn't read again because a read failed for a reason that isn't the device's, such as the
    /// connection closing, so it wasn't compared.
    case notRead
    /// A check the service names that this library has no case for, kept as the service wrote it.
    case other(String)

    init(_ name: String) {
      switch name {
      case "checked": self = .checked
      case "rejectsModemAfterUnlinking": self = .rejectsModemAfterUnlinking
      case "unanswered": self = .unanswered
      case "notRead": self = .notRead
      default: self = .other(name)
      }
    }
  }

  /// A device and what reading its database again found.
  public struct DeviceCheck: Equatable, Sendable {
    /// The device.
    public let device: InsteonAddress
    /// What the read found.
    public let check: Check

    /// Creates a device check.
    public init(device: InsteonAddress, check: Check) {
      self.device = device
      self.check = check
    }
  }

  /// Why the steps stopped for a reason other than a step's own failure.
  public enum Interruption: Equatable, Sendable {
    /// The request was canceled between steps.
    case canceled
    /// The modem or the connection failed, with a description that carries no address or credential.
    case failed(String?)
    /// A reason the service names that this library has no case for, kept as the service wrote it.
    case other(String)
  }

  /// Whether the service read what it changed into its cache.
  public enum CacheReload: Equatable, Sendable {
    /// The scenes list shows what was written.
    case reloaded
    /// The scenes list holds the old records until the scenes are refreshed.
    case failed
    /// A state the service names that this library has no case for, kept as the service wrote it. Refresh the scenes.
    case other(String)
  }

  /// The scene's ALL-Link group.
  public let scene: Int
  /// The plan's identifier.
  public let planId: String
  /// What the apply came to.
  public let result: Result
  /// Whether every step was made and both databases read back as planned.
  public let isComplete: Bool
  /// How many steps were made.
  public let written: Int
  /// How many steps were not made: failed, or not reached.
  public let notWritten: Int
  /// Each step with its outcome.
  public let steps: [Step]
  /// The records the final read found other than expected.
  public let mismatches: [Mismatch]
  /// Whether the modem's database was read again and compared.
  public let isModemChecked: Bool
  /// What reading each device's database again found.
  public let deviceChecks: [DeviceCheck]
  /// Why the steps stopped other than a step's own failure, or `nil`.
  public let interruption: Interruption?
  /// Whether the service's cache shows what was written.
  public let cacheReload: CacheReload
  /// The devices that reject the modem once their last responder record of it is gone, so the service holds no copy of their
  /// databases. Expected after such a removal.
  public let expectedUnreadable: [InsteonAddress]
  /// Whether the service saved what it learned, or `nil` for an answer this library has no case for.
  public let persistence: PersistenceOutcome?
  /// A sentence that says what to do, for an apply that isn't whole, or `nil`.
  public let message: String?

  /// Creates an outcome.
  public init(
    scene: Int, planId: String, result: Result, isComplete: Bool, written: Int, notWritten: Int, steps: [Step], mismatches: [Mismatch],
    isModemChecked: Bool, deviceChecks: [DeviceCheck], interruption: Interruption?, cacheReload: CacheReload, expectedUnreadable: [InsteonAddress],
    persistence: PersistenceOutcome?, message: String?
  ) {
    self.scene = scene
    self.planId = planId
    self.result = result
    self.isComplete = isComplete
    self.written = written
    self.notWritten = notWritten
    self.steps = steps
    self.mismatches = mismatches
    self.isModemChecked = isModemChecked
    self.deviceChecks = deviceChecks
    self.interruption = interruption
    self.cacheReload = cacheReload
    self.expectedUnreadable = expectedUnreadable
    self.persistence = persistence
    self.message = message
  }
}
