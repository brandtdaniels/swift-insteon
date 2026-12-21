import Foundation
import InsteonCore

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// A claim on one modem, so that the `insteon` command and the server don't both drive it.
///
/// A Hub keeps one buffer of what its modem heard, and a reader clears it after reading, so two
/// programs polling one Hub take each other's replies; two programs on one serial port read each
/// other's bytes. Each program takes the modem's claim before it opens the modem and holds it
/// until it's done: the server for as long as it runs, the command for one command. A second
/// program is refused before it sends anything.
///
/// The claim is an advisory lock (`flock`) on a file in the per-user cache directory,
/// `insteon/claims/` under the directory ``CachePaths`` names, one file for each modem. The
/// operating system lets go of it when the holder exits, however it exits. The file's name is a
/// hash of the modem's host and port or serial path, so it names no address.
///
/// It guards one computer, and one user's cache directory: a program on another computer, or
/// run with another `HOME` or `XDG_CACHE_HOME`, takes a claim of its own and isn't refused.
///
/// ```swift
/// let claim = try ModemClaim.take(.hub(host: "192.168.1.20", port: nil), holder: .command, environment: environment, warn: { print($0) })
/// defer { claim?.release() }
/// ```
public final class ModemClaim: Sendable {

  /// Which program holds a claim.
  public enum Holder: String, Sendable, CaseIterable {

    /// The `insteon` command.
    case command = "insteon"

    /// The server, `insteon-server`.
    case server = "insteon-server"

  }

  /// The claims directory's path inside the cache directory.
  public static let directoryPath = "insteon/claims"

  /// What a program says when there's no place to keep a claim, so it goes on unguarded.
  public static let noPlaceNote =
    "Neither XDG_CACHE_HOME nor HOME is set, so nothing stops another program on this computer from using this modem at the same time."

  private let descriptor: Int32

  private init(descriptor: Int32) {

    self.descriptor = descriptor

  }

  deinit {

    close(descriptor)

  }

  /// Lets go of the claim, so another program can take it. Letting go twice does nothing more.
  ///
  /// A claim also lets go when it's freed, and when its program exits.
  public func release() {

    _ = flock(descriptor, LOCK_UN)

  }

  /// Takes the claim on a modem in the per-user cache directory.
  ///
  /// Only another program holding the claim stops the caller. When there's no place for a claim,
  /// because neither `XDG_CACHE_HOME` nor `HOME` names a cache directory, or the claim's file
  /// can't be made or locked, such as in a read-only cache directory or on a file system without
  /// `flock`, the caller is warned and goes on unguarded, as it did before claims.
  ///
  /// - Parameters:
  ///   - target: The modem.
  ///   - holder: The program taking it, which a refused program is told about.
  ///   - environment: The process's environment, for the cache directory.
  ///   - warn: Takes a one-line warning when the caller goes on without a claim.
  /// - Returns: The claim, or `nil` when there's no place for one.
  /// - Throws: ``ModemClaimError/held(by:)`` if another program holds it.
  public static func take(_ target: ModemTarget, holder: Holder, environment: [String: String], warn: (String) -> Void) throws(ModemClaimError) -> ModemClaim? {

    guard let directory = CachePaths.path(directoryPath, environment: environment) else {

      warn(noPlaceNote)

      return nil

    }

    do throws(ModemClaimError) {

      return try take(target, holder: holder, directory: URL(fileURLWithPath: directory, isDirectory: true))

    } catch .unusable(let number) {

      warn(unusableNote(errorNumber: number))

      return nil

    } catch {

      throw error

    }

  }

  /// The warning when the claim's file can't be made or locked, naming the system's reason and
  /// the way around it.
  public static func unusableNote(errorNumber: Int32) -> String {

    "The modem's claim couldn't be taken in the cache directory (" + String(cString: strerror(errorNumber))
      + "), so nothing stops another program on this computer from using this modem at the same time."
      + " Set XDG_CACHE_HOME to a local directory this account can write to."

  }

  /// Takes the claim on a modem in a given directory.
  ///
  /// - Parameters:
  ///   - target: The modem.
  ///   - holder: The program taking it.
  ///   - directory: The claims directory, made if it isn't there.
  /// - Returns: The claim.
  /// - Throws: ``ModemClaimError/held(by:)`` if another program holds it, or
  ///   ``ModemClaimError/unusable(errorNumber:)`` if the claim's file can't be made or locked.
  public static func take(_ target: ModemTarget, holder: Holder, directory: URL) throws(ModemClaimError) -> ModemClaim {

    do {

      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

    } catch {

      throw .unusable(errorNumber: Int32((error as NSError).code))

    }

    let path = directory.appending(path: fileName(for: target), directoryHint: .notDirectory).path
    let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)

    guard descriptor >= 0 else {

      throw .unusable(errorNumber: errno)

    }

    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {

      let number = errno
      let holder = number == EWOULDBLOCK ? readHolder(descriptor) : nil

      close(descriptor)

      throw number == EWOULDBLOCK ? .held(by: holder) : .unusable(errorNumber: number)

    }

    writeHolder(holder, to: descriptor)

    return ModemClaim(descriptor: descriptor)

  }

  /// The name of a modem's claim file: a hash of the modem's host and port, or of its serial
  /// port, so it names no address.
  ///
  /// A Hub without a port takes the Hub's default port, so a host with and without it share a
  /// claim, and an IPv4 address written with leading zeros
  /// shares the claim of the same address without them. A serial port's path has its symbolic links
  /// resolved, and on macOS a port's call-out device (`/dev/cu.NAME`) shares the claim of its
  /// dial-in device (`/dev/tty.NAME`), since both reach one modem.
  ///
  /// - Parameter target: The modem.
  /// - Returns: The file's name, such as `0123456789abcdef.lock`.
  public static func fileName(for target: ModemTarget) -> String {

    let key: String

    switch target {
    case let .hub(host, port):
      key = "hub " + hostKey(host) + ":" + String(port ?? HubLocation.defaultPort)
    case let .serial(path):
      key = "serial " + serialKey(path)
    }

    return hexadecimal(fnv1a(key)) + ".lock"

  }

  /// A Hub's host as one spelling: an IPv4 address's four numbers without leading zeros. A Hub
  /// is reached only by its private IPv4 address, never a host name, so that is every spelling.
  private static func hostKey(_ host: String) -> String {

    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    let numbers = parts.compactMap { UInt8($0) }

    guard parts.count == 4, numbers.count == 4 else {

      return host.lowercased()

    }

    return numbers.map(String.init).joined(separator: ".")

  }

  private static func serialKey(_ path: String) -> String {

    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    let callOut = "/dev/cu."

    guard resolved.hasPrefix(callOut) else {

      return resolved

    }

    return "/dev/tty." + resolved.dropFirst(callOut.count)

  }

  /// FNV-1a, 64 bits: a stable hash, the same in every process and on every platform, unlike
  /// `Hasher`'s.
  private static func fnv1a(_ text: String) -> UInt64 {

    var hash: UInt64 = 0xcbf2_9ce4_8422_2325

    for byte in text.utf8 {

      hash ^= UInt64(byte)
      hash = hash &* 0x0000_0100_0000_01B3

    }

    return hash

  }

  private static func hexadecimal(_ value: UInt64) -> String {

    let digits = String(value, radix: 16)

    return String(repeating: "0", count: 16 - digits.count) + digits

  }

  private static func writeHolder(_ holder: Holder, to descriptor: Int32) {

    let bytes = Array(holder.rawValue.utf8)

    _ = ftruncate(descriptor, 0)
    _ = bytes.withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, 0) }

  }

  private static func readHolder(_ descriptor: Int32) -> Holder? {

    var bytes = [UInt8](repeating: 0, count: 64)
    let count = bytes.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }

    guard count > 0 else {

      return nil

    }

    return Holder(rawValue: String(decoding: bytes[0..<count], as: UTF8.self))

  }

}

/// Why a modem's claim couldn't be taken.
public enum ModemClaimError: Error, Hashable, Sendable {

  /// Another program on this computer holds the claim: the one it names, or `nil` when the
  /// claim doesn't say.
  case held(by: ModemClaim.Holder?)

  /// The claim's file couldn't be made or locked, with the system's error number.
  case unusable(errorNumber: Int32)

}

extension ModemClaimError: CustomStringConvertible {

  /// The error as a one-line message, naming no address.
  public var description: String {

    switch self {
    case .held(by: .server):
      "insteon-server on this computer is using this modem. Use it through the server's HTTP API, or stop the server, then try again."
    case .held(by: .command):
      "Another insteon command on this computer is using this modem. Wait for it to finish, then try again."
    case .held(by: nil):
      "Another program on this computer is using this modem. Wait for it to finish or stop it, then try again."
    case let .unusable(number):
      ModemClaim.unusableNote(errorNumber: number)
    }

  }

}
