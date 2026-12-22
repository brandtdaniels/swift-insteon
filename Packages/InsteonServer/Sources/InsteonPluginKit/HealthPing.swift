import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the service's health report says, as far as a health ping reads it.
public struct HealthReport: Sendable, Equatable {
  /// `starting`, `ready` or `degraded`, as the service wrote it.
  public let status: String
  /// Whether the service is connected to its Hub or modem.
  public let modemConnected: Bool
  /// Why the modem isn't connected, such as `hubUnreachable`, when the service says.
  public let cause: String?
  /// The seconds since the Hub last answered a poll, `nil` before the first answer and always for a serial modem.
  public let lastPollAgeSeconds: Int?

  /// Creates a report.
  public init(status: String, modemConnected: Bool, cause: String? = nil, lastPollAgeSeconds: Int? = nil) {
    self.status = status
    self.modemConnected = modemConnected
    self.cause = cause
    self.lastPollAgeSeconds = lastPollAgeSeconds
  }

  /// Whether the service is up and connected to its modem: the state a health ping vouches for, as long as
  /// the Hub's polls are recent too (see ``HealthPing``).
  public var isHealthy: Bool { status == "ready" && modemConnected }

  /// Reads the body of `GET /api/v1/health`, or returns `nil` when it isn't the contract's JSON.
  public init?(json: Data) {
    guard let body = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
          let status = body["status"] as? String,
          let modem = body["modem"] as? [String: Any],
          let connected = modem["connected"] as? Bool else { return nil }
    self.init(status: status, modemConnected: connected, cause: modem["cause"] as? String, lastPollAgeSeconds: body["lastPollAgeSeconds"] as? Int)
  }
}

/// Where a health ping reads the service's health.
public protocol HealthReading: Sendable {
  /// The service's health report.
  /// - Throws: A ``PluginError`` when the service doesn't answer, refuses the credential or answers something else.
  func health() async throws -> HealthReport
}

/// Reads `GET /api/v1/health` from the service with a `read` token. It sends nothing to the Hub or modem.
public struct ServiceHealthSource: HealthReading {
  private let service: ServiceClient

  /// Creates a source.
  /// - Parameter service: The service, with a `read` token.
  public init(service: ServiceClient) {
    self.service = service
  }

  public func health() async throws -> HealthReport {
    let response = try await service.send("GET", "/api/v1/health")
    if let failure = response.failure { throw failure }
    guard let report = HealthReport(json: response.body) else { throw PluginError.malformedResponse }
    return report
  }
}

/// Sends the ping that tells an outside monitor all is well.
public protocol PingSending: Sendable {
  /// Sends one ping, and throws when the monitor didn't take it.
  func ping() async throws
}

/// Why a ping didn't reach the monitor. A description never carries the address.
public enum PingError: Error, Equatable, Sendable, CustomStringConvertible {
  /// The monitor answered with a status outside 200 through 299.
  case rejected(status: Int)
  /// Nothing answered in time.
  case unreachable

  public var description: String {
    switch self {
    case let .rejected(status): "The monitor answered \(status)."
    case .unreachable: "The monitor didn't answer."
    }
  }
}

/// Pings a monitor's address with an empty `GET`, the form check-in monitors such as Healthchecks
/// accept. The address is a secret of its own: it appears in no description, error or report. A redirect
/// is never followed, so the address can't be sent on to another place, and is reported as rejected.
public struct HTTPPinger: PingSending, CustomStringConvertible, CustomDebugStringConvertible {
  private let url: URL
  private let session: URLSession

  /// Creates a pinger.
  /// - Parameters:
  ///   - url: The monitor's check-in address.
  ///   - timeout: How long one ping may take.
  public init(url: URL, timeout: Duration = .seconds(10)) {
    self.url = url
    let configuration = URLSessionConfiguration.ephemeral
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
    configuration.timeoutIntervalForRequest = seconds
    configuration.timeoutIntervalForResource = seconds
    session = URLSession(configuration: configuration, delegate: RefusingRedirects(), delegateQueue: nil)
  }

  /// Answers every redirect by not following it, so the redirect itself is the answer.
  private final class RefusingRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
      completionHandler(nil)
    }
  }

  public var description: String { "HTTPPinger" }
  public var debugDescription: String { description }

  public func ping() async throws {
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    let status: Int = try await withCheckedThrowingContinuation { continuation in
      session.dataTask(with: request) { _, response, _ in
        if let http = response as? HTTPURLResponse {
          continuation.resume(returning: http.statusCode)
        } else {
          continuation.resume(throwing: PingError.unreachable)
        }
      }.resume()
    }
    guard (200..<300).contains(status) else { throw PingError.rejected(status: status) }
  }
}

/// What a health ping tells its host, for a log or a test. It never carries a token or the monitor's address.
public enum HealthPingReport: Sendable, Equatable {
  /// The service was ready and connected to its modem, and the monitor took the ping.
  case pinged
  /// The service was ready and connected, but the ping didn't reach the monitor. The next check tries again.
  case pingFailed(PingError)
  /// The service answered but isn't ready or isn't connected to its modem, so no ping was sent.
  /// `cause` is the modem's cause when the service gave one.
  case withheld(status: String, cause: String?)
  /// The service says it is ready and connected, but the Hub hasn't answered a poll for this many seconds,
  /// so no ping was sent.
  case pollStale(ageSeconds: Int)
  /// The service couldn't be asked, so no ping was sent.
  case serviceUnavailable(PluginError)
}

/// A dead man's switch: pings an outside monitor while, and only while, the service is up and
/// connected to its Hub or modem.
///
/// Every `interval` it reads `GET /api/v1/health`. When the service is `ready`, its modem is
/// connected and, for a Hub, the last answered poll is no older than `stalePollLimit`, it pings the
/// monitor; otherwise it sends nothing. The service polls a Hub about twice a second, so an old poll
/// means the link is dead even before the service says so. The monitor alerts the person when the
/// pings stop, so the alert reaches them in the cases the service can't report itself: the service
/// stopped, the computer lost power or its network, or the Hub stayed away. How long a silence the
/// monitor allows is set on the monitor.
///
/// It never retries a ping between checks, and the service never waits for it.
public struct HealthPing<Source: HealthReading>: Sendable {
  private let source: Source
  private let pinger: any PingSending
  private let interval: Duration
  private let stalePollLimit: Int
  private let clock: any Clock<Duration>
  private let report: @Sendable (HealthPingReport) -> Void

  /// The shortest interval: one check a minute.
  public static var shortestInterval: Duration { .seconds(60) }
  /// The longest interval: one check a day.
  public static var longestInterval: Duration { .seconds(86_400) }

  /// Creates a health ping.
  /// - Parameters:
  ///   - source: The service's health.
  ///   - pinger: The monitor.
  ///   - interval: The time between checks, from ``shortestInterval`` through ``longestInterval``.
  ///   - stalePollLimit: The most seconds since the Hub's last answered poll that still counts as connected; 120 by default.
  ///   - clock: What the interval is waited on.
  ///   - report: Receives what happens, for a log.
  public init(
    source: Source,
    pinger: any PingSending,
    interval: Duration,
    stalePollLimit: Int = 120,
    clock: any Clock<Duration> = ContinuousClock(),
    report: @escaping @Sendable (HealthPingReport) -> Void = { _ in }
  ) {
    self.source = source
    self.pinger = pinger
    self.interval = min(max(interval, Self.shortestInterval), Self.longestInterval)
    self.stalePollLimit = stalePollLimit
    self.clock = clock
    self.report = report
  }

  /// Checks at once, then once every interval, until the task is canceled.
  ///
  /// - Throws: ``PluginError/unauthorized(status:code:)`` when the service refuses the token, because
  ///   waiting can't fix it, or `CancellationError`.
  public func run() async throws {
    while true {
      try Task.checkCancellation()
      try await check()
      try await clock.sleep(for: interval)
    }
  }

  /// Reads the service's health once and pings the monitor when it is healthy.
  /// - Throws: ``PluginError/unauthorized(status:code:)`` when the service refuses the token.
  public func check() async throws {
    let health: HealthReport
    do {
      health = try await source.health()
    } catch let error as PluginError {
      if case .unauthorized = error { throw error }
      report(.serviceUnavailable(error))
      return
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      report(.serviceUnavailable(.unreachable))
      return
    }
    guard health.isHealthy else {
      report(.withheld(status: health.status, cause: health.modemConnected ? nil : health.cause))
      return
    }
    if let age = health.lastPollAgeSeconds, age > stalePollLimit {
      report(.pollStale(ageSeconds: age))
      return
    }
    // The read can outlast a request to stop; a ping sent after it would vouch for a service going down.
    try Task.checkCancellation()
    do {
      try await pinger.ping()
      report(.pinged)
    } catch let error as PingError {
      report(.pingFailed(error))
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      report(.pingFailed(.unreachable))
    }
  }
}
