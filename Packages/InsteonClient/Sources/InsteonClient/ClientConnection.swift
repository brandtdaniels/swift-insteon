import Foundation
import InsteonProtocol
import InsteonService

/// One connection to a service, over whichever of its paths answers first.
///
/// It tries its paths in order, keeps the one that opens, and gives the same calls whichever it
/// is, so a person on the local network and a person away use it the same way.
///
/// A call walks the paths, each at most once. A read that loses its path is asked once more on the
/// same path before the path is dropped, since one lost answer says little about it. A command that
/// may have been sent is never asked again: it throws ``ConnectionError/interrupted(path:)``, the
/// path is dropped, and the next call opens one afresh. A path that can prove nothing was sent, one
/// that refused the credential and one whose credential has too low a scope are passed over for both
/// kinds of call, since nothing was done. The error says what happened on the paths: a loss, then a
/// scope that is too low, then a refusal on every path that was tried, then the reasons paths were
/// not reached. The calls of every path the connection stops using are closed.
public actor ClientConnection: DeviceQuerying, DeviceCommanding {

  private let paths: [any ConnectionPath]
  private let skipped: [PathFailure]
  private var open: (index: Int, generation: Int, calls: any ConnectionCalls)?
  private var generations = 0
  private let linkKeys = AttemptKeys()
  private let settingKeys = AttemptKeys()
  nonisolated let retryDelays: [Duration]
  nonisolated let clock: any Clock<Duration>

  /// The name of the path in use, or `nil` before the first call and after a path is lost.
  public var currentPath: String? { open.map { paths[$0.index].name } }

  /// Creates a connection over paths, the most preferred first.
  ///
  /// - Parameters:
  ///   - paths: The paths to try.
  ///   - skipped: Routes that were left out and why, reported when no path is reached.
  ///   - retryDelays: How long events wait before each reconnect after a loss, the first for the
  ///     first loss and each later one for the next failure in a row. The last repeats. An event
  ///     restores the first.
  ///   - clock: Times those waits. A test passes one it controls.
  public init(
    paths: [any ConnectionPath],
    skipped: [PathFailure] = [],
    retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10), .seconds(30)],
    clock: any Clock<Duration> = ContinuousClock()
  ) {
    self.paths = paths
    self.skipped = skipped
    // A delay of zero or less would reconnect in a tight loop: wait at least a millisecond.
    self.retryDelays = retryDelays.isEmpty ? [.seconds(1)] : retryDelays.map { Swift.max($0, .milliseconds(1)) }
    self.clock = clock
  }

  /// The service's numbered events, resuming after `cursor`, kept across lost paths.
  ///
  /// The subscription goes through the path in use. When it is lost, the connection waits, reaches
  /// a path again through the ordered paths, and resumes after the last cursor the client saw. A
  /// `SequencedItem.gap` means the service can't replay what was missed: refresh what
  /// is displayed. Reading ends when the reading task is canceled, or by throwing a
  /// ``ConnectionError`` when every path refuses the credential or its scope is too low.
  ///
  /// - Parameter cursor: The last position the client saw, or `nil` to start at the present.
  public nonisolated func sequencedEvents(after cursor: EventCursor? = nil) -> ConnectionEvents {
    ConnectionEvents(connection: self, start: cursor)
  }

  /// The service's events, kept across lost paths, without the numbering. A
  /// ``ClientEvent/refresh(_:)`` says the client missed events: refresh what is displayed.
  public nonisolated func events() -> ClientEvents {
    ClientEvents(base: sequencedEvents(after: nil))
  }

  /// Subscribes through the path in use, or the first that opens.
  func subscribe(after cursor: EventCursor?) async throws -> (events: SequencedEvents, generation: Int, path: String) {
    let (events, generation, path) = try await performTagged(retryable: true) { try await $0.sequencedEvents(after: cursor) }
    return (events, generation, path)
  }

  /// Drops the path a subscription was on, if it is still the one in use.
  func lost(_ generation: Int) async { await drop(generation) }

  public func devices() async throws -> [ServiceDevice] {
    try await perform(retryable: true) { try await $0.devices() }
  }

  public func execute(_ command: ServiceCommand) async throws -> CommandReceipt {
    try await perform(retryable: false) { try await $0.execute(command) }
  }

  /// The scenes the service lists from the ALL-Link databases it holds. Nothing is sent to hardware,
  /// so a device with no copy is listed as unreadable. Read again on a lost path like any read.
  public func scenes() async throws -> SceneList {
    try await perform(retryable: true) { try await $0.scenes() }
  }

  /// Asks the service to read the ALL-Link databases of the modem and each device from the hardware,
  /// and answers the list it then holds. The read can take a long time and holds the service's one
  /// admission gate, so a refresh that may have reached the service is never asked again: it throws
  /// ``ConnectionError/interrupted(path:)``, and the caller lists the scenes to see what was read.
  public func refreshScenes() async throws -> SceneList {
    try await perform(retryable: false) { try await $0.refreshScenes() }
  }

  /// Runs a scene the modem controls, sending its group one Light On at full level or one Light Off.
  ///
  /// A run that may have been sent is never asked again by the connection. The call carries an
  /// idempotency key, one per call unless the caller passes its own, so the service answers a repeat
  /// of the same key with the recorded answer and sends nothing. A caller that lost the answer asks
  /// again with the same key: ``ConnectionError/interrupted(path:)`` and
  /// ``ConnectionError/outcomeUnknown(sent:)`` mean the lights may have changed. A successful answer
  /// that can't be read is ``ConnectionError/outcomeUnknown(sent:)`` with `sent` true, not a bad
  /// response: the service ran the scene.
  ///
  /// - Parameters:
  ///   - number: The scene's ALL-Link group number, from 1 through 254.
  ///   - action: What to tell the scene.
  ///   - idempotencyKey: One token of 1 through 128 characters from A-Z, a-z, 0-9 and `.`, `_`, `~`,
  ///     `:`, `-`, or `nil` to make one for this call.
  public func runScene(_ number: Int, action: SceneAction, idempotencyKey: String? = nil) async throws -> SceneRunReceipt {
    let key = idempotencyKey ?? UUID().uuidString
    return try await perform(retryable: false) { try await $0.runScene(number, action: action, idempotencyKey: key) }
  }

  /// Acknowledges a notice of a rule that repeats until acknowledged, which stops its reminders until the next
  /// occurrence. Nothing is sent to hardware, and the call is sent once.
  ///
  /// - Parameter notification: The notice being answered, from ``events()``.
  /// - Returns: `false` when there was nothing to acknowledge, such as a notice from an earlier occurrence.
  /// - Throws: ``ConnectionError/invalidNotificationRule`` for an identifier no rule can have, before anything is sent.
  public func acknowledge(_ notification: ServiceNotification) async throws -> Bool {
    let ruleID = notification.ruleID
    let isName = ruleID.allSatisfy { $0.isLetter || $0.isNumber || "-_.".contains($0) }
    guard isName, !ruleID.isEmpty, ruleID != ".", ruleID != ".." else { throw ConnectionError.invalidNotificationRule }
    return try await perform(retryable: false) { try await $0.acknowledgeNotification(ruleID: ruleID, noticedAt: notification.firedAt) }
  }

  /// Asks what adding and removing a scene's members would write. Nothing is written and nothing is
  /// sent to hardware: the service plans from the ALL-Link databases it holds. It is read like any
  /// read, so a lost path is asked once more on the same path. It needs a credential with the `admin`
  /// scope, and one without it throws ``ConnectionError/forbidden(path:)``.
  ///
  /// - Parameters:
  ///   - scene: The scene's ALL-Link group number, from 1 through 254.
  ///   - add: The devices to add, with what each answers the scene with.
  ///   - remove: The devices to remove.
  public func planSceneMembership(scene: Int, add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) async throws -> SceneMembershipPlan {
    try await perform(retryable: true) { try await $0.planSceneMembership(scene: scene, add: add, remove: remove) }
  }

  /// Writes a plan's ALL-Link records, once consent names the plan.
  ///
  /// An apply that may have reached the service is never asked again by the connection: it throws
  /// ``ConnectionError/interrupted(path:)``, the path is dropped, and the next call opens one afresh.
  /// The call carries an idempotency key, one per call unless the caller passes its own, so the service
  /// answers a repeat of the same key with the recorded answer and writes nothing. A caller that lost the
  /// answer asks again with the same key, and reads the scenes before it plans again.
  /// ``ConnectionError/interrupted(path:)`` and ``ConnectionError/outcomeUnknown(sent:)`` mean records
  /// may have been written. A successful answer that can't be read is ``ConnectionError/outcomeUnknown(sent:)``
  /// with `sent` true, not a bad response. A plan that stopped partway is not an error: it is a
  /// ``SceneMembershipOutcome`` whose result is ``SceneMembershipOutcome/Result/incomplete``. It needs
  /// a credential with the `admin` scope, and one without it throws ``ConnectionError/forbidden(path:)``.
  ///
  /// - Parameters:
  ///   - scene: The scene's ALL-Link group number, which the plan must be for.
  ///   - planId: The plan's identifier.
  ///   - consent: What the person agreed to, from ``SceneMembershipPlan/consent``.
  ///   - idempotencyKey: One token of 1 through 128 characters from A-Z, a-z, 0-9 and `.`, `_`, `~`,
  ///     `:`, `-`, or `nil` to make one for this call.
  public func applySceneMembership(scene: Int, planId: String, consent: SceneMembershipConsent, idempotencyKey: String? = nil) async throws -> SceneMembershipOutcome {
    let key = idempotencyKey ?? UUID().uuidString
    return try await perform(retryable: false) { try await $0.applySceneMembership(scene: scene, planId: planId, consent: consent, idempotencyKey: key) }
  }

  /// Asks what adding a device to the network or removing it would write. Nothing is written and nothing is
  /// sent to hardware: the service plans from the ALL-Link databases it holds. It is read like any read, so a
  /// lost path is asked once more on the same path. It needs a credential with the `admin` scope, and one without
  /// it throws ``ConnectionError/forbidden(path:)``.
  ///
  /// - Parameters:
  ///   - action: Whether to link the device or remove its links.
  ///   - device: The device's address.
  ///   - cascade: Whether a removal also takes the device out of the scenes the modem controls. A cascade for an addition
  ///     throws ``ConnectionError/invalidLinkRequest`` before any path is asked.
  public func planLink(action: DeviceLinkAction, device: InsteonAddress, cascade: Bool) async throws -> DeviceLinkPlan {
    try action.checkCascade(cascade)
    return try await perform(retryable: true) { try await $0.planLink(action: action, device: device, cascade: cascade) }
  }

  /// Writes a link plan's ALL-Link records, once consent names the plan.
  ///
  /// An apply that may have reached the service is never asked again by the connection: it throws
  /// ``ConnectionError/interrupted(path:)``, the path is dropped, and the next call opens one afresh. The call
  /// carries an idempotency key. The connection makes one key for an apply and keeps it while the answer is lost, so
  /// asking again for the same plan and consent after ``ConnectionError/interrupted(path:)`` or
  /// ``ConnectionError/outcomeUnknown(sent:)`` carries the same key and the service answers with the recorded
  /// answer and writes nothing. A different plan, or different consent, never shares a key. A caller that keeps its
  /// own keys passes one.
  ///
  /// A plan that stopped partway is not an error: it is a ``DeviceLinkOutcome`` whose result is
  /// ``SceneMembershipOutcome/Result/incomplete``. Its ``DeviceLinkOutcome/steps`` say which records were written.
  /// A successful answer that can't be read is ``ConnectionError/outcomeUnknown(sent:)`` with `sent` true, not a bad
  /// response. It needs a credential with the `admin` scope, and one without it throws
  /// ``ConnectionError/forbidden(path:)``.
  ///
  /// - Parameters:
  ///   - planId: The plan's identifier, from ``DeviceLinkPlan/id``.
  ///   - consent: What the person agreed to, from ``DeviceLinkPlan/consent``.
  ///   - idempotencyKey: One token of 1 through 128 characters from A-Z, a-z, 0-9 and `.`, `_`, `~`,
  ///     `:`, `-`, or `nil` to use the key of this apply.
  public func applyLink(planId: String, consent: DeviceLinkConsent, idempotencyKey: String? = nil) async throws -> DeviceLinkOutcome {
    let attempt = "\(planId)\n\(consent.writeLinkRecords)\n\(consent.readFingerprint)"
    return try await linkKeys.run(attempt: attempt, idempotencyKey: idempotencyKey) { key in
      try await self.perform(retryable: false) { try await $0.applyLink(planId: planId, consent: consent, idempotencyKey: key) }
    }
  }

  /// Reads a device's settings: what the catalog says it has, with the value the device reports for each. A setting the
  /// device did not report has no value. The service asks the device while it holds its one admission gate, so the call
  /// can take a while, and a read that may have reached the service is never asked again on the same path: asking
  /// again while the first still runs would be refused as busy. A read that loses its path throws
  /// ``ConnectionError/interrupted(path:)`` and the next call opens a path afresh. It writes nothing. A read that
  /// succeeds frees the key of any write to this device whose answer was lost, since the caller has seen what the
  /// device holds and the same write asked next is a new attempt. It needs a credential with the `control` scope, and
  /// one without it throws ``ConnectionError/forbidden(path:)``.
  ///
  /// - Parameter address: The device's address.
  public func deviceSettings(of address: InsteonAddress) async throws -> DeviceSettings {
    // Only the answers lost before this read began are freed: one lost while it was in flight may have landed afterward.
    let mark = await settingKeys.mark()
    let settings = try await perform(retryable: false) { try await $0.deviceSettings(of: address) }
    await settingKeys.forget(attemptsStartingWith: SettingAttempt.prefix(address: address), lostThrough: mark)
    return settings
  }

  /// Changes one of a device's settings and says whether the device then reported the value asked for.
  ///
  /// A write that may have reached the service is never asked again by the connection. A path that is lost before the
  /// request is known to have been sent moves to the next path. Once it was sent, a lost answer from a service path
  /// throws ``ConnectionError/outcomeUnknown(sent:)`` and keeps the path; a path that can't say whether it was sent
  /// throws ``ConnectionError/interrupted(path:)``, and the path is dropped. The call carries an idempotency key. The
  /// connection makes one key for a device, setting, button and value and keeps it while the answer is lost, whether the
  /// call was interrupted, canceled or answered with something that couldn't be read, so asking again for the same write
  /// carries the same key and the service answers with the recorded answer and writes nothing. A successful
  /// ``deviceSettings(of:)`` of the device frees that key: the same write asked afterward is a new attempt. A different
  /// device, setting, button or value never shares a key. A caller that keeps its own keys passes one.
  ///
  /// ``ConnectionError/interrupted(path:)``, ``ConnectionError/outcomeUnknown(sent:)`` and cancellation mean the write
  /// may have reached the device: read the settings. A successful answer that can't be read is
  /// ``ConnectionError/outcomeUnknown(sent:)`` with `sent` true, not a bad response. A device that reported another
  /// value afterward is the error ``DeviceSettingNotChanged``, which carries that value, and is never returned as a
  /// result. It needs a credential with the `admin` scope, and one without it throws
  /// ``ConnectionError/forbidden(path:)``.
  ///
  /// - Parameters:
  ///   - address: The device's address.
  ///   - key: The setting's key from ``DeviceSettings/Entry/key``.
  ///   - value: The value as the listing shows it, such as `on` or `0.5 s`.
  ///   - button: The button or group, for a setting that is per button, or `nil`.
  ///   - idempotencyKey: One token of 1 through 128 characters from A-Z, a-z, 0-9 and `.`, `_`, `~`,
  ///     `:`, `-`, or `nil` to use the key of this write.
  public func setDeviceSetting(of address: InsteonAddress, key: String, value: String, button: Int? = nil, idempotencyKey: String? = nil) async throws -> DeviceSettingOutcome {
    try SettingAttempt.check(key: key)
    let attempt = SettingAttempt.name(address: address, key: key, value: value, button: button)
    return try await settingKeys.run(attempt: attempt, idempotencyKey: idempotencyKey) { idempotencyKey in
      try await self.perform(retryable: false) { try await $0.setDeviceSetting(of: address, key: key, value: value, button: button, idempotencyKey: idempotencyKey) }
    }
  }

  /// Closes the calls of the open path. The next call opens a path afresh.
  public func close() async {
    guard let old = open else { return }
    open = nil
    await old.calls.close()
  }

  /// What a call learned from the paths it tried.
  private struct Tally {
    var reasons: [PathFailure]
    var refused: [String] = []
    var unreachable = 0
    var unsupported: [String] = []
    var pathCount = 0
    var forbidden: ConnectionError?
    var lost: ConnectionError?

    /// The error for a call no path answered.
    var error: ConnectionError {
      if let lost { return lost }
      if let forbidden { return forbidden }
      if !refused.isEmpty, unreachable == 0 { return .unauthorized(paths: refused) }
      if !unsupported.isEmpty, unsupported.count == pathCount { return .unsupported(paths: unsupported) }
      return .noPathReached(reasons)
    }
  }

  /// Runs one call on the paths in order, each at most once.
  private func perform<Answer: Sendable>(retryable: Bool, _ operation: (any ConnectionCalls) async throws -> Answer) async throws -> Answer {
    try await performTagged(retryable: retryable, operation).0
  }

  /// Runs one call on the paths in order, each at most once, and says which opening answered and
  /// the name of its path.
  private func performTagged<Answer: Sendable>(retryable: Bool, _ operation: (any ConnectionCalls) async throws -> Answer) async throws -> (Answer, Int, String) {
    var tally = Tally(reasons: skipped)
    tally.pathCount = paths.count
    var passedOver: Set<Int> = []
    while let (index, generation, calls) = try await reach(passingOver: passedOver, tally: &tally) {
      passedOver.insert(index)
      let name = paths[index].name
      var attempts = retryable ? 2 : 1
      attempt: while attempts > 0 {
        attempts -= 1
        do {
          return (try await operation(calls), generation, name)
        } catch ConnectionPathError.notReached(let reason) {
          await drop(generation)
          tally.reasons.append(PathFailure(path: name, reason: reason))
          tally.unreachable += 1
          break attempt
        } catch ConnectionPathError.unauthorized {
          await drop(generation)
          tally.refused.append(name)
          tally.reasons.append(PathFailure(path: name, reason: "the credential was refused"))
          break attempt
        } catch ConnectionPathError.unsupported {
          // The path stays open for the calls it does carry, and isn't one that failed to answer.
          tally.reasons.append(PathFailure(path: name, reason: "the path doesn't carry this call"))
          tally.unsupported.append(name)
          break attempt
        } catch ConnectionPathError.forbidden {
          // The credential is good and the path is kept; another path may allow the call.
          tally.forbidden = .forbidden(path: name)
          break attempt
        } catch ConnectionPathError.interrupted {
          // A read is asked once more on a path that is still the open one; a command never.
          if attempts > 0, open?.generation == generation { continue attempt }
          await drop(generation)
          guard retryable else { throw ConnectionError.interrupted(path: name) }
          tally.lost = .interrupted(path: name)
          break attempt
        } catch ConnectionPathError.badResponse {
          await drop(generation)
          guard retryable else { throw ConnectionError.badResponse(path: name) }
          tally.lost = .badResponse(path: name)
          break attempt
        }
      }
    }
    throw tally.error
  }

  /// Drops the open path and closes its calls, if it is still the one a call used: another call may
  /// have replaced it since.
  private func drop(_ generation: Int) async {
    guard let old = open, old.generation == generation else { return }
    open = nil
    await old.calls.close()
  }

  /// The path in use, or the first that opens, leaving out paths this call has used. Returns `nil`
  /// when none is left.
  private func reach(passingOver passedOver: Set<Int>, tally: inout Tally) async throws -> (index: Int, generation: Int, calls: any ConnectionCalls)? {
    if let open, !passedOver.contains(open.index) { return open }
    for index in paths.indices where !passedOver.contains(index) {
      let path = paths[index]
      do {
        let calls = try await path.open()
        if let open, !passedOver.contains(open.index) {
          // Another call opened a path while this one did; keep that one and release this.
          await calls.close()
          return open
        }
        // A kept path that a call passed over is replaced: release it.
        if let old = open { await old.calls.close() }
        generations += 1
        open = (index, generations, calls)
        return (index, generations, calls)
      } catch ConnectionPathError.notReached(let reason) {
        tally.reasons.append(PathFailure(path: path.name, reason: reason))
        tally.unreachable += 1
      } catch ConnectionPathError.forbidden {
        tally.forbidden = tally.forbidden ?? .forbidden(path: path.name)
        tally.reasons.append(PathFailure(path: path.name, reason: "the credential's scope is too low for this path"))
      } catch ConnectionPathError.badResponse {
        tally.reasons.append(PathFailure(path: path.name, reason: "the path answered with something that isn't the service"))
        tally.unreachable += 1
      } catch ConnectionPathError.unauthorized {
        // A refusal on one path says nothing about another: each uses its own credential.
        tally.refused.append(path.name)
        tally.reasons.append(PathFailure(path: path.name, reason: "the credential was refused"))
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        // A path of another kind may fail in any way; it is that path's failure, not the search's.
        tally.reasons.append(PathFailure(path: path.name, reason: "the path failed to open"))
        tally.unreachable += 1
      }
    }
    return nil
  }

}
