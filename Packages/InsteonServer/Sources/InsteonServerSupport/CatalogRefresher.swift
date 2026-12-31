import Foundation
import InsteonConfiguration
import InsteonCore
import Logging

/// Keeps the cached Insteon device catalog current for a server that was told to, asking once at
/// start and then once a day. The server goes on with the catalog it started with: a downloaded copy
/// is used from the next start.
struct CatalogRefresher: Sendable {
  typealias Download = @Sendable (_ current: Data?, _ currentVersion: DeviceCatalogVersion?) async throws -> ProductCatalogUpdate

  static let interval: Duration = .seconds(86_400)

  /// Asks the catalog's site, over HTTPS.
  static let live: Download = { current, currentVersion in
    try await ProductCatalog.update(replacing: current, currentVersion: currentVersion)
  }

  let files: CachedCatalogFiles
  let download: Download
  let clock: any Clock<Duration>
  let logger: Logger

  /// Refreshes at once and after each ``interval`` until canceled. A failure is logged and tried again.
  func run() async {
    while !Task.isCancelled {
      do {
        if let version = try await files.refresh(download: download) {
          logger.notice("Downloaded Insteon device catalog \(version). Restart the server to use it.")
        }
      } catch ProductCatalogUpdateError.incompatibleVersion(let published) {
        logger.info("The published Insteon device catalog, \(published), needs a newer server, so it isn't downloaded.")
      } catch ProductCatalogUpdateError.olderThanCurrent(let published) {
        logger.info("The published Insteon device catalog, \(published), is older than the copy in use, so it isn't downloaded.")
      } catch {
        // A stop cancels the request in flight, which URLSession reports as its own error.
        if Task.isCancelled || error is CancellationError { return }
        logger.warning("The Insteon device catalog wasn't updated: \(error)")
      }
      do { try await clock.sleep(for: Self.interval) } catch { return }
    }
  }
}
