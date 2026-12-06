import Hummingbird

/// A query parameter whose value is not one the route takes.
enum QueryInputError: Error { case invalidQuery }

/// A query parameter that is `true` or `false`.
enum QueryFlag {
  /// The value of the parameter, `false` when the request leaves it out.
  ///
  /// - Throws: ``QueryInputError/invalidQuery`` for any value but `true` or `false`, in lowercase.
  static func value(of name: String, in request: Request) throws -> Bool {
    let values = request.uri.queryParameters.getAll(name)
    // A repeated parameter has no one value, so it is refused rather than read from its first.
    guard values.count <= 1 else { throw QueryInputError.invalidQuery }
    guard let text = values.first else { return false }
    switch text {
    case "true": return true
    case "false": return false
    default: throw QueryInputError.invalidQuery
    }
  }
}
