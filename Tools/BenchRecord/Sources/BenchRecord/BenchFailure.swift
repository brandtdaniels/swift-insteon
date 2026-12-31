/// Why a step of a bench record is refused, in the words the command prints.
public enum BenchFailure: Error, Equatable, CustomStringConvertible {
  /// The items nobody has marked yet, each as `DEVICE: ITEM`.
  case unresolved([String])

  /// Anything else the record refuses.
  case refused(String)

  public var description: String {
    switch self {
    case let .unresolved(items):
      "\(items.count) not marked yet. Test each one, or mark it unsupported, differed, skipped or untestable with a reason:\n"
        + items.map { "  \($0)" }.joined(separator: "\n")
    case let .refused(reason):
      reason
    }
  }
}
