// swift-tools-version: 6.3

import PackageDescription

// The server is optional: its framework is outside the libraries' dependency graph.
// The reference plugins depend on neither the service nor its HTTP layer: a plugin speaks the public
// HTTP contract, so a plugin author builds against InsteonPluginKit, a library of the root package
// (or against no Swift at all), and the service builds without them.
let package = Package(
  name: "InsteonServer",
  platforms: [.macOS(.v14)],
  products: [
    .executable(name: "insteon-server", targets: ["insteon-server"]),
    .library(name: "InsteonLoopbackTransport", targets: ["InsteonLoopbackTransport"]),
    .executable(name: "insteon-reference-transport", targets: ["insteon-reference-transport"]),
    .executable(name: "insteon-reference-notifier", targets: ["insteon-reference-notifier"]),
    .executable(name: "insteon-health-ping", targets: ["insteon-health-ping"]),
    .executable(name: "insteon-notifier", targets: ["insteon-notifier"]),
    .executable(name: "insteon-mcp", targets: ["insteon-mcp"])
  ],
  dependencies: [
    .package(name: "swift-insteon", path: "../.."),
    .package(url: "https://github.com/hummingbird-project/hummingbird.git", .upToNextMinor(from: "2.28.1")),
    .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0"),
    .package(url: "https://github.com/apple/swift-crypto.git", .upToNextMinor(from: "5.0.3")),
    .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.11.0"),
    .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.60.0")
  ],
  targets: [
    .target(
      name: "InsteonHTTP",
      dependencies: [
        .product(name: "InsteonService", package: "swift-insteon"),
        .product(name: "InsteonCore", package: "swift-insteon"),
        .product(name: "InsteonProtocol", package: "swift-insteon"),
        .product(name: "InsteonScheduling", package: "swift-insteon"),
        .product(name: "InsteonModem", package: "swift-insteon"),
        .product(name: "InsteonHubClient", package: "swift-insteon"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "Logging", package: "swift-log"),
        .product(name: "Hummingbird", package: "hummingbird"),
        .product(name: "HummingbirdCore", package: "hummingbird"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
        .product(name: "HTTPTypes", package: "swift-http-types")
      ]
    ),
    .testTarget(
      name: "InsteonHTTPTests",
      dependencies: ["InsteonHTTP", .product(name: "InsteonScheduling", package: "swift-insteon"), .product(name: "InsteonModem", package: "swift-insteon"), .product(name: "InsteonHubClient", package: "swift-insteon"), .product(name: "InsteonService", package: "swift-insteon"), .product(name: "InsteonCore", package: "swift-insteon"), .product(name: "HummingbirdTesting", package: "hummingbird"), .product(name: "Hummingbird", package: "hummingbird"), .product(name: "HTTPTypes", package: "swift-http-types"), .product(name: "ServiceLifecycleTestKit", package: "swift-service-lifecycle"), .product(name: "Logging", package: "swift-log"), .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOEmbedded", package: "swift-nio")]
    ),
    .target(
      name: "InsteonServerSupport",
      dependencies: [
        "InsteonHTTP",
        .product(name: "InsteonScheduling", package: "swift-insteon"),
        .product(name: "InsteonService", package: "swift-insteon"),
        .product(name: "InsteonCore", package: "swift-insteon"),
        .product(name: "InsteonConfiguration", package: "swift-insteon"),
        .product(name: "InsteonModem", package: "swift-insteon"),
        .product(name: "InsteonHubClient", package: "swift-insteon"),
        .product(name: "Logging", package: "swift-log"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "Hummingbird", package: "hummingbird"),
        .product(name: "HummingbirdCore", package: "hummingbird"),
        .product(name: "ServiceLifecycle", package: "swift-service-lifecycle")
      ]
    ),
    .target(
      name: "InsteonLoopbackTransport",
      dependencies: [
        .product(name: "InsteonPluginKit", package: "swift-insteon"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio")
      ]
    ),
    .executableTarget(name: "insteon-reference-transport", dependencies: ["InsteonLoopbackTransport", .product(name: "InsteonPluginKit", package: "swift-insteon")]),
    .executableTarget(name: "insteon-reference-notifier", dependencies: [.product(name: "InsteonPluginKit", package: "swift-insteon")]),
    .executableTarget(name: "insteon-health-ping", dependencies: [.product(name: "InsteonPluginKit", package: "swift-insteon")]),
    .executableTarget(name: "insteon-notifier", dependencies: [.product(name: "InsteonPluginKit", package: "swift-insteon")]),
    // A front end for an assistant, over the Model Context Protocol. Like the reference plugins it
    // speaks only the public HTTP contract.
    .target(name: "InsteonMCP", dependencies: [.product(name: "InsteonPluginKit", package: "swift-insteon")]),
    .executableTarget(name: "insteon-mcp", dependencies: ["InsteonMCP", .product(name: "InsteonPluginKit", package: "swift-insteon")]),
    .executableTarget(name: "insteon-server", dependencies: ["InsteonServerSupport", .product(name: "Logging", package: "swift-log")]),
    .testTarget(
      name: "InsteonServerTests",
      dependencies: [
        "InsteonServerSupport",
        "InsteonHTTP",
        .product(name: "InsteonPluginKit", package: "swift-insteon"),
        "InsteonLoopbackTransport",
        "InsteonMCP",
        .product(name: "InsteonDeviceCatalog", package: "swift-insteon"),
        .product(name: "InsteonScheduling", package: "swift-insteon"),
        .product(name: "InsteonLinking", package: "swift-insteon"),
        .product(name: "InsteonProtocol", package: "swift-insteon"),
        .product(name: "InsteonCore", package: "swift-insteon"),
        .product(name: "InsteonModem", package: "swift-insteon"),
        .product(name: "InsteonHubClient", package: "swift-insteon"),
        .product(name: "InsteonNetworking", package: "swift-insteon"),
        .product(name: "InsteonService", package: "swift-insteon"),
        .product(name: "InsteonConfiguration", package: "swift-insteon"),
        .product(name: "Logging", package: "swift-log")
      ]
    )
  ]
)
