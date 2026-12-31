import Foundation
import InsteonDeviceCatalog
import InsteonProtocol
import Testing
@testable import InsteonService

/// A restart keeps what the rules remember: a second book takes the first one's state, as a restarted service
/// does. Nothing waits on time: every time is given.
@Suite(.timeLimit(.minutes(1)))
struct NotificationRestartTests {
  let sensor = InsteonAddress(0x5C, 0x6D, 0x01)
  let start = Date(timeIntervalSince1970: 1_800_000_000)
  let hour: TimeInterval = 3_600

  private var silence: ServiceNotificationRule {
    ServiceNotificationRule(id: "quiet", name: "Sensor quiet", trigger: .silence(device: sensor))
  }
  private var outage: ServiceNotificationRule {
    ServiceNotificationRule(id: "down", name: "Modem down", trigger: .modemUnavailable(forSeconds: 300), repeatSeconds: 300)
  }
  private var wet: ServiceNotificationRule {
    ServiceNotificationRule(id: "wet", name: "Wet", trigger: .groupCommand(command1: 0x11, group: 2, device: sensor), cooldownSeconds: 3_600)
  }

  private func book(_ rules: [ServiceNotificationRule], restoring state: NotificationState? = nil, at date: Date) -> NotificationRuleBook {
    var book = NotificationRuleBook(rules: rules)
    book.syncSilenceWatches(at: date, intervals: [sensor: .seconds(85_680)])
    if let state { book.restore(state, at: date) }
    return book
  }

  @Test func timeTheServiceWasStoppedIsNotCountedAndTimeItListenedIs() {
    let first = book([silence], at: start)
    let stopped = start.addingTimeInterval(50 * hour)
    let back = stopped.addingTimeInterval(1_000 * hour)
    var second = book([silence], restoring: first.state(at: stopped), at: back)
    // 50 of the 71.4 hours it is allowed were listened before the stop.
    #expect(second.notificationsForSilence(at: back.addingTimeInterval(21 * hour)).isEmpty)
    #expect(second.notificationsForSilence(at: back.addingTimeInterval(22 * hour)).count == 1)
  }

  @Test func aServerThatRestartsEveryDayStillLetsADeadSensorBeReported() {
    var state: NotificationState?
    var fired: [ServiceNotification] = []
    for day in 0..<4 {
      let up = start.addingTimeInterval(Double(day) * 24 * hour)
      var running = book([silence], restoring: state, at: up)
      let down = up.addingTimeInterval(23 * hour)
      fired += running.notificationsForSilence(at: down)
      state = running.state(at: down)
    }
    // 92 hours of listening, so one notice, in the fourth run.
    #expect(fired.map(\.ruleID) == ["quiet"])
  }

  @Test func aSilenceAlreadyNotifiedIsNotNotifiedAgainUntilTheDeviceIsHeard() {
    var first = book([silence], at: start)
    let told = start.addingTimeInterval(72 * hour)
    #expect(first.notificationsForSilence(at: told).count == 1)
    var second = book([silence], restoring: first.state(at: told), at: told.addingTimeInterval(hour))
    #expect(second.notificationsForSilence(at: told.addingTimeInterval(200 * hour)).isEmpty)
    second.heard(from: sensor, at: told.addingTimeInterval(201 * hour))
    #expect(second.notificationsForSilence(at: told.addingTimeInterval(202 * hour)).isEmpty)
    #expect(second.notificationsForSilence(at: told.addingTimeInterval(300 * hour)).count == 1)
  }

  @Test func aCooldownCarriesOver() {
    var first = book([wet], at: start)
    let event = DeviceEvent.groupCommand(GroupCommand(controller: sensor, group: 2, command1: 0x11, command2: nil, source: .broadcast), event: nil)
    #expect(first.notifications(for: event, at: start).count == 1)
    var second = book([wet], restoring: first.state(at: start), at: start.addingTimeInterval(60))
    #expect(second.notifications(for: event, at: start.addingTimeInterval(120)).isEmpty)
    #expect(second.notifications(for: event, at: start.addingTimeInterval(3_700)).count == 1)
  }

  @Test func aNoticeSentBeforeALongStopStillAcknowledgesTheSameOutage() {
    var first = book([outage], at: start)
    first.noteModemUnavailable(at: start)
    let notice = first.notificationsForOutage(at: start.addingTimeInterval(300)).map(\.firedAt).first
    // Stopped for longer than the notice came into the outage, and restarted twice.
    var second = book([outage], restoring: first.state(at: start.addingTimeInterval(310)), at: start.addingTimeInterval(hour))
    second = book([outage], restoring: second.state(at: start.addingTimeInterval(hour + 10)), at: start.addingTimeInterval(2 * hour))
    let acknowledged = second.acknowledge("down", noticedAt: notice)
    #expect(acknowledged)
  }

  @Test func anAcknowledgedOutageStaysAcknowledged() {
    var first = book([outage], at: start)
    first.noteModemUnavailable(at: start)
    #expect(first.notificationsForOutage(at: start.addingTimeInterval(300)).count == 1)
    let acknowledged = first.acknowledge("down")
    #expect(acknowledged)
    var second = book([outage], restoring: first.state(at: start.addingTimeInterval(310)), at: start.addingTimeInterval(400))
    second.noteModemUnavailable(at: start.addingTimeInterval(400))
    #expect(second.notificationsForOutage(at: start.addingTimeInterval(2_000)).isEmpty)
    // The next outage notifies as usual.
    second.noteModemConnected(at: start.addingTimeInterval(2_100))
    second.noteModemUnavailable(at: start.addingTimeInterval(2_200))
    #expect(second.notificationsForOutage(at: start.addingTimeInterval(2_500)).count == 1)
  }

  @Test func anUnacknowledgedOutageGoesOnWithItsNextReminder() {
    var first = book([outage], at: start)
    first.noteModemUnavailable(at: start)
    _ = first.notificationsForOutage(at: start.addingTimeInterval(300))
    var second = book([outage], restoring: first.state(at: start.addingTimeInterval(310)), at: start.addingTimeInterval(320))
    #expect(second.notificationsForOutage(at: start.addingTimeInterval(330)).isEmpty)
    #expect(second.notificationsForOutage(at: start.addingTimeInterval(600)).map(\.reminder) == [1])
  }

  @Test func timeTheServerWasStoppedDoesNotCountTowardAnOutage() {
    var day = outage
    day.trigger = .modemUnavailable(forSeconds: 86_400)
    var first = book([day], at: start)
    first.noteModemUnavailable(at: start)
    let stopped = start.addingTimeInterval(60)
    let back = stopped.addingTimeInterval(200_000)
    var second = book([day], restoring: first.state(at: stopped), at: back)
    #expect(second.notificationsForOutage(at: back.addingTimeInterval(86_000)).isEmpty)
    // One minute of it was seen before the stop.
    #expect(second.notificationsForOutage(at: back.addingTimeInterval(86_340)).count == 1)
  }

  @Test func timeAwayIsGivenBackOnceWhenAnOutageSpansARestart() {
    var first = book([silence], at: start)
    first.noteModemUnavailable(at: start.addingTimeInterval(10 * hour))
    let state = first.state(at: start.addingTimeInterval(20 * hour))
    var second = book([silence], restoring: state, at: start.addingTimeInterval(30 * hour))
    second.noteModemConnected(at: start.addingTimeInterval(40 * hour))
    // Ten hours listened before the outage, so 61.4 are left from hour 40.
    #expect(second.notificationsForSilence(at: start.addingTimeInterval(101 * hour)).isEmpty)
    #expect(second.notificationsForSilence(at: start.addingTimeInterval(102 * hour)).count == 1)
  }

  @Test func aRuleTheStateDoesNotNameStartsAfresh() {
    let second = book([silence, outage], restoring: NotificationState(savedAt: start, listenedUntil: start), at: start)
    #expect(second.state(at: start).rules.isEmpty)
  }
}
