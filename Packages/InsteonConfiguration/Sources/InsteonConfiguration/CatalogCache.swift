import Foundation
import InsteonCore

/// Which copy of the Insteon device catalog the `insteon` command uses.
public enum CatalogSource: Hashable, Sendable {

  /// The copy that ships with the package, in the bundle next to the command.
  case bundled

  /// The copy `insteon catalog update` downloaded into the cache directory.
  case cached

}

/// The `insteon` command's own copy of the Insteon device catalog, which
/// `insteon catalog update` downloads so new catalog data reaches the command without a new
/// release of the package.
///
/// The copy is `$XDG_CACHE_HOME/insteon/catalog.json`, or `~/.cache/insteon/catalog.json`,
/// with its version, such as `"0.6.26"`, in `catalog-version.json` beside it. Both hold only
/// the public catalog.
public enum CatalogCache {

  /// The catalog's path inside the cache directory: `insteon/catalog.json`.
  public static let relativePath: String = "insteon/catalog.json"

  /// The path of the catalog's version inside the cache directory:
  /// `insteon/catalog-version.json`.
  public static let versionRelativePath: String = "insteon/catalog-version.json"

  /// The cached catalog's file, as `CachePaths.path(_:environment:)` finds it.
  ///
  /// - Parameter environment: The process's environment.
  /// - Returns: The path, or `nil` if neither `XDG_CACHE_HOME` nor `HOME` is set.
  public static func path(environment: [String: String]) -> String? {

    CachePaths.path(relativePath, environment: environment)

  }

  /// The file of the cached catalog's version, as `CachePaths.path(_:environment:)` finds it.
  ///
  /// - Parameter environment: The process's environment.
  /// - Returns: The path, or `nil` if neither `XDG_CACHE_HOME` nor `HOME` is set.
  public static func versionPath(environment: [String: String]) -> String? {

    CachePaths.path(versionRelativePath, environment: environment)

  }

  /// Which copy of the catalog to use.
  ///
  /// The cached copy is used when it has the same MAJOR.MINOR as the bundled copy, so the
  /// package reads its format, and a PATCH at least as high, so it's at least as new.
  /// Without a bundled copy, nothing can check a cached copy's guards, so the bundled copy is
  /// still the answer and the cached one isn't used; without a cached copy, the bundled one
  /// is.
  ///
  /// ```swift
  /// let bundled = DeviceCatalogVersion(major: 0, minor: 6, patch: 25)
  ///
  /// CatalogCache.source(bundled: bundled, cached: DeviceCatalogVersion("0.6.26"))   // .cached
  /// CatalogCache.source(bundled: bundled, cached: DeviceCatalogVersion("0.6.24"))   // .bundled
  /// CatalogCache.source(bundled: bundled, cached: DeviceCatalogVersion("0.7.0"))    // .bundled
  /// ```
  ///
  /// - Parameters:
  ///   - bundled: The bundled copy's version, or `nil` if the bundle isn't there.
  ///   - cached: The cached copy's version, or `nil` if there's no cached copy.
  /// - Returns: The copy to use.
  public static func source(bundled: DeviceCatalogVersion?, cached: DeviceCatalogVersion?) -> CatalogSource {

    guard let cached else {

      return .bundled

    }

    guard let bundled else {

      return .bundled

    }

    guard cached.isCompatible(with: bundled), cached.patch >= bundled.patch else {

      return .bundled

    }

    return .cached

  }

  /// What to do with the cached copy of the catalog, once it's read and checked against the
  /// bundled copy.
  public enum CachedCatalog<Catalog> {

    /// Use the cached copy.
    case use(Catalog)

    /// Use the bundled copy, after the warning, as the cached copy weakens its guards.
    case useBundled(warning: String)

    /// Use no catalog, after the warning, as the bundled copy, which the cached one is checked
    /// against, is missing or can't be read.
    case useNone(warning: String)

    /// The cached copy can't be read as a catalog.
    case unreadable

  }

  /// Reads the cached copy of the catalog and says which copy to use.
  ///
  /// - Parameters:
  ///   - json: The cached copy's JSON.
  ///   - path: The cached copy's file, for a warning.
  ///   - reading: Reads and checks a catalog, as `ProductCatalog.init(json:)` does.
  /// - Returns: What to do.
  public static func cachedCatalog<Catalog>(_ json: Data, path: String, reading: (Data) throws -> Catalog) -> CachedCatalog<Catalog> {

    do {

      return .use(try reading(json))

    } catch let ProductCatalogError.weakensGuards(weakenings) {

      return .useBundled(warning: CachedCatalogText.cachedWeakensGuards(path: path, weakenings))

    } catch ProductCatalogError.bundledCopyMissing {

      return .useNone(warning: CachedCatalogText.cachedUnchecked(path: path, bundledIsMissing: true))

    } catch ProductCatalogError.bundledCopyUnreadable {

      return .useNone(warning: CachedCatalogText.cachedUnchecked(path: path, bundledIsMissing: false))

    } catch {

      return .unreadable

    }

  }

  /// A copy of the catalog the command uses, and which copy it is.
  public struct Choice<Catalog> {

    /// The catalog.
    public let catalog: Catalog

    /// Which copy it was read from.
    public let source: CatalogSource

    /// Creates a choice.
    ///
    /// - Parameters:
    ///   - catalog: The catalog.
    ///   - source: Which copy it was read from.
    public init(catalog: Catalog, source: CatalogSource) {

      self.catalog = catalog
      self.source = source

    }

  }

  /// Loads the copy of the catalog the command uses, as ``source(bundled:cached:)`` and
  /// ``cachedCatalog(_:path:reading:)`` choose it, saying with a one-line warning when a
  /// cached copy is there but isn't used.
  ///
  /// A cached copy whose version can't be read, or that can't be read as a catalog, isn't
  /// used, and the bundled copy is. One that weakens the bundled copy's guards isn't used
  /// either. One that can't be checked, since the bundled copy is missing or can't be read,
  /// means no copy is used.
  ///
  /// - Parameters:
  ///   - copies: The copies on disk.
  ///   - reading: Reads and checks the cached copy's JSON, as `ProductCatalog.init(json:)`
  ///     does.
  ///   - bundled: Loads the bundled copy, or returns `nil`, after its own warning, if it can't.
  ///   - warn: Prints a warning.
  /// - Returns: The copy to use, or `nil` if none can be used.
  public static func choose<Catalog>(
    _ copies: some CatalogCopies,
    reading: (Data) throws -> Catalog,
    bundled: () -> Catalog?,
    warn: (String) -> Void
  ) -> Choice<Catalog>? {

    let bundledVersion: DeviceCatalogVersion? = copies.bundledVersion()
    let cachedVersion: DeviceCatalogVersion? = copies.cachedVersion()
    let path: String = copies.catalogPath ?? relativePath

    if cachedVersion == nil, copies.hasCachedCopy, let versionPath = copies.versionPath {

      warn(
        "insteon: warning: the cached Insteon device catalog's version, \(versionPath), couldn't be read, so the cached copy isn't used. "
          + "'insteon catalog update' downloads it again."
      )

    }

    func useBundled() -> Choice<Catalog>? {

      bundled().map { (catalog: Catalog) -> Choice<Catalog> in Choice(catalog: catalog, source: .bundled) }

    }

    guard source(bundled: bundledVersion, cached: cachedVersion) == .cached else {

      return useBundled()

    }

    if let json = copies.cachedJSON() {

      switch cachedCatalog(json, path: path, reading: reading) {
      case let .use(catalog):
        return Choice(catalog: catalog, source: .cached)
      case let .useBundled(warning):
        warn(warning)
        return useBundled()
      case let .useNone(warning):
        warn(warning)
        return nil
      case .unreadable:
        break
      }

    }

    warn(
      "insteon: warning: the cached Insteon device catalog at \(path) couldn't be read, "
        + "so it isn't used. 'insteon catalog update' downloads it again."
    )

    return useBundled()

  }

  /// Reads the cached catalog's version from its file's JSON, a string such as `"0.6.26"`.
  ///
  /// - Parameter json: The file's contents.
  /// - Returns: The version, or `nil` if the contents aren't a version.
  public static func version(json: Data) -> DeviceCatalogVersion? {

    ProductCatalogStore.version(json: json)

  }

  /// The cached catalog's version as its file's JSON, a string such as `"0.6.26"`.
  ///
  /// - Parameter version: The version.
  /// - Returns: The JSON.
  /// - Throws: `EncodingError` if the version can't be encoded.
  public static func versionJSON(_ version: DeviceCatalogVersion) throws -> Data {

    try ProductCatalogStore.versionJSON(version)

  }

}

/// Two choices are equal when they chose the same catalog from the same copy.
extension CatalogCache.Choice: Equatable where Catalog: Equatable {}
