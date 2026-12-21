import InsteonConfiguration

/// The modem claim `insteon discover --identify` holds while it asks one Hub for Get IM Info, so
/// it doesn't poll a Hub that the server, or another command, is driving.
///
/// It holds at most one claim, from just before a Hub is asked until the next Hub comes up or
/// identifying ends, and never while the person is answering a prompt, so a server that starts
/// meanwhile isn't refused a Hub the command isn't asking.
public actor HubIdentificationClaim {

  private let environment: [String: String]
  private let note: @Sendable (String) -> Void
  private var held: ModemClaim?
  private var guarded = true

  /// Creates a holder with no claim.
  ///
  /// - Parameters:
  ///   - environment: The process's environment, for the cache directory.
  ///   - note: Takes each line for the person: a Hub left out, or the warning when there's no
  ///     place for a claim, given once.
  public init(environment: [String: String], note: @escaping @Sendable (String) -> Void) {

    self.environment = environment
    self.note = note

  }

  /// Lets go of the claim of the Hub asked last, if one is held.
  public func release() {

    held?.release()
    held = nil

  }

  /// Takes the claim of a Hub about to be asked, letting go of any held before.
  ///
  /// - Parameters:
  ///   - host: The Hub's host.
  ///   - port: The Hub's port.
  /// - Returns: Whether to ask the Hub: `false`, with a note, when another program holds it.
  ///   When there's no place for a claim, every Hub is asked, unguarded.
  public func take(host: String, port: Int) -> Bool {

    release()

    guard guarded else {

      return true

    }

    do throws(ModemClaimError) {

      held = try ModemClaim.take(.hub(host: host, port: port), holder: .command, environment: environment, warn: note)
      guarded = held != nil

      return true

    } catch {

      note("Not identifying the Hub at \(host):\(port): \(error.description)")

      return false

    }

  }

}
