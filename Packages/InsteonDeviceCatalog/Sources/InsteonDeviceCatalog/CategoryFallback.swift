import InsteonProtocol

/// What a lighting device whose profile names no group types is, as the catalog's command set
/// for its category gives it: one group, group 1, of one group type, controlled with the set's
/// standard commands.
///
/// Code that controls a device reads this instead of deciding from the category itself:
///
/// ```swift
/// guard let fallback = catalog.categoryFallback(for: description.category) else {
///   return // The catalog says nothing about how to control the device.
/// }
///
/// fallback.groupType.actions // On and Off
/// ```
public struct CategoryFallback: Hashable, Sendable {

  /// The type of the device's one group.
  public let groupType: GroupType

  /// The standard commands the group type's actions and state name.
  public let standardCommands: [DeviceStandardCommand]

  /// Whether a device of the category that has a profile takes its load's level as its on-level
  /// when it links as a responder, so turning it fully on first makes the link turn it fully on.
  public let linksAtLoadLevel: Bool

}

/// What marks a command set as the fallback for a category's devices.
public struct CategoryFallbackRule: Hashable, Sendable {

  /// The category the command set serves.
  public var category: DeviceCategory

  /// Whether a device of the category takes its load's level as its on-level when it links as a
  /// responder.
  public var linksAtLoadLevel: Bool

  /// How sure the catalog is of the rule.
  public var verification: Verification

  /// Creates a rule.
  ///
  /// - Parameters:
  ///   - category: The category the command set serves.
  ///   - linksAtLoadLevel: Whether a device takes its load's level as its on-level when linked.
  ///   - verification: How sure the catalog is of the rule. Defaults to ``Verification/documented``.
  public init(category: DeviceCategory, linksAtLoadLevel: Bool, verification: Verification = .documented) {

    self.category = category
    self.linksAtLoadLevel = linksAtLoadLevel
    self.verification = verification

  }

}

extension CategoryFallbackRule: Decodable {

  private enum CodingKeys: String, CodingKey {

    case category
    case linksAtLoadLevel
    case verification

  }

  /// Decodes a rule from a command set's `categoryFallback`.
  ///
  /// - Parameter decoder: The decoder to read from.
  /// - Throws: `DecodingError` if the JSON isn't a rule or the category isn't written as `0x`
  ///   and two hexadecimal digits.
  public init(from decoder: any Decoder) throws {

    let container = try decoder.container(keyedBy: CodingKeys.self)

    self.init(
      category: DeviceCategory(rawValue: try container.decode(ProfileByte.self, forKey: .category).value),
      linksAtLoadLevel: try container.decode(Bool.self, forKey: .linksAtLoadLevel),
      verification: try container.decodeIfPresent(Verification.self, forKey: .verification) ?? .documented
    )

  }

}

extension DeviceCatalog {

  /// The fallback the catalog gives for a category's devices.
  ///
  /// - Parameter category: The category the device reported.
  /// - Returns: The group type and commands of the command set whose
  ///   ``CommandSet/categoryFallback`` names the category, or `nil` if there's none.
  public func categoryFallback(for category: DeviceCategory) -> CategoryFallback? {

    guard
      let commands = commandSets.first(where: { $0.categoryFallback?.category == category }),
      let rule = commands.categoryFallback,
      let groupType = commands.groupTypes.first
    else {

      return nil

    }

    return CategoryFallback(groupType: groupType, standardCommands: commands.standardCommands, linksAtLoadLevel: rule.linksAtLoadLevel)

  }

}

extension DeviceDescription {

  /// Whether the device takes its state as its on-level when it links as a responder, so turning
  /// it fully on with Light On first is safe and makes the link turn it fully on.
  ///
  /// It's `true` only when the catalog has a profile for the identity and says so for its
  /// category. Light On switches any other device's load too, such as an I/O module's relay
  /// wired to a garage door, a lock or a valve, so those are `false`, and so is a device the
  /// catalog doesn't have. A group's kind doesn't tell them apart, since an I/O module's outputs
  /// are relays too. A device that isn't turned on first links with whatever on-level it
  /// captures.
  public var setsOnLevelFromLoadWhenLinked: Bool {

    profile != nil && categoryFallback?.linksAtLoadLevel == true

  }

}
