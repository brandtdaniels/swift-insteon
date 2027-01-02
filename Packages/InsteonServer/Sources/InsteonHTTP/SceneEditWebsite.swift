import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService
import Logging

/// The browser's page for which devices are in a scene the modem controls. Choosing a device shows the
/// service's plan, and that plan is applied only when the person agrees to it. The service checks the
/// databases against the plan before it writes, and a plan is used once.
struct SceneEditWebsite<Service: DeviceQuerying & SceneProviding>: Sendable {
  let service: Service
  let forms: BrowserFormProtection
  let logger: Logger
  let now: @Sendable () -> Date

  func page(_ request: Request, number: String?) async throws -> Response {
    let scene = try Self.scene(number)
    let query = request.uri.queryParameters
    var error = query["error"].flatMap { APIErrorCode(rawValue: String($0)) }.map(Self.message)
    let notice = query["result"].flatMap { Self.notice(String($0), made: query["made"].flatMap { Int(String($0)) } ?? 0, total: query["total"].flatMap { Int(String($0)) } ?? 0, isSaved: query["saved"] != "no") }
    // A list that is busy leaves addresses in place of names.
    var devices: [ServiceDevice] = []
    do { devices = try await service.devices() }
    catch ServiceControlError.busy { error = error ?? APIErrorCode.busy.message }
    let listing = await service.scenes()
    var change: (device: InsteonAddress, isAddition: Bool)?
    if let text = query["add"] ?? query["remove"] {
      guard let device = InsteonAddress(String(text)) else { throw HTTPInputError.invalidAddress }
      change = (device, query["add"] != nil)
    }
    var plan: SceneMembershipPlan?
    var failed: APIErrorCode?
    if let change {
      let addition = SceneMembershipChange.Addition(device: change.device, onLevel: nil, rampRate: nil)
      let membership = SceneMembershipChange(scene: scene, additions: change.isAddition ? [addition] : [], removals: change.isAddition ? [] : [.init(device: change.device)])
      do { plan = try await membership.asyncMap { try await service.planSceneMembership($0).plan } }
      catch is CancellationError { throw CancellationError() }
      catch let failure {
        let read = HTTPFailure(CommandFailure(action: .status, underlying: failure))
        failed = read.code
        error = error ?? Self.message(read.code)
      }
    }
    let html = HTMLRenderer.sceneEditor(scene, listing: listing, members: await service.sceneDevices(scene), devices: devices, plan: plan, formKey: forms.key, notice: notice, error: error)
    let response = Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
    return failed.map { response.logged(as: $0) } ?? response
  }

  func apply(_ request: Request, number: String?) async throws -> Response {
    let scene = try Self.scene(number)
    let page = "/scenes/" + String(scene) + "/edit"
    let start = now()
    do {
      let fields = try await forms.fields(request, allowing: ["planId", "sure"])
      // The agreement is judged before the plan, so a form without it learns nothing about plans.
      guard fields["sure"] == "1" else { throw ServiceControlError.consentRequired }
      guard let planId = fields["planId"], SceneMembershipApplyBody.isPlanID(planId) else { throw ServiceControlError.unknownPlan }
      let application = try await service.applySceneMembership(scene: scene, planId: planId, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: planId))
      // The same lines the API logs, with no address.
      let metadata: Logger.Metadata = [
        "scene": "\(scene)", "steps": "\(application.result.steps.count)", "written": "\(application.result.madeSteps.count)", "notWritten": "\(application.result.unmadeSteps.count)",
        "mismatches": "\(application.result.mismatches.count)", "seconds": "\(now().timeIntervalSince(start))"
      ]
      let outcome: String
      switch application.outcome {
      case .applied: outcome = "applied"; logger.info("scene membership applied", metadata: metadata)
      case .appliedUnverified: outcome = "appliedUnverified"; logger.warning("scene membership applied without confirmation", metadata: metadata)
      case .incomplete:
        outcome = "incomplete"
        logger.warning("scene membership apply incomplete", metadata: metadata.merging(["interruption": "\(SceneAPI<Service>.name(of: application.interruption))"]) { $1 })
      }
      if !application.isCacheReloaded { logger.warning("scene membership apply left the cache stale", metadata: ["scene": "\(scene)"]) }
      var result = "?result=" + outcome + "&made=" + String(application.result.madeSteps.count) + "&total=" + String(application.result.steps.count)
      if application.persistence == .failed { result += "&saved=no" }
      return Response(status: .seeOther, headers: [.location: page + result])
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      // A failure the service throws came before the first write.
      let code = HTTPFailure(CommandFailure(action: .status, underlying: error)).code
      return Response(status: .seeOther, headers: [.location: page + "?error=" + code.rawValue]).logged(as: code)
    }
  }

  private static func scene(_ number: String?) throws -> UInt8 {
    guard let number, let group = UInt8(number), String(group) == number, (1...254).contains(group) else { throw SceneInputError.invalidScene }
    return group
  }

  private static func notice(_ result: String, made: Int, total: Int, isSaved: Bool) -> String? {
    let words: String
    switch result {
    case "applied": words = "Changed."
    case "appliedUnverified": words = "Every step was made, but the links couldn't all be read back to confirm it."
    case "incomplete" where made >= total: words = "Every step was made, but reading the links back found something else than expected. Read the scenes from the devices to see what is there."
    case "incomplete": words = "Only " + String(made) + " of " + String(total) + " steps were made. Read the scenes from the devices to see what is there."
    default: return nil
    }
    return words + (isSaved ? "" : " Its snapshot could not be saved.")
  }

  /// The API's words for these name its bodies and routes, which this page doesn't have.
  private static func message(_ code: APIErrorCode) -> String {
    switch code {
    case .consentRequired: "Check the box to agree before changing the scene. Nothing was written."
    case .planStale: "The links changed since they were shown. Nothing was written. Read the scenes again, then choose again."
    case .planExpired, .unknownPlan: "That change is out of date. Nothing was written. Choose it again."
    case .planAlreadyApplied: "That change was already tried. Check the scene below."
    case .unknownScene: "Another device controls that scene, so it can't be changed here."
    case .busy: "The network is busy, perhaps with this change. Wait a moment, then check the scene below."
    default: code.message
    }
  }
}

extension Optional {
  /// `map` for a transform that waits.
  fileprivate func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
    guard let self else { return nil }
    return try await transform(self)
  }
}
