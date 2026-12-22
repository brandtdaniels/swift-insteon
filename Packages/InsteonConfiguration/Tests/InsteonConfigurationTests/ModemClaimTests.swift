import Foundation
import InsteonCore
import Testing

@testable import InsteonConfiguration

@Suite("one program at a time drives a modem")
struct ModemClaimTests {

  private let hub = ModemTarget.hub(host: "192.168.1.20", port: nil)

  /// A claims directory of its own.
  private func directory() -> URL {

    FileManager.default.temporaryDirectory.appendingPathComponent("modem-claims-\(UUID().uuidString)", isDirectory: true)

  }

  @Test("refuses a second program while the server holds the Hub, and names the server")
  func refusesWhileTheServerHoldsIt() throws {

    let claims = directory()
    defer { try? FileManager.default.removeItem(at: claims) }

    let server = try ModemClaim.take(hub, holder: .server, directory: claims)
    defer { server.release() }

    #expect(throws: ModemClaimError.held(by: .server)) {

      try ModemClaim.take(hub, holder: .command, directory: claims)

    }

  }

  @Test("refuses the server while a command holds the Hub, and names the command")
  func refusesWhileACommandHoldsIt() throws {

    let claims = directory()
    defer { try? FileManager.default.removeItem(at: claims) }

    let command = try ModemClaim.take(hub, holder: .command, directory: claims)
    defer { command.release() }

    #expect(throws: ModemClaimError.held(by: .command)) {

      try ModemClaim.take(hub, holder: .server, directory: claims)

    }

  }

  @Test("lets the next program take the Hub once the first lets go")
  func takesItAfterARelease() throws {

    let claims = directory()
    defer { try? FileManager.default.removeItem(at: claims) }

    let first = try ModemClaim.take(hub, holder: .command, directory: claims)
    first.release()

    let second = try ModemClaim.take(hub, holder: .server, directory: claims)
    second.release()

  }

  @Test("lets go when a claim is freed")
  func letsGoWhenFreed() throws {

    let claims = directory()
    defer { try? FileManager.default.removeItem(at: claims) }

    do {

      _ = try ModemClaim.take(hub, holder: .server, directory: claims)

    }

    let next = try ModemClaim.take(hub, holder: .command, directory: claims)
    next.release()

  }

  @Test("two modems are claimed apart")
  func twoModemsDontConflict() throws {

    let claims = directory()
    defer { try? FileManager.default.removeItem(at: claims) }

    let first = try ModemClaim.take(hub, holder: .server, directory: claims)
    defer { first.release() }

    let other = try ModemClaim.take(.hub(host: "192.168.1.21", port: nil), holder: .command, directory: claims)
    defer { other.release() }

    let serial = try ModemClaim.take(.serial(path: "/dev/ttyUSB7"), holder: .command, directory: claims)
    serial.release()

  }

  @Test("a Hub with and without its default port shares one claim")
  func defaultPortSharesAClaim() {

    #expect(ModemClaim.fileName(for: hub) == ModemClaim.fileName(for: .hub(host: "192.168.1.20", port: HubLocation.defaultPort)))
    #expect(ModemClaim.fileName(for: hub) != ModemClaim.fileName(for: .hub(host: "192.168.1.20", port: 8080)))

  }

  @Test("an address written with leading zeros shares the claim of the same address")
  func leadingZerosShareAClaim() {

    #expect(ModemClaim.fileName(for: hub) == ModemClaim.fileName(for: .hub(host: "192.168.001.020", port: nil)))

  }

  @Test("a serial port's call-out and dial-in devices share one claim")
  func callOutSharesTheDialInClaim() {

    #expect(ModemClaim.fileName(for: .serial(path: "/dev/cu.usbserial-X1")) == ModemClaim.fileName(for: .serial(path: "/dev/tty.usbserial-X1")))

  }

  @Test("the claim's file names no address")
  func fileNameHidesTheAddress() {

    let name = ModemClaim.fileName(for: hub)

    #expect(!name.contains("192"))
    #expect(name.hasSuffix(".lock"))
    #expect(name.count == 16 + ".lock".count)

  }

  @Test("takes the claim in the cache directory the environment names")
  func usesTheCacheDirectory() throws {

    let home = directory()
    defer { try? FileManager.default.removeItem(at: home) }

    let claim = try #require(try ModemClaim.take(hub, holder: .server, environment: ["XDG_CACHE_HOME": home.path], warn: { Issue.record("no warning: \($0)") }))
    defer { claim.release() }

    let file = home.appending(path: ModemClaim.directoryPath).appending(path: ModemClaim.fileName(for: hub))

    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(throws: ModemClaimError.held(by: .server)) {

      try ModemClaim.take(hub, holder: .command, environment: ["XDG_CACHE_HOME": home.path], warn: { _ in })

    }

  }

  @Test("goes on unguarded, with a warning, when no cache directory is named")
  func noCacheDirectory() throws {

    var warnings: [String] = []

    #expect(try ModemClaim.take(hub, holder: .command, environment: [:], warn: { warnings.append($0) }) == nil)
    #expect(warnings == [ModemClaim.noPlaceNote])

  }

  @Test("goes on unguarded, with a warning that says how around it, when the claim's file can't be made")
  func unusableCacheDirectory() throws {

    let home = directory()
    defer { try? FileManager.default.removeItem(at: home) }

    // A file where the cache directory's insteon directory would be, so the claims directory can't be made.
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try Data().write(to: home.appending(path: "insteon"))

    var warnings: [String] = []

    #expect(try ModemClaim.take(hub, holder: .command, environment: ["XDG_CACHE_HOME": home.path], warn: { warnings.append($0) }) == nil)
    #expect(warnings.count == 1)
    #expect(warnings.first?.contains("XDG_CACHE_HOME") == true)
    #expect(warnings.first?.contains("192.168") == false)

  }

  @Test("a refusal says which program holds the modem and names no address")
  func refusalText() {

    #expect(ModemClaimError.held(by: .server).description.contains("insteon-server"))
    #expect(ModemClaimError.held(by: .command).description.contains("insteon command"))
    #expect(!ModemClaimError.held(by: nil).description.contains("192.168"))

  }

}
