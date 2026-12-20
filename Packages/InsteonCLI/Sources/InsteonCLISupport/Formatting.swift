import InsteonConfiguration

/// Writes bytes and addresses as the docs do: `0x` and uppercase hexadecimal digits.
public enum Hex {

  /// A byte as `0x` and two digits, such as `"0x0F"`.
  ///
  /// - Parameter value: The byte.
  /// - Returns: The byte in hexadecimal.
  public static func byte(_ value: UInt8) -> String {

    "0x" + digits(UInt64(value), count: 2)

  }

  /// A two-byte address in an ALL-Link database as `0x` and four digits, such as `"0x0FFF"`.
  ///
  /// - Parameter value: The address.
  /// - Returns: The address in hexadecimal.
  public static func address(_ value: UInt16) -> String {

    "0x" + digits(UInt64(value), count: 4)

  }

  /// Bytes as space-separated pairs of digits, such as `"02 77 06"`.
  ///
  /// - Parameter values: The bytes.
  /// - Returns: The bytes in hexadecimal.
  public static func pairs(_ values: [UInt8]) -> String {

    values.map { digits(UInt64($0), count: 2) }.joined(separator: " ")

  }

  private static func digits(_ value: UInt64, count: Int) -> String {

    let digits = String(value, radix: 16, uppercase: true)

    return String(repeating: "0", count: max(0, count - digits.count)) + digits

  }

}

/// The exit statuses of the `insteon` command.
public enum ExitStatus {

  /// The command did what was asked: `0`.
  public static let success: Int32 = 0

  /// The command failed, such as when a device didn't answer: `1`.
  public static let failure: Int32 = 1

  /// The command line or configuration can't be used: `64`, as in BSD's `sysexits.h`.
  public static let usage: Int32 = 64

  /// `insteon catalog update` found the published catalog relaxes safeguards the bundled copy
  /// keeps, so it isn't used: `3`.
  public static let catalogRefused: Int32 = 3

  /// `insteon catalog update` found the copy in use is already the published one: `4`.
  public static let catalogCurrent: Int32 = 4

  /// `insteon backup` wrote its file, but devices have no ALL-Link database in it, or
  /// `insteon backup --check` found the file holds devices with none: `2`.
  public static let incomplete: Int32 = 2
  /// The person interrupted the command with Control-C: `130`.
  public static let interrupted: Int32 = 130

  /// The status a command that threw `error` exits with: ``usage`` for a command line or
  /// configuration that can't be used, ``interrupted`` after Control-C, and ``failure`` for
  /// anything else.
  ///
  /// - Parameter error: The error the command threw.
  /// - Returns: The exit status.
  public static func status(for error: any Error) -> Int32 {

    switch error {
    case is ArgumentError, is ConfigurationError, is DotEnvError, is EnvironmentFileError:
      return usage
    case is IncompleteResult:
      return incomplete
    case is CancellationError:
      return interrupted
    default:
      return failure
    }

  }

}
