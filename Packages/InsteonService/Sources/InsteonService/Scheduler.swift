import Foundation
import InsteonProtocol
import InsteonScheduling

/// What the scheduler asks of the service that owns it.
struct ScheduleHost: Sendable {
  /// The cached devices, to check an action against.
  let devices: @Sendable () async throws -> [ServiceDevice]
  /// Sends one of the service's commands, the way a client's command is sent.
  let execute: @Sendable (ServiceCommand) async throws -> CommandReceipt
  /// Tells subscribers what a run came to.
  let publish: @Sendable (ScheduleRun) async -> Void
}

/// Runs the service's schedules and timers.
///
/// Time comes from three injected things: the wall clock (`now`), which says what time of day it
/// is; the `Clock` that sleeps and counts elapsed time, which times the timers; and the sunrise and
/// sunset source. The scheduler never writes a clock or a schedule to a Hub, modem or device. It
/// sends only the service's own commands.
///
/// A schedule's next run is found with ``ScheduleCalendar`` in the network's time zone. A run is on time
/// when the service handles it less than a minute late; a later one is missed and skipped, unless
/// the schedule asks to catch up and it is less than 15 minutes late. Looking again at the wall
/// clock at least every 30 seconds, the scheduler notices when the clock was set, and a run is
/// never repeated because the next run is always found after the last.
actor Scheduler {
  /// The longest the loop sleeps before it looks at the wall clock again.
  static let longestSleep = Duration.seconds(30)

  private struct RunningTimer {
    var timer: ServiceTimer
    /// The elapsed time, on the scheduler's own count, at which it fires.
    var deadline: Duration
  }

  private let configuration: ScheduleConfiguration
  private let host: ScheduleHost
  private let elapsed: ElapsedClock
  private let now: @Sendable () -> Date
  /// Ends the wait under way. A wait has a stream of its own, since canceling its reader, as a
  /// wait that runs out does, finishes the stream for good.
  private var endWait: AsyncStream<Void>.Continuation?
  /// Whether something changed while no wait was under way, so the next one ends at once.
  private var isWoken = false

  private var settings: ScheduleSettings
  private var scheduleList: [ServiceSchedule] = []
  private var nextRuns: [String: Date] = [:]
  private var timerList: [RunningTimer] = []
  private var checkedThrough: Date?
  private var loaded = false
  private var isEditing = false
  private var waitingToEdit: [CheckedContinuation<Void, Never>] = []

  init(configuration: ScheduleConfiguration, now: @escaping @Sendable () -> Date, host: ScheduleHost) {
    self.configuration = configuration
    self.host = host
    self.now = now
    self.elapsed = ElapsedClock(configuration.clock)
    self.settings = configuration.settings
  }

  // MARK: Settings

  /// The time zone schedules are worked out in, or `nil` when the configured one isn't in the host's database.
  private var timeZone: TimeZone? { TimeZone(identifier: timeZoneIdentifier) }

  private var timeZoneIdentifier: String { settings.timeZoneIdentifier ?? configuration.systemTimeZoneIdentifier }

  /// The time zone schedules are worked out in, or `nil` when the host doesn't have it.
  var homeTimeZone: TimeZone? { timeZone }

  /// What the scheduler reports about itself.
  var notes: [ServiceHealthNote] {
    timeZone == nil ? [.timeZoneUnavailable(timeZoneIdentifier)] : []
  }

  private var calendar: ScheduleCalendar? {
    guard let timeZone else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return ScheduleCalendar(calendar: calendar, sunTimes: settings.location.map(configuration.sunTimes))
  }

  private func nextRun(of schedule: ServiceSchedule, after date: Date) -> Date? {
    guard schedule.isEnabled else { return nil }
    return calendar?.nextRun(of: schedule.when, after: date)
  }

  // MARK: Loading

  /// Reads what was stored, once, and works out every schedule's next run in the current time zone.
  ///
  /// Until it succeeds the scheduler has nothing and refuses changes, so a file it can't read is never overwritten.
  func load() async throws {
    guard !loaded else { return }
    let stored: StoredSchedules?
    do { stored = try await configuration.store?.load() } catch { throw ScheduleError.notSaved }
    guard !loaded else { return }
    let start = now()
    settings = configuration.settings.filled(from: stored?.settings ?? ScheduleSettings())
    scheduleList = stored?.schedules ?? []
    // A saved moment in the future means the clock was set back; looking from the current time loses no run.
    checkedThrough = min(stored?.checkedThrough ?? start, start)
    for schedule in scheduleList { nextRuns[schedule.id] = nextRun(of: schedule, after: checkedThrough ?? start) }
    let current = elapsed.now
    timerList = (stored?.timers ?? []).map { RunningTimer(timer: $0.timer, deadline: current + .seconds(max(0, $0.remainingSeconds))) }
    loaded = true
    // The settings the host chose are remembered for the next start.
    if (stored?.settings ?? ScheduleSettings()) != settings { await editing { try? await save() } }
    wake()
  }

  // MARK: Editing

  func schedules() async throws -> [ScheduleEntry] {
    try await load()
    return scheduleList.map { ScheduleEntry(schedule: $0, nextRun: nextRuns[$0.id]) }
  }

  func timers() async throws -> [TimerEntry] {
    try await load()
    return timerList.map(entry)
  }

  func putSchedule(_ schedule: ServiceSchedule) async throws -> ScheduleEntry {
    try await load()
    return try await editing {
      let schedule = try await validated(schedule)
      guard scheduleList.contains(where: { $0.id == schedule.id }) || scheduleList.count < ServiceSchedule.maximumCount else { throw ScheduleError.scheduleLimitReached }
      var updated = scheduleList
      if let index = updated.firstIndex(where: { $0.id == schedule.id }) { updated[index] = schedule } else { updated.append(schedule) }
      let start = now()
      // A run that is due and not yet taken stays, when the edit leaves the schedule's times as they were.
      let kept = scheduleList.contains { $0.id == schedule.id && $0.isEnabled && schedule.isEnabled && $0.when == schedule.when }
      let next = nextRuns[schedule.id].flatMap { kept && $0 <= start ? $0 : nil } ?? nextRun(of: schedule, after: start)
      var runsAfter = nextRuns
      runsAfter[schedule.id] = next
      let looked = moment(start, ahead: runsAfter)
      try await save(schedules: updated, checkedThrough: looked)
      scheduleList = updated
      nextRuns = runsAfter
      checkedThrough = looked
      wake()
      return ScheduleEntry(schedule: schedule, nextRun: next)
    }
  }

  func removeSchedule(id: String) async throws {
    try await load()
    try await editing {
      guard scheduleList.contains(where: { $0.id == id }) else { throw ScheduleError.unknownSchedule }
      let updated = scheduleList.filter { $0.id != id }
      let start = now()
      var runsAfter = nextRuns
      runsAfter[id] = nil
      let looked = moment(start, ahead: runsAfter)
      try await save(schedules: updated, checkedThrough: looked)
      scheduleList = updated
      nextRuns = runsAfter
      checkedThrough = looked
      wake()
    }
  }

  func putTimer(_ timer: ServiceTimer) async throws -> TimerEntry {
    try await load()
    return try await editing {
      let timer = try await validated(timer)
      guard timerList.contains(where: { $0.timer.id == timer.id }) || timerList.count < ServiceTimer.maximumCount else { throw ScheduleError.timerLimitReached }
      let running = RunningTimer(timer: timer, deadline: elapsed.now + .seconds(timer.delaySeconds))
      var updated = timerList
      if let index = updated.firstIndex(where: { $0.timer.id == timer.id }) { updated[index] = running } else { updated.append(running) }
      try await save(timers: updated)
      timerList = updated
      wake()
      return entry(running)
    }
  }

  func removeTimer(id: String) async throws {
    try await load()
    try await editing {
      guard timerList.contains(where: { $0.timer.id == id }) else { throw ScheduleError.unknownTimer }
      let updated = timerList.filter { $0.timer.id != id }
      try await save(timers: updated)
      timerList = updated
      wake()
    }
  }

  private func entry(_ running: RunningTimer) -> TimerEntry {
    let seconds = max(.zero, running.deadline - elapsed.now).inSeconds
    return TimerEntry(timer: running.timer, dueAt: now().addingTimeInterval(seconds), remainingSeconds: Int(seconds.rounded(.up)))
  }

  /// How many changes are waiting for the one under way.
  var changesWaiting: Int { waitingToEdit.count }

  /// Runs one change at a time, so two changes never start from the same list and lose one of them.
  /// An edit, a pass's record of what came due and the last save all take a turn; a command is sent outside it.
  private func editing<Result>(_ work: () async throws -> Result) async rethrows -> Result {
    if isEditing { await withCheckedContinuation { waitingToEdit.append($0) } } else { isEditing = true }
    // The next waiter inherits the turn, so a new caller can't slip in between.
    defer { if waitingToEdit.isEmpty { isEditing = false } else { waitingToEdit.removeFirst().resume() } }
    return try await work()
  }

  // MARK: Validation

  private func validated(_ schedule: ServiceSchedule) async throws -> ServiceSchedule {
    var schedule = schedule
    guard Self.isIdentifier(schedule.id), let name = Self.cleanName(schedule.name) else { throw ScheduleError.invalidSchedule }
    schedule.name = name
    guard !schedule.when.weekdays.isEmpty else { throw ScheduleError.invalidSchedule }
    switch schedule.when.time {
    case let .clock(hour, minute):
      guard (0...23).contains(hour), (0...59).contains(minute) else { throw ScheduleError.invalidSchedule }
    case let .sunrise(offset), let .sunset(offset):
      guard abs(offset.components.seconds) <= Int64(ServiceSchedule.longestOffsetSeconds), offset.components.attoseconds == 0 else { throw ScheduleError.invalidSchedule }
      guard settings.location != nil else { throw ScheduleError.locationMissing }
    }
    guard timeZone != nil else { throw ScheduleError.timeZoneUnavailable }
    try await check(schedule.action, as: ScheduleError.invalidSchedule)
    return schedule
  }

  private func validated(_ timer: ServiceTimer) async throws -> ServiceTimer {
    var timer = timer
    guard Self.isIdentifier(timer.id), let name = Self.cleanName(timer.name), (1...ServiceTimer.longestDelaySeconds).contains(timer.delaySeconds) else { throw ScheduleError.invalidTimer }
    timer.name = name
    try await check(timer.action, as: ScheduleError.invalidTimer)
    return timer
  }

  /// Checks an action against the cached devices: the device is known, and offers the control.
  private func check(_ action: ScheduledAction, as invalid: ScheduleError) async throws {
    if case let .on(level) = action.kind, let level, !(0...100).contains(level) { throw invalid }
    let devices = try await host.devices()
    guard let device = devices.first(where: { $0.address == action.device }) else { throw ScheduleError.unknownDevice }
    guard device.canTurnOnAndOff else { throw ScheduleError.unsupportedAction }
    if case let .on(level) = action.kind, level != nil, !device.canDim { throw ScheduleError.unsupportedAction }
  }

  private static func isIdentifier(_ text: String) -> Bool {
    (1...ServiceSchedule.longestTextLength).contains(text.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
  }

  private static func cleanName(_ text: String) -> String? {
    let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...ServiceSchedule.longestTextLength).contains(name.count), !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
    return name
  }

  // MARK: Saving

  private func save(schedules: [ServiceSchedule]? = nil, timers: [RunningTimer]? = nil, checkedThrough: Date? = nil) async throws {
    guard let store = configuration.store else { return }
    let stored = StoredSchedules(
      schedules: schedules ?? scheduleList,
      timers: (timers ?? timerList).map(storedTimer),
      checkedThrough: checkedThrough ?? self.checkedThrough,
      settings: settings
    )
    do { try await store.save(stored) } catch { throw ScheduleError.notSaved }
  }

  private func storedTimer(_ running: RunningTimer) -> StoredTimer {
    StoredTimer(timer: running.timer, remainingSeconds: max(.zero, running.deadline - elapsed.now).inSeconds)
  }

  /// The moment to store as looked through at `time`: just short of the earliest run that is due and not yet
  /// taken, so a restart still handles it and nothing timed well before it. A pass takes every due run at once,
  /// so the last moment is past none of them, and this never goes back behind it.
  private func moment(_ time: Date, ahead runs: [String: Date]) -> Date {
    guard let pending = runs.values.filter({ $0 <= time }).min() else { return time }
    // The store keeps whole seconds.
    let short = pending.addingTimeInterval(-1)
    return checkedThrough.map { max($0, short) } ?? short
  }

  // MARK: Running

  /// Looks for what is due, then sleeps until the next run, a timer, an edit or 30 seconds pass, until canceled.
  /// On the way out it saves the time every timer has left, so the next run picks up where this one stopped.
  func run() async {
    try? await load()
    while !Task.isCancelled {
      await tick()
      do { try await sleepUntilNeeded() } catch { break }
    }
    // A scheduler that never read the store holds nothing, and would replace a file since repaired with that.
    guard loaded else { return }
    await editing { try? await save(checkedThrough: moment(now(), ahead: nextRuns)) }
  }

  private func sleepUntilNeeded() async throws {
    var wait = Self.longestSleep
    let start = now()
    for schedule in scheduleList where schedule.isEnabled {
      guard let run = nextRuns[schedule.id] else { continue }
      wait = min(wait, Duration.seconds(max(0, run.timeIntervalSince(start))))
    }
    let current = elapsed.now
    for running in timerList { wait = min(wait, max(.zero, running.deadline - current)) }
    // A little past the moment, so what is due is due when the loop looks.
    let pause = max(wait, .milliseconds(1))
    let sleep = elapsed.sleep
    if isWoken {
      isWoken = false
      return
    }
    let (woken, endWait) = AsyncStream<Void>.makeStream()
    self.endWait = endWait
    defer { self.endWait = nil }
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { try await sleep(pause) }
      group.addTask {
        var iterator = woken.makeAsyncIterator()
        _ = await iterator.next()
      }
      _ = try await group.next()
      group.cancelAll()
    }
  }

  /// Has the loop look again at what is due, after a change.
  private func wake() {
    if let endWait { endWait.finish() } else { isWoken = true }
  }

  /// Handles every run and timer that is due.
  func tick() async {
    // A file that can't be read leaves the scheduler empty; a change reports why.
    try? await load()
    guard loaded else { return }
    await handleDueSchedules()
    await handleDueTimers()
  }

  /// What a pass found due for one schedule.
  private struct Due {
    let schedule: ServiceSchedule
    var runs: [Date] = []
    var missed = false
  }

  private func handleDueSchedules() async {
    // Lateness is judged from when the pass began, not from when an edit under way let it go on.
    let start = now()
    let due = await editing { await takeDue(at: start) }
    for item in due { await report(item, at: start) }
  }

  /// Moves every schedule past what is due and stores that, before anything is sent, so a change made while
  /// a command is out can't make it run twice.
  private func takeDue(at start: Date) async -> [Due] {
    var taken: [Due] = []
    for schedule in scheduleList where schedule.isEnabled {
      guard var next = nextRuns[schedule.id], next <= start else { continue }
      let allowance = TimeInterval(schedule.catchUp ? ServiceSchedule.catchUpSeconds : ServiceSchedule.onTimeSeconds)
      var due = Due(schedule: schedule)
      var following: Date? = next
      // A run's next is always after it, so no run repeats; a bound keeps a long stop from walking years of days.
      for _ in 0..<400 where next <= start {
        if start.timeIntervalSince(next) <= allowance { due.runs.append(next) } else { due.missed = true }
        following = nextRun(of: schedule, after: next)
        guard let later = following else { break }
        next = later
      }
      nextRuns[schedule.id] = following == nil ? nil : next
      taken.append(due)
    }
    guard !taken.isEmpty else { return [] }
    checkedThrough = start
    try? await save()
    return taken
  }

  /// Sends what is due and publishes what came of it.
  private func report(_ due: Due, at start: Date) async {
    let taken = due.schedule
    // A schedule removed, turned off or changed while an earlier command was out sends nothing.
    guard let schedule = scheduleList.first(where: { $0.id == taken.id }), schedule.isEnabled, schedule.when == taken.when, schedule.action == taken.action else { return }
    if due.missed {
      await host.publish(ScheduleRun(source: .schedule, id: schedule.id, name: schedule.name, device: schedule.action.device, outcome: .missed, firedAt: start, nextRun: nextRuns[schedule.id]))
    }
    for _ in due.runs {
      let outcome = await send(schedule.action)
      await host.publish(ScheduleRun(source: .schedule, id: schedule.id, name: schedule.name, device: schedule.action.device, outcome: outcome, firedAt: start, nextRun: nextRuns[schedule.id]))
    }
  }

  private func handleDueTimers() async {
    let due = await editing { await takeDueTimers() }
    for running in due {
      let outcome = await send(running.timer.action)
      await host.publish(ScheduleRun(source: .timer, id: running.timer.id, name: running.timer.name, device: running.timer.action.device, outcome: outcome, firedAt: now(), nextRun: nil))
    }
  }

  private func takeDueTimers() async -> [RunningTimer] {
    let current = elapsed.now
    let due = timerList.filter { $0.deadline <= current }
    guard !due.isEmpty else { return [] }
    timerList.removeAll { running in due.contains { $0.timer.id == running.timer.id } }
    // The timer is stored as gone before it fires, so a restart can't fire it again. A save that fails
    // still fires it: the person asked for the action, and the next edit stores the list again.
    try? await save()
    return due
  }

  /// Sends an action once. Whatever goes wrong is the outcome; nothing is repeated.
  private func send(_ action: ScheduledAction) async -> ScheduleRun.Outcome {
    do {
      _ = try await host.execute(action.command)
      return .acknowledged
    } catch ServiceControlError.modemUnavailable(let cause) {
      return .unavailable(cause)
    } catch let error as ServiceControlError {
      return .refused(error)
    } catch {
      return .unknown
    }
  }
}

/// A clock's elapsed time since it was made, and its sleep, without the clock's instant type.
struct ElapsedClock: Sendable {
  private let measure: @Sendable () -> Duration
  let sleep: @Sendable (Duration) async throws -> Void

  /// The time that has passed since this value was made.
  var now: Duration { measure() }

  init<C: Clock<Duration>>(_ clock: C) {
    let origin = clock.now
    measure = { origin.duration(to: clock.now) }
    sleep = { try await clock.sleep(for: $0) }
  }
}

private extension Duration {
  /// The duration in seconds, as a fraction.
  var inSeconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
