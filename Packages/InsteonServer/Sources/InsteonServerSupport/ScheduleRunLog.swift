import Foundation
import InsteonService
import Logging

/// Logs what came of each run of a schedule or a timer, which the event stream keeps only while the
/// server runs.
///
/// A record names the schedule by its identifier and never by its name or device.
enum ScheduleRunLog {
  static func log(_ event: ServiceEvent, to logger: Logger) {
    guard case let .schedule(run) = event else { return }
    var metadata: Logger.Metadata = [
      "schedule": "\(withoutAddresses(run.id))",
      "source": "\(run.source == .timer ? "timer" : "schedule")"
    ]
    let code: String
    switch run.outcome {
    case .acknowledged: code = "acknowledged"
    case .missed: code = "missed"
    case .unknown: code = "unknown"
    case let .unavailable(cause):
      code = "unavailable"
      metadata["cause"] = "\(cause)"
    case let .refused(refusal):
      code = "refused"
      metadata["cause"] = "\(refusal)"
    }
    metadata["code"] = "\(code)"
    logger.log(level: run.outcome == .acknowledged ? .info : .warning, "scheduled run", metadata: metadata)
  }

  /// A client chooses the identifier, so anything in it that could be a device's address is taken out:
  /// every run of hex digits and separators that holds six digits or more. That takes a date with
  /// it, which costs less than showing an address.
  static func withoutAddresses(_ id: String) -> String {
    // A page's identifier is a UUID, which holds no address.
    if id.hasPrefix("web-"), UUID(uuidString: String(id.dropFirst(4))) != nil { return id }
    let run = /[0-9A-Fa-f]+(?:[.\-_][0-9A-Fa-f]+)*/
    return id.replacing(run) { match in
      match.output.filter(\.isHexDigit).count >= 6 ? "@" : String(match.output)
    }
  }
}
