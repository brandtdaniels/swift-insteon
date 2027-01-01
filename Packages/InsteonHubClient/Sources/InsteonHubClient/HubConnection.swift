import Foundation
import InsteonModem
import InsteonNetworking
import InsteonProtocol

/// A `ModemConnection` to the modem inside a Hub 2245 or Hub 2242.
///
/// Writes go to the Hub as HTTP requests, and the Hub's reply buffer is polled for the bytes
/// the modem sends back. Drive it with a `Modem` to get the same pacing, retries and stream of
/// replies as a modem on a USB or serial port:
///
/// ```swift
/// let hub = Hub(endpoint: HubEndpoint(host: "192.168.1.20"), user: username, password: password)
///
/// try await Modem.withConnection(HubConnection(hub: hub)) { modem in
///   try await modem.send(.getModemInfo)
/// }
/// ```
///
/// Polling happens only while the stream from ``HubConnection/receive()`` is being read, in the
/// reading task, so it stops when that task is canceled.
///
/// Requests to the Hub go one at a time, and the first one clears the Hub's buffer so replies
/// from before the connection was made are ignored. Each write first reads the bytes that
/// arrived since the last poll, which the stream then delivers ahead of the command's reply,
/// and then clears the buffer, so a command the Hub didn't run wouldn't be answered by an
/// earlier exchange. Bytes that arrive between that read and the command are lost.
///
/// A poll that fails, for example because a request timed out, is tried again at the next
/// interval. The stream fails after ``HubConnection/defaultFailureLimit`` failed polls in a
/// row by default, counting a 5xx status as a failed poll, or at once if the Hub answers with
/// any other error status. Each request waits
/// ``Hub/requestTimeout``, so with the defaults a Hub that stops answering fails the stream in
/// about 16 seconds: three requests of 5 seconds and the intervals between them.
///
/// Once the Hub has answered a request, a later request that times out or can't reach it
/// fails with ``HubStoppedAnswering``, which keeps the HTTP client's error, since a Hub that
/// answered is busy rather than gone. Until then, such a request fails with the HTTP client's
/// error itself.
///
/// The first time the Hub answers `401 Unauthorized` or `403 Forbidden`, which means it
/// rejected the credentials, the connection stops sending: every later write and poll fails
/// with the same ``HubError/unexpectedStatus(_:)`` without a request, so the rejected
/// credentials go to the Hub only once.
public actor HubConnection: ModemConnection {

  /// How often the Hub's buffer is read by default: every half second.
  public static let defaultPollInterval: Duration = .milliseconds(500)

  /// How many polls in a row can fail by default before the stream fails: 3.
  public static let defaultFailureLimit = 3

  private let hub: Hub

  private let pollInterval: Duration

  private let clock: any Clock<Duration>

  private let failureLimit: Int

  private let onPollSucceeded: (@Sendable () async -> Void)?

  private var cursor = HubBufferCursor()

  private var hasClearedBuffer = false

  /// Whether the Hub has answered a request on this connection.
  private var hasAnswered = false

  /// The status the Hub rejected the credentials with, `401` or `403`, once it has; no
  /// request is sent after that.
  private var rejectedStatus: Int?

  /// Bytes read before a write that the stream hasn't delivered yet.
  private var unreadBytes: [UInt8] = []

  /// How many polls in a row have failed for the stream being read.
  private var failedPolls = 0

  private var requests = TurnQueue()

  /// The stream that has read the buffer at least once, so its next read waits for the interval.
  private var polledStream: Int?

  private nonisolated let streams = StreamCounter()

  /// Creates a connection to a Hub's modem.
  ///
  /// - Parameters:
  ///   - hub: The Hub to talk to.
  ///   - pollInterval: How long to wait between reads of the Hub's buffer. Defaults to
  ///     ``HubConnection/defaultPollInterval``. Keep it well under the modem's answer timeout: a
  ///     message that spans two polls further apart than that is taken for a stalled one.
  ///   - failureLimit: How many polls in a row can fail before the stream fails. At least 1.
  ///     Defaults to ``HubConnection/defaultFailureLimit``.
  ///   - clock: The clock that times polling. Defaults to a `ContinuousClock`; tests can pass a
  ///     clock they control.
  ///   - onPollSucceeded: Called each time a poll of the Hub's buffer is answered, whether or not
  ///     it brought bytes, so a host can tell a quiet Hub from one that has stopped answering.
  ///     It runs in the task reading the stream, so a slow call delays the next poll. Defaults to
  ///     `nil`, which reports nothing.
  public init(
    hub: Hub,
    pollInterval: Duration = HubConnection.defaultPollInterval,
    failureLimit: Int = HubConnection.defaultFailureLimit,
    clock: any Clock<Duration> = ContinuousClock(),
    onPollSucceeded: (@Sendable () async -> Void)? = nil
  ) {

    self.hub = hub
    self.pollInterval = pollInterval
    self.failureLimit = max(1, failureLimit)
    self.clock = clock
    self.onPollSucceeded = onPollSucceeded

  }

  /// Sends bytes to the Hub's modem.
  ///
  /// - Parameter bytes: The bytes to send.
  /// - Throws: ``HubError`` if the Hub rejected the request, ``HubStoppedAnswering`` if the
  ///   Hub answered an earlier request but not this one, or the HTTP client's error.
  public func write(_ bytes: [UInt8]) async throws {

    try await beginRequest()
    defer { requests.release() }

    do {

      try checkNotRejected()
      try await clearBufferIfNeeded()

      // The Hub starts its buffer over for each command, so keep what arrived since the last
      // poll. If the buffer can't be read, the command still goes out, unless the Hub rejected
      // the credentials.
      do {

        let buffer: HubBuffer = try await hub.readBuffer()
        hasAnswered = true
        unreadBytes += Self.collapsingNAKRun(advanceCursor(to: buffer))

      } catch {

        if Self.isRejection(error) {

          throw error

        }

      }

      // Canceling the read above is swallowed with its other errors, so check before writing.
      try Task.checkCancellation()

      // Clear the buffer, so nothing read after the command is older than it. The Hub starts
      // its buffer over for a command it runs. A command it answered without running, which is
      // inferred and unverified, would leave the last exchange to be read again, such as the
      // report of an earlier link. If the clear isn't confirmed, the command isn't sent, and
      // the next request clears again, since where the buffer stands isn't known. Bytes that
      // arrive between the read and the command are lost. The next reply is read from the start
      // even if the command's request fails, since the Hub may have received it anyway.
      hasClearedBuffer = false
      try await clearBufferIfNeeded()
      try Task.checkCancellation()

      try await hub.write(bytes)
      hasAnswered = true

    } catch {

      noteRejection(error)

      throw classified(error)

    }

  }

  /// Returns the bytes the Hub's modem sends, polling the Hub's buffer as the stream is read.
  ///
  /// The buffer is read once right away, then once per poll interval, in the task reading the
  /// stream. Calling this again replaces the previous stream, which finishes at its next poll
  /// and leaves any bytes it was reading to the new one. The stream finishes when the
  /// reading task is canceled, or with an error if the Hub answers with an error status or too
  /// many polls in a row fail. A poll that gets no answer after the Hub has answered an earlier
  /// request fails with ``HubStoppedAnswering``.
  ///
  /// - Returns: A stream of received byte chunks.
  public nonisolated func receive() -> AsyncThrowingStream<[UInt8], any Error> {

    let id = streams.next()

    return AsyncThrowingStream(unfolding: { try await self.nextChunk(forStream: id) })

  }

  // MARK: - Polling

  /// Polls until the buffer has new bytes, or returns `nil` once a newer stream replaces this
  /// one or the reading task is canceled.
  private func nextChunk(forStream id: Int) async throws -> [UInt8]? {

    do {

      while streams.isLatest(id) {

        if polledStream == id {

          try await clock.sleep(for: pollInterval)

        } else {

          polledStream = id
          failedPolls = 0

        }

        guard streams.isLatest(id) else {

          break

        }

        do {

          let received = try await readNewBytes()

          guard streams.isLatest(id) else {

            // A newer stream replaced this one during the read, so the bytes are its to deliver.
            unreadBytes = received + unreadBytes

            break

          }

          failedPolls = 0

          await onPollSucceeded?()

          if !received.isEmpty {

            return received

          }

        } catch {

          // A replaced stream's failure doesn't count against the stream that replaced it.
          guard streams.isLatest(id) else {

            break

          }

          failedPolls += 1

          guard Self.isTransient(error), failedPolls < failureLimit else {

            throw error

          }

        }

      }

      return nil

    } catch {

      // Canceling the reading task ends the stream rather than failing it, whether the
      // cancellation interrupted the wait between polls or a request to the Hub.
      if error is CancellationError || Task.isCancelled {

        return nil

      }

      throw error

    }

  }

  private func readNewBytes() async throws -> [UInt8] {

    try await beginRequest()
    defer { requests.release() }

    do {

      try checkNotRejected()
      try await clearBufferIfNeeded()

      let buffer: HubBuffer = try await hub.readBuffer()
      hasAnswered = true

      let received = unreadBytes + Self.collapsingNAKRun(advanceCursor(to: buffer))
      unreadBytes = []

      return received

    } catch {

      noteRejection(error)

      throw classified(error)

    }

  }

  /// The error to throw for a failed request: ``HubStoppedAnswering`` if the Hub gave no answer
  /// after answering an earlier request, or else the error itself.
  private func classified(_ error: any Error) -> any Error {

    guard hasAnswered, HubStoppedAnswering.isUnanswered(error) else {

      return error

    }

    return HubStoppedAnswering(underlyingError: error)

  }

  /// Throws the status the Hub rejected the credentials with, if it has, so no request is
  /// sent after a rejection.
  private func checkNotRejected() throws(HubError) {

    if let rejectedStatus {

      throw .unexpectedStatus(rejectedStatus)

    }

  }

  /// Remembers the Hub rejecting the credentials, the first time it does.
  private func noteRejection(_ error: any Error) {

    if rejectedStatus == nil, let hubError = error as? HubError, case let .unexpectedStatus(status) = hubError, status == 401 || status == 403 {

      rejectedStatus = status

    }

  }

  /// Whether an error is the Hub rejecting the credentials: `401 Unauthorized` or
  /// `403 Forbidden`.
  private static func isRejection(_ error: any Error) -> Bool {

    switch error {
    case HubError.unexpectedStatus(401), HubError.unexpectedStatus(403):
      true
    default:
      false
    }

  }

  /// Whether a failed poll is worth trying again: anything but a rejection or other 4xx
  /// answer from the Hub, a request the HTTP client refused, such as one a proxy would carry,
  /// or cancellation. A 5xx status counts as a busy Hub, like a timeout.
  private static func isTransient(_ error: any Error) -> Bool {

    switch error {
    case let HubError.unexpectedStatus(status):
      (500...599).contains(status)
    case HubError.invalidEndpoint, is HTTPClientError, is CancellationError:
      false
    default:
      true
    }

  }

  /// The bytes new since the last read, traced with the buffer's end and how the cursor read it.
  private func advanceCursor(to buffer: HubBuffer) -> [UInt8] {

    let (bytes, step) = cursor.advanceReporting(to: buffer)

    hub.wireTrace?.trace(.hubBuffer(endIndex: buffer.endIndex, step: step), bytes, at: .now)

    return bytes

  }

  private func clearBufferIfNeeded() async throws {

    guard !hasClearedBuffer else {

      return

    }

    try await hub.clearBuffer()
    hasAnswered = true
    cursor.reset()
    hasClearedBuffer = true

  }

  /// Some Hubs fill the buffer with NAKs in place of a rejected command's echo. Passes such a
  /// run on as a single lone NAK, which `Modem` reads as the rejection and retries.
  private static func collapsingNAKRun(_ bytes: [UInt8]) -> [UInt8] {

    let negativeAcknowledgment = ControlByte.negativeAcknowledgment

    guard bytes.count > 1, bytes.allSatisfy({ $0 == negativeAcknowledgment }) else {

      return bytes

    }

    return [negativeAcknowledgment]

  }

  // MARK: - One request at a time

  private func beginRequest() async throws {

    if let ticket = requests.request() {

      for await _ in ticket.handoff {}

      guard requests.settle(ticket) else {

        throw CancellationError()

      }

    }

    if Task.isCancelled {

      requests.release()

      throw CancellationError()

    }

  }

}

/// Numbers the streams returned by ``HubConnection/receive()`` so the newest one can be told
/// apart synchronously.
private final class StreamCounter: @unchecked Sendable {

  // `lock` guards `latest`.
  private let lock = NSLock()

  private var latest = 0

  func next() -> Int {

    lock.withLock {

      latest += 1

      return latest

    }

  }

  func isLatest(_ id: Int) -> Bool {

    lock.withLock { latest == id }

  }

}
