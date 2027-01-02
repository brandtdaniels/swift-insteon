import InsteonCore
import InsteonService

/// The fixed strings the JSON API and the event stream use, as enumerations, so the wire format and
/// its description are made from the same list.

/// What a command receipt says happened.
enum ReceiptOutcome: String, CaseIterable, Sendable {
  case acknowledged, read
}

/// How the snapshot was saved, independent of the device result.
enum PersistenceName: String, CaseIterable, Sendable {
  case notConfigured, notAttempted, saved, failed

  init(_ outcome: PersistenceOutcome) {
    switch outcome {
    case .notConfigured: self = .notConfigured
    case .notAttempted: self = .notAttempted
    case .saved: self = .saved
    case .failed: self = .failed
    }
  }
}

/// How a status reading is expressed.
enum ReadingKind: String, CaseIterable, Sendable {
  case percent, onOff, named, raw
}

/// The service's readiness.
enum HealthStatusName: String, CaseIterable, Sendable {
  case starting, ready, degraded
}

/// The kinds of frame on the event stream.
enum EventKind: String, CaseIterable, Sendable {
  case commandCompleted, identified, setButtonPressed, groupCommand, heartbeat, statusChanged
  /// A person changed a device's name or room.
  case labelChanged
  case modemUnavailable, reconnected
  /// A notification rule fired.
  case notification
  /// A schedule or a timer ran, or a run was missed.
  case schedule
  /// A scene ran.
  case scene
  /// A scene's members were changed by applying a plan, in whole or in part.
  case sceneMembership
  /// A device's links were changed by applying a plan, in whole or in part.
  case linkChanged
  /// One of a device's settings was written.
  case settingChanged
  /// The client missed events the server can't replay.
  case gap
}

/// What a health note is about.
enum HealthNoteCode: String, CaseIterable, Sendable {
  case timeZoneUnavailable, hubClockDrift
}

/// What a run of a schedule or a timer came to.
enum ScheduleOutcomeName: String, CaseIterable, Sendable {
  case acknowledged, missed, unavailable, refused, unknown
}

/// Whether a schedule or a timer ran.
enum ScheduleSourceName: String, CaseIterable, Sendable {
  case schedule, timer
}

/// What started a scene run.
enum SceneSourceName: String, CaseIterable, Sendable {
  case api
}

/// Marks a change of links the service made to restore what a device had lost.
enum LinkSourceName: String, CaseIterable, Sendable {
  case repair
}

/// The kinds of control a device's setting takes.
enum SettingKindName: String, CaseIterable, Sendable {
  case toggle, choice, buttons, number, byte, reading
}

/// What a write to a device's setting came to.
enum DeviceSettingOutcomeName: String, CaseIterable, Sendable {
  case applied, appliedUnverified, notChanged

  init(_ outcome: DeviceSettingReceipt.Outcome) {
    switch outcome {
    case .applied: self = .applied
    case .appliedUnverified: self = .appliedUnverified
    case .notChanged: self = .notChanged
    }
  }
}

/// How a schedule's time of day is written.
enum ScheduleTimeKind: String, CaseIterable, Sendable {
  case clock, sunrise, sunset
}

/// What a scheduled action does.
enum ScheduleActionName: String, CaseIterable, Sendable {
  case on, off
}

/// The days of the week, as a schedule writes them.
enum WeekdayName: String, CaseIterable, Sendable {
  case sunday, monday, tuesday, wednesday, thursday, friday, saturday
}

/// What makes a notification rule fire.
enum NotificationTriggerKind: String, CaseIterable, Sendable {
  case event, groupCommand, silence, modemUnavailable
}

extension ModemUnavailability {
  /// Every cause's wire name. Adding a case to ``ModemUnavailability`` fails to compile here until it is listed.
  static var allWireNames: [String] {
    let samples: [ModemUnavailability] = [.connecting, .hubUnreachable, .credentialsRejected, .hubErrorStatus(0), .modemUnreachable, .connectionLost]
    for sample in samples {
      switch sample {
      case .connecting, .hubUnreachable, .credentialsRejected, .hubErrorStatus, .modemUnreachable, .connectionLost: break
      }
    }
    return samples.map(\.wireName)
  }
}
