/// Why a step of a bench record is refused, in the words the command prints.
public enum BenchFailure: Error, Equatable, CustomStringConvertible {
  /// What is still open, each as `DEVICE: ITEM`.
  case unresolved([String])

  /// Anything else the record refuses.
  case refused(String)

  public var description: String {
    switch self {
    case let .unresolved(items):
      "\(items.count) still open. Test and mark each one; a pr/ entry needs its pull request's run, and release/unlinked the unlink:\n"
        + items.map { "  \($0)" }.joined(separator: "\n")
    case let .refused(reason):
      reason
    }
  }
}
