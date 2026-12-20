import InsteonConfiguration

/// The modem claims `insteon discover --identify` holds while it asks Hubs for Get IM Info, so it
/// doesn't poll a Hub that the server, or another command, is driving.
public struct HubIdentificationClaims<Hub: Sendable>: Sendable {

  /// The Hubs it may ask: each one found, less those another program holds.
  public let hubs: [Hub]

  private let claims: [ModemClaim]

  /// Takes the claim of each Hub, leaving out, with a note, each one another program holds.
  ///
  /// When there's no place for a claim, the first Hub's warning is noted once and every Hub
  /// stays, unguarded.
  ///
  /// - Parameters:
  ///   - hubs: The Hubs found.
  ///   - address: A Hub's host and port.
  ///   - environment: The process's environment, for the cache directory.
  ///   - note: Takes each line for the person: a Hub left out, or the warning.
  /// - Returns: The claims, and the Hubs they cover.
  public static func take(_ hubs: [Hub], address: (Hub) -> (host: String, port: Int), environment: [String: String], note: (String) -> Void) -> HubIdentificationClaims {

    var askable: [Hub] = []
    var claims: [ModemClaim] = []
    var guarded = true

    for hub in hubs {

      guard guarded else {

        askable.append(hub)

        continue

      }

      let (host, port) = address(hub)

      do {

        if let claim = try ModemClaim.take(.hub(host: host, port: port), holder: .command, environment: environment, warn: note) {

          claims.append(claim)

        } else {

          guarded = false

        }

        askable.append(hub)

      } catch {

        note("Not identifying the Hub at \(host):\(port): \(error.description)")

      }

    }

    return HubIdentificationClaims(hubs: askable, claims: claims)

  }

  /// Lets go of every claim.
  public func release() {

    for claim in claims {

      claim.release()

    }

  }

}
