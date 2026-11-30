import InsteonService

/// What a scene membership request must be before it is sent, checked the same way for a service reached over
/// a path and for one in this process. A request that fails a check sends nothing.
enum SceneMembershipRequest {

  /// The most devices a change names in one list.
  static let longestList = 32

  /// A scene is a group from 1 through 254.
  static func check(scene: Int) throws {
    guard (1...254).contains(scene) else { throw ConnectionError.invalidScene }
  }

  /// A change names at least one device, at most 32 in each list, and each group is from 1 through 255.
  static func check(add: [SceneMembershipAddition], remove: [SceneMembershipRemoval]) throws {
    guard !add.isEmpty || !remove.isEmpty, add.count <= longestList, remove.count <= longestList else { throw ConnectionError.invalidMembership }
    for group in add.compactMap(\.group) + remove.compactMap(\.group) {
      guard (1...255).contains(group) else { throw ConnectionError.invalidMembership }
    }
  }

  /// A plan's identifier is a token of letters, digits, `-`, `_` and `:`, up to 128 characters, so it can never change
  /// the path it is put in. Anything else was never issued by a service, so it is an unknown plan.
  static func check(planId: String) throws {
    let allowed = planId.utf8.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x2D || $0 == 0x5F || $0 == 0x3A }
    guard !planId.isEmpty, planId.utf8.count <= 128, allowed else { throw ServiceControlError.unknownPlan }
  }
}
