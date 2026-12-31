import Foundation
import InsteonCore

/// The copies of the Insteon device catalog on disk as a process finds them: the one the package
/// ships with, and the one `insteon catalog update` keeps in the per-user cache directory.
///
/// `insteon catalog update` downloads a copy, and so does a server that was told to with
/// ``refresh(download:)``.
public struct CachedCatalogFiles: CatalogCopies, Sendable {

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

extension CachedCatalogFiles {

  /// Downloads the published catalog and saves it in the cache directory when it differs from the copy in use.
  ///
  /// - Parameter download: Asks the catalog's site, as `ProductCatalog.update(replacing:currentVersion:from:requestTimeout:resourceTimeout:)`
  ///   does, which refuses a copy in another format, older than the one in use, or that weakens the bundled copy's guards.
  /// - Returns: The version saved, or `nil` when the published copy is the copy in use.
  /// - Throws: ``CatalogRefreshError`` when there's no bundled copy or no cache directory, and whatever `download` or saving throws.
  public func refresh(
    download: (_ current: Data?, _ currentVersion: DeviceCatalogVersion?) async throws -> ProductCatalogUpdate
  ) async throws -> DeviceCatalogVersion? {

    guard let bundled = bundledVersion() else { throw CatalogRefreshError.noBundledCatalog }
    guard let store else { throw CatalogRefreshError.noCacheDirectory }

    let copy = copyInUse(bundled: bundled, isReadable: { json in (try? ProductCatalog(json: json)) != nil })

    switch try await download(copy.json, copy.cachedVersion) {
    case .unchanged:
      return nil
    case let .updated(json, version):
      // `insteon catalog update` may have saved a newer copy while this one was on its way, and it stays.
      if let saved = cachedVersion(), saved != version, CatalogCache.source(bundled: version, cached: saved) == .cached { return nil }
      try store.save(json: json, version: version)
      return version
    }

  }

}

/// Why a refresh of the cached Insteon device catalog couldn't start.
public enum CatalogRefreshError: Error, Equatable {
  /// The catalog the package ships with isn't there.
  case noBundledCatalog
  /// Neither `XDG_CACHE_HOME` nor `HOME` names a place to keep a copy.
  case noCacheDirectory
}

extension CatalogCache {

  /// The catalog a process uses without asking the catalog's site: the cached copy when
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
