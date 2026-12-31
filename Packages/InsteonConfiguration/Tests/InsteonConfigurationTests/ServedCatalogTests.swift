import Foundation
import InsteonCore
import Testing

@testable import InsteonConfiguration

@Suite("the catalog a process that never downloads one uses")
struct ServedCatalogTests {
  /// A cache directory of its own, and the environment that names it.
  private func cache(saving version: DeviceCatalogVersion?) throws -> (environment: [String: String], remove: () -> Void) {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("served-catalog-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let environment = ["XDG_CACHE_HOME": home.path]

    if let version {
      let json = try Data(contentsOf: try ProductCatalog.bundledCatalogURL())
      let store = ProductCatalogStore(
        catalogPath: try #require(CatalogCache.path(environment: environment)),
        versionPath: try #require(CatalogCache.versionPath(environment: environment))
      )
      try store.save(json: json, version: version)
    }

    return (environment, { try? FileManager.default.removeItem(at: home) })
  }

  @Test("uses the bundled copy when there's no cached one, with no warning")
  func noCache() throws {
    let directory = try cache(saving: nil)
    defer { directory.remove() }
    var warnings: [String] = []

    let choice = try CatalogCache.loadForServing(environment: directory.environment) { warnings.append($0) }

    #expect(choice.source == .bundled)
    #expect(warnings.isEmpty)
  }

  @Test("uses a cached copy of the same format that is newer than the bundled copy")
  func newerCache() throws {
    let bundled = try ProductCatalog.bundledVersion()
    let newer = DeviceCatalogVersion(major: bundled.major, minor: bundled.minor, patch: bundled.patch + 1)
    let directory = try cache(saving: newer)
    defer { directory.remove() }
    var warnings: [String] = []

    let choice = try CatalogCache.loadForServing(environment: directory.environment) { warnings.append($0) }

    #expect(choice.source == .cached)
    #expect(warnings.isEmpty)
  }

  @Test(
    "uses the bundled copy when the cached copy is older",
    .enabled(if: (try? ProductCatalog.bundledVersion())?.patch != 0, "A copy at patch 0 has no older one of its format."))
  func olderCache() throws {
    let bundled = try ProductCatalog.bundledVersion()
    let older = DeviceCatalogVersion(major: bundled.major, minor: bundled.minor, patch: bundled.patch - 1)
    let directory = try cache(saving: older)
    defer { directory.remove() }

    let choice = try CatalogCache.loadForServing(environment: directory.environment) { _ in }

    #expect(choice.source == .bundled)
  }

  @Test("uses the bundled copy when the cached copy is of another format")
  func otherFormat() throws {
    let bundled = try ProductCatalog.bundledVersion()
    let other = DeviceCatalogVersion(major: bundled.major, minor: bundled.minor + 1, patch: 0)
    let directory = try cache(saving: other)
    defer { directory.remove() }

    let choice = try CatalogCache.loadForServing(environment: directory.environment) { _ in }

    #expect(choice.source == .bundled)
  }

  @Test("uses the bundled copy and says so when the cached copy can't be read")
  func unreadableCache() throws {
    let bundled = try ProductCatalog.bundledVersion()
    let newer = DeviceCatalogVersion(major: bundled.major, minor: bundled.minor, patch: bundled.patch + 1)
    let directory = try cache(saving: newer)
    defer { directory.remove() }
    let path = try #require(CatalogCache.path(environment: directory.environment))
    try Data("not json".utf8).write(to: URL(fileURLWithPath: path))
    var warnings: [String] = []

    let choice = try CatalogCache.loadForServing(environment: directory.environment) { warnings.append($0) }

    #expect(choice.source == .bundled)
    #expect(warnings.count == 1)
    #expect(warnings.first?.contains(path) == true)
  }
}
