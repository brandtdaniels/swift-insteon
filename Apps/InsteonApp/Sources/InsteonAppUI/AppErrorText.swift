import InsteonClient
import InsteonCore
import InsteonService

/// What a screen says about an error from the network, in words for a person.
enum AppErrorText {

  /// What a screen was doing when the call failed. The words for a lost connection depend on it: a read that was lost
  /// changed nothing, and only the screen that edits settings can say to read the settings.
  enum Context {
    /// A call no screen has words for in particular.
    case general
    /// Reading a device's settings.
    case settingsRead
    /// Changing one of a device's settings.
    case settingsWrite
  }

  /// The words for an error that a network call can throw.
  static func message(for error: any Error, during context: Context = .general) -> String {
    if let message = InsteonErrorDescription.message(for: error) { return message }
    if let error = error as? ConnectionError, let message = connectionMessage(for: error, during: context) { return message }
    if error is DeviceSettingNotChanged { return "The device was sent the change and holds another value. Read its settings." }
    switch error as? ServiceControlError {
    case .busy?: return "The service is busy with another request. Try again."
    case .modemUnavailable?: return "The service can't reach its modem right now."
    case .notLinked?: return "That device isn't linked to the modem."
    case .notIdentified?: return "That device hasn't said what it is yet."
    case .unsupportedControl?: return "That device has no on and off control."
    case .invalidLevel?: return "That level isn't one the device can take."
    case .unknownDevice?: return "The service doesn't know that device."
    case .databasesUnavailable?: return "This network doesn't give out its ALL-Link databases."
    case .unknownScene?: return "The service holds no such scene."
    case .sceneEmpty?: return "That scene has no members."
    case .unknownPlan?, .planExpired?: return "That plan is gone. Plan again."
    case .planAlreadyApplied?: return "That plan was used. Plan again."
    case .deviceNotAnswering?: return "A device didn't answer. Try again."
    case .planNotApplicable?: return "That plan can't be applied."
    case .planStale?: return "A database differs from what the plan was made from. Refresh the scenes and plan again."
    case .consentRequired?, .consentMismatch?: return "Writing records needs consent that names the plan."
    case .settingsUnavailable?: return "This network doesn't give out device settings."
    case .unknownSetting?: return "That device has no such setting."
    case .settingNotWritable?: return "That setting can't be changed."
    case .settingValueRefused?: return "That setting doesn't take that value."
    case nil: return "The service couldn't be reached."
    }
  }

  /// The words for a connection error that says what became of a call, so a lost call is never told the service couldn't
  /// be reached, and one that may have changed something is never told nothing happened. Only a settings write says to
  /// read the settings, and only a settings read, which changes nothing, is told to try again.
  private static func connectionMessage(for error: ConnectionError, during context: Context) -> String? {
    switch (error, context) {
    case (.outcomeUnknown(sent: true), .settingsWrite), (.interrupted, .settingsWrite): "The change may have been made. Read the settings again to see."
    case (.outcomeUnknown(sent: true), _): "The change may have been made. Check its current state before trying again."
    case (.outcomeUnknown(sent: false), _): "The service couldn't finish the request. Nothing was sent."
    case (.interrupted, .settingsRead): "The connection was lost. Try again."
    // A command, a scene run or a link apply may already have taken effect when its connection was lost.
    case (.interrupted, .general): "The connection was lost. The change may have been made. Check its current state before trying again."
    case (.unauthorized, _): "The service no longer accepts this app's credential. Forget this network and pair again."
    case (.forbidden, _): "This pairing isn't allowed to do that. Ask for a pairing document with a wider scope."
    case (.modemUnavailable, _): "The service can't reach its modem right now."
    case (.badResponse, .settingsRead): "The service's answer couldn't be read. Try again."
    case (.badResponse, _): "The service's answer couldn't be read. If you were changing something, check its current state before trying again."
    case (.rejected(_, sent: true), _): "The service refused the request after sending something. Check the current state."
    case (.rejected(_, sent: false), _): "The service refused the request. Nothing was sent."
    case (.invalidSetting, _): "The service doesn't take that setting change."
    case (.idempotencyKeyReused, .settingsWrite): "Read the settings and try again."
    case (.idempotencyKeyReused, _): "The service refused that request. Try again."
    default: nil
    }
  }
}
