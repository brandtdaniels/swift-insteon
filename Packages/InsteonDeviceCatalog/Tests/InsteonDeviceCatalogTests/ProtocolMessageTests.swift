import Foundation
import Testing
import InsteonDeviceCatalog
import InsteonProtocol

/// The library encodes and reads the protocol's messages itself. These hold what it sends and
/// reads to what the bundled catalog defines, so the two can't drift apart.
struct ProtocolMessageTests {

  private static let group = AllLinkGroupNumber(rawValue: 0x08)

  /// Each standard command the library sends, by the catalog's name for its message.
  private static let standard: [String: StandardDirectCommand] = [
    "assignToAllLinkGroup": .assignToAllLinkGroup(group: group),
    "deleteFromAllLinkGroup": .deleteFromAllLinkGroup(group: group),
    "productDataRequest": .productDataRequest,
    "exitLinkingMode": .exitLinkingMode,
    "enterLinkingMode": .enterLinkingMode(group: group),
    "enterUnlinkingMode": .enterUnlinkingMode(group: group),
    "getEngineVersion": .getEngineVersion,
    "ping": .ping,
    "idRequest": .idRequest
  ]

  /// Each extended command the library sends.
  private static let extended: [String: ExtendedDirectCommand] = [
    "setAllLinkCommandAlias": .setAllLinkCommandAlias,
    "setAllLinkCommandAliasExtendedData": .setAllLinkCommandAliasExtendedData,
    "readAllLinkDatabase": .readWriteAllLinkDatabase,
    "writeAllLinkDatabase": .readWriteAllLinkDatabase
  ]

  /// Each ALL-Link command a controller sends to a group.
  private static let groupCommands: [String: AllLinkCommand] = [
    "allLinkRecall": .recall,
    "allLinkAlias2High": .alias2High,
    "allLinkAlias1Low": .alias1Low,
    "allLinkAlias2Low": .alias2Low,
    "allLinkAlias3High": .alias3High,
    "allLinkAlias3Low": .alias3Low,
    "allLinkAlias4High": .alias4High,
    "allLinkAlias4Low": .alias4Low,
    "allLinkAlias5": .alias5
  ]

  /// Each message a device sends, and whether the library's reader takes it.
  private static let read: [String: @Sendable (ReceivedMessage) -> Bool] = [
    "productDataResponse": { ProductData($0) != nil },
    "allLinkRecordResponse": { AllLinkRecordResponse($0) != nil },
    "setButtonPressedResponder": { SetButtonPressed($0)?.role == .responder },
    "setButtonPressedController": { SetButtonPressed($0)?.role == .controller },
    "testPowerlinePhase": { PowerlinePhaseTest($0) != nil },
    "testRadio": { RadioRangeTest($0) != nil },
    "heartbeat": { Heartbeat($0) != nil },
    "successReport": { SuccessReport($0) != nil },
    "statusChanged": { DeviceStatusChanged($0) != nil }
  ]

  private static func messages() throws -> [ProtocolMessage] {

    try DeviceCatalog.bundled().messages

  }

  private static func message(_ name: String) throws -> ProtocolMessage {

    try #require(try DeviceCatalog.bundled().message(named: name))

  }

  @Test func theLibraryHasEveryMessageTheCatalogDefinesAndNoOther() throws {

    let known = Set(Self.standard.keys).union(Self.extended.keys).union(Self.groupCommands.keys).union(Self.read.keys)

    #expect(Set(try Self.messages().map(\.name)) == known)
    #expect(Set(Self.groupCommands.values) == Set(AllLinkCommand.allCases))

  }

  @Test(arguments: standard.keys.sorted())
  func aStandardCommandSendsTheCatalogsBytes(_ name: String) throws {

    let message = try Self.message(name)
    let command = try #require(Self.standard[name])

    #expect(!message.isExtended)
    #expect(message.sender == .controller)
    #expect(message.command1 == command.command.command1)
    // A message with no fixed cmd2 carries the group.
    #expect((message.command2 ?? Self.group.rawValue) == command.command.command2)
    // The catalog's documents disagree about Exit Linking Mode, so it names no engine; the
    // library keeps sending it from i2.
    if name == "exitLinkingMode" {

      #expect(message.fromEngine == nil)
      #expect(message.verification.status == .conflicting)

    } else {

      #expect(message.fromEngine == command.minimumEngine)

    }

  }

  @Test(arguments: extended.keys.sorted())
  func anExtendedCommandSendsTheCatalogsBytes(_ name: String) throws {

    let message = try Self.message(name)
    let command = try #require(Self.extended[name])

    #expect(message.isExtended)
    #expect(message.command1 == command.command.command1)
    #expect(message.command2 == command.command.command2)
    #expect(message.fromEngine == command.minimumEngine)

  }

  @Test(arguments: groupCommands.keys.sorted())
  func aGroupCommandSendsTheCatalogsCmd1(_ name: String) throws {

    let message = try Self.message(name)

    #expect(message.delivery == .allLinkBroadcast)
    #expect(message.command1 == Self.groupCommands[name]?.rawValue)

  }

  @Test func theDatabaseRequestsSetTheCatalogsFixedBytes() throws {

    let record = AllLinkRecord(
      flags: AllLinkRecordFlags(rawValue: 0xA2),
      group: Self.group,
      address: InsteonAddress(0x1A, 0x2B, 0x3C)
    )

    for (name, request, positions) in [
      ("readAllLinkDatabase", AllLinkDatabaseRequest.readAll, [2]),
      ("writeAllLinkDatabase", .write(record, address: 0x0FFF), [2, 5]),
    ] {

      let fixedBytes = try Self.message(name).fixedBytes

      #expect(fixedBytes.map(\.position) == positions, "\(name)")

      for fixed in fixedBytes {

        #expect(request.userData[fixed.position] == fixed.value, "\(name) D\(fixed.position)")

      }

    }

  }

  @Test(arguments: read.keys.sorted())
  func theLibraryReadsWhatTheCatalogSaysADeviceSends(_ name: String) throws {

    let message = try Self.message(name)
    var userData: UserData? = message.isExtended ? UserData() : nil

    for fixed in message.fixedBytes {

      userData?[fixed.position] = fixed.value

    }

    let type: MessageFlags.MessageType = switch message.delivery {
    case .direct: .direct
    case .broadcast: .broadcast
    case .allLinkBroadcast: .allLinkBroadcast
    }

    // Test RF goes to 00.00.00, which is what tells it from a powerline phase test.
    let destination = name == "testRadio" ? InsteonAddress(0x00, 0x00, 0x00) : InsteonAddress(0x01, 0x02, 0x03)
    let received = ReceivedMessage(
      sender: InsteonAddress(0x1A, 0x2B, 0x3C),
      destination: destination,
      flags: MessageFlags(messageType: type, isExtended: message.isExtended),
      command: Command(command1: message.command1, command2: message.command2 ?? 0x00),
      userData: userData
    )

    #expect(message.sender == .device)
    let takes = try #require(Self.read[name])

    #expect(takes(received))

  }

  @Test func theEnginesAgreeWithWhatTheLibraryAsksOfAnEngine() throws {

    let enter = try Self.message("enterLinkingMode")
    let linksFrom = try #require(enter.fromEngine)
    let extendedFrom = try #require(enter.extendedFrom)
    let readsFrom = try #require(try Self.message("readAllLinkDatabase").fromEngine)

    for engine in InsteonEngine.allCases {

      #expect(engine.has(.takesRemoteLinking) == (engine >= linksFrom))
      #expect(engine.has(.readsDatabaseByRecord) == (engine >= readsFrom))
      #expect(engine.has(.requiresChecksum) == (engine >= extendedFrom))

    }

  }

  @Test func aMessageNoDeviceHasBeenSeenWithIsUnproven() throws {

    #expect(try Self.message("ping").seenOn.isEmpty == false)
    #expect(try Self.message("heartbeat").seenOn.isEmpty)

  }

  @Test func aCatalogWithoutMessagesStillReads() throws {

    let catalog = try DeviceCatalog(json: Data(#"{"devices": []}"#.utf8))

    #expect(catalog.messages.isEmpty)
    #expect(catalog.message(named: "ping") == nil)

  }

}
