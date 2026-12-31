import Foundation

/// What the service can say about itself without asking hardware anything.
public struct ServiceHealth: Equatable, Sendable {
  /// How ready the service is to control devices.
  public enum Readiness: Equatable, Sendable {
    /// No connection has succeeded since the service started. Cached devices are served.
    case starting
    /// The modem is connected.
    case ready
    /// The modem was connected earlier in this run and isn't connected. Cached devices are
    /// served and the service keeps reconnecting.
    case degraded
  }

  /// How ready the service is.
  public let readiness: Readiness
  /// Whether the modem is connected, and if not, why.
  public let modem: ModemConnectionState
  /// When the modem last answered the service or sent it something, or `nil` if it never has
  /// since the service started.
  public let lastHardwareExchange: Date?
  /// When the modem's connection last answered a poll, or `nil` if it never has since the
  /// service started or the connection doesn't poll, as a serial modem's doesn't. A quiet house
  /// moves `lastHardwareExchange` rarely; a connection that is up keeps this one recent.
  public let lastPoll: Date?
  /// When a device last answered a command, a settings read or write or a scene run, or was heard from, or `nil` if
  /// none has since the service started. The modem's own answers and a Hub Pro's records don't count.
  public let lastDeviceAnswer: Date?
  /// How many devices are counted as silent: the last command or setting write to them timed out, or the last settings
  /// read got no value, one the device refused included, and they haven't answered or been heard from since. A device that has left the network isn't counted. The count starts
  /// over with the service.
  public let unansweredDevices: Int
  /// When the cached device information was last confirmed against the modem's ALL-Link
  /// database. Until the first connection it is when the saved snapshot was written, or `nil`
  /// if there is none.
  public let deviceInformationUpdated: Date?
  /// The outcome of the latest snapshot save.
  public let persistence: PersistenceOutcome
  /// When this report was made.
  public let checkedAt: Date
  /// What else is worth knowing, such as a time zone the host doesn't have. It doesn't change readiness.
  public let notes: [ServiceHealthNote]
  /// Every tuning value in use, with where it came from. Empty for a report made without a service.
  public let tuning: [TuningEntry]

  /// Creates a report.
  public init(readiness: Readiness, modem: ModemConnectionState, lastHardwareExchange: Date?, lastPoll: Date? = nil, lastDeviceAnswer: Date? = nil, unansweredDevices: Int = 0, deviceInformationUpdated: Date?, persistence: PersistenceOutcome, checkedAt: Date, notes: [ServiceHealthNote] = [], tuning: [TuningEntry] = []) {
    self.tuning = tuning
    self.readiness = readiness
    self.modem = modem
    self.lastHardwareExchange = lastHardwareExchange
    self.lastPoll = lastPoll
    self.lastDeviceAnswer = lastDeviceAnswer
    self.unansweredDevices = unansweredDevices
    self.deviceInformationUpdated = deviceInformationUpdated
    self.persistence = persistence
    self.checkedAt = checkedAt
    self.notes = notes
  }
}
