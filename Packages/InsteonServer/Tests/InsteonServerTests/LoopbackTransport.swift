import InsteonPluginKit
import NIOCore
import NIOPosix

// The smallest transport there is, standing in for a real one so the tests can hold the plugin
// contract: it carries bytes from a port of its own to the service's loopback port, and registers a
// `kind` and a `ticket` that tell a client how to reach it. This one's ticket is the address it
// listens on.

/// Accepts TCP connections on a loopback port of its own and passes each one, byte for byte, to the
/// service's loopback port. It reads no HTTP, and a connection ends when either side closes it or
/// the forwarder stops.
struct LoopbackForwarder: Sendable {
  private let upstreamPort: Int
  private let listenPort: Int

  /// Creates a forwarder.
  /// - Parameters:
  ///   - upstreamPort: The service's loopback port.
  ///   - listenPort: The loopback port to accept on. 0 lets the system choose.
  init(upstreamPort: Int, listenPort: Int = 0) {
    self.upstreamPort = upstreamPort
    self.listenPort = listenPort
  }

  /// Accepts and forwards connections until the task is canceled, which closes them all.
  ///
  /// - Parameter onListening: Called once with the port the forwarder accepts on.
  /// - Throws: An error when the port can't be bound.
  func run(onListening: @Sendable (Int) -> Void) async throws {
    let listener = try await ServerBootstrap(group: NIOSingletons.posixEventLoopGroup)
      .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
      .bind(host: "127.0.0.1", port: listenPort) { channel in
        channel.eventLoop.makeCompletedFuture { try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel) }
      }
    onListening(listener.channel.localAddress?.port ?? listenPort)
    let upstreamPort = upstreamPort
    try await listener.executeThenClose { connections in
      await withDiscardingTaskGroup { group in
        do {
          for try await connection in connections {
            group.addTask { await Self.forward(connection, toUpstreamPort: upstreamPort) }
          }
        } catch {
          // The listener closed; the connections in flight end with the group.
        }
      }
    }
  }

  /// Joins one accepted connection to a new connection to the service and copies both ways.
  private static func forward(_ client: NIOAsyncChannel<ByteBuffer, ByteBuffer>, toUpstreamPort port: Int) async {
    do {
      // The accepted connection is closed on every path out, including a service that doesn't answer.
      try await client.executeThenClose { clientInbound, clientOutbound in
        let upstream = try await ClientBootstrap(group: NIOSingletons.posixEventLoopGroup)
          .connect(host: "127.0.0.1", port: port) { channel in
            channel.eventLoop.makeCompletedFuture { try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel) }
          }
        try await upstream.executeThenClose { upstreamInbound, upstreamOutbound in
          try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { for try await bytes in clientInbound { try await upstreamOutbound.write(bytes) } }
            group.addTask { for try await bytes in upstreamInbound { try await clientOutbound.write(bytes) } }
            // The first side to end ends the connection.
            _ = try await group.next()
            group.cancelAll()
          }
        }
      }
    } catch {
      // The connection ended or the service refused it; there is nobody to tell.
    }
  }
}

/// A transport that forwards a loopback port to the service and registers itself as a route.
struct LoopbackTransport: Sendable {
  /// The route kind this transport registers.
  static let kind = "loopback"

  private let forwarder: LoopbackForwarder
  private let registrar: RouteRegistrar
  private let kind: String

  /// Creates a transport.
  /// - Parameters:
  ///   - service: The service, with a `routes` token, for registering the route.
  ///   - upstreamPort: The service's loopback port.
  ///   - listenPort: The loopback port to accept on. 0 lets the system choose.
  ///   - kind: The route kind to register.
  init(service: ServiceClient, upstreamPort: Int, listenPort: Int = 0, kind: String = LoopbackTransport.kind) {
    forwarder = LoopbackForwarder(upstreamPort: upstreamPort, listenPort: listenPort)
    registrar = RouteRegistrar(service: service)
    self.kind = kind
  }

  /// Forwards connections and keeps the route registered until the task is canceled, then removes the route.
  ///
  /// The route is registered once the listener accepts connections, so a client that reads the route
  /// can reach it. The route is removed when the transport stops for any reason, including a failed
  /// registration.
  ///
  /// - Parameter onRegistered: Called once with the port the transport accepts on, after the route is registered.
  /// - Throws: A ``PluginError`` when the route can't be registered, for example a token without the `routes` or `admin` scope.
  func run(onRegistered: @Sendable (Int) -> Void = { _ in }) async throws {
    let (ports, announce) = AsyncStream<Int>.makeStream()
    let forwarder = forwarder, registrar = registrar, kind = kind
    var failure: (any Error)?
    var registered = false
    do {
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
          defer { announce.finish() }
          try await forwarder.run { announce.yield($0) }
        }
        for await port in ports {
          try await registrar.register(kind: kind, ticket: "127.0.0.1:" + String(port))
          registered = true
          onRegistered(port)
          break
        }
        try await group.next()
        group.cancelAll()
      }
    } catch is CancellationError {
      // Stopped on purpose.
    } catch {
      failure = error
    }
    // The route is removed even when the task was canceled: the request isn't tied to cancellation.
    if registered { try? await registrar.unregister(kind: kind) }
    if let failure { throw failure }
  }
}
