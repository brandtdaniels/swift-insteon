import Foundation

extension Foundation.Bundle {
    static nonisolated let module: Bundle = {
        let mainPath = Bundle.main.bundleURL.appendingPathComponent("swift-insteon_InsteonDeviceCatalog.resources").path
        let buildPath = "/src/Packages/InsteonIrohRoute/.build/x86_64-unknown-linux-gnu/debug/swift-insteon_InsteonDeviceCatalog.resources"

        let preferredBundle = Bundle(path: mainPath)

        guard let bundle = preferredBundle ?? Bundle(path: buildPath) else {
            // Users can write a function called fatalError themselves, we should be resilient against that.
            Swift.fatalError("could not load resource bundle: from \(mainPath) or \(buildPath)")
        }

        return bundle
    }()
}