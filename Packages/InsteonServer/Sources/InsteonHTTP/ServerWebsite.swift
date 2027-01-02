import Foundation
import Hummingbird
import HTTPTypes
import InsteonService

/// The browser's Settings tab: what the service says about its connection and clock, and signing out.
/// It asks no hardware anything.
struct ServerWebsite<Service: HealthReporting & ScheduleManaging>: Sendable {
  let service: Service
  let forms: BrowserFormProtection

  func page() async -> Response {
    // Schedules that can't be read don't run, whatever zone the computer has.
    var schedulesRead = true
    do { _ = try await service.schedules() } catch { schedulesRead = false }
    let html = HTMLRenderer.server(await service.health(), timeZone: await service.scheduleTimeZone(), schedulesRead: schedulesRead, formKey: forms.key)
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
  }
}
