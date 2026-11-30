import InsteonClient
import InsteonCore

/// What the scene editor says in words for a person: each step of a plan, each finding and each way an error ends.
enum SceneEditorText {

  /// A device as the editor names it: its product and address, or its address alone.
  static func title(_ address: InsteonAddress, product: String?) -> String {
    product.map { "\($0) (\(address))" } ?? address.description
  }

  /// One step in plain words, from what it writes and to whom.
  static func step(
    kind: SceneMembershipPlan.StepKind, target: SceneMembershipPlan.Target, record: SceneMembershipPlan.Record, scene: Int, name: (InsteonAddress) -> String
  ) -> String {
    let device: String = switch target {
    case .modem: "the modem"
    case let .device(address): name(address)
    }
    switch kind {
    case .addDeviceRecord:
      let level = record.data.first.map { " and goes to \(percent($0))%" } ?? ""
      return "Write a record in \(device) so it answers scene \(scene)\(level)."
    case .markEndOfDatabase:
      return "Move the end marker of \(device)'s ALL-Link database down one slot, so there is room for the record."
    case .addModemRecord:
      return "Write a record in the modem so it controls \(name(record.address)) in scene \(scene)."
    case .updateDeviceRecord:
      return "Rewrite the record in \(device) for scene \(scene) in place."
    case .removeModemRecord:
      return "Delete the modem's record for \(name(record.address)) in scene \(scene)."
    case .removeDeviceRecord:
      return "Clear the record in \(device) for scene \(scene)."
    case let .other(text):
      return "Make a change this app doesn't know (\(text)) to \(device)."
    }
  }

  /// What can go wrong with a step, or `nil`.
  static func caution(_ risks: [SceneMembershipPlan.Risk]) -> String? {
    let words = risks.compactMap { risk -> String? in
      switch risk {
      case .rejectsModemOnceUnlinked: "The device stops answering the modem after this, so the change can't be read back."
      case .movesEndOfDatabase: "This moves the end of the device's ALL-Link database."
      case .other: nil
      }
    }
    return words.isEmpty ? nil : words.joined(separator: " ")
  }

  /// A finding in words. `device` is how the editor names the device it is about, or the modem when there is none.
  static func finding(_ code: SceneMembershipPlan.Finding.Code, device: String?) -> String {
    let who = device ?? "The modem"
    let whose = device.map { "\($0)'s" } ?? "the modem's"
    switch code {
    case .unverifiedLinkData:
      return "The device catalog says nothing about one of the record's bytes for \(who), so 0x00 is written for it. What the device keeps there is unverified."
    case .alreadyMember: return "\(who) is already a member with this record, so nothing is written for it."
    case .notAMember: return "\(who) isn't a member of this scene, so nothing is removed."
    case .halfLinkCompleted: return "Only half of \(whose) link was in place. The missing half is added."
    case .databaseNotCached: return "The service hasn't read \(whose) ALL-Link database. Refresh the scenes, then plan again."
    case .notIdentified: return "\(who) hasn't said what it is, so the catalog can't say what its record holds."
    case .unknownGroup: return "\(who) doesn't have the group asked for."
    case .duplicateEntry: return "\(who) is named twice for the same group."
    case .addedAndRemoved: return "\(who) is both added and removed."
    case .notInCatalog: return "The device catalog doesn't describe \(who)."
    case .unsupportedEngine: return "\(who) can't take remote writes to its ALL-Link database."
    case .rejectsModem: return "\(who) rejects the modem, so it rejects database writes too."
    case .damagedRecords: return "\(whose) ALL-Link database has damaged records."
    case .noEndOfDatabase: return "\(whose) ALL-Link database has no end marker."
    case .databaseFull: return "\(whose) ALL-Link database has no room for the record."
    case .unexpectedDatabaseLayout: return "\(whose) ALL-Link database isn't laid out as a change needs, so nothing is written over it."
    case .groupCannotRespond: return "The group \(who) would answer with doesn't answer a controller's commands."
    case .undescribedLinkData: return "The device catalog doesn't say what \(whose) record holds."
    case .unknownLinkDataByte: return "The device catalog names a byte of \(whose) record without a value to write."
    case .valueNotTaken: return "\(whose) record doesn't take that value."
    case .valueOutOfRange: return "That value is outside what \(whose) record takes."
    case .notYetSupported: return "Changing a record in place isn't supported. Remove the member, then add it again."
    case let .other(name): return "The service gave a reason this app doesn't know (\(name)) for \(device ?? "the modem")."
    }
  }

  /// A step's outcome as a line in the result.
  static func line(_ outcome: SceneMembershipOutcome.StepOutcome, _ text: String) -> String {
    switch outcome {
    case .written, .writtenOnRetry: "Written: \(text)"
    case .unverifiable: "Written, but it can't be read back: \(text)"
    case .notWritten: "Not written, it read back differently: \(text)"
    case .rejected: "Rejected: \(text)"
    case .unanswered: "No answer, so it isn't known whether it was written: \(text)"
    case .notReached: "Not written: \(text)"
    case let .other(name): "\(name): \(text)"
    }
  }

  /// A level byte as a percentage of full.
  static func percent(_ byte: UInt8) -> Int { Int((Double(byte) * 100 / 255).rounded()) }
}

/// The client's plan. InsteonCore, imported for the address type, has a plan of its own with this name. The app means the client's.
public typealias SceneMembershipPlan = InsteonClient.SceneMembershipPlan
