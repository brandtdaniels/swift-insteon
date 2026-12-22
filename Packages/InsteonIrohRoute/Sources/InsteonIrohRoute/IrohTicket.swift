import Foundation

/// Where the home endpoint is, as a pairing document's `iroh` route says it.
///
/// A ticket reads `iroh1:<endpoint id>[,r=<relay URL>]*[,i=<ip:port>]*`: printable ASCII with no
/// spaces, at most ``maximumLength`` bytes, as the service requires. The endpoint id is a public key
/// in z-base-32, so a ticket isn't a secret: the client token still guards every request. A comma or a
/// percent sign inside a relay URL is written `%2C` or `%25`. `iroh1` versions the format, so a client
/// skips a ticket of another version rather than guess.
public struct IrohTicket: Equatable, Sendable {

  /// A ticket that breaks the format, or that isn't one.
  public struct Invalid: Error, Equatable, Sendable {
    /// What is wrong, never the ticket itself.
    public let reason: String
  }

  /// The longest ticket the service accepts.
  public static let maximumLength = 1024

  /// The endpoint's public key, 52 characters of z-base-32.
  public let endpointID: String

  /// The relays that reach the endpoint, in the ticket's order.
  public let relays: [URL]

  /// Direct addresses to try before a relay, as `host:port` with an IPv6 host in brackets.
  public let directAddresses: [String]

  private static let prefix = "iroh1:"
  private static let alphabet = Set("ybndrfg8ejkmcpqxot1uwisza345h769")

  /// Reads a ticket.
  ///
  /// - Throws: ``Invalid`` for a ticket of another version, one that is too long or not printable ASCII,
  ///   an endpoint id that isn't one, an unknown field, a relay that isn't an `http` or `https` URL, or a
  ///   direct address without a port from 1 through 65535.
  public init(parsing text: String) throws {
    guard text.utf8.count <= Self.maximumLength, text.utf8.allSatisfy({ (0x21...0x7e).contains($0) }) else {
      throw Invalid(reason: "a ticket is at most \(Self.maximumLength) printable ASCII characters without spaces")
    }
    guard text.hasPrefix(Self.prefix) else { throw Invalid(reason: "not an iroh1 ticket") }
    let fields = text.dropFirst(Self.prefix.count).split(separator: ",", omittingEmptySubsequences: false)
    guard let id = fields.first, id.count == 52, id.allSatisfy({ Self.alphabet.contains($0) }) else {
      throw Invalid(reason: "the endpoint id isn't one")
    }
    var relays: [URL] = []
    var addresses: [String] = []
    for field in fields.dropFirst() {
      if field.hasPrefix("r=") {
        let unescaped = try Self.unescape(field.dropFirst(2))
        guard let url = URL(string: unescaped), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else {
          throw Invalid(reason: "a relay isn't an http or https URL")
        }
        relays.append(url)
      } else if field.hasPrefix("i=") {
        let address = String(field.dropFirst(2))
        guard Self.isSocketAddress(address) else { throw Invalid(reason: "a direct address isn't host:port") }
        addresses.append(address)
      } else {
        throw Invalid(reason: "unknown ticket field")
      }
    }
    endpointID = String(id)
    self.relays = relays
    directAddresses = addresses
  }

  private static func unescape(_ text: Substring) throws -> String {
    var out = ""
    var index = text.startIndex
    while index < text.endIndex {
      let character = text[index]
      index = text.index(after: index)
      guard character == "%" else {
        out.append(character)
        continue
      }
      guard let end = text.index(index, offsetBy: 2, limitedBy: text.endIndex) else {
        throw Invalid(reason: "bad escape in ticket")
      }
      switch text[index..<end] {
      case "25": out.append("%")
      case "2C", "2c": out.append(",")
      default: throw Invalid(reason: "bad escape in ticket")
      }
      index = end
    }
    return out
  }

  private static func isSocketAddress(_ text: String) -> Bool {
    guard let colon = text.lastIndex(of: ":") else { return false }
    let host = text[..<colon]
    guard let port = Int(text[text.index(after: colon)...]), (1...65535).contains(port), !host.isEmpty else { return false }
    if host.hasPrefix("[") { return host.hasSuffix("]") && host.count > 2 }
    return !host.contains(":")
  }

}
