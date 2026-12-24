import Foundation
import Hummingbird
import HTTPTypes
import InsteonCore
import InsteonScheduling
import InsteonService

/// The days a schedule form offers, with each one's field name.
let scheduleDays: [(field: String, label: String, day: Weekday)] = [("sun", "Sun", .sunday), ("mon", "Mon", .monday), ("tue", "Tue", .tuesday), ("wed", "Wed", .wednesday), ("thu", "Thu", .thursday), ("fri", "Fri", .friday), ("sat", "Sat", .saturday)]

/// What a schedule made on the page is called, since its form asks for no name.
enum ScheduleWebsiteName { static let standard = "Made on the schedules page" }

/// The browser's schedules page: the schedules with their next runs, a form for a new one and a button
/// to remove each. The service judges every schedule, as it does for the API.
struct ScheduleWebsite<Service: DeviceQuerying & ScheduleManaging>: Sendable {
  let service: Service
  let forms: BrowserFormProtection

  func page(_ request: Request) async throws -> Response {
    var failure = request.uri.queryParameters["error"].flatMap { APIErrorCode(rawValue: String($0)) }
    var schedules: [ScheduleEntry] = []
    do { schedules = try await service.schedules() }
    catch ScheduleError.notSaved { failure = .schedulesNotSaved }
    let devices: [ServiceDevice]
    do { devices = try await service.devices() }
    catch ServiceControlError.busy { devices = []; failure = .busy }
    // The API's words for a refused schedule name its JSON, so the page has its own.
    let message = failure == .invalidSchedule ? "Nothing was stored. Choose at least one day. A clock time goes with \"a clock time\", minutes with sunset or sunrise, and a level only with \"on\"." : failure?.message
    let zone = await service.scheduleTimeZone()
    let html = HTMLRenderer.schedules(schedules, devices: devices, formKey: forms.key, newID: "web-" + UUID().uuidString.lowercased(), timeZone: zone, loaded: failure != .schedulesNotSaved, error: message)
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
  }

  func add(_ request: Request) async throws -> Response {
    await redirecting {
      let fields = try await forms.fields(request, allowing: ["id", "device", "action", "levelPercent", "kind", "time", "offsetMinutes"] + scheduleDays.map(\.field))
      // The page chose the id, so a form sent twice stores one schedule.
      guard let id = fields["id"], id.hasPrefix("web-") else { throw ScheduleRequestError.malformed }
      _ = try await service.putSchedule(try Self.schedule(fields, id: id))
    }
  }

  func remove(_ request: Request, id: String?) async throws -> Response {
    await redirecting {
      _ = try await forms.fields(request, allowing: [])
      guard let id else { throw ScheduleError.unknownSchedule }
      try await service.removeSchedule(id: id)
    }
  }

  /// Every answer to a form returns to the page, with the failure's code when nothing was stored.
  private func redirecting(_ work: () async throws -> Void) async -> Response {
    do { try await work() }
    catch {
      let code = HTTPFailure(error).code
      return Response(status: .seeOther, headers: [.location: "/schedules?error=" + code.rawValue]).logged(as: code)
    }
    return Response(status: .seeOther, headers: [.location: "/schedules"])
  }

  /// The schedule a filled form asks for. A run the service was stopped for still happens up to
  /// 15 minutes late, so a restart doesn't leave a light off for the evening.
  static func schedule(_ fields: [String: String], id: String) throws -> ServiceSchedule {
    func number(_ text: String?) throws -> Int? {
      guard let text, !text.isEmpty else { return nil }
      guard let value = Int(text) else { throw ScheduleRequestError.malformed }
      return value
    }
    guard let device = fields["device"].flatMap(InsteonAddress.init) else { throw ScheduleRequestError.malformed }
    let kind: ScheduledAction.Kind
    switch fields["action"] {
    case "on": kind = .on(levelPercent: try number(fields["levelPercent"]))
    case "off": kind = .off
    default: throw ScheduleRequestError.malformed
    }
    let minutes = try number(fields["offsetMinutes"]) ?? 0
    guard (-ServiceSchedule.longestOffsetSeconds / 60 ... ServiceSchedule.longestOffsetSeconds / 60).contains(minutes) else { throw ScheduleRequestError.malformed }
    // A filled field the choice doesn't use means the person meant something else.
    func isFilled(_ field: String) -> Bool { !(fields[field] ?? "").isEmpty }
    guard fields["action"] == "on" || !isFilled("levelPercent"),
          fields["kind"] == "clock" ? !isFilled("offsetMinutes") : !isFilled("time") else { throw ScheduleRequestError.malformed }
    let time: DailyTime
    switch fields["kind"] {
    case "clock":
      let parts = (fields["time"] ?? "").split(separator: ":").compactMap { Int($0) }
      guard parts.count >= 2 else { throw ScheduleRequestError.malformed }
      time = .clock(hour: parts[0], minute: parts[1])
    case "sunrise": time = .sunrise(offset: .seconds(minutes * 60))
    case "sunset": time = .sunset(offset: .seconds(minutes * 60))
    default: throw ScheduleRequestError.malformed
    }
    let weekdays = Set(scheduleDays.filter { fields[$0.field] != nil }.map(\.day))
    return ServiceSchedule(id: id, name: ScheduleWebsiteName.standard, when: Schedule(time: time, weekdays: weekdays), action: ScheduledAction(device: device, kind: kind), catchUp: true)
  }
}
