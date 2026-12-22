import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers every redirect by not following it, so the redirect itself is the answer.
///
/// Each request here carries a token or goes to a secret address, and a redirect would take it to an
/// address nobody chose.
final class RefusingRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}
