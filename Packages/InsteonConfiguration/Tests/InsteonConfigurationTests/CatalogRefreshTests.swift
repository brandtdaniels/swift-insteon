import Foundation
import InsteonCore
import Testing

@testable import InsteonConfiguration

@Suite("refreshing the cached catalog", .timeLimit(.minutes(1)))
struct CatalogRefreshTests {
  private func cache() throws -> (files: CachedCatalogFiles, remove: () -> Void) {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("refreshed-catalog-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return (CachedCatalogFiles(environment: ["XDG_CACHE_HOME": home.path]), { try? FileManager.default.removeItem(at: home) })
  }

  private func newer() throws -> (json: Data, version: DeviceCatalogVersion) {
    let bundled = try ProductCatalog.bundledVersion()
    let json = try Data(contentsOf: try ProductCatalog.bundledCatalogURL())
    return (json, DeviceCatalogVersion(major: bundled.major, minor: bundled.minor, patch: bundled.patch + 1))
  }

  @Test("saves a published copy that differs, and compares with it the next time")
  func savesAndThenComparesWithTheCache() async throws {
    let directory = try cache()
    defer { directory.remove() }
    let published = try newer()

    let first = try await directory.files.refresh { current, version in
      #expect(current == nil && version == nil)
      return .updated(json: published.json, version: published.version)
    }
    #expect(first == published.version)
    #expect(directory.files.cachedVersion() == published.version)

    let second = try await directory.files.refresh { _, version in
      #expect(version == published.version)
      return .unchanged
    }
    #expect(second == nil)
  }

  @Test("keeps a newer copy saved while the download was on its way")
  func keepsANewerCopySavedMeanwhile() async throws {
    let directory = try cache()
    defer { directory.remove() }
    let older = try newer()
    let latest = DeviceCatalogVersion(major: older.version.major, minor: older.version.minor, patch: older.version.patch + 1)

    let saved = try await directory.files.refresh { _, _ in
      _ = try await directory.files.refresh { _, _ in .updated(json: older.json, version: latest) }
      return .updated(json: older.json, version: older.version)
    }

    #expect(saved == nil)
    #expect(directory.files.cachedVersion() == latest)
  }

  @Test("keeps the cache as it was when the download is refused")
  func keepsTheCacheWhenTheDownloadThrows() async throws {
    let directory = try cache()
    defer { directory.remove() }

    await #expect(throws: ProductCatalogUpdateError.checksumMismatch) {
      try await directory.files.refresh { _, _ in throw ProductCatalogUpdateError.checksumMismatch }
    }
    #expect(!directory.files.hasCachedCopy)
  }

  @Test("says there's nowhere to keep a copy")
  func refusesWithoutACacheDirectory() async {
    await #expect(throws: CatalogRefreshError.noCacheDirectory) {
      try await CachedCatalogFiles(environment: [:]).refresh { _, _ in .unchanged }
    }
  }
}
