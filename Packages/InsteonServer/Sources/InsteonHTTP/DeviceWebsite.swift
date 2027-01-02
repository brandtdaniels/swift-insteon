import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService

/// Browser presentation needs only queries and commands, not an event source or modem type.
actor DeviceWebsite<Service: DeviceQuerying & DeviceCommanding & HealthReporting & DeviceNaming> {
  let service: Service
  private let forms: BrowserFormProtection
  private var cachedDevices: [ServiceDevice] = []

  init(service: Service, forms: BrowserFormProtection) {
    self.service = service
    self.forms = forms
  }

  /// Live refreshes read the service cache only. Busy responses must remain errors so a
  /// client retries its safe GET instead of accepting a stale card as a successful update.
  func device(address: String?) async throws -> Response {
    guard let address = address.flatMap(InsteonAddress.init) else { throw HTTPInputError.invalidAddress }
    cachedDevices = try await service.devices()
    guard let device = cachedDevices.first(where: { $0.address == address }) else { throw ServiceControlError.unknownDevice }
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: HTMLRenderer.card(device, formKey: forms.key))))
  }

  func index(_ request: Request) async throws -> Response {
    let notice = switch request.uri.queryParameters["notice"].map(String.init) {
    case "persistence-failed": "The device operation completed, but its snapshot could not be saved. Do not repeat the control just to retry storage."
    case "link-repaired": linkRepairNotice(.applied)
    case "link-partly-repaired": linkRepairNotice(.incomplete)
    default: nil as String?
    }
    var failure = request.uri.queryParameters["error"].flatMap { BrowserCommandFailure(rawValue: String($0)) }
    let failedAddress = request.uri.queryParameters["device"].flatMap { InsteonAddress(String($0))?.description }
    do {
      cachedDevices = try await service.devices()
    } catch ServiceControlError.busy {
      // Retain the last rendered list while another caller owns the service. Following
      // a command redirect must not replace the controls with a second busy error page.
      failure = failure ?? .busy
    }
    let hubNotice = await service.health().modem.cause?.notice
    let page = HTMLRenderer.page(devices: cachedDevices, formKey: forms.key, notice: notice, error: failure?.message, failedAddress: failedAddress, hubNotice: hubNotice)
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: page)))
  }

  /// Names a device from its card's form. Nothing is sent to the device.
  func name(_ request: Request, address: String?) async throws -> Response {
    let fragment = request.headers[HTTPField.Name("X-Insteon-Fragment")!] == "device"
    let address = address.flatMap(InsteonAddress.init)
    do {
      let label = try await forms.label(request)
      guard let address else { throw HTTPInputError.invalidAddress }
      try await service.setLabel(label, for: address)
      if fragment { return await cardResponse(address: address) }
      return Response(status: .seeOther, headers: [.location: "/#device-" + address.description])
    } catch is CancellationError {
      throw CancellationError()
    } catch HTTPInputError.invalidFormKey {
      return await rejection(.expiredForm, address: address?.description, fragment: fragment)
    } catch HTTPInputError.invalid {
      return await rejection(.invalidForm, address: address?.description, fragment: fragment)
    } catch HTTPInputError.invalidName {
      return await rejection(.invalidName, address: address?.description, fragment: fragment)
    } catch DeviceNameError.notSaved {
      return await rejection(.nameNotSaved, address: address?.description, fragment: fragment)
    } catch ServiceControlError.unknownDevice {
      return await rejection(.unknownDevice, address: address?.description, fragment: fragment)
    }
  }

  func command(_ request: Request, address: String?) async throws -> Response {
    let fragment = request.headers[HTTPField.Name("X-Insteon-Fragment")!] == "device"
    let command: ServiceCommand
    do {
      let input = try await forms.command(request)
      command = try input.serviceCommand(address: address)
    } catch HTTPInputError.invalidFormKey {
      return await rejection(.expiredForm, address: address, fragment: fragment)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      return await rejection(.invalidForm, address: address, fragment: fragment)
    }
    do {
      let receipt = try await service.execute(command)
      if fragment {
        let notice = receipt.persistence == .failed ? "The device operation completed, but its snapshot could not be saved. Do not repeat the control just to retry storage."
          : receipt.linkRepair.map(linkRepairNotice)
        return await cardResponse(address: command.address, notice: notice)
      }
      let address = command.address.description
      let location = receipt.persistence == .failed ? "/?notice=persistence-failed&device=" + address : receipt.linkRepair.map { "/?notice=\($0 == .applied ? "link-repaired" : "link-partly-repaired")&device=" + address } ?? "/"
      return Response(status: .seeOther, headers: [.location: location + "#device-" + address])
    } catch {
      let failure = BrowserCommandFailure(error, action: command.action)
      // The page words several failures alike; the log keeps the code the API would answer.
      return await rejection(failure, address: command.address.description, fragment: fragment)
        .logged(as: HTTPFailure(CommandFailure(action: command.action, underlying: error)).code)
    }
  }

  private func rejection(_ failure: BrowserCommandFailure, address: String?, fragment: Bool) async -> Response {
    if fragment, let address = address.flatMap(InsteonAddress.init) {
      return await cardResponse(address: address, failure: failure).logged(as: failure.code)
    }
    let address = address.flatMap { InsteonAddress($0)?.description }
    let target = address.map { "&device=" + $0 + "#device-" + $0 } ?? ""
    return Response(status: .seeOther, headers: [.location: "/?error=" + failure.rawValue + target]).logged(as: failure.code)
  }

  private func cardResponse(address: InsteonAddress, failure: BrowserCommandFailure? = nil, notice: String? = nil) async -> Response {
    var notice = notice
    do {
      cachedDevices = try await service.devices()
    } catch {
      let stale = "Showing previously displayed device information; refresh is temporarily unavailable."
      notice = notice.map { $0 + " " + stale } ?? stale
    }
    guard let device = cachedDevices.first(where: { $0.address == address }) else {
      return Response(status: .notFound, headers: [.contentType: "text/plain; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: "The device is unavailable. Refresh the page.")))
    }
    let html = HTMLRenderer.card(device, formKey: forms.key, error: failure?.message, notice: notice)
    return Response(status: failure?.status ?? .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
  }
}

/// Only fixed presentation codes cross the redirect; provider diagnostics stay private. The cause
/// and status come from the same classification the JSON API reports.
private enum BrowserCommandFailure: String {
  case busy, unknownDevice, invalidLevel, unsupportedControl, notIdentified, notLinked, deviceRejected, modemRejected
  case statusFailed, identifyFailed, controlFailed, expiredForm, invalidForm
  case invalidName, nameNotSaved
  case modemConnecting, hubUnreachable, credentialsRejected, hubErrorStatus, modemUnreachable, connectionLost

  init(_ error: any Error, action: ServiceCommand.Action) {
    let failure = HTTPFailure(CommandFailure(action: action, underlying: error))
    switch failure.code {
    case .busy: self = .busy
    case .unknownDevice: self = .unknownDevice
    case .invalidLevel: self = .invalidLevel
    case .unsupportedControl: self = .unsupportedControl
    case .notIdentified: self = .notIdentified
    case .notLinked: self = .notLinked
    case .deviceRejected: self = .deviceRejected
    case .modemRejected: self = .modemRejected
    case .modemUnavailable:
      switch failure.modemUnavailability {
      case .hubUnreachable?: self = .hubUnreachable
      case .credentialsRejected?: self = .credentialsRejected
      case .hubErrorStatus?: self = .hubErrorStatus
      case .modemUnreachable?: self = .modemUnreachable
      case .connectionLost?: self = .connectionLost
      case .connecting?, nil: self = .modemConnecting
      }
    default:
      switch action {
      case .status: self = .statusFailed
      case .identify: self = .identifyFailed
      case .on, .off: self = .controlFailed
      }
    }
  }

  var message: String {
    switch self {
    case .busy: "The service is busy. Nothing was queued. Wait for the other operation to finish, then try again."
    case .unknownDevice: "This device is no longer known to the service. Refresh the page."
    case .invalidLevel: "This device or action does not accept that percentage. Use a supported level from 0 through 100."
    case .unsupportedControl: "This device does not support that control."
    case .notIdentified: "This device has not reported what it is, so no control was sent. Try Identify, or try again when it is awake."
    case .notLinked: "This device rejected the modem because it is not linked to it. Link it first. Nothing changed."
    case .deviceRejected: "The device rejected the command. Nothing changed."
    case .modemRejected: "The modem refused the command. Nothing was sent. Try again."
    case .statusFailed: "Could not read status. The device may be unreachable or may not support this request. Try Identify or check its connection."
    case .identifyFailed: "Could not identify this device. Check its connection before trying again."
    case .controlFailed: "The control failed and its hardware outcome may be unknown. Read status before deciding whether to repeat it."
    case .modemConnecting: ModemUnavailability.connecting.refusal
    case .hubUnreachable: ModemUnavailability.hubUnreachable.refusal
    case .credentialsRejected: ModemUnavailability.credentialsRejected.refusal
    case .hubErrorStatus: ModemUnavailability.hubErrorStatus(0).refusal
    case .modemUnreachable: ModemUnavailability.modemUnreachable.refusal
    case .connectionLost: ModemUnavailability.connectionLost.refusal
    case .expiredForm: "This form expired. No command was sent. Use the controls on this refreshed page to try again."
    case .invalidName: APIErrorCode.invalidDeviceName.message
    case .nameNotSaved: APIErrorCode.deviceNamesNotSaved.message
    case .invalidForm: "The form could not be read. No command was sent. Check the values and use the controls on this refreshed page to try again."
    }
  }

  var code: APIErrorCode {
    switch self {
    case .busy: .busy
    case .unknownDevice: .unknownDevice
    case .invalidLevel: .invalidLevel
    case .invalidForm: .invalidCommand
    case .invalidName: .invalidDeviceName
    case .nameNotSaved: .deviceNamesNotSaved
    case .unsupportedControl: .unsupportedControl
    case .notIdentified: .notIdentified
    case .notLinked: .notLinked
    case .deviceRejected: .deviceRejected
    case .modemRejected: .modemRejected
    case .expiredForm: .formKeyInvalid
    case .modemConnecting, .hubUnreachable, .credentialsRejected, .hubErrorStatus, .modemUnreachable, .connectionLost: .modemUnavailable
    case .statusFailed, .identifyFailed: .deviceNotAnswering
    case .controlFailed: .outcomeUnknown
    }
  }

  var status: HTTPResponse.Status { code.status }
}
private func linkRepairNotice(_ outcome: ApplyOutcome) -> String {
  outcome == .applied ? "The device had lost its link, so it was linked again and then answered." : "The device had lost its link. It was linked again only in part. Stop the server and run insteon link for the device to finish."
}

