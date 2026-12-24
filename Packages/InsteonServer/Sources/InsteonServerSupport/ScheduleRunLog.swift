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

  /// A client chooses the identifier, so anything in it shaped like a device's address is taken out.
  static func withoutAddresses(_ id: String) -> String {
    id.replacingOccurrences(of: "(?<![0-9A-Za-z])[0-9A-Fa-f]{2}([.\\-_]?[0-9A-Fa-f]{2}){2}(?![0-9A-Za-z])", with: "@", options: .regularExpression)
  }
}
