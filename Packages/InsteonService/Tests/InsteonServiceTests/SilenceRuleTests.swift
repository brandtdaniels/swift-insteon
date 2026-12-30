import Foundation
import InsteonCore
import InsteonDeviceCatalog
import InsteonLinkingTestSupport
import InsteonProtocol
import InsteonTestSupport
import Testing
@testable import InsteonService

/// A silence rule fires when a device that should send a heartbeat has not been heard from for three heartbeat
/// intervals. Nothing waits on time: the wall clock and the service's clock are moved by hand.
@Suite(.timeLimit(.minutes(1)))
struct SilenceRuleTests {
  let sensor = InsteonAddress(0x5C, 0x6D, 0x01)
  let other = InsteonAddress(0x5C, 0x6D, 0x02)
  let start = Date(timeIntervalSince1970: 1_800_000_000)
  let hour: TimeInterval = 3_600

  /// A made-up sensor that sends a heartbeat to group 4 every day, and one that sends none.
  static let beating = DeviceProfile(
    model: "9202",
    name: "Example Beating Sensor",
    identities: [DeviceIdentity(category: 0x10, subcategory: 0x7B)],
    groups: [DeviceProfile.Group(number: 4, name: "Heartbeat", role: .controller)],
    capabilities: [.heartbeat(group: AllLinkGroupNumber(rawValue: 4), interval: .seconds(86_400))]
  )
  static let beatingIdentity = ReportedIdentity(category: 0x10, subcategory: 0x7B, firmwareVersion: 0x45)

  /// The interval the book tests watch the sensor with: 23.8 hours.
  private var daily: [InsteonAddress: Duration] { [sensor: .seconds(85_680)] }

  private func silence(_ id: String = "quiet", device: InsteonAddress, cooldown: Int = 0) -> ServiceNotificationRule {
    ServiceNotificationRule(id: id, name: "Sensor quiet", trigger: .silence(device: device), cooldownSeconds: cooldown)
  }

  // MARK: The book

  @Test func aDeviceThatIsNotHeardFromForLongerThanTheAllowanceFiresOnce() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(70 * hour)).isEmpty)
    let fired = book.notificationsForSilence(at: start.addingTimeInterval(72 * hour))
    #expect(fired == [ServiceNotification(ruleID: "quiet", ruleName: "Sensor quiet", device: sensor, firedAt: start.addingTimeInterval(72 * hour), eventName: nil)])
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(73 * hour)).isEmpty)
  }

  @Test func aMessageFromTheDeviceStartsTheAllowanceOver() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    book.heard(from: sensor, at: start.addingTimeInterval(60 * hour))
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(120 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(133 * hour)).count == 1)
  }

  @Test func aDeviceHeardFromAfterBeingSilentCanFireAgainWhenItGoesSilentAgain() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(80 * hour)).count == 1)
    book.heard(from: sensor, at: start.addingTimeInterval(81 * hour))
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(82 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(160 * hour)).count == 1)
  }

  @Test func timeTheModemWasAwayIsNotCountedAgainstADevice() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    book.noteModemUnavailable(at: start.addingTimeInterval(50 * hour))
    book.noteModemConnected(at: start.addingTimeInterval(100 * hour))
    // Heard at the start, and away for 50 hours of the 71.4 it is allowed: silent 71.4 hours of listening after the start.
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(120 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(123 * hour)).count == 1)
  }

  @Test func aHubThatReconnectsEveryDayStillLetsADeadSensorBeReported() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    for day in 1...3 {
      let away = start.addingTimeInterval(Double(day) * 24 * hour)
      book.noteModemUnavailable(at: away)
      book.noteModemConnected(at: away.addingTimeInterval(hour))
    }
    // Three hours away in all, so 71.4 hours of listening ends at 74.4 hours.
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(74 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(75 * hour)).count == 1)
  }

  @Test func aDeviceHeardAfterTheOutageBeganIsNotMovedBackOrForwardPastWhenItWasHeard() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    book.noteModemUnavailable(at: start.addingTimeInterval(10 * hour))
    book.noteModemConnected(at: start.addingTimeInterval(20 * hour))
    book.heard(from: sensor, at: start.addingTimeInterval(30 * hour))
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(100 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(102 * hour)).count == 1)
  }

  @Test func syncingKeepsAWatchedDevicesTimeAndDropsADeviceNoRuleNames() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    book.heard(from: sensor, at: start.addingTimeInterval(50 * hour))
    book.syncSilenceWatches(at: start.addingTimeInterval(60 * hour), intervals: daily)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(100 * hour)).isEmpty)
    book.remove("quiet")
    book.syncSilenceWatches(at: start.addingTimeInterval(101 * hour), intervals: daily)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(300 * hour)).isEmpty)
  }

  @Test func aDeviceWithNoKnownIntervalIsNotWatchedAndTheBookSaysSo() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: [:])
    #expect(book.unwatched == ["quiet"])
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(1_000 * hour)).isEmpty)
    // Once an interval is known, the time it was heard from counts.
    book.heard(from: sensor, at: start.addingTimeInterval(999 * hour))
    book.syncSilenceWatches(at: start.addingTimeInterval(1_000 * hour), intervals: daily)
    #expect(book.unwatched.isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(1_070 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(1_071 * hour)).count == 1)
  }

  @Test func aDeviceWhoseIntervalIsUnknownForARunKeepsWhenItWasLastHeard() {
    var first = NotificationRuleBook(rules: [silence(device: sensor)])
    first.syncSilenceWatches(at: start, intervals: daily)
    let kept = first.state(at: start.addingTimeInterval(60 * hour))
    var second = NotificationRuleBook(rules: [silence(device: sensor)])
    second.syncSilenceWatches(at: start.addingTimeInterval(60 * hour), intervals: [:])
    second.restore(kept, at: start.addingTimeInterval(60 * hour))
    #expect(second.state(at: start.addingTimeInterval(60 * hour)).lastHeard == [sensor: start])
    second.syncSilenceWatches(at: start.addingTimeInterval(61 * hour), intervals: daily)
    #expect(second.notificationsForSilence(at: start.addingTimeInterval(72 * hour)).count == 1)
  }

  @Test func aDeviceThatLosesItsIntervalStopsBeingWatched() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    book.syncSilenceWatches(at: start.addingTimeInterval(hour), intervals: [:])
    #expect(book.unwatched == ["quiet"])
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(1_000 * hour)).isEmpty)
  }

  @Test func aSilenceAlreadyReportedIsNotReportedAgainAfterItsIntervalWasUnknownForACheck() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(80 * hour)).count == 1)
    book.syncSilenceWatches(at: start.addingTimeInterval(81 * hour), intervals: [:])
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(82 * hour)).isEmpty)
    book.startWatching(daily)
    #expect(book.unwatched.isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(83 * hour)).isEmpty)
  }

  @Test func aProductsOwnHeartbeatIntervalSetsHowLongItsDeviceIsGiven() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: [sensor: .seconds(3_600)])
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(2 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(4 * hour)).count == 1)
  }

  @Test func changingTheIntervalKeepsWhenTheDeviceWasLastHeard() {
    var book = NotificationRuleBook(rules: [silence(device: sensor)])
    book.syncSilenceWatches(at: start, intervals: daily)
    book.heard(from: sensor, at: start.addingTimeInterval(10 * hour))
    book.syncSilenceWatches(at: start.addingTimeInterval(20 * hour), intervals: [sensor: .seconds(3_600)])
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(12 * hour)).isEmpty)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(14 * hour)).count == 1)
  }

  @Test func aDisabledSilenceRuleFiresNothing() {
    var rule = silence(device: sensor)
    rule.isEnabled = false
    var book = NotificationRuleBook(rules: [rule])
    book.syncSilenceWatches(at: start, intervals: daily)
    #expect(book.notificationsForSilence(at: start.addingTimeInterval(100 * hour)).isEmpty)
  }

  // MARK: The service

  private final class Harness: Sendable {
    let service: InsteonService
    let clock: TestClock
    let now: ManualNow
    let stop: AsyncStream<Void>.Continuation
    let finished: Task<Void, any Error>

    init(start: Date, sensor: InsteonAddress, sensorIdentity: ReportedIdentity, state: (any NotificationStatePersisting)? = nil, rules: (any NotificationRulePersisting)? = nil) {
      let catalog = DeviceCatalog(profiles: [SilenceRuleTests.beating, NotificationRuleTests.profile])
      let link = ScriptedLink(modem: InMemoryModem())
      let clock = TestClock()
      let now = ManualNow(start)
      let opener = ScriptedOpener([.connect(link)], catalog: catalog, clock: TestClock())
      let snapshot = NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [sensor: sensorIdentity]))
      let network = DeviceNetwork(modem: InMemoryModem(), catalog: catalog, snapshot: snapshot)
      let service = InsteonService(network: network, opener: opener, reconnect: .never, now: { now.now }, notificationRules: rules, silenceClock: clock, notificationState: state)
      let (hostStopped, stop) = AsyncStream<Void>.makeStream()
      self.service = service
      self.clock = clock
      self.now = now
      self.stop = stop
      finished = Task { _ = try await service.run { for await _ in hostStopped {} } }
    }

    func shutDown() async {
      stop.finish()
      _ = try? await finished.value
    }
  }

  @Test func theServiceChecksForSilenceOnItsOwnClockAndPublishesANotification() async throws {
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: Self.beatingIdentity)
    var iterator = await harness.service.sequencedEvents(after: nil).makeAsyncIterator()
    // The service checks only while the modem is connected, so wait for the connection first.
    if case let .position(cursor)? = try await iterator.next(), cursor.sequence == 0 {
      var connected = false
      while !connected, let item = try await iterator.next() {
        if case .event(.modemReconnected, _) = item { connected = true }
      }
    }
    try await harness.service.putNotificationRule(silence(device: sensor))
    await harness.clock.waitForSleeper(until: .seconds(300))
    harness.now.advance(by: 80 * hour)
    harness.clock.advance(by: .seconds(300))
    var fired: ServiceNotification?
    while fired == nil, let item = try await iterator.next() {
      if case let .event(.notification(notification), _) = item { fired = notification }
    }
    #expect(fired?.device == sensor)
    #expect(fired?.ruleID == "quiet")
    await harness.shutDown()
  }

  /// A server that is killed has only what it wrote while it ran.
  @Test func eachCheckKeepsHowLongTheServiceHasListened() async throws {
    let store = RecordedNotificationState()
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: Self.beatingIdentity, state: store)
    var iterator = await harness.service.sequencedEvents(after: nil).makeAsyncIterator()
    if case let .position(cursor)? = try await iterator.next(), cursor.sequence == 0 {
      var connected = false
      while !connected, let item = try await iterator.next() {
        if case .event(.modemReconnected, _) = item { connected = true }
      }
    }
    try await harness.service.putNotificationRule(silence(device: sensor))
    await harness.clock.waitForSleeper(until: .seconds(300))
    let checked = start.addingTimeInterval(hour)
    harness.now.advance(by: hour)
    harness.clock.advance(by: .seconds(300))
    var saved = store.saves.makeAsyncIterator()
    var latest: NotificationState?
    while latest?.listenedUntil != checked, let state = await saved.next() { latest = state }
    #expect(latest?.listenedUntil == checked)
    #expect(latest?.lastHeard == [sensor: start])
    await harness.shutDown()
  }

  @Test func aSilenceRuleForADeviceWhoseProductSendsNoHeartbeatIsRefused() async throws {
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: NotificationRuleTests.identity)
    await #expect(throws: NotificationRuleError.silenceNotWatchable) {
      try await harness.service.putNotificationRule(silence(device: sensor))
    }
    await harness.shutDown()
  }

  @Test func aSilenceRuleForADeviceTheCatalogHasNoProfileForIsRefused() async throws {
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: ReportedIdentity(category: 0x10, subcategory: 0x7C, firmwareVersion: 0x45))
    await #expect(throws: NotificationRuleError.silenceNotWatchable) {
      try await harness.service.putNotificationRule(silence(device: sensor))
    }
    #expect(try await harness.service.notificationRules().isEmpty)
    await harness.shutDown()
  }

  @Test func aSavedSilenceRuleWithNoIntervalIsKeptAndReportedAsUnwatched() async throws {
    let saved = StoredRules([silence(device: sensor)])
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: NotificationRuleTests.identity, rules: saved)
    #expect(try await harness.service.notificationRules().map(\.id) == ["quiet"])
    #expect(try await harness.service.unwatchedNotificationRules() == ["quiet"])
    try await harness.service.removeNotificationRule(id: "quiet")
    #expect(try await harness.service.unwatchedNotificationRules().isEmpty)
    await harness.shutDown()
  }

  @Test func aStoredUnwatchedRuleCanBeDisabledOrRenamedButNotPointedAtAnotherSuchDevice() async throws {
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: NotificationRuleTests.identity, rules: StoredRules([silence(device: sensor)]))
    var changed = silence(device: sensor)
    changed.isEnabled = false
    changed.name = "Off for now"
    try await harness.service.putNotificationRule(changed)
    #expect(try await harness.service.notificationRules() == [changed])
    await #expect(throws: NotificationRuleError.silenceNotWatchable) {
      try await harness.service.putNotificationRule(silence("another", device: sensor))
    }
    await harness.shutDown()
  }

  @Test func aSavedSilenceRuleWithAnIntervalIsWatched() async throws {
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: Self.beatingIdentity, rules: StoredRules([silence(device: sensor)]))
    #expect(try await harness.service.unwatchedNotificationRules().isEmpty)
    await harness.shutDown()
  }

  @Test func aSilenceRuleForADeviceTheServiceDoesNotKnowIsRefused() async throws {
    let harness = Harness(start: start, sensor: sensor, sensorIdentity: Self.beatingIdentity)
    await #expect(throws: NotificationRuleError.unknownDevice) {
      try await harness.service.putNotificationRule(silence(device: other))
    }
    await harness.shutDown()
  }
}

/// Hands a test each state the service saves.
private final class RecordedNotificationState: NotificationStatePersisting {
  let saves: AsyncStream<NotificationState>
  private let continuation: AsyncStream<NotificationState>.Continuation

  init() { (saves, continuation) = AsyncStream.makeStream() }

  func load() async throws -> NotificationState? { nil }
  func save(_ state: NotificationState) throws { continuation.yield(state) }
}

/// Rules an earlier run stored.
private actor StoredRules: NotificationRulePersisting {
  private var rules: [ServiceNotificationRule]

  init(_ rules: [ServiceNotificationRule]) { self.rules = rules }

  func load() async throws -> [ServiceNotificationRule]? { rules }
  func save(_ rules: [ServiceNotificationRule]) async throws { self.rules = rules }
}
