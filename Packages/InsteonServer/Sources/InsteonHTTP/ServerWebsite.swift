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
    let html = HTMLRenderer.server(await service.health(), timeZone: await service.scheduleTimeZone(), formKey: forms.key)
    return Response(status: .ok, headers: [.contentType: "text/html; charset=utf-8"], body: .init(byteBuffer: ByteBuffer(string: html)))
  }
}
