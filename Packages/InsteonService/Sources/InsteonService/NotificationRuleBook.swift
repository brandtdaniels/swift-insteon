import Foundation
import InsteonDeviceCatalog
import InsteonNotifications
import InsteonProtocol

/// A moment on the service's wall clock, which is what the rule set measures cooldowns against.
struct ServiceInstant: InstantProtocol, Sendable {
  var date: Date

  func advanced(by duration: Duration) -> ServiceInstant {
    ServiceInstant(date: date.addingTimeInterval(Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18))
  }

  func duration(to other: ServiceInstant) -> Duration {
    .seconds(other.date.timeIntervalSince(date))
  }

  static func < (left: ServiceInstant, right: ServiceInstant) -> Bool { left.date < right.date }
}

/// The service's rules and the state of their cooldowns.
struct NotificationRuleBook: Sendable {
  private(set) var rules: [ServiceNotificationRule]
  private var set: NotificationRuleSet<ServiceInstant>
  /// What each device a silence rule names is watched with, each with its own allowance.
  private var heartbeats: [InsteonAddress: HeartbeatMonitor<ServiceInstant>] = [:]

  /// When the modem became unavailable, or `nil` while it is connected.
  private var outageStart: Date?
  /// Since when nothing could be heard. It differs from `outageStart` after a restart during an outage, whose
  /// time before the restart has already been given back to the watched devices.
  private var deafSince: Date?
  /// When the outage under way was first noted, by this run or an earlier one. A restart moves `outageStart` on by
  /// the time the server was stopped, and this stays, so an earlier notice of the same outage is still of it.
  private var outageBegan: Date?
  /// The outage rules that have fired in this outage, and when each rule last fired.
  private var firedInOutage: Set<String> = []
  private var lastOutageFiring: [String: Date] = [:]
  /// For each outage rule that notified in this outage, when it last notified and how many reminders it has sent.
  private var notifiedInOutage: [String: (last: Date, reminders: Int)] = [:]
  /// The outage rules someone acknowledged in this outage, which send no more reminders.
  private var acknowledgedInOutage: Set<String> = []

  /// The allowance of a device with no known interval: it is kept track of, and is never silent.
  private static let unknownAllowance: Duration = .seconds(100 * 365 * 86_400)
  /// How much earlier than its interval a reminder may go out, since the five-minute checks and the wall clock drift apart.
  static let reminderSlackSeconds: TimeInterval = 30
  /// How many heartbeat intervals a device may go unheard before it is silent, so one lost heartbeat is forgiven.
  static let allowedIntervals = 3

  init(rules: [ServiceNotificationRule] = []) {
    self.rules = []
    set = NotificationRuleSet()
    for rule in rules { put(rule) }
  }

  func contains(_ id: String) -> Bool { rules.contains { $0.id == id } }

  /// Adds a rule or replaces the rule with its identifier. The rule set keeps a replaced rule's cooldown when
  /// its trigger is the same.
  mutating func put(_ rule: ServiceNotificationRule) {
    if let index = rules.firstIndex(where: { $0.id == rule.id }) {
      // A changed outage time starts the rule's say in this outage over.
      if rules[index].trigger != rule.trigger { forgetOutage(rule.id) }
      rules[index] = rule
    } else {
      rules.append(rule)
    }
    if let converted = Self.rule(rule) { set.add(converted) } else { set.remove(NotificationRuleID(rawValue: rule.id)) }
  }

  mutating func remove(_ id: String) {
    rules.removeAll { $0.id == id }
    forgetOutage(id)
    lastOutageFiring[id] = nil
    set.remove(NotificationRuleID(rawValue: id))
  }

  /// The notifications a device event sets off at `date`.
  mutating func notifications(for event: DeviceEvent, at date: Date) -> [ServiceNotification] {
    notifications(set.notifications(for: event, at: ServiceInstant(date: date)), at: date)
  }

  /// Notes that a device was heard from, which starts its silence allowance over.
  mutating func heard(from device: InsteonAddress, at date: Date) {
    heartbeats[device]?.heard(from: device, at: ServiceInstant(date: date))
  }

  /// Watches the devices the silence rules name and stops watching the rest. A device may go unheard for three of
  /// its product's heartbeat intervals, from `intervals`. One with no interval there is never silent, and still has
  /// the time it was last heard from kept, which carries over when its interval changes or becomes known.
  mutating func syncSilenceWatches(at date: Date, intervals: [InsteonAddress: Duration]) {
    var named: Set<InsteonAddress> = []
    for rule in rules { if case let .silence(device) = rule.trigger { named.insert(device) } }
    for device in heartbeats.keys where !named.contains(device) { heartbeats[device] = nil }
    for device in named {
      let allowance = intervals[device].map { $0 * Self.allowedIntervals } ?? Self.unknownAllowance
      let since = heartbeats[device]?.lastHeard(from: device) ?? ServiceInstant(date: date)
      if heartbeats[device]?.allowance == allowance { continue }
      var monitor = HeartbeatMonitor<ServiceInstant>(allowance: allowance)
      monitor.watch(device, since: since)
      heartbeats[device] = monitor
    }
  }

  /// Watches each device that had no interval and has one in `intervals`, and changes no other watch.
  mutating func startWatching(_ intervals: [InsteonAddress: Duration]) {
    for (device, interval) in intervals {
      guard let monitor = heartbeats[device], monitor.allowance == Self.unknownAllowance, let since = monitor.lastHeard(from: device) else { continue }
      var watched = HeartbeatMonitor<ServiceInstant>(allowance: interval * Self.allowedIntervals)
      watched.watch(device, since: since)
      heartbeats[device] = watched
    }
  }

  /// The silence rules that can't fire, because their device has no known interval.
  var unwatched: Set<String> {
    Set(rules.compactMap { rule in
      guard case let .silence(device) = rule.trigger else { return nil }
      return heartbeats[device].map { $0.allowance == Self.unknownAllowance } ?? true ? rule.id : nil
    })
  }

  /// The notifications the devices that have gone silent set off at `date`.
  mutating func notificationsForSilence(at date: Date) -> [ServiceNotification] {
    let instant = ServiceInstant(date: date)
    // A device that isn't watched isn't in the silent list, which says nothing about whether it was heard from, so
    // a rule already notified of its silence stays notified.
    let unwatched = unwatched
    let held = rules.map { NotificationRuleID(rawValue: $0.id) }.filter { unwatched.contains($0.rawValue) && set.hasNotifiedSilence($0) }
    let fired = set.notifications(forSilent: heartbeats.flatMap { $0.value.silentDevices(at: instant) }, at: instant)
    for id in held { set.restore(id, lastFired: set.lastFired(id), silenceNotified: true) }
    return notifications(fired, at: date)
  }

  private func notifications(_ fired: [DeviceNotification<ServiceInstant>], at date: Date) -> [ServiceNotification] {
    fired.compactMap { fired in
      guard let rule = rules.first(where: { $0.id == fired.rule.id.rawValue }) else { return nil }
      var eventName: String?
      if rule.includesDetail, case let .event(name, _) = rule.trigger { eventName = name }
      return ServiceNotification(ruleID: rule.id, ruleName: rule.name, device: fired.device, firedAt: date, eventName: eventName)
    }
  }

  /// Notes that the modem is unavailable. The first note of an outage starts it.
  mutating func noteModemUnavailable(at date: Date) {
    if outageStart == nil { outageStart = date }
    if deafSince == nil { deafSince = date }
    if outageBegan == nil { outageBegan = date }
  }

  /// Notes that the modem is connected, which ends the outage. Nothing could be heard while it was away, so each
  /// watched device is given back the time it was away while watched: its silence is counted over the time the
  /// service could listen.
  mutating func noteModemConnected(at date: Date) {
    if let start = deafSince {
      for (device, monitor) in heartbeats {
        guard let last = monitor.lastHeard(from: device) else { continue }
        let away = date.timeIntervalSince(max(start, last.date))
        if away > 0 { heartbeats[device]?.watch(device, since: last.advanced(by: .seconds(away))) }
      }
    }
    outageStart = nil
    deafSince = nil
    outageBegan = nil
    firedInOutage = []
    notifiedInOutage = [:]
    acknowledgedInOutage = []
  }

  /// What to keep for the next run, as of `date`.
  func state(at date: Date) -> NotificationState {
    var kept: [String: NotificationState.Rule] = [:]
    for rule in rules {
      let id = NotificationRuleID(rawValue: rule.id)
      let notified = notifiedInOutage[rule.id]
      let memory = NotificationState.Rule(
        lastFired: set.lastFired(id)?.date,
        silenceNotified: set.hasNotifiedSilence(id),
        lastOutageFiring: lastOutageFiring[rule.id],
        firedInOutage: firedInOutage.contains(rule.id),
        lastNotified: notified?.last,
        reminders: notified?.reminders ?? 0,
        acknowledged: acknowledgedInOutage.contains(rule.id)
      )
      if memory != NotificationState.Rule() { kept[rule.id] = memory }
    }
    var lastHeard: [InsteonAddress: Date] = [:]
    for (device, monitor) in heartbeats { lastHeard[device] = monitor.lastHeard(from: device)?.date }
    return NotificationState(savedAt: date, listenedUntil: deafSince ?? date, outageStart: outageStart, outageBegan: outageBegan, rules: kept, lastHeard: lastHeard)
  }

  /// Takes back what an earlier run kept, at `date`, once the rules and their silence watches are in place.
  /// The time since that run could last hear is not counted against a watched device, and the time since it saved
  /// is not counted toward the outage's length: the service can't say the modem was away then.
  mutating func restore(_ state: NotificationState, at date: Date) {
    for rule in rules {
      guard let memory = state.rules[rule.id] else { continue }
      set.restore(NotificationRuleID(rawValue: rule.id), lastFired: memory.lastFired.map { ServiceInstant(date: $0) }, silenceNotified: memory.silenceNotified)
      lastOutageFiring[rule.id] = memory.lastOutageFiring
      if memory.firedInOutage { firedInOutage.insert(rule.id) }
      if let last = memory.lastNotified { notifiedInOutage[rule.id] = (last, memory.reminders) }
      if memory.acknowledged { acknowledgedInOutage.insert(rule.id) }
    }
    for (device, monitor) in heartbeats {
      guard let last = state.lastHeard[device] else { continue }
      let away = max(0, date.timeIntervalSince(max(state.listenedUntil, last)))
      var restored = HeartbeatMonitor<ServiceInstant>(allowance: monitor.allowance)
      restored.watch(device, since: ServiceInstant(date: last.addingTimeInterval(away)))
      heartbeats[device] = restored
    }
    outageStart = state.outageStart.map { date.addingTimeInterval(-max(0, state.savedAt.timeIntervalSince($0))) }
    deafSince = state.outageStart == nil ? nil : date
    outageBegan = state.outageBegan ?? state.outageStart
  }

  private mutating func forgetOutage(_ id: String) {
    firedInOutage.remove(id)
    notifiedInOutage[id] = nil
    acknowledgedInOutage.remove(id)
  }

  /// Acknowledges a rule's notice of the current outage, which stops its reminders until the next outage.
  /// - Parameters:
  ///   - id: The rule's identifier.
  ///   - noticedAt: When the notice the person answered fired, if they said. One from before the current
  ///     outage acknowledges nothing.
  /// - Returns: Whether the rule had notified of the current outage and this acknowledged it.
  mutating func acknowledge(_ id: String, noticedAt: Date? = nil) -> Bool {
    guard let notified = notifiedInOutage[id] else { return false }
    // A notice's time travels as whole seconds, so it can read up to a second early. The latest notice's own button
    // counts even if the clock was set back since the outage began.
    if let noticedAt, let outageBegan, noticedAt <= outageBegan.addingTimeInterval(-1), abs(noticedAt.timeIntervalSince(notified.last)) >= 1 { return false }
    acknowledgedInOutage.insert(id)
    return true
  }

  /// The notifications the modem's outage sets off at `date`: each enabled rule whose time the outage has reached,
  /// once per outage and not within its cooldown of its last firing; then, for a rule that repeats, a reminder each
  /// time its repeat interval has passed since it last notified, until someone acknowledges it or the outage ends.
  mutating func notificationsForOutage(at date: Date) -> [ServiceNotification] {
    guard let start = outageStart else { return [] }
    var fired: [ServiceNotification] = []
    for rule in rules where rule.isEnabled {
      guard case let .modemUnavailable(seconds) = rule.trigger else { continue }
      if let notified = notifiedInOutage[rule.id] {
        // The checks run every five minutes on another clock than the wall's, so a reminder is due a little early
        // rather than a whole check late.
        guard rule.repeatSeconds > 0, !acknowledgedInOutage.contains(rule.id),
              date.timeIntervalSince(notified.last) >= TimeInterval(rule.repeatSeconds) - Self.reminderSlackSeconds else { continue }
        notifiedInOutage[rule.id] = (date, notified.reminders + 1)
        fired.append(ServiceNotification(ruleID: rule.id, ruleName: rule.name, device: nil, firedAt: date, eventName: nil, reminder: notified.reminders + 1))
        continue
      }
      guard !firedInOutage.contains(rule.id), date.timeIntervalSince(start) >= TimeInterval(seconds) else { continue }
      if let last = lastOutageFiring[rule.id], date.timeIntervalSince(last) < TimeInterval(rule.cooldownSeconds) {
        // A rule that repeats keeps its notice of this outage due until the cooldown ends, so an outage that lasts is
        // never left unannounced; one that doesn't repeat has had its say.
        if rule.repeatSeconds == 0 { firedInOutage.insert(rule.id) }
        continue
      }
      firedInOutage.insert(rule.id)
      lastOutageFiring[rule.id] = date
      notifiedInOutage[rule.id] = (date, 0)
      fired.append(ServiceNotification(ruleID: rule.id, ruleName: rule.name, device: nil, firedAt: date, eventName: nil))
    }
    return fired
  }

  private static func rule(_ rule: ServiceNotificationRule) -> NotificationRule? {
    let trigger: NotificationTrigger
    switch rule.trigger {
    case let .event(name, device):
      trigger = .event(DeviceEventName(rawValue: name), from: device)
    case let .groupCommand(command1, group, device):
      trigger = .groupCommand(command1: command1, group: AllLinkGroupNumber(rawValue: UInt8(clamping: group)), from: device)
    case let .silence(device):
      trigger = .silence(of: device)
    case .modemUnavailable:
      return nil
    }
    return NotificationRule(id: NotificationRuleID(rawValue: rule.id), name: rule.name, trigger: trigger, cooldown: .seconds(rule.cooldownSeconds), isEnabled: rule.isEnabled)
  }
}
