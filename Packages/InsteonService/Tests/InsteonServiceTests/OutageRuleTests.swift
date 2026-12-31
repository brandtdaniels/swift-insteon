import Foundation
import InsteonCore
import InsteonDeviceCatalog
import InsteonHubClient
import InsteonProtocol
import InsteonTestSupport
import Testing
@testable import InsteonService

/// A modem-unavailable rule fires once when the modem has been away for as long as the rule says, so a reconnect
/// that takes seconds is no notice and an outage that lasts is. Nothing waits on time: the wall clock and the
/// service's clocks are moved by hand.
@Suite(.timeLimit(.minutes(1)))
struct OutageRuleTests {
  let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func outage(_ id: String = "hub-down", after seconds: Int = 600, cooldown: Int = 0, repeating: Int = 0) -> ServiceNotificationRule {
    ServiceNotificationRule(id: id, name: "Hub down", trigger: .modemUnavailable(forSeconds: seconds), cooldownSeconds: cooldown, repeatSeconds: repeating)
  }

  // MARK: The book

  @Test func anOutageFiresOnceAfterTheTimeTheRuleNames() {
    var book = NotificationRuleBook(rules: [outage(after: 600)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(599)).isEmpty)
    let fired = book.notificationsForOutage(at: start.addingTimeInterval(601))
    #expect(fired == [ServiceNotification(ruleID: "hub-down", ruleName: "Hub down", device: nil, firedAt: start.addingTimeInterval(601), eventName: nil)])
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(5_000)).isEmpty)
  }

  @Test func aReconnectBeforeTheTimeIsNoNoticeAndStartsTheNextOutageFromZero() {
    var book = NotificationRuleBook(rules: [outage(after: 600)])
    book.noteModemUnavailable(at: start)
    book.noteModemConnected(at: start.addingTimeInterval(100))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(2_000)).isEmpty)
    book.noteModemUnavailable(at: start.addingTimeInterval(3_000))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(3_500)).isEmpty)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(3_700)).count == 1)
  }

  @Test func aSecondOutageFiresAgainAfterTheCooldown() {
    var book = NotificationRuleBook(rules: [outage(after: 600, cooldown: 3_600)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    book.noteModemConnected(at: start.addingTimeInterval(800))
    book.noteModemUnavailable(at: start.addingTimeInterval(1_000))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(1_700)).isEmpty)
    book.noteModemConnected(at: start.addingTimeInterval(1_800))
    book.noteModemUnavailable(at: start.addingTimeInterval(5_000))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(5_700)).count == 1)
  }

  @Test func aRuleChangedOrReplacedDuringAnOutageIsJudgedAgainstItsNewTime() {
    var book = NotificationRuleBook(rules: [outage(after: 600)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    book.put(outage(after: 3_600))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(1_000)).isEmpty)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(3_700)).count == 1)
    book.remove("hub-down")
    book.put(outage(after: 600))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(3_800)).count == 1)
  }

  @Test func aDisabledRuleAndAConnectedModemFireNothing() {
    var disabled = outage()
    disabled.isEnabled = false
    var book = NotificationRuleBook(rules: [disabled, outage("other")])
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(9_000)).isEmpty)
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(9_000)).map(\.ruleID) == ["other"])
  }

  // MARK: Repeating until acknowledged

  @Test func aRepeatingRuleRemindsEachIntervalWhileTheOutageLasts() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).map(\.reminder) == [0])
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(2_400)).isEmpty)
    let first = book.notificationsForOutage(at: start.addingTimeInterval(2_500))
    #expect(first == [ServiceNotification(ruleID: "hub-down", ruleName: "Hub down", device: nil, firedAt: start.addingTimeInterval(2_500), eventName: nil, reminder: 1)])
    // The next reminder counts from the last one, not from the first notice.
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(4_200)).isEmpty)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(4_300)).map(\.reminder) == [2])
  }

  @Test func anAcknowledgedRuleStopsRemindingUntilTheNextOutage() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    let acknowledged = book.acknowledge("hub-down")
    #expect(acknowledged)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(9_000)).isEmpty)
    book.noteModemConnected(at: start.addingTimeInterval(9_100))
    book.noteModemUnavailable(at: start.addingTimeInterval(10_000))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(10_700)).map(\.reminder) == [0])
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(12_600)).map(\.reminder) == [1])
  }

  @Test func thereIsNothingToAcknowledgeBeforeTheRuleHasNotified() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    let whileConnected = book.acknowledge("hub-down")
    book.noteModemUnavailable(at: start)
    let beforeTheNotice = book.acknowledge("hub-down")
    #expect(!whileConnected && !beforeTheNotice)
    // An early acknowledgment doesn't silence the notice that follows.
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
  }

  @Test func aNoticeFromAnEarlierOutageAcknowledgesNothing() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    book.noteModemUnavailable(at: start)
    let earlier = book.notificationsForOutage(at: start.addingTimeInterval(700)).map(\.firedAt)
    book.noteModemConnected(at: start.addingTimeInterval(800))
    book.noteModemUnavailable(at: start.addingTimeInterval(10_000))
    let now = book.notificationsForOutage(at: start.addingTimeInterval(10_700)).map(\.firedAt)
    let old = book.acknowledge("hub-down", noticedAt: earlier.first)
    #expect(!old)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(12_600)).map(\.reminder) == [1])
    let current = book.acknowledge("hub-down", noticedAt: now.first)
    #expect(current)
  }

  @Test func theNewestNoticesButtonAcknowledgesEvenAfterTheClockWasSetBack() {
    var before = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    before.noteModemUnavailable(at: start)
    // The server stops during the outage, and starts again with its clock an hour behind.
    let restarted = start.addingTimeInterval(-3_500)
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    book.restore(before.state(at: start.addingTimeInterval(100)), at: restarted)
    let notices = book.notificationsForOutage(at: restarted.addingTimeInterval(700)).map(\.firedAt)
    #expect(notices.count == 1)

    let taken = book.acknowledge("hub-down", noticedAt: notices.first)

    #expect(taken)
  }

  @Test func aReconnectEndsTheReminders() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    book.noteModemConnected(at: start.addingTimeInterval(800))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(5_000)).isEmpty)
  }

  @Test func aRuleThatDoesNotRepeatNotifiesOncePerOutageAsBefore() {
    var book = NotificationRuleBook(rules: [outage(after: 600)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(90_000)).isEmpty)
  }

  @Test func aRepeatingRulesNoticeHeldBackByTheCooldownGoesOutWhenTheCooldownEndsAndThenReminds() {
    var book = NotificationRuleBook(rules: [outage(after: 600, cooldown: 3_600, repeating: 1_800)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    book.noteModemConnected(at: start.addingTimeInterval(800))
    book.noteModemUnavailable(at: start.addingTimeInterval(1_000))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(1_700)).isEmpty)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(4_300)).map(\.reminder) == [0])
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(6_100)).map(\.reminder) == [1])
  }

  @Test func aReminderAFewSecondsShortOfItsIntervalStillGoesOutSoItIsNeverAWholeCheckLate() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 300)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(600)).count == 1)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(899.85)).map(\.reminder) == [1])
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(1_100)).isEmpty)
  }

  @Test func changingTheRulesTriggerStartsItsRemindersOver() {
    var book = NotificationRuleBook(rules: [outage(after: 600, repeating: 1_800)])
    book.noteModemUnavailable(at: start)
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(700)).count == 1)
    _ = book.acknowledge("hub-down")
    book.put(outage(after: 3_600, repeating: 1_800))
    #expect(book.notificationsForOutage(at: start.addingTimeInterval(3_700)).map(\.reminder) == [0])
  }

  // MARK: The service

  @Test func aModemThatStaysAwayPublishesOneNotificationWithNoDevice() async throws {
    let silenceClock = TestClock()
    let now = ManualNow(start)
    let away = HubStoppedAnswering(underlyingError: URLError(.timedOut))
    let opener = ScriptedOpener([.fail(away)])
    let network = DeviceNetwork.offline(catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [:])), hub: nil)
    let service = InsteonService(network: network, opener: opener, clock: TestClock(), now: { now.now }, jitter: { 0 }, silenceClock: silenceClock)
    let (hostStopped, stop) = AsyncStream<Void>.makeStream()
    let finished = Task { _ = try await service.run { for await _ in hostStopped {} } }
    var attempts = opener.started.makeAsyncIterator()
    #expect(await attempts.next() == 1)
    var iterator = await service.sequencedEvents(after: nil).makeAsyncIterator()
    try await service.putNotificationRule(outage(after: 600))
    await silenceClock.waitForSleeper(until: .seconds(300))
    now.advance(by: 700)
    silenceClock.advance(by: .seconds(300))
    var fired: ServiceNotification?
    while fired == nil, let item = try await iterator.next() {
      if case let .event(.notification(notification), _) = item { fired = notification }
    }
    #expect(fired?.ruleID == "hub-down")
    #expect(fired?.device == nil)
    stop.finish()
    _ = try? await finished.value
  }

  @Test(arguments: [1, 299, 86_401])
  func aRepeatOutsideTheAllowedRangeIsRefused(_ seconds: Int) async throws {
    let network = DeviceNetwork.offline(catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [:])), hub: nil)
    let service = InsteonService(network: network, opener: ScriptedOpener([]), now: { start })
    await #expect(throws: NotificationRuleError.invalidRule) {
      try await service.putNotificationRule(outage(repeating: seconds))
    }
  }

  @Test func aRepeatOnATriggerOtherThanAnOutageIsRefused() async throws {
    let device = InsteonAddress(0x1A, 0x2B, 0x3C)
    let network = DeviceNetwork.offline(catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [:])), hub: nil)
    let service = InsteonService(network: network, opener: ScriptedOpener([]), now: { start })
    await #expect(throws: NotificationRuleError.invalidRule) {
      try await service.putNotificationRule(ServiceNotificationRule(id: "door", name: "Door", trigger: .event("opened", device: device), repeatSeconds: 1_800))
    }
  }

  /// The notifier checks its token by acknowledging a rule with this identifier, which no one can store.
  @Test func noRuleCanHaveTheIdentifierTheNotifierAsksWith() async throws {
    let network = DeviceNetwork.offline(catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [:])), hub: nil)
    let service = InsteonService(network: network, opener: ScriptedOpener([]), now: { start })
    await #expect(throws: NotificationRuleError.invalidRule) {
      try await service.putNotificationRule(ServiceNotificationRule(id: "~", name: "Hub down", trigger: .modemUnavailable(forSeconds: 600)))
    }
  }

  @Test func acknowledgingAnUnknownRuleIsRefusedAndOneWithNothingToAcknowledgeChangesNothing() async throws {
    let network = DeviceNetwork.offline(catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [:])), hub: nil)
    let service = InsteonService(network: network, opener: ScriptedOpener([]), now: { start })
    await #expect(throws: NotificationRuleError.unknownRule) { _ = try await service.acknowledgeNotificationRule(id: "nope") }
    try await service.putNotificationRule(outage(repeating: 1_800))
    #expect(try await service.acknowledgeNotificationRule(id: "hub-down") == false)
  }

  @Test(arguments: [0, 299, 86_401])
  func aTimeOutsideTheAllowedRangeIsRefused(_ seconds: Int) async throws {
    let network = DeviceNetwork.offline(catalog: nil, snapshot: NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [:])), hub: nil)
    let service = InsteonService(network: network, opener: ScriptedOpener([]), now: { start })
    await #expect(throws: NotificationRuleError.invalidRule) {
      try await service.putNotificationRule(outage(after: seconds))
    }
  }
}
