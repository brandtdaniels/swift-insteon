import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InsteonNetworking

/// An `HTTPClient` that behaves like a Hub: it keeps a 100-byte reply buffer, starts it over
/// for each command, and answers each command with bytes chosen by a script.
actor FakeHub: HTTPClient {

  private(set) var buffer = [UInt8](repeating: 0, count: 100)

  private(set) var endIndex = 0

  private(set) var requests: [String] = []

  /// Every command written, in order, for tests that need to wait for a write.
  nonisolated let writes: AsyncStream<[UInt8]>

  private let writesContinuation: AsyncStream<[UInt8]>.Continuation

  private let respond: @Sendable ([UInt8]) -> [UInt8]

  private let status: Int

  private var failingReads: Int

  private var failingWrites = 0

  private var ignoredWrites = 0

  private var unansweredClears = 0

  /// The statuses the next requests are answered with, in order, before the script answers.
  private var scriptedStatuses: [Int] = []

  /// Whether every request times out, as for a Hub that isn't at the address.
  private let isUnreachable: Bool

  /// - Parameters:
  ///   - status: The HTTP status for every request.
  ///   - failingReads: How many buffer reads time out before reads succeed.
  ///   - isUnreachable: Whether every request times out, as for a Hub that isn't at the address.
  ///   - respond: Given each command written, returns what the modem puts in the buffer.
  init(
    status: Int = 200,
    failingReads: Int = 0,
    isUnreachable: Bool = false,
    respond: @escaping @Sendable ([UInt8]) -> [UInt8] = { $0 + [0x06] }
  ) {

    (writes, writesContinuation) = AsyncStream.makeStream()
    self.status = status
    self.failingReads = failingReads
    self.isUnreachable = isUnreachable
    self.respond = respond

  }

  /// Makes the next buffer reads time out, as when the Hub is busy.
  ///
  /// - Parameter count: How many reads time out before reads succeed again.
  func failNextReads(_ count: Int) {

    failingReads = count

  }

  /// Makes the next commands written time out without reaching the modem, as when the Hub is
  /// busy.
  ///
  /// - Parameter count: How many writes time out before writes succeed again.
  func failNextWrites(_ count: Int) {

    failingWrites = count

  }

  /// Makes the Hub answer the next commands written without running them: nothing reaches the
  /// modem and the buffer isn't started over, so it still holds the last exchange.
  ///
  /// - Parameter count: How many commands are ignored.
  func ignoreNextWrites(_ count: Int) {

    ignoredWrites = count

  }

  /// Makes the next clears of the buffer happen but go unanswered, as when the Hub's response
  /// is lost.
  ///
  /// - Parameter count: How many clears go unanswered.
  func loseNextClearResponses(_ count: Int) {

    unansweredClears = count

  }

  /// Answers the next requests with an HTTP status and no effect on the buffer, as when the Hub
  /// is busy or failing.
  ///
  /// - Parameter statuses: The status for each of the next requests, in order.
  func answerNextRequests(with statuses: [Int]) {

    scriptedStatuses = statuses

  }

  /// Puts bytes in the buffer as if the modem had received them, such as a device's message.
  func deliver(_ bytes: [UInt8]) {

    for byte in bytes {

      buffer[endIndex] = byte
      endIndex = (endIndex + 1) % buffer.count

    }

  }

  func send(_ request: URLRequest) async throws -> HTTPResponse {

    let path = request.url?.path ?? ""
    let query = request.url?.query ?? ""
    requests.append("\(request.httpMethod ?? "") \(path)")

    if isUnreachable {

      throw URLError(.timedOut)

    }

    if !scriptedStatuses.isEmpty {

      return HTTPResponse(statusCode: scriptedStatuses.removeFirst())

    }

    guard status == 200 else {

      return HTTPResponse(statusCode: status)

    }

    switch path {
    case "/3":
      if failingWrites > 0 {

        failingWrites -= 1
        throw URLError(.timedOut)

      }

      if ignoredWrites > 0 {

        ignoredWrites -= 1
        break

      }

      let command = Self.bytes(fromHex: String(query.prefix { $0 != "=" }))
      clear()
      deliver(respond(command))
      writesContinuation.yield(command)
    case "/0":
      break
    case "/1":
      clear()

      if unansweredClears > 0 {

        unansweredClears -= 1
        throw URLError(.timedOut)

      }
    case "/buffstatus.xml":
      if failingReads > 0 {

        failingReads -= 1
        throw URLError(.timedOut)

      }

      let digits = buffer.map(Self.hex).joined() + Self.hex(UInt8(endIndex * 2))
      return HTTPResponse(statusCode: 200, body: Data("<response><BS>\(digits)</BS></response>".utf8))
    default:
      return HTTPResponse(statusCode: 404)
    }

    return HTTPResponse(statusCode: 200)

  }

  private func clear() {

    buffer = [UInt8](repeating: 0, count: buffer.count)
    endIndex = 0

  }

  private static func hex(_ byte: UInt8) -> String {

    byte < 0x10 ? "0" + String(byte, radix: 16, uppercase: true) : String(byte, radix: 16, uppercase: true)

  }

  private static func bytes(fromHex text: String) -> [UInt8] {

    let digits = Array(text)

    return stride(from: 0, to: digits.count - 1, by: 2).compactMap { UInt8(String(digits[$0...$0 + 1]), radix: 16) }

  }

}
