import InsteonClient
import InsteonCore

/// What the link screen says in words for a person: each step, scene and finding of a link plan.
enum DeviceLinkText {

  /// One step in plain words, from what it writes and to whom.
  static func step(_ step: DeviceLinkPlan.Step, device: InsteonAddress) -> String {
    let record = step.record
    let database = step.target == .modem ? "the modem" : device.description
    // A removal can delete both roles of one group, so the role tells the two writes apart.
    let role = record.role == .controller ? "as controller" : "as responder"
    let group = "for group \(record.group) \(role)"
    return switch step.kind {
    case .addDeviceRecord: "Write a record in \(database) linking it with the modem \(group)."
    case .markEndOfDatabase: "Move the end marker of \(database)'s ALL-Link database down one slot, so there is room for a record."
    case .addModemRecord: "Write a record in the modem for \(record.address) \(group)."
    case .removeDeviceRecord: "Clear the record of the modem in \(database) \(group)."
    case .removeOrphanRecord: "Clear the record in \(database) that names \(record.address) \(group)."
    case .removeModemRecord: "Delete the modem's record for \(record.address) \(group)."
    case let .other(name): "Make a change this app doesn't know (\(name)) to \(database)."
    }
  }

  /// What can go wrong with a step, or `nil`.
  static func caution(_ risks: [DeviceLinkPlan.Risk]) -> String? {
    let words = risks.compactMap { risk -> String? in
      switch risk {
      case .movesEndOfDatabase: "This moves the end of the device's ALL-Link database."
      case .removesLink: "This removes a link."
      case .rejectsModemOnceUnlinked: "The device stops answering the modem after this, so the change can't be read back."
      case let .other(name): "The service flags a risk this app doesn't know (\(name))."
      }
    }
    return words.isEmpty ? nil : words.joined(separator: " ")
  }

  /// A scene the device is in, and whether the plan takes it out.
  static func scene(_ scene: DeviceLinkPlan.Scene) -> String {
    let role = switch scene.role {
    case .member: "a member"
    case .source: "the source"
    case let .other(name): name
    }
    let controller = switch scene.controlledBy {
    case .modem: "the modem"
    case .device: "the device"
    case let .other(name): name
    }
    let fate = scene.isRemoved ? " It is taken out." : ""
    return "Scene \(scene.number): the device is \(role), controlled by \(controller).\(fate)"
  }

  /// How to get a device the service has never heard into it: no call of the service's can.
  static let unknownDevice =
    "If the service has never heard this device, it can't be added from here yet. Link it once with its SET button or the insteon command, then add it."

  /// A finding in words. The service's own detail says what the code alone can't.
  static func finding(_ finding: DeviceLinkPlan.Finding) -> String {
    if let detail = finding.detail, !detail.isEmpty { return detail }
    return switch finding.code {
    case .alreadyLinked: "The device is already linked, so nothing is written."
    case .partlyLinked: "Only part of the link is in place. The rest is added."
    case .notLinked: "The device isn't linked to the modem, so nothing is removed."
    case .removesEveryLink: "Every link between the device and the modem is removed."
    case .orphansLeftInPlace: "Records that name a device the modem doesn't know are left in place."
    case .notIdentified: "The device hasn't said what it is, so the catalog can't say what its records hold."
    case .notInCatalog: "The device catalog doesn't describe the device."
    case .noCatalogLinks: "The device catalog gives no links for this device."
    case .undescribedLinkData: "The device catalog doesn't say what the device's record holds."
    case .unknownLinkDataByte: "The device catalog names a byte of the record without a value to write."
    case .unsupportedEngine: "The device can't take remote writes to its ALL-Link database."
    case .rejectsModem: "The device rejects the modem, so it rejects database writes too."
    case .damagedRecords: "An ALL-Link database has damaged records."
    case .noEndOfDatabase: "An ALL-Link database has no end marker."
    case .databaseFull: "An ALL-Link database has no room for the record."
    case .databaseNotCached: "The service hasn't read an ALL-Link database it needs. Refresh, then plan again."
    case .unexpectedDatabaseLayout: "An ALL-Link database isn't laid out as a change needs, so nothing is written over it."
    case .wouldOverwriteRecord: "Writing would overwrite a record, so nothing is written."
    case .changedSincePlanned: "A database changed since the plan was made. Plan again."
    case .deviceInScenes: "The device is in scenes, so removing it takes it out of them. Nothing is planned until you agree."
    case .sceneRemovalRefused: "The service can't take the device out of a scene."
    case .removesFromScenes: "The device is also taken out of its scenes."
    case .scenesMayBeIncomplete: "Not every database was read, so the device may be in scenes not listed."
    case .scenesMayIncludeHubLink: "One of the scenes listed may be the device's own link."
    case .scenesLeftInPlace: "Scenes the device controls are left in place."
    case let .other(name): "The service gave a reason this app doesn't know (\(name))."
    }
  }
}
