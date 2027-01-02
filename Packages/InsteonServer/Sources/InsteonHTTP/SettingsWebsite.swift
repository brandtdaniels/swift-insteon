import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService
import Logging

/// The browser's page of one device's settings: what the catalog lists, with the values the device
/// reports, and a form for each the catalog gives a way to write. The service judges every write, as
/// it does for the API, and nothing is sent twice.
struct SettingsWebsite<Service: DeviceQuerying & DeviceSettingsManaging>: Sendable {
  let service: Service
  let forms: BrowserFormProtection
  let logger: Logger

  func page(_ request: Request, address: String?) async throws -> Response {
    guard let address = address.flatMap(InsteonAddress.init) else { throw HTTPInputError.invalidAddress }
    let query = request.uri.queryParameters
    var error = query["error"].flatMap { APIErrorCode(rawValue: String($0)) }.map(Self.message)
    // The name is a courtesy: a busy list leaves the address in its place.
    let device = try? await service.devices().first { $0.address == address }
    var listing: DeviceSettingsListing?
    var failed: APIErrorCode?
    do { listing = try await service.deviceSettings(of: address) }
    catch is CancellationError { throw CancellationError() }
    catch let failure {
      // The failure's own words say why, such as why the modem is away.
      let read = HTTPFailure(CommandFailure(action: .status, underlying: failure))
      failed = read.code
      error = error ?? read.message
    }
    let changed = query["key"].map(String.init)
    let button = query["button"].flatMap { Int(String($0)) }
    let label = listing?.entries.first { $0.setting.key == changed }.map { entry in entry.setting.label + (button.map { ", button " + String($0) } ?? "") }
    let notice = query["result"].flatMap { Self.notice(String($0), setting: label, alsoChanged: query["also"].flatMap { Int(String($0)) } ?? 0, isSaved: query["saved"] != "no") }
    let html = HTMLRenderer.settings(listing, address: address, device: device, formKey: forms.key, notice: notice, error: error, changed: changed)
    let response = Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
    return failed.map { response.logged(as: $0) } ?? response
  }

  func write(_ request: Request, address: String?) async throws -> Response {
    guard let address = address.flatMap(InsteonAddress.init) else { throw HTTPInputError.invalidAddress }
    let page = "/devices/" + address.description + "/settings"
    do {
      let fields = try await forms.fields(request, allowing: ["key", "value", "button", "sure"])
      guard let key = fields["key"], SettingInput.isKey(key), let value = fields["value"]?.trimmingCharacters(in: .whitespaces),
            (1...SettingInput.longestValue).contains(value.count),
            !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { throw SettingInputError.invalidSetting }
      var button: Int?
      if let text = fields["button"] {
        guard let number = Int(text), (1...255).contains(number) else { throw SettingInputError.invalidSetting }
        button = number
      }
      let receipt = try await service.writeDeviceSetting(DeviceSettingRequest(address: address, key: key, value: value, button: button))
      // The same lines the API logs, with no address.
      let metadata: Logger.Metadata = ["outcome": "\(DeviceSettingOutcomeName(receipt.outcome).rawValue)", "alsoChanged": "\(receipt.alsoChanged.count)"]
      switch receipt.outcome {
      case .applied: logger.info("device setting written", metadata: metadata)
      case .appliedUnverified: logger.warning("device setting written without confirmation", metadata: metadata)
      case .notChanged: logger.warning("device setting not changed", metadata: metadata)
      }
      var result = "?result=" + DeviceSettingOutcomeName(receipt.outcome).rawValue + "&key=" + key
      if let button { result += "&button=" + String(button) }
      if !receipt.alsoChanged.isEmpty { result += "&also=" + String(receipt.alsoChanged.count) }
      if receipt.persistence == .failed { result += "&saved=no" }
      return Response(status: .seeOther, headers: [.location: page + result])
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      let code = HTTPFailure(CommandFailure(action: .on, underlying: error)).code
      return Response(status: .seeOther, headers: [.location: page + "?error=" + code.rawValue]).logged(as: code)
    }
  }

  private static func notice(_ result: String, setting: String?, alsoChanged: Int, isSaved: Bool) -> String? {
    let words: String
    switch result {
    case DeviceSettingOutcomeName(.applied).rawValue: words = "Saved."
    case DeviceSettingOutcomeName(.appliedUnverified).rawValue: words = "The device took the change but didn't report the setting, so it is not confirmed."
    case DeviceSettingOutcomeName(.notChanged).rawValue: words = "The device reported another value after the change. Check its current value."
    default: return nil
    }
    let also = alsoChanged <= 0 ? "" : alsoChanged == 1 ? " 1 other setting changed too." : " " + String(alsoChanged) + " other settings changed too."
    return (setting.map { $0 + ": " } ?? "") + words + also + (isSaved ? "" : " Its snapshot could not be saved. Do not send the change again just to retry storage.")
  }

  /// The API's words for these name its bodies and routes, which this page doesn't have.
  private static func message(_ code: APIErrorCode) -> String {
    switch code {
    case .invalidSetting: "That value can't be sent. Enter it the way the current value is written. Nothing was sent."
    case .unknownSetting, .settingValueRefused: "The device doesn't take that setting or value. Nothing was sent."
    case .outcomeUnknown: "The change may have reached the device. Check the values below before changing it again."
    default: code.message
    }
  }
}
