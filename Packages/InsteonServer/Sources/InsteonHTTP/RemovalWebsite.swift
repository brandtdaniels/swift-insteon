import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonService
import Logging

/// The browser's page for removing a device: it shows the service's plan, and applies that plan only
/// when the person agrees to it. The service checks the devices against the plan before it writes, and
/// a plan is used once, so a form sent twice writes once.
struct RemovalWebsite<Service: DeviceQuerying & LinkManaging & SceneProviding>: Sendable {
  let service: Service
  let forms: BrowserFormProtection
  let logger: Logger
  let now: @Sendable () -> Date

  func page(_ request: Request, address: String?) async throws -> Response {
    guard let address = address.flatMap(InsteonAddress.init) else { throw HTTPInputError.invalidAddress }
    let query = request.uri.queryParameters
    var error = query["error"].flatMap { APIErrorCode(rawValue: String($0)) }.map(Self.message)
    switch query["unread"] {
    case "device": error = "The device's links couldn't be read. Check that it has power, then try again."
    case "modem": error = "The modem's links couldn't be read. Try again."
    case "others": error = "Some other devices' links still couldn't be read, so the list of scenes may be short."
    default: break
    }
    let cascade = query["cascade"] == "1"
    // The name is a courtesy: a busy list leaves the address in its place.
    let device = try? await service.devices().first { $0.address == address }
    let result = query["result"].map(String.init)
    let notice = result.flatMap { Self.notice($0, made: query["made"].flatMap { Int(String($0)) } ?? 0, total: query["total"].flatMap { Int(String($0)) } ?? 0, isSaved: query["saved"] != "no") }
    var plan: LinkPlan?
    var failed: APIErrorCode?
    // After an apply the result stands alone: a new plan would be made from records that may be behind.
    if notice == nil {
      do { plan = try await service.planLink(LinkChange(action: .remove, device: address, method: .database, cascade: cascade)).plan }
      catch is CancellationError { throw CancellationError() }
      catch let failure {
        let read = HTTPFailure(CommandFailure(action: .status, underlying: failure))
        failed = read.code
        error = error ?? read.message
      }
    }
    // Anything short of confirmed leaves a person wanting to look again.
    let offersRead = notice != nil && result != "applied"
    let html = HTMLRenderer.removal(plan, address: address, device: device, cascade: cascade, formKey: forms.key, notice: notice, error: error, offersRead: offersRead)
    let response = Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
    return failed.map { response.logged(as: $0) } ?? response
  }

  func remove(_ request: Request, address: String?) async throws -> Response {
    guard let address = address.flatMap(InsteonAddress.init) else { throw HTTPInputError.invalidAddress }
    let page = "/devices/" + address.description + "/remove"
    let start = now()
    var cascade = ""
    do {
      let fields = try await forms.fields(request, allowing: ["planId", "sure", "cascade"])
      cascade = fields["cascade"] == "1" ? "&cascade=1" : ""
      // The agreement is judged before the plan, so a form without it learns nothing about plans.
      guard fields["sure"] == "1" else { throw ServiceControlError.consentRequired }
      guard let planId = fields["planId"], SceneMembershipApplyBody.isPlanID(planId) else { throw ServiceControlError.unknownPlan }
      let application = try await service.applyLink(planId: planId, consent: DatabaseLinkConsent(writeLinkRecords: true, readFingerprint: planId))
      // The same lines the API logs, with no address.
      let metadata: Logger.Metadata = [
        "action": "\(application.change.action.rawValue)", "steps": "\(application.result.steps.count)", "written": "\(application.result.madeSteps.count)",
        "notWritten": "\(application.result.unmadeSteps.count)", "mismatches": "\(application.result.mismatches.count)", "seconds": "\(now().timeIntervalSince(start))"
      ]
      let outcome: String
      switch application.outcome {
      case .applied: outcome = "applied"; logger.info("link applied", metadata: metadata)
      case .appliedUnverified: outcome = "appliedUnverified"; logger.warning("link applied without confirmation", metadata: metadata)
      case .incomplete: outcome = "incomplete"; logger.warning("link apply incomplete", metadata: metadata.merging(["interruption": "\(LinkAPI<Service>.name(of: application.interruption))"]) { $1 })
      }
      if !application.isCacheReloaded { logger.warning("link apply left the cache stale") }
      var result = "?result=" + outcome + "&made=" + String(application.result.madeSteps.count) + "&total=" + String(application.result.steps.count)
      if application.persistence == .failed { result += "&saved=no" }
      return Response(status: .seeOther, headers: [.location: page + result])
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      // A failure the service throws came before the first write.
      let code = HTTPFailure(CommandFailure(action: .status, underlying: error)).code
      return Response(status: .seeOther, headers: [.location: page + "?error=" + code.rawValue + cascade]).logged(as: code)
    }
  }

  /// Reads this device's links and the modem's, or every device's, which writes nothing.
  func read(_ request: Request, address: String?) async throws -> Response {
    guard let address = address.flatMap(InsteonAddress.init) else { throw HTTPInputError.invalidAddress }
    let page = "/devices/" + address.description + "/remove"
    var cascade = ""
    do {
      let fields = try await forms.fields(request, allowing: ["cascade", "all"])
      cascade = fields["cascade"] == "1" ? "&cascade=1" : ""
      let listing = try await service.refreshScenes(device: fields["all"] == "1" ? nil : address)
      // A device that didn't answer leaves the page where it was, so it says why. One that rejects the
      // modem has nothing more to say, as after an i2CS device's removal.
      let isSilent: (InsteonAddress) -> Bool = { listing.unreadable.contains($0) && listing.unreadableReason(of: $0) != .rejectedModem }
      var query = listing.isModemUnread ? "&unread=modem" : isSilent(address) ? "&unread=device"
        : fields["all"] == "1" && listing.unreadable.contains(where: isSilent) ? "&unread=others" : ""
      query += cascade
      return Response(status: .seeOther, headers: [.location: query.isEmpty ? page : page + "?" + query.dropFirst()])
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      let code = HTTPFailure(CommandFailure(action: .status, underlying: error)).code
      return Response(status: .seeOther, headers: [.location: page + "?error=" + code.rawValue + cascade]).logged(as: code)
    }
  }

  private static func notice(_ result: String, made: Int, total: Int, isSaved: Bool) -> String? {
    let words: String
    switch result {
    case "applied": words = "Removed. The modem and the device no longer hold links to each other."
    case "appliedUnverified": words = "Every record was deleted, but the links couldn't all be read back to confirm it."
    case "incomplete" where made >= total: words = "Every record was deleted, but reading the links back found something else than expected. Read its links and open this page again to see what is left."
    case "incomplete": words = "Only " + String(made) + " of " + String(total) + " records were deleted. Read its links and open this page again to see what is left."
    default: return nil
    }
    return words + (isSaved ? "" : " Its snapshot could not be saved.")
  }

  /// The API's words for these name its bodies and routes, which this page doesn't have.
  private static func message(_ code: APIErrorCode) -> String {
    switch code {
    case .consentRequired: "Check the box to agree before removing. Nothing was written."
    case .planStale: "The links changed since they were shown. Nothing was written. Read them again, then check the list."
    case .planExpired, .unknownPlan: "That list is out of date. Nothing was written. Check the list below."
    case .busy: "The network is busy, perhaps with this removal. Wait a moment, then check the list below."
    case .planAlreadyApplied: "That removal was already tried. Check the list below."
    default: code.message
    }
  }
}
