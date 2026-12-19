import Foundation
import InsteonConfiguration
import InsteonCore

/// What `insteon catalog` and `insteon catalog update` print.
public enum CatalogText {

  /// The lines `insteon catalog` prints: the bundled copy's version, the cached copy's, and
  /// which copy is in use.
  ///
  /// - Parameters:
  ///   - bundled: The bundled copy's version, or `nil` if the bundle isn't there.
  ///   - cached: The cached copy's version, or `nil` if there's none or it can't be read.
  ///   - hasCachedFile: Whether there's a cached copy, so a `nil` version means it can't be
  ///     read.
  ///   - inUse: The copy in use, or `nil` if neither can be read.
  /// - Returns: The lines.
  public static func status(
    bundled: DeviceCatalogVersion?,
    cached: DeviceCatalogVersion?,
    hasCachedFile: Bool,
    inUse: CatalogSource?
  ) -> [String] {

    let bundledText: String = bundled.map { "\($0)" } ?? "missing"
    let cachedText: String

    if let cached {

      cachedText = "\(cached)"

    } else {

      cachedText = hasCachedFile ? "unreadable" : "none"

    }

    let inUseText: String

    switch inUse {
    case .bundled:
      inUseText = "bundled"
    case .cached:
      inUseText = "cached"
    case nil:
      inUseText = "none"
    }

    return [
      "Bundled:  \(bundledText)",
      "Cached:   \(cachedText)",
      "In use:   \(inUseText)"
    ]

  }

  /// Why there's nowhere to keep a downloaded copy: neither `XDG_CACHE_HOME` nor `HOME` is an
  /// absolute path.
  public static let noCacheDirectory: String =
    "Neither XDG_CACHE_HOME nor HOME is set to an absolute path, so there's nowhere to keep the Insteon device catalog."

  /// What `insteon catalog update` says after saving a newer copy, such as
  /// "Updated the Insteon device catalog to 0.6.26."
  ///
  /// - Parameter version: The saved copy's version.
  /// - Returns: The message.
  public static func updated(to version: DeviceCatalogVersion) -> String {

    "Updated the Insteon device catalog to \(version)."

  }

  /// What `insteon catalog update` says when the copy in use is the published one, such as
  /// "The Insteon device catalog is up to date (0.6.26)."
  ///
  /// - Parameter version: The version of the copy in use.
  /// - Returns: The message.
  public static func upToDate(_ version: DeviceCatalogVersion) -> String {

    "The Insteon device catalog is up to date (\(version))."

  }

  /// What `insteon catalog update` says when the published copy is older than the copy in use
  /// or the bundled one, so it isn't downloaded.
  ///
  /// - Parameters:
  ///   - published: The published copy's version.
  ///   - current: The version of the copy in use, which stays.
  /// - Returns: The message.
  public static func publishedIsOlder(published: DeviceCatalogVersion, current: DeviceCatalogVersion) -> String {

    "The published Insteon device catalog, \(published), is older than the current copy, \(current), so it isn't downloaded and the current copy stays."

  }

  /// What `insteon catalog update` says when the published copy is in a format this package
  /// doesn't read: a different MAJOR.MINOR than the bundled copy's.
  ///
  /// - Parameters:
  ///   - published: The published copy's version.
  ///   - bundled: The bundled copy's version, whose MAJOR.MINOR is the format the package reads.
  ///   - current: The version of the copy in use, which stays.
  /// - Returns: The message.
  public static func incompatible(
    published: DeviceCatalogVersion,
    bundled: DeviceCatalogVersion,
    current: DeviceCatalogVersion
  ) -> String {

    let format: String = "\(bundled.major).\(bundled.minor)"
    let isNewerFormat: Bool = published.major > bundled.major
      || (published.major == bundled.major && published.minor > bundled.minor)

    if isNewerFormat {

      return "The published Insteon device catalog, \(published), needs a newer swift-insteon than this command, "
        + "which reads catalog \(format), so the current copy, \(current), stays. "
        + "Update swift-insteon and reinstall the command to get it."

    }

    return "The published Insteon device catalog, \(published), is in an older format than this command reads, "
      + "catalog \(format), so the current copy, \(current), stays."

  }

  /// The warning when the cached copy would let more be sent or written to a device than the
  /// bundled copy does, so the bundled copy is used.
  ///
  /// - Parameters:
  ///   - path: The cached copy's file.
  ///   - weakenings: The weakened guards.
  /// - Returns: The warning.
  public static func cachedWeakensGuards(path: String, _ weakenings: [GuardWeakening]) -> String {

    CachedCatalogText.cachedWeakensGuards(path: path, weakenings)

  }

  /// The warning when the cached copy can't be checked, since the bundled copy is missing or
  /// can't be read, so it isn't used.
  ///
  /// - Parameters:
  ///   - path: The cached copy's file.
  ///   - bundledIsMissing: Whether the bundled copy is missing, rather than unreadable.
  /// - Returns: The warning.
  public static func cachedUnchecked(path: String, bundledIsMissing: Bool) -> String {

    CachedCatalogText.cachedUnchecked(path: path, bundledIsMissing: bundledIsMissing)

  }

}

/// Two choices are equal when they chose the same catalog from the same copy.
extension CatalogCache.Choice: Equatable where Catalog: Equatable {}
