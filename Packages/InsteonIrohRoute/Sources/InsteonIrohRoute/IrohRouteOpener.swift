import Foundation
import InsteonClient

/// Opens a tunnel to a home endpoint and says where it listens on this device.
///
/// The tunnel is what links iroh. It listens on a loopback address, carries each connection to the
/// endpoint over an encrypted iroh stream, and forwards bytes without reading HTTP, so the service's
/// authentication, scopes, replay keys and event streams work through it as they do on the LAN.
/// Opening a ticket again returns the listener already open for that endpoint.
public protocol IrohTunneling: Sendable {

  /// Opens, or reuses, a tunnel to the ticket's endpoint.
  ///
  /// - Returns: The `http` address on this device that reaches the service through the tunnel.
  func openTunnel(to ticket: IrohTicket) async throws -> URL

}

/// The opener for a pairing document's `iroh` route.
///
/// Give it to ``ClientConnection`` with the other openers: it reads the route's ticket and asks the
/// tunnel for a local address. A route with no ticket, or one that breaks the format, never reaches the
/// tunnel and ``ConnectionPathError`` names the route as not opened.
public struct IrohRouteOpener: RouteOpening {

  public let kind = "iroh"

  private let tunnel: any IrohTunneling

  /// - Parameter tunnel: Opens tunnels to home endpoints.
  public init(tunnel: any IrohTunneling) {
    self.tunnel = tunnel
  }

  public func open(ticket: String?) async throws -> URL {
    guard let ticket else { throw IrohTicket.Invalid(reason: "the route has no ticket") }
    return try await tunnel.openTunnel(to: IrohTicket(parsing: ticket))
  }

}
