import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How a redirect that isn't followed reads.
enum Redirect {
  static func isRedirect(_ status: Int) -> Bool { (300..<400).contains(status) }

  static func isPermanent(_ status: Int) -> Bool { status == 301 || status == 308 }

  static func description(of address: String, status: Int) -> String {
    "\(address) answered with a redirect (\(status)), which is never followed." + (isPermanent(status) ? " Use the address it redirects to." : "")
  }
}

/// Answers every redirect by not following it, so the redirect itself is the answer.
///
/// Each request here carries a token or goes to a secret address, and a redirect would take it to an
/// address nobody chose.
final class RefusingRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}
