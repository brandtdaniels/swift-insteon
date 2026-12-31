// swift-tools-version: 6.3

import PackageDescription

// The record of a bench run, as a package of its own: it reads the Insteon device catalog with the
// package's own reader, and the root package, its libraries and the iOS scheme never see it.
let package = Package(
  name: "BenchRecord",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "bench-record", targets: ["bench-record"])
  ],
  dependencies: [
    .package(name: "swift-insteon", path: "../.."),
    .package(url: "https://github.com/apple/swift-argument-parser.git", .upToNextMinor(from: "1.8.2"))
  ],
  targets: [
    .target(
      name: "BenchRecord",
      dependencies: [
        .product(name: "InsteonDeviceCatalog", package: "swift-insteon"),
        .product(name: "InsteonProtocol", package: "swift-insteon")
      ]
    ),
    .executableTarget(
      name: "bench-record",
      dependencies: [
        "BenchRecord",
        .product(name: "InsteonCLISupport", package: "swift-insteon"),
        .product(name: "InsteonConfiguration", package: "swift-insteon"),
        .product(name: "InsteonCore", package: "swift-insteon"),
        .product(name: "ArgumentParser", package: "swift-argument-parser")
      ]
    ),
    .testTarget(
      name: "BenchRecordTests",
      dependencies: [
        "BenchRecord",
        .product(name: "InsteonDeviceCatalog", package: "swift-insteon"),
        .product(name: "InsteonProtocol", package: "swift-insteon")
      ]
    )
  ]
)
