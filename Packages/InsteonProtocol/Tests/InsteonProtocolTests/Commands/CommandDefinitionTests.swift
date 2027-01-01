import Testing
import InsteonProtocol

/// The protocol defines each command once, by the Insteon Developer's Guide's taxonomy. These hold
/// the definitions to it, and what the library sends and reads to the definitions.
struct CommandDefinitionTests {

  private static func named(_ names: [CommandDefinition.Requirement: [String]], _ requirement: CommandDefinition.Requirement) -> Set<String> {

    Set(names[requirement] ?? [])

  }

  @Test func aNumberMeansWhatItsCategorySays() {

    let titles = CommandDefinition.all
      .filter { $0.type == .standardDirect && $0.command1 == 0x45 }
      .reduce(into: [DeviceCategory: String]()) { titles, definition in

        for category in definition.categories ?? [] {

          titles[category] = definition.title

        }

      }

    #expect(titles == [
      0x01: "Flash LED", 0x02: "Flash LED", 0x04: "Sprinkler Get Program Request", 0x07: "I/O Output On"
    ])

  }

  @Test func noTwoDefinitionsClaimTheSameCommand() {

    let all = CommandDefinition.all

    for (index, one) in all.enumerated() {

      for other in all.dropFirst(index + 1) where one.type == other.type && one.command1 == other.command1 {

        let sharesCommand2 = one.command2 == nil || other.command2 == nil || one.command2 == other.command2
        let sharesCategory = one.categories.map { !$0.isDisjoint(with: other.categories ?? $0) } ?? true
        let sharesToAddress = one.toAddress == nil || other.toAddress == nil || one.toAddress == other.toAddress

        #expect(!(sharesCommand2 && sharesCategory && sharesToAddress), "\(one.name) and \(other.name)")

      }

    }

    #expect(Set(all.map(\.name)).count == all.count)

  }

  /// The cmd1 values the Insteon Developer's Guide's command tables assign, apart from the FX Commands.
  private static let assigned: [CommandDefinition.MessageType: [ClosedRange<UInt8>]] = [
    .standardDirect: [
      0x01...0x03, 0x09...0x0A, 0x0D...0x0D, 0x0F...0x19, 0x1F...0x25, 0x27...0x29, 0x2B...0x2E,
      0x40...0x54, 0x58...0x59, 0x60...0x61, 0x68...0x6D, 0x70...0x70, 0x81...0x81
    ],
    .extendedDirect: [
      0x03...0x03, 0x2A...0x2A, 0x2E...0x30, 0x40...0x41, 0x4B...0x4C, 0x50...0x50, 0x68...0x69, 0x6C...0x6D
    ],
    .allLink: [0x11...0x18, 0x21...0x21],
    .broadcast: [0x01...0x04, 0x27...0x27, 0x49...0x49]
  ]

  @Test(arguments: [CommandDefinition.MessageType.standardDirect, .extendedDirect, .allLink, .broadcast])
  func theDefinitionsCoverTheGuidesTables(_ type: CommandDefinition.MessageType) throws {

    // The others come from later documents, or from numbers it reserves.
    let defined = CommandDefinition.all.filter {

      $0.type == type && $0.certainty == .documented && $0.sources.contains(.developersGuide)

    }

    #expect(Set(defined.map(\.command1)) == Set(try #require(Self.assigned[type]).joined()))

  }

  @Test func noFXCommandIsDefined() {

    #expect(CommandDefinition.all.allSatisfy { $0.command1 < 0xF0 })

  }

  @Test func theRequiredCommandsAreTheGuides() {

    let names = Dictionary(grouping: CommandDefinition.all, by: \.requirement).mapValues { $0.map(\.name) }

    #expect(Self.named(names, .allDevices) == [
      "assignToAllLinkGroup", "deleteFromAllLinkGroup", "enterLinkingMode", "enterUnlinkingMode",
      "getEngineVersion", "ping", "idRequest", "allLinkRecall"
    ])
    #expect(Self.named(names, .category) == ["lightOn", "lightOff", "lightBrightenOneStep", "lightDimOneStep"])
    #expect(Self.named(names, .someDevices) == [
      "productDataRequest", "productDataResponse", "readWriteAllLinkDatabase", "setButtonPressedResponder",
      "setButtonPressedController", "fxUsernameRequest", "fxUsernameResponse", "heartbeat", "saladDebugReport"
    ])

  }

  @Test func theGroupCommandsAreTheDefinedOnes() {

    // The Insteon Developer's Guide also reserves numbers that later documents define.
    let defined = CommandDefinition.all.filter {

      $0.type == .allLink && $0.certainty == .documented && $0.sources.contains(.developersGuide)

    }

    #expect(Set(defined.map(\.command1)) == Set(AllLinkCommand.allCases.map(\.rawValue)))

  }

  /// Each message a device sends that the library reads, with its definition.
  private static let read: [(CommandDefinition, @Sendable (ReceivedMessage) -> Bool)] = [
    (.productDataResponse, { ProductData($0) != nil }),
    (.setButtonPressedResponder, { SetButtonPressed($0)?.role == .responder }),
    (.setButtonPressedController, { SetButtonPressed($0)?.role == .controller }),
    (.testPowerlinePhase, { PowerlinePhaseTest($0) != nil }),
    (.testRadio, { RadioRangeTest($0) != nil }),
    (.heartbeat, { Heartbeat($0) != nil }),
    (.successReport, { SuccessReport($0) != nil }),
    (.statusChanged, { DeviceStatusChanged($0) != nil })
  ]

  @Test(arguments: read.indices)
  func theLibraryReadsADefinedMessage(_ index: Int) {

    let (definition, takes) = Self.read[index]
    let type: MessageFlags.MessageType = switch definition.type {
    case .standardDirect, .extendedDirect: .direct
    case .broadcast: .broadcast
    case .allLink: .allLinkBroadcast
    }
    let isExtended = definition.type == .extendedDirect
    let destination = definition == .testRadio ? InsteonAddress(0x00, 0x00, 0x00) : InsteonAddress(0x01, 0x02, 0x03)

    #expect(takes(ReceivedMessage(
      sender: InsteonAddress(0x1A, 0x2B, 0x3C),
      destination: destination,
      flags: MessageFlags(messageType: type, isExtended: isExtended),
      command: Command(command1: definition.command1, command2: definition.command2 ?? 0x00),
      userData: isExtended ? UserData() : nil
    )), "\(definition.name)")

  }

  @Test func aCommandTheLibrarySendsNamesItsDefinition() {

    #expect(StandardDirectCommand.on(level: 0x80).definition == .lightOn)
    #expect(StandardDirectCommand.beep.definition == .beep)
    #expect(ExtendedDirectCommand.getSet().definition == .extendedSetGet)

  }

  @Test func theEnginesThatTakeACommandExtendedAreTheOnesThatAskForAChecksum() throws {

    let extendedFrom = try #require(CommandDefinition.enterLinkingMode.extendedFrom)

    for engine in InsteonEngine.allCases {

      #expect(engine.has(.requiresChecksum) == (engine >= extendedFrom))

    }

  }

  @Test func theEnginesAgreeWithWhatTheLibraryAsksOfAnEngine() throws {

    let linksFrom = try #require(CommandDefinition.enterLinkingMode.minimumEngine)
    let readsFrom = try #require(CommandDefinition.readWriteAllLinkDatabase.minimumEngine)

    for engine in InsteonEngine.allCases {

      #expect(engine.has(.takesRemoteLinking) == (engine >= linksFrom))
      #expect(engine.has(.readsDatabaseByRecord) == (engine >= readsFrom))

    }

  }

}
