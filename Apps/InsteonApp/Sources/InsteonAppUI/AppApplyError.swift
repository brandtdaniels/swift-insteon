import InsteonClient
import InsteonService

/// What the screens that apply a plan read from an error.
enum AppApplyError {
  /// Whether an error from an apply says nothing was written: the service's own refusals, which are all made before the
  /// first write, a typed error of a request that never left, and an answer that carries `sent: false`. An error with no
  /// sent flag, such as a lost connection or an unreachable path, says nothing about what the service did.
  static func sentNothing(_ error: any Error) -> Bool {
    switch error {
    case is ServiceControlError: true
    case let error as ConnectionError:
      switch error {
      case .invalidScene, .invalidMembership, .invalidBody, .invalidLinkRequest, .invalidSetting, .invalidNotificationRule, .idempotencyKeyReused: true
      case let .rejected(_, sent): !sent
      case let .outcomeUnknown(sent): !sent
      case .noPathReached, .unauthorized, .interrupted, .forbidden, .badResponse, .unsupported, .modemUnavailable: false
      }
    default: false
    }
  }

  /// Whether a refusal left the plan unusable, so a new plan for the same choices is the way on.
  static func planIsGone(_ error: any Error) -> Bool {
    switch error as? ServiceControlError {
    case .planExpired?, .unknownPlan?, .planStale?, .planAlreadyApplied?: true
    default: false
    }
  }

  /// What an error from a plan or an apply says, in words. `change` names what a person was changing.
  static func text(for error: any Error, change: String) -> String {
    guard let error = error as? ConnectionError else { return AppErrorText.message(for: error) }
    switch error {
    case .noPathReached: return "The service couldn't be reached."
    case .unauthorized: return "The service refused this device's credential. Pair this device again."
    case .forbidden: return "This device isn't allowed to \(change). It needs the admin credential."
    case .unsupported: return "This connection can't \(change)."
    case .interrupted, .badResponse: return "The connection was lost."
    case .modemUnavailable: return "The service can't reach its modem right now."
    case .invalidScene: return "That isn't a scene the service can change."
    case .invalidMembership: return "The service refused that change to the scene's members."
    case .invalidBody: return "The service couldn't read the request."
    case .invalidLinkRequest: return "The service doesn't take that link request."
    case .invalidSetting: return "The service doesn't take that setting change."
    case .invalidNotificationRule: return "That isn't a notice the service can acknowledge."
    case .idempotencyKeyReused: return "The service already used that request's key for a different request."
    case .outcomeUnknown: return "The service couldn't finish the request."
    case let .rejected(code, _): return "The service refused the request (\(code))."
    }
  }
}
