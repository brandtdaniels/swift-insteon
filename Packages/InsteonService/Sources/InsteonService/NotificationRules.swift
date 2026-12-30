import Foundation
import InsteonProtocol

/// A rule the service evaluates against what devices report, such as "tell me when the basement
/// sensor reports wet".
///
/// The service keeps its rules, applies an edit to the next device report, and publishes a
/// ``ServiceEvent/notification(_:)`` each time a rule fires. How a notification reaches a person is
/// not the service's business: a separate process follows the event stream and delivers it.
public struct ServiceNotificationRule: Hashable, Sendable {
  /// The most rules the service keeps.
  public static let maximumCount = 64
  /// The longest cooldown a rule has: one week.
  public static let longestCooldownSeconds = 604_800
  /// The shortest outage a ``Trigger/modemUnavailable(forSeconds:)`` rule can wait for: the service checks every five minutes.
  public static let shortestOutageSeconds = 300
  /// The longest outage a ``Trigger/modemUnavailable(forSeconds:)`` rule can wait for: one day.
  public static let longestOutageSeconds = 86_400
  /// The shortest time between reminders of a ``Trigger/modemUnavailable(forSeconds:)`` rule: the service checks every five minutes.
  public static let shortestRepeatSeconds = 300
  /// The longest time between reminders: one day.
  public static let longestRepeatSeconds = 86_400
  /// The longest a rule's identifier or name is, in characters.
  public static let longestTextLength = 64

  /// What makes a rule fire.
  public enum Trigger: Hashable, Sendable {
    /// A device reports an event its product's profile names, such as `wet`.
    case event(String, device: InsteonAddress)
    /// A device sends a command to one of its groups, for a product whose profile names no event for it.
    /// A group is 1 through 255. A heartbeat is not a group command here.
    case groupCommand(command1: UInt8, group: Int, device: InsteonAddress)
    /// A device whose product sends a heartbeat is not heard from for three heartbeat intervals, such as a
    /// sensor whose battery has died. The catalog gives the interval, and a device it gives none for can't be
    /// watched. It fires once per silence, and again only after the device is heard from and
    /// goes silent anew. Time the modem was away is not counted against a device, so a Hub outage does not make
    /// every sensor look silent.
    case silence(device: InsteonAddress)
    /// The modem has been unavailable, such as a Hub that lost power, for at least this many seconds, from
    /// ``ServiceNotificationRule/shortestOutageSeconds`` to ``ServiceNotificationRule/longestOutageSeconds``. It fires
    /// once per outage, and the service checks every five minutes, so it can come up to five minutes late. A
    /// reconnect that takes less is no notice. The outage counts from when the service started if the modem never
    /// answered. The notification names no device.
    case modemUnavailable(forSeconds: Int)

    /// The device the trigger is about, or `nil` for a trigger that is about the modem.
    public var device: InsteonAddress? {
      switch self {
      case let .event(_, device), let .groupCommand(_, _, device), let .silence(device): device
      case .modemUnavailable: nil
      }
    }
  }

  /// The rule's identifier: letters, digits, `-`, `_` and `.`, at most 64 characters. A client chooses it.
  public var id: String
  /// What people call the rule, such as `Basement leak`. 1 through 64 characters, without control characters.
  public var name: String
  /// What makes the rule fire.
  public var trigger: Trigger
  /// Seconds after firing during which the rule stays quiet, so a busy sensor doesn't notify on every pass.
  /// 0 lets it fire every time.
  public var cooldownSeconds: Int
  /// Whether the rule fires at all.
  public var isEnabled: Bool
  /// Whether a notification names the event that fired it. Off, a notification carries only the rule, the
  /// device and the time.
  public var includesDetail: Bool
  /// For a ``Trigger/modemUnavailable(forSeconds:)`` rule, how often it reminds while the outage lasts and no one has
  /// acknowledged it, from ``shortestRepeatSeconds`` through ``longestRepeatSeconds``. 0, the default, notifies once
  /// per outage. Any other trigger takes only 0.
  public var repeatSeconds: Int

  /// Creates a rule. The service validates it when it is stored.
  public init(id: String, name: String, trigger: Trigger, cooldownSeconds: Int = 0, isEnabled: Bool = true, includesDetail: Bool = false, repeatSeconds: Int = 0) {
    self.id = id
    self.name = name
    self.trigger = trigger
    self.cooldownSeconds = cooldownSeconds
    self.isEnabled = isEnabled
    self.includesDetail = includesDetail
    self.repeatSeconds = repeatSeconds
  }
}

/// A rule that fired: what a notifier needs to deliver it, and nothing more.
///
/// A notification carries the rule, the device and the time. The event that fired the rule is named only
/// when the rule asks for it with ``ServiceNotificationRule/includesDetail``.
public struct ServiceNotification: Equatable, Sendable {
  /// The rule's identifier.
  public let ruleID: String
  /// The rule's name.
  public let ruleName: String
  /// The device that set the rule off, or `nil` when the rule is about the modem.
  public let device: InsteonAddress?
  /// When the rule fired.
  public let firedAt: Date
  /// The event's name, such as `wet`, when the rule includes detail and its trigger names an event.
  public let eventName: String?
  /// 0 for the first notification of an occurrence; 1, 2 and so on for each reminder of a rule that repeats
  /// until acknowledged.
  public let reminder: Int

  /// Creates a notification.
  public init(ruleID: String, ruleName: String, device: InsteonAddress?, firedAt: Date, eventName: String?, reminder: Int = 0) {
    self.ruleID = ruleID
    self.ruleName = ruleName
    self.device = device
    self.firedAt = firedAt
    self.eventName = eventName
    self.reminder = reminder
  }
}

/// Why a change to the rules was refused.
public enum NotificationRuleError: Error, Equatable, Sendable {
  /// The rule breaks a limit: its identifier, name, cooldown or trigger isn't one the service accepts.
  case invalidRule
  /// The catalog doesn't say how often a silence rule's device sends a heartbeat, so its silence can't be watched.
  case silenceNotWatchable
  /// The rule's device isn't one the service knows.
  case unknownDevice
  /// No rule has that identifier.
  case unknownRule
  /// The service already keeps ``ServiceNotificationRule/maximumCount`` rules.
  case limitReached
  /// The rules couldn't be read or saved, so nothing changed.
  case notSaved
}

/// Where the rules live between runs.
public protocol NotificationRulePersisting: Sendable {
  /// The stored rules, or `nil` when none have been stored.
  func load() async throws -> [ServiceNotificationRule]?
  /// Replaces the stored rules.
  func save(_ rules: [ServiceNotificationRule]) async throws
}

/// The role of a service that keeps notification rules.
public protocol NotificationRuleManaging: Sendable {
  /// The rules, in the order they were added.
  func notificationRules() async throws -> [ServiceNotificationRule]
  /// The identifiers of the stored silence rules that can't fire, because the catalog doesn't say how often their
  /// device sends a heartbeat. Such a rule is kept until it is removed, and watched once an interval is known.
  func unwatchedNotificationRules() async throws -> Set<String>
  /// Adds a rule, or replaces the rule with its identifier. A replacement with the same trigger keeps the
  /// rule's cooldown running. The change applies to the next device report.
  func putNotificationRule(_ rule: ServiceNotificationRule) async throws
  /// Removes a rule. It stops firing at once.
  func removeNotificationRule(id: String) async throws
  /// Acknowledges a rule that repeats until acknowledged, which stops its reminders until the next occurrence.
  /// - Parameters:
  ///   - id: The rule's identifier.
  ///   - noticedAt: When the notice being answered fired, if the caller knows. A notice from before the
  ///     occurrence under way acknowledges nothing.
  /// - Returns: Whether the rule had notified of an occurrence that is still going on, which this acknowledges.
  ///   `false` when there is nothing to acknowledge, which changes nothing: a later occurrence still notifies.
  /// - Throws: ``NotificationRuleError/unknownRule`` when no rule has the identifier.
  func acknowledgeNotificationRule(id: String, noticedAt: Date?) async throws -> Bool
}
