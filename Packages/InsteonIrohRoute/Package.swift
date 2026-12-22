// swift-tools-version: 6.3

import PackageDescription

// The iroh route for a client: reads a route ticket and asks a tunnel to open it. Nothing here
// links iroh, so it builds and tests on every platform. The tunnel that does link iroh is a
// separate package (next to this one) that only Apple platforms build, so the root package and
// Linux CI never see the binary dependency.
let package = Package(
  name: "InsteonIrohRoute",
  platforms: [.macOS(.v13), .iOS(.v16)],
  products: [
    .library(name: "InsteonIrohRoute", targets: ["InsteonIrohRoute"])
  ],
  dependencies: [
    .package(name: "swift-insteon", path: "../..")
  ],
  targets: [
    .target(
      name: "InsteonIrohRoute",
      dependencies: [.product(name: "InsteonClient", package: "swift-insteon")]
    ),
    .testTarget(
      name: "InsteonIrohRouteTests",
      dependencies: ["InsteonIrohRoute", .product(name: "InsteonClient", package: "swift-insteon")]
    )
  ]
)
