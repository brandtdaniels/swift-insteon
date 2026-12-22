#if os(macOS) || os(Linux)
import Dispatch
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import InsteonPluginKit
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Answers each request on a loopback port with a redirect to `/landing` on the same port, and
/// records the path of every request it gets. A request that follows the redirect shows as `/landing`.
private final class RedirectingServer: @unchecked Sendable {
  private struct Unavailable: Error {}

  let port: UInt16
  private let source: any DispatchSourceRead
  private let lock = NSLock()
  private var requested: [String] = []

  var paths: [String] { lock.withLock { requested } }
  var address: URL { URL(string: "http://127.0.0.1:\(port)")! }

  init() throws {
    #if canImport(Darwin)
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    #else
    let listener = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #endif
    guard listener >= 0 else { throw Unavailable() }
    var name = sockaddr_in()
    name.sin_family = sa_family_t(AF_INET)
    name.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &name) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
        bind(listener, address, length) == 0 && listen(listener, 8) == 0 && getsockname(listener, address, &length) == 0
      }
    }
    guard bound else {
      close(listener)
      throw Unavailable()
    }
    port = UInt16(bigEndian: name.sin_port)
    source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: DispatchQueue(label: "redirecting-server"))
    source.setCancelHandler { close(listener) }
    source.setEventHandler { [weak self] in self?.answer(accept(listener, nil, nil)) }
    source.resume()
  }

  deinit { source.cancel() }

  private func answer(_ connection: Int32) {
    guard connection >= 0 else { return }
    defer { close(connection) }
    var received = [UInt8]()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while !String(decoding: received, as: UTF8.self).contains("\r\n\r\n") {
      let count = read(connection, &buffer, buffer.count)
      guard count > 0 else { return }
      received += buffer[..<count]
    }
    let path = String(decoding: received, as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? ""
    lock.withLock { requested.append(path) }
    let head = path == "/landing" ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:\(port)/landing\r\n"
    let answer = Array((head + "Content-Length: 0\r\nConnection: close\r\n\r\n").utf8)
    _ = write(connection, answer, answer.count)
  }
}

/// A redirect would take a request, with the token it carries, to an address nobody chose.
@Suite(.timeLimit(.minutes(1)))
struct RedirectTests {
  @Test func aRequestToTheServiceStaysAtTheServicesAddress() async throws {
    let server = try RedirectingServer()
    let response = try await ServiceClient(baseURL: server.address, token: "t").send("GET", "/api/v1/health")
    #expect(response.status == 307)
    #expect(server.paths == ["/api/v1/health"])
  }

  @Test func theEventStreamStaysAtTheServicesAddress() async throws {
    let server = try RedirectingServer()
    let source = ServiceEventSource(service: ServiceClient(baseURL: server.address, token: "t"))
    await #expect(throws: PluginError.rejected(status: 307, code: nil)) { for try await _ in source.events(after: nil) {} }
    #expect(server.paths == ["/api/v1/events"])
  }

  @Test func aDeliveryStaysAtTheChannelsAddress() async throws {
    let server = try RedirectingServer()
    var request = URLRequest(url: server.address.appendingPathComponent("topic"))
    request.setValue("Bearer t", forHTTPHeaderField: "Authorization")
    #expect(try await URLSessionSender().send(request) == 307)
    #expect(server.paths == ["/topic"])
  }

  @Test func aPingStaysAtTheMonitorsAddress() async throws {
    let server = try RedirectingServer()
    await #expect(throws: PingError.rejected(status: 307)) { try await HTTPPinger(url: server.address.appendingPathComponent("ping")).ping() }
    #expect(server.paths == ["/ping"])
  }
}
#endif
