import Foundation
import InsteonConfiguration
import InsteonCore
import Logging
import Testing

@testable import InsteonServerSupport

@Suite("the server's catalog downloads", .timeLimit(.minutes(1)))
struct CatalogRefresherTests {
  @Test("are off unless a flag or a variable turns them on")
  func offByDefault() throws {
    #expect(try !ServerOptions(arguments: [], environment: [:]).downloadsCatalog)
    #expect(try ServerOptions(arguments: ["--catalog-updates"], environment: [:]).downloadsCatalog)
    #expect(try ServerOptions(arguments: [], environment: ["INSTEON_CATALOG_UPDATES": "1"]).downloadsCatalog)
    #expect(throws: ServerOptionError.invalidCatalogUpdates) { try ServerOptions(arguments: [], environment: ["INSTEON_CATALOG_UPDATES": "yes"]) }
    #expect(ServerFailure(ServerOptionError.invalidCatalogUpdates).code.rawValue == "catalog_updates_invalid")
  }

  @Test("ask at once and again each day, and carry on after a failure")
  func asksDaily() async throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("refresher-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let (asked, asks) = AsyncStream<Void>.makeStream()
    let clock = ReleasableClock()
    let refresher = CatalogRefresher(
      files: CachedCatalogFiles(environment: ["XDG_CACHE_HOME": home.path]),
      download: { _, _ in
        asks.yield()
        throw ProductCatalogUpdateError.checksumMismatch
      },
      clock: clock, logger: Logger(label: "test"))

    let task = Task { await refresher.run() }
    var asking = asked.makeAsyncIterator()
    await asking.next()
    clock.release()
    await asking.next()

    task.cancel()
    await task.value
  }
}
