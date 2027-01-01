// MARK: - The commands of ALL-Link broadcasts and their cleanups

extension CommandDefinition {

  /// Ends a group command. The To address holds the command, the member count and the group; cmd2
  /// is how many cleanups failed. The Insteon Developer's Guide reserves cmd1 `0x06`.
  public static let successReport = CommandDefinition(
    name: "successReport",
    title: "Cleanup Report",
    type: .allLink,
    command1: 0x06,
    toAddress: .groupReport,
    certainty: .inferred,
    sources: [.i3DeveloperDocumentation, .developersGuide]
  )

  /// Returns each responder in the group to the state it saved when it was linked.
  public static let allLinkRecall = CommandDefinition(
    name: "allLinkRecall",
    title: "ALL-Link Recall",
    type: .allLink,
    command1: 0x11,
    toAddress: .group,
    requirement: .allDevices,
    minimumEngine: .i1
  )

  /// An alias command; lighting controls carry out Light On Fast.
  public static let allLinkAlias2High = CommandDefinition(
    name: "allLinkAlias2High",
    title: "ALL-Link Alias 2 High",
    type: .allLink,
    command1: 0x12,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Off.
  public static let allLinkAlias1Low = CommandDefinition(
    name: "allLinkAlias1Low",
    title: "ALL-Link Alias 1 Low",
    type: .allLink,
    command1: 0x13,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Off Fast.
  public static let allLinkAlias2Low = CommandDefinition(
    name: "allLinkAlias2Low",
    title: "ALL-Link Alias 2 Low",
    type: .allLink,
    command1: 0x14,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Brighten One Step.
  public static let allLinkAlias3High = CommandDefinition(
    name: "allLinkAlias3High",
    title: "ALL-Link Alias 3 High",
    type: .allLink,
    command1: 0x15,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Dim One Step.
  public static let allLinkAlias3Low = CommandDefinition(
    name: "allLinkAlias3Low",
    title: "ALL-Link Alias 3 Low",
    type: .allLink,
    command1: 0x16,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Start Manual Change.
  public static let allLinkAlias4High = CommandDefinition(
    name: "allLinkAlias4High",
    title: "ALL-Link Alias 4 High",
    type: .allLink,
    command1: 0x17,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Stop Manual Change.
  public static let allLinkAlias4Low = CommandDefinition(
    name: "allLinkAlias4Low",
    title: "ALL-Link Alias 4 Low",
    type: .allLink,
    command1: 0x18,
    toAddress: .group
  )

  /// An alias command; lighting controls carry out Light Instant Change.
  public static let allLinkAlias5 = CommandDefinition(
    name: "allLinkAlias5",
    title: "ALL-Link Alias 5",
    type: .allLink,
    command1: 0x21,
    toAddress: .group
  )

  /// Sets night mode in every responder of a group.
  public static let allLinkNightModeOn = CommandDefinition(
    name: "allLinkNightModeOn",
    title: "Night Mode On",
    type: .allLink,
    command1: 0x3B,
    toAddress: .group,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Clears night mode in every responder of a group.
  public static let allLinkNightModeOff = CommandDefinition(
    name: "allLinkNightModeOff",
    title: "Night Mode Off",
    type: .allLink,
    command1: 0x3C,
    toAddress: .group,
    categories: [0x01],
    sources: [.i3DeveloperDocumentation]
  )

  /// Every command defined for an ALL-Link broadcast and its cleanups.
  static let allLink: [CommandDefinition] = [
    .successReport,
    .allLinkRecall,
    .allLinkAlias2High,
    .allLinkAlias1Low,
    .allLinkAlias2Low,
    .allLinkAlias3High,
    .allLinkAlias3Low,
    .allLinkAlias4High,
    .allLinkAlias4Low,
    .allLinkAlias5,
    .allLinkNightModeOn,
    .allLinkNightModeOff,
  ]

}
