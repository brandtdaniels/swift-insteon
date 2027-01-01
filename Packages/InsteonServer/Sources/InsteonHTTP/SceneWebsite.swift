import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService
import Logging

/// The browser's scenes page: the scenes with their devices, On and Off for each the modem controls,
/// and a button that reads them from the devices again. The service judges every request, as it does
/// for the API, and nothing is sent twice.
struct SceneWebsite<Service: DeviceQuerying & SceneProviding>: Sendable {
  let service: Service
  let forms: BrowserFormProtection
  let logger: Logger

  func page(_ request: Request) async throws -> Response {
    let query = request.uri.queryParameters
    var error = query["error"].flatMap { APIErrorCode(rawValue: String($0)) }?.message
    var notice: String?
    if let number = query["ran"].flatMap({ UInt8(String($0)) }) {
      notice = "Scene " + String(number) + (query["complete"] == "no" ? " was sent, but the modem didn't report that every device got it. Check the devices." : " was sent.")
    }
    let devices: [ServiceDevice]
    do { devices = try await service.devices() }
    catch ServiceControlError.busy { devices = []; error = error ?? APIErrorCode.busy.message }
    let html = HTMLRenderer.scenes(await service.scenes(), devices: devices, formKey: forms.key, notice: notice, error: error)
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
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
      return "?ran=" + String(group) + (receipt.isComplete ? "" : "&complete=no")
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
