import Foundation
import InsteonCore

/// The two copies of the Insteon device catalog the `insteon` command and the server choose between, as they are on disk: the
/// one bundled next to the command, and the one `insteon catalog update` keeps in the cache
/// directory.
public protocol CatalogCopies {

  /// The bundled copy's version, or `nil` if the bundle or its manifest isn't there.
  func bundledVersion() -> DeviceCatalogVersion?

  /// The cached copy's file, or `nil` if there's no cache directory, as when neither
  /// `XDG_CACHE_HOME` nor `HOME` is set.
  var catalogPath: String? { get }

  /// The file of the cached copy's version, or `nil` if there's no cache directory.
  var versionPath: String? { get }

  /// Whether there's a cached copy, readable or not.
  var hasCachedCopy: Bool { get }

  /// The cached copy's version, or `nil` if there's no cached copy or its version can't be
  /// read.
  func cachedVersion() -> DeviceCatalogVersion?

  /// The cached copy's JSON, or `nil` if there's none or it can't be read.
  func cachedJSON() -> Data?

}

extension CatalogCopies {

  /// Whether there's a cache directory to keep a copy in: both files have a path.
  public var hasCacheDirectory: Bool { catalogPath != nil && versionPath != nil }

  /// The copy a download is compared with: the cached one when `CatalogCache.source(bundled:cached:)`
  /// chooses it and it reads as a catalog, and otherwise the bundled one.
  ///
  /// - Parameters:
  ///   - bundled: The bundled copy's version.
  ///   - isReadable: Whether a cached copy's JSON reads as a catalog.
  /// - Returns: The copy's version, with its JSON and cached version when it's the cached copy.
  public func copyInUse(bundled: DeviceCatalogVersion, isReadable: (Data) -> Bool) -> (json: Data?, cachedVersion: DeviceCatalogVersion?, version: DeviceCatalogVersion) {
    if let cached = cachedVersion(), CatalogCache.source(bundled: bundled, cached: cached) == .cached, let json = cachedJSON(), isReadable(json) {
      return (json, cached, cached)
    }
    return (nil, nil, bundled)
  }

}
