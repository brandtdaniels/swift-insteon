import Foundation
import InsteonCore
import InsteonService
import Logging

/// Keeps what the notification rules remember in a JSON file readable only by the current user, beside the
/// rules file. It holds rule identifiers, device addresses and times, and no credential.
///
/// Unlike the files a person's settings live in, this one is rebuilt as the server runs, so one that can't be
/// used doesn't stop the server: it is moved aside, kept, and the memory starts over.
struct FileNotificationStatePersistence: NotificationStatePersisting {
  let url: URL
  let logger: Logger

  /// The state file for a server's state file: the same directory and name, ending in `-notification-state.json`.
  static func url(besideState statePath: String) -> URL {
    let state = URL(fileURLWithPath: statePath)
    return state.deletingLastPathComponent().appendingPathComponent(state.deletingPathExtension().lastPathComponent + "-notification-state.json")
  }

  private var file: PrivateJSONFile<NotificationStateDocument> { PrivateJSONFile(url: url, accepts: { $0.version == 1 }) }

  func load() async throws -> NotificationState? {
    do {
      return try file.load().map { try $0.state() }
    } catch {
      setAside()
      return nil
    }
  }

  func save(_ state: NotificationState) throws {
    let document = NotificationStateDocument(state)
    // A file damaged while the server runs is set aside too, or nothing more would be kept.
    if (try? file.load()) == nil, FileManager.default.fileExists(atPath: url.path) { setAside() }
    do { try file.save(document) }
    catch {
      logger.warning("The alert memory couldn't be saved to \(url.path), so a restart may repeat a notice or miss a silent sensor.")
      throw error
    }
  }

  /// Renames the unusable file to a name no earlier one has.
  private func setAside() {
    let kept = url.path + ".unreadable-" + UUID().uuidString.lowercased()
    do {
      try FileManager.default.moveItem(atPath: url.path, toPath: kept)
      logger.warning("The alert memory file \(url.path) couldn't be read, so it was moved to \(kept). Alerts start with no memory: one already sent may be sent again, and each sensor's silence is counted from now.")
    } catch {
      logger.warning("The alert memory file \(url.path) couldn't be read or moved aside. Alerts start with no memory and nothing is saved until it is moved.")
    }
  }
}

/// The state file's format.
struct NotificationStateDocument: Codable, Sendable {
  struct Rule: Codable, Sendable {
    var lastFired: Date?
    var silenceNotified: Bool
    var lastOutageFiring: Date?
    var firedInOutage: Bool
    var lastNotified: Date?
    var reminders: Int
    var acknowledged: Bool
  }

  struct UnknownAddress: Error {}

  var version = 1
  var savedAt: Date
  var listenedUntil: Date
  var outageStart: Date?
  /// Absent from a file an earlier server wrote.
  var outageBegan: Date?
  var rules: [String: Rule]
  var lastHeard: [String: Date]

  init(_ state: NotificationState) {
    savedAt = state.savedAt
    listenedUntil = state.listenedUntil
    outageStart = state.outageStart
    outageBegan = state.outageBegan
    rules = state.rules.mapValues { Rule(lastFired: $0.lastFired, silenceNotified: $0.silenceNotified, lastOutageFiring: $0.lastOutageFiring, firedInOutage: $0.firedInOutage, lastNotified: $0.lastNotified, reminders: $0.reminders, acknowledged: $0.acknowledged) }
    lastHeard = Dictionary(uniqueKeysWithValues: state.lastHeard.map { ($0.key.description, $0.value) })
  }

  func state() throws -> NotificationState {
    var heard: [InsteonAddress: Date] = [:]
    for (text, date) in lastHeard {
      guard let address = InsteonAddress(text) else { throw UnknownAddress() }
      heard[address] = date
    }
    return NotificationState(
      savedAt: savedAt,
      listenedUntil: listenedUntil,
      outageStart: outageStart,
      outageBegan: outageBegan,
      rules: rules.mapValues { NotificationState.Rule(lastFired: $0.lastFired, silenceNotified: $0.silenceNotified, lastOutageFiring: $0.lastOutageFiring, firedInOutage: $0.firedInOutage, lastNotified: $0.lastNotified, reminders: $0.reminders, acknowledged: $0.acknowledged) },
      lastHeard: heard
    )
  }
}
