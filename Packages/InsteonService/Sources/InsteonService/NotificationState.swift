import Foundation
import InsteonProtocol

/// What the service's notification rules remember, so that a restart doesn't repeat a notice or forget a
/// silence: the outage under way and who was told of it, each rule's cooldown, and when each device a silence
/// rule watches was last heard from. Times are on the wall clock. It holds no credential.
public struct NotificationState: Equatable, Sendable {
  /// What one rule remembers.
  public struct Rule: Equatable, Sendable {
    /// When a rule about a device last fired.
    public var lastFired: Date?
    /// Whether a silence rule has fired for its device's current silence.
    public var silenceNotified: Bool
    /// When an outage rule last fired, in this outage or an earlier one.
    public var lastOutageFiring: Date?
    /// Whether an outage rule has had its say in the outage under way.
    public var firedInOutage: Bool
    /// When an outage rule last notified of the outage under way, or `nil` if it hasn't.
    public var lastNotified: Date?
    /// How many reminders of the outage under way the rule has sent.
    public var reminders: Int
    /// Whether someone acknowledged the outage under way.
    public var acknowledged: Bool

    public init(lastFired: Date? = nil, silenceNotified: Bool = false, lastOutageFiring: Date? = nil, firedInOutage: Bool = false, lastNotified: Date? = nil, reminders: Int = 0, acknowledged: Bool = false) {
      self.lastFired = lastFired
      self.silenceNotified = silenceNotified
      self.lastOutageFiring = lastOutageFiring
      self.firedInOutage = firedInOutage
      self.lastNotified = lastNotified
      self.reminders = reminders
      self.acknowledged = acknowledged
    }
  }

  /// When this was taken. An outage's length counts up to here, not the time the service was stopped.
  public var savedAt: Date
  /// The time up to which the service could hear devices when this was taken. The time after it, until the
  /// state is read again, is not counted against a device.
  public var listenedUntil: Date
  /// When the outage under way began, or `nil` while the modem was connected.
  public var outageStart: Date?
  /// When the outage under way was first noted. Unlike `outageStart`, a restart doesn't move it.
  public var outageBegan: Date?
  /// What each rule remembers, by its identifier.
  public var rules: [String: Rule]
  /// When each device a silence rule watches was last heard from.
  public var lastHeard: [InsteonAddress: Date]

  public init(savedAt: Date, listenedUntil: Date, outageStart: Date? = nil, outageBegan: Date? = nil, rules: [String: Rule] = [:], lastHeard: [InsteonAddress: Date] = [:]) {
    self.savedAt = savedAt
    self.listenedUntil = listenedUntil
    self.outageStart = outageStart
    self.outageBegan = outageBegan
    self.rules = rules
    self.lastHeard = lastHeard
  }
}

/// Where the notification rules' memory lives between runs.
public protocol NotificationStatePersisting: Sendable {
  /// The stored state, or `nil` when there is none that can be used. It says so itself when it sets an
  /// unusable one aside.
  func load() async throws -> NotificationState?
  /// Replaces the stored state. It is small, and written where the service makes it.
  func save(_ state: NotificationState) throws
}
