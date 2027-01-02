import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService

/// The browser's scenes page: the scenes with their devices, On and Off for each the modem controls,
/// and a button that reads them from the devices again. The service judges every request, as it does
/// for the API, and nothing is sent twice.
struct SceneWebsite<Service: DeviceQuerying & SceneProviding>: Sendable {
  let service: Service
  let forms: BrowserFormProtection

  func page(_ request: Request) async throws -> Response {
    let query = request.uri.queryParameters
    var error = query["error"].flatMap { APIErrorCode(rawValue: String($0)) }.map(Self.message)
    var notice: String?
    if let number = query["ran"].flatMap({ UInt8(String($0)) }) {
      var doubts: [String] = []
      if query["complete"] == "no" { doubts.append("the modem didn't report that every device got it") }
      if let missed = query["missed"].flatMap({ Int(String($0)) }), missed > 0 { doubts.append(missed == 1 ? "1 device didn't confirm it and may not have changed" : String(missed) + " devices didn't confirm it and may not have changed") }
      notice = "Scene " + String(number) + (doubts.isEmpty ? " was sent." : " was sent, but " + doubts.joined(separator: ", and ") + ". Check the devices.")
      if query["saved"] == "no" { notice? += " Its snapshot could not be saved. Do not run it again just to retry storage." }
    }
    let devices: [ServiceDevice]
    do { devices = try await service.devices() }
    catch ServiceControlError.busy { devices = []; error = error ?? APIErrorCode.busy.message }
    let html = HTMLRenderer.scenes(await service.scenes(), devices: devices, newNumber: await service.unusedSceneNumber(), formKey: forms.key, notice: notice, error: error)
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
  }

  /// The API's words for these name its routes and reads this page doesn't have.
  private static func message(_ code: APIErrorCode) -> String {
    switch code {
    case .unknownScene: "That scene isn't known. Read the scenes from the devices again."
    case .outcomeUnknown: "The modem didn't confirm the scene command, so it may or may not have been sent. Check the devices before trying again."
    default: code.message
    }
  }

  func run(_ request: Request, number: String?) async -> Response {
    await redirecting(.on) {
      let fields = try await forms.fields(request, allowing: ["action"])
      guard let number, let group = UInt8(number), String(group) == number, (1...254).contains(group) else { throw SceneInputError.invalidScene }
      let action: SceneCommand.Action
      switch fields["action"] {
      case "on": action = .on
      case "off": action = .off
      default: throw HTTPInputError.invalid
      }
      let receipt = try await service.runScene(SceneCommand(number: group, action: action))
      var result = "?ran=" + String(group)
      if !receipt.isComplete { result += "&complete=no" }
      if !receipt.unacknowledged.isEmpty { result += "&missed=" + String(receipt.unacknowledged.count) }
      if receipt.persistence == .failed { result += "&saved=no" }
      return result
    }
  }

  func refresh(_ request: Request) async -> Response {
    await redirecting(.status) {
      _ = try await forms.fields(request, allowing: [])
      _ = try await service.refreshScenes(device: nil)
      return ""
    }
  }

  /// Every answer to a form returns to the page, with the failure's code when there was one.
  private func redirecting(_ action: ServiceCommand.Action, _ work: () async throws -> String) async -> Response {
    do {
      return Response(status: .seeOther, headers: [.location: "/scenes" + (try await work())])
    } catch {
      let code = HTTPFailure(CommandFailure(action: action, underlying: error)).code
      return Response(status: .seeOther, headers: [.location: "/scenes?error=" + code.rawValue]).logged(as: code)
    }
  }
}
