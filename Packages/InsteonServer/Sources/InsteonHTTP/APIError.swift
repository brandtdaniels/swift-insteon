import HTTPTypes
import InsteonService

/// The stable vocabulary of failures a client can branch on.
///
/// Every failure the server reports has one code, and the request log carries the same string, so
/// a client's report and the log line for it match. Each code has one HTTP status, except
/// ``requestRejected``, which reports the status the transport chose. ``sent`` says whether a
/// command that changes a device may have reached it.
enum APIErrorCode: String, CaseIterable, Sendable {
  case authenticationRequired
  case authenticationFailed
  case forbidden
  case invalidClient
  case unknownClient
  case clientLimitReached
  case clientsNotSaved
  case invalidNotificationRule
  case silenceNotWatchable
  case invalidDeviceName
  case deviceNamesNotSaved
  case unknownNotificationRule
  case notificationRuleLimitReached
  case notificationRulesNotSaved
  case invalidSchedule
  case invalidTimer
  case unknownSchedule
  case unknownTimer
  case scheduleLimitReached
  case timerLimitReached
  case schedulesNotSaved
  case locationNotConfigured
  case timeZoneUnavailable
  case invalidRouteRegistration
  case unknownRouteRegistration
  case routeRegistrationLimitReached
  case routeRegistrationsNotSaved
  case invalidAddress
  case invalidCommand
  case invalidIdempotencyKey
  case invalidLevel
  case invalidQuery
  case unknownDevice
  case invalidScene
  case invalidMembership
  case invalidLinkRequest
  case invalidBody
  case invalidSetting
  case unknownSetting
  case settingNotWritable
  case settingValueRefused
  case settingsUnavailable
  case unknownScene
  case sceneEmpty
  case unknownPlan
  case planExpired
  case planAlreadyApplied
  case planNotApplicable
  case planStale
  case consentRequired
  case consentMismatch
  case routeNotFound
  case apiMarkerMissing
  case formKeyInvalid
  case bodyTooLarge
  case unsupportedMediaType
  case requestRejected
  case idempotencyKeyReused
  case busy
  case notIdentified
  case notLinked
  case unsupportedControl
  case deviceRejected
  case modemRejected
  case modemUnavailable
  case databasesUnavailable
  case deviceNotAnswering
  case outcomeUnknown
  case settingNotChanged
  case canceled

  /// The status the code answers with.
  var status: HTTPResponse.Status {
    switch self {
    case .authenticationRequired, .authenticationFailed: .unauthorized
    case .invalidAddress, .invalidCommand, .invalidIdempotencyKey, .invalidLevel, .invalidQuery, .invalidClient, .invalidNotificationRule, .invalidRouteRegistration, .invalidSchedule, .invalidTimer, .invalidScene, .invalidMembership, .invalidLinkRequest, .invalidBody, .invalidSetting, .invalidDeviceName: .badRequest
    case .unknownPlan, .unknownSetting: .notFound
    case .planExpired: .gone
    case .unknownDevice, .routeNotFound, .unknownClient, .unknownNotificationRule, .unknownRouteRegistration, .unknownSchedule, .unknownTimer, .unknownScene: .notFound
    case .forbidden, .apiMarkerMissing, .formKeyInvalid: .forbidden
    case .bodyTooLarge: .contentTooLarge
    case .unsupportedMediaType: .unsupportedMediaType
    case .requestRejected: .badRequest
    case .busy, .planAlreadyApplied, .planStale, .notIdentified, .notLinked, .clientLimitReached, .notificationRuleLimitReached, .routeRegistrationLimitReached, .scheduleLimitReached, .timerLimitReached, .locationNotConfigured, .timeZoneUnavailable: .conflict
    case .clientsNotSaved, .notificationRulesNotSaved, .routeRegistrationsNotSaved, .schedulesNotSaved, .deviceNamesNotSaved: .internalServerError
    case .unsupportedControl, .deviceRejected, .idempotencyKeyReused, .databasesUnavailable, .sceneEmpty, .planNotApplicable, .consentRequired, .consentMismatch, .settingNotWritable, .settingValueRefused, .settingsUnavailable, .silenceNotWatchable: .unprocessableContent
    case .modemRejected, .modemUnavailable, .canceled: .serviceUnavailable
    case .deviceNotAnswering: .gatewayTimeout
    case .outcomeUnknown, .settingNotChanged: .badGateway
    }
  }

  /// Whether a command that changes a device may have reached it. A read, a refusal and a device's
  /// own rejection report `false`, because repeating them is safe. Only a control that failed
  /// without a definite answer, or one canceled in flight, reports `true`.
  var sent: Bool {
    switch self {
    case .outcomeUnknown, .settingNotChanged, .canceled: true
    default: false
    }
  }

  /// The explanation a person reads, without a device address, host or credential.
  var message: String {
    switch self {
    case .authenticationRequired: "Authentication required."
    case .authenticationFailed: "The credentials were not accepted."
    case .invalidClient: "A client needs a name of 1 through 64 characters without control characters, and a scope of read, control, routes or admin."
    case .unknownClient: "Unknown client."
    case .clientLimitReached: "The service keeps at most \(ClientStore.maximumClients) clients. Revoke one first."
    case .clientsNotSaved: "The clients could not be read or saved. Nothing changed."
    case .invalidNotificationRule: "A rule needs an identifier and a name of 1 through 64 characters, a trigger the device's product reports, a cooldown of 0 through \(ServiceNotificationRule.longestCooldownSeconds) seconds, and no other field."
    case .silenceNotWatchable: "The device catalog doesn't say how often this device sends a heartbeat, so its silence can't be watched. A silence rule needs an identified device whose product profile gives the interval."
    case .unknownNotificationRule: "Unknown notification rule."
    case .notificationRuleLimitReached: "The service keeps at most \(ServiceNotificationRule.maximumCount) notification rules. Remove one first."
    case .notificationRulesNotSaved: "The notification rules could not be read or saved. Nothing changed."
    case .invalidSchedule: "A schedule needs a name of 1 through \(ServiceSchedule.longestTextLength) characters without control characters, at least one weekday, a time of day that is a clock time or an offset of at most 12 hours from sunrise or sunset, an action to turn a device on (with a percentage from 0 through 100 for a device that dims) or off, and no other field."
    case .invalidTimer: "A timer needs a name of 1 through \(ServiceSchedule.longestTextLength) characters without control characters, a delay of 1 through \(ServiceTimer.longestDelaySeconds) seconds, an action to turn a device on (with a percentage from 0 through 100 for a device that dims) or off, and no other field."
    case .invalidDeviceName: "A name and a room are each at most \(DeviceLabel.longestLength) characters without control characters, and the body has no other field."
    case .deviceNamesNotSaved: "The device names could not be read or saved. Nothing changed."
    case .unknownSchedule: "Unknown schedule."
    case .unknownTimer: "Unknown timer."
    case .scheduleLimitReached: "The service keeps at most \(ServiceSchedule.maximumCount) schedules. Remove one first."
    case .timerLimitReached: "The service keeps at most \(ServiceTimer.maximumCount) timers. Remove one first."
    case .schedulesNotSaved: "The schedules and timers could not be read or saved. Nothing changed."
    case .locationNotConfigured: "The service has no location, so it can't work out sunrise or sunset. Start it with --latitude and --longitude."
    case .timeZoneUnavailable: "The service's time zone isn't in this host's time zone database, so it can't work out a time of day. Start it with a --time-zone this host has."
    case .invalidRouteRegistration: "A route needs a kind of 1 through \(RouteStore.longestKind) lowercase letters, digits and `-` that starts with a letter and isn't `lan`, and a ticket of 1 through \(RouteStore.longestTicket) printable ASCII characters without spaces, and no other field."
    case .unknownRouteRegistration: "No route is registered for that kind."
    case .routeRegistrationLimitReached: "The service keeps at most \(RouteStore.maximumRoutes) routes. Remove one first."
    case .routeRegistrationsNotSaved: "The registered routes could not be read or saved. Nothing changed."
    case .forbidden: "This credential's scope does not allow that. Nothing was sent."
    case .invalidAddress: "The device address is not a valid Insteon address."
    case .invalidCommand: "Invalid command."
    case .invalidIdempotencyKey: "The Idempotency-Key must be one token of 1 through 128 characters from A-Z, a-z, 0-9 and . _ ~ : -."
    case .idempotencyKeyReused: "That Idempotency-Key was used for a different command. Use a new key for a new command."
    case .invalidLevel: "The device or action does not accept that percentage."
    case .invalidQuery: "A query parameter has a value the route does not take. See the route in the OpenAPI description."
    case .unknownDevice: "Unknown device."
    case .invalidScene: "A scene is a group number from 1 through 254."
    case .invalidMembership: "A membership change needs `add`, a list of devices with an optional `onLevel` and `rampRate` of 0 through 255, or `remove`, a list of device addresses or `{device, group}` objects, at most 32 of each, and no other field."
    case .invalidLinkRequest: "A link plan needs `action` (`add` or `remove`), `device` (an Insteon address), `method` (`database`), a boolean `cascade` only on a removal (`false` is also taken on an addition), and no other field."
    case .invalidBody: "A field of the body has the wrong type: `consent` is an object, `writeLinkRecords` is true or false, and `readFingerprint` is a string. Nothing was sent."
    case .invalidSetting: "A setting write needs a `value` of 1 through \(SettingInput.longestValue) characters without control characters or surrounding spaces, an optional `button` from 1 through 255, no other field, and a setting key of a letter followed by letters, digits, `.`, `_` and `-`."
    case .unknownSetting: "The Insteon device catalog lists no such setting for this device. Read its settings for the ones it lists. Nothing was sent."
    case .settingNotWritable: "The catalog gives no way to write that setting, or keeps it as it is because a wrong value can cut the device off from the modem. Nothing was sent."
    case .settingValueRefused: "The setting does not take that value or that button, or it is only ever turned off. Read the settings for what it takes. Nothing was sent."
    case .settingsUnavailable: "A Hub Pro gives out no device settings, so there is nothing to read or write. Nothing was sent."
    case .unknownScene: "The service holds no scene of that number that the modem controls. Refresh the scenes, or use a scene `GET /api/v1/scenes` lists as writable. Nothing was sent."
    case .sceneEmpty: "The scene has no members, so nothing was sent."
    case .unknownPlan: "The service holds no plan with that identifier: it never made one, or it restarted since. Plan again. Nothing was written."
    case .planExpired: "The plan is older than five minutes. Plan again. Nothing was written."
    case .planAlreadyApplied: "The plan was applied, so it cannot be used again. Plan again from a fresh read. Nothing was written."
    case .planNotApplicable: "The plan has a refusal or no steps, so it cannot be applied. Nothing was written."
    case .planStale: "A database differs from what the plan was made from. Refresh the scenes and plan again. Nothing was written."
    case .consentRequired: "Applying a plan writes ALL-Link records and needs `consent` with `writeLinkRecords` true and the plan's `readFingerprint`. An admin credential never stands in for it. Nothing was written."
    case .consentMismatch: "The consent names another plan than this one. Send the `readFingerprint` of the plan being applied. Nothing was written."
    case .routeNotFound: "No such route."
    case .apiMarkerMissing: "An explicit API request is required."
    case .formKeyInvalid: "The form expired. Reload the page and try again."
    case .bodyTooLarge: "Request body too large."
    case .unsupportedMediaType: "Unsupported content type."
    case .requestRejected: "Invalid request."
    case .busy: "The service is busy. Try again explicitly; nothing was queued."
    case .notIdentified: "The device has not reported what it is, so no control was sent. Identify it, or try again when it is awake."
    case .notLinked: "The device rejected the modem because it is not linked to it. Link it first. Nothing changed."
    case .unsupportedControl: "The device does not support that control."
    case .databasesUnavailable: "A Hub Pro does not give out its ALL-Link databases, so there is nothing to read. Nothing was sent."
    case .deviceRejected: "The device rejected the command. Nothing changed."
    case .modemRejected: "The modem refused the command. Nothing was sent; try again."
    case .modemUnavailable: "The modem is not connected. Nothing was sent."
    case .deviceNotAnswering: "The device did not answer. A read changes nothing, so it is safe to try again."
    case .outcomeUnknown: "The control may have reached the device, and its outcome is unknown. Read status before repeating it."
    case .settingNotChanged: "The device was sent the write and reported another value afterward. The body says which. Read the settings before repeating it."
    case .canceled: "Request canceled. Its hardware outcome may be unknown; read status before retrying."
    }
  }
}

/// A command that failed after it was accepted, with what it was asking for, so the failure can be
/// classified as a read or a control.
struct CommandFailure: Error {
  let action: ServiceCommand.Action
  let underlying: any Error
}
