import Foundation
import InsteonCore

/// The copies of the Insteon device catalog on disk as a process finds them: the one the package
/// ships with, and the one `insteon catalog update` keeps in the per-user cache directory.
///
/// The server reads the cached copy and never writes it; only `insteon catalog update`
/// downloads one.
public struct CachedCatalogFiles: CatalogCopies {

  /// The process's environment, which names the cache directory.
  public let environment: [String: String]

  /// Creates the copies a process with this environment finds.
  ///
  /// - Parameter environment: The process's environment.
  public init(environment: [String: String]) {

    self.environment = environment

  }

  private var store: ProductCatalogStore? {

    guard let catalogPath, let versionPath else {

      return nil

    }

    return ProductCatalogStore(catalogPath: catalogPath, versionPath: versionPath)

  }

  public func bundledVersion() -> DeviceCatalogVersion? {

    try? ProductCatalog.bundledVersion()

  }

  public var catalogPath: String? { CatalogCache.path(environment: environment) }

  public var versionPath: String? { CatalogCache.versionPath(environment: environment) }

  public var hasCachedCopy: Bool { store?.hasCachedCopy ?? false }

  public func cachedVersion() -> DeviceCatalogVersion? { store?.cachedVersion() }

  public func cachedJSON() -> Data? { store?.cachedJSON() }

}

extension CatalogCache {

  /// The catalog a process that never downloads one uses: the cached copy when
  /// ``choose(_:reading:bundled:warn:)`` finds it usable, and the bundled copy otherwise.
  ///
  /// - Parameters:
  ///   - environment: The process's environment, which names the cache directory.
  ///   - warn: Says why a cached copy that is there isn't used.
  /// - Returns: The catalog and which copy it came from.
  /// - Throws: An error if the bundled copy isn't found or can't be read, since without it
  ///   nothing can check a cached copy's guards.
  public static func loadForServing(environment: [String: String], warn: (String) -> Void) throws -> Choice<ProductCatalog> {

    let bundled: ProductCatalog = try ProductCatalog.load(contentsOf: ProductCatalog.bundledCatalogURL())

    let chosen: Choice<ProductCatalog>? = choose(
      CachedCatalogFiles(environment: environment),
      reading: ProductCatalog.init(json:),
      bundled: { bundled },
      warn: warn
    )

    return chosen ?? Choice(catalog: bundled, source: .bundled)

  }

}
