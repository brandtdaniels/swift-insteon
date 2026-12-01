import InsteonClient
import InsteonProtocol
import InsteonService
import Testing

private let other = InsteonAddress(0x4D, 0x5E, 0x6F)

@Suite("ClientConnection gives reading settings the rules of a read", .timeLimit(.minutes(1)))
struct ClientConnectionSettingsReadTests {

  // The service holds its one admission gate while it asks the device, so asking again while the first read runs would
  // be refused as busy.
  @Test func aReadThatLosesItsPathIsNotAskedAgainOnTheSamePath() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.interrupted(path: "local")) { try await connection.deviceSettings(of: lampAddress) }
    #expect(await calls.asked == ["deviceSettings"])
    #expect(await connection.currentPath == nil)
  }

  @Test func aReadThatWasNeverSentMovesToTheNextPath() async throws {
    let local = ScriptedPath("local", calls: ScriptedCalls(label: "local", script: [.notReached]))
    let remote = ScriptedPath("remote")
    let connection = ClientConnection(paths: [local, remote])

    _ = try await connection.deviceSettings(of: lampAddress)

    #expect(await remote.calls.asked == ["deviceSettings"])
  }

  @Test func aScopeTooLowIsForbiddenAndNothingIsRepeated() async throws {
    let calls = ScriptedCalls(label: "local", script: [.forbidden])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.forbidden(path: "local")) { try await connection.deviceSettings(of: lampAddress) }
    #expect(await calls.asked == ["deviceSettings"])
  }

  @Test func aPathThatCarriesNoSettingsIsUnsupported() async throws {
    let connection = ClientConnection(paths: [EventPath("local", subscriptions: [])])

    await #expect(throws: ConnectionError.unsupported(paths: ["local"])) { try await connection.deviceSettings(of: lampAddress) }
  }
}

@Suite("ClientConnection gives changing a setting the rules of a write", .timeLimit(.minutes(1)))
struct ClientConnectionSettingsWriteTests {

  private func change(_ connection: ClientConnection, of address: InsteonAddress = lampAddress, key: String = "glow", value: String = "on", button: Int? = nil, idempotencyKey: String? = nil) async throws -> DeviceSettingOutcome {
    try await connection.setDeviceSetting(of: address, key: key, value: value, button: button, idempotencyKey: idempotencyKey)
  }

  @Test func aWriteThatMayHaveBeenSentIsNeverRepeatedOnAnyPath() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let remote = ScriptedPath("remote")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls), remote])

    await #expect(throws: ConnectionError.interrupted(path: "local")) { try await change(connection) }
    #expect(await calls.asked == ["setDeviceSetting"])
    #expect(await remote.calls.asked.isEmpty)
    #expect(await connection.currentPath == nil)
  }

  @Test func aWriteThatWasNeverSentMovesToTheNextPath() async throws {
    let local = ScriptedPath("local", calls: ScriptedCalls(label: "local", script: [.notReached]))
    let remote = ScriptedPath("remote")
    let connection = ClientConnection(paths: [local, remote])

    _ = try await change(connection)

    #expect(await remote.calls.asked == ["setDeviceSetting"])
  }

  @Test func aCallerKeyIsPassedThrough() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try await change(connection, idempotencyKey: "mine-1")

    #expect(await calls.settingKeys == ["mine-1"])
  }

  @Test func aKeyIsMadeOncePerWriteAndAskingAgainAfterALostAnswerCarriesTheSameKey() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.interrupted(path: "local")) { try await change(connection) }
    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && !keys[0].isEmpty && keys[0] == keys[1], "the same write is asked again with the same key")
  }

  @Test func aWriteCanceledAfterItWasSentKeepsItsKeySoAskingAgainReplaysIt() async throws {
    let calls = ScriptedCalls(label: "local", script: [.canceled])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: CancellationError.self) { try await change(connection) }
    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] == keys[1])
  }

  @Test func aKeyIsNeverReusedForAnotherDeviceSettingButtonOrValue() async throws {
    let calls = ScriptedCalls(label: "local", script: Array(repeating: .interrupted, count: 6))
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try? await change(connection)
    _ = try? await change(connection, of: other)
    _ = try? await change(connection, key: "rampRate")
    _ = try? await change(connection, value: "off")
    _ = try? await change(connection, button: 2)
    _ = try? await change(connection, button: 3)

    #expect(Set(await calls.settingKeys).count == 6)
  }

  @Test func aWriteThatGotAnAnswerIsDoneSoTheNextOneOfTheSameValueMakesItsOwnKey() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    _ = try await change(connection)
    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] != keys[1])
  }

  @Test func aDeviceThatReportedAnotherValueIsAnAnswerSoItSettlesTheWriteAndTheNextOneMakesItsOwnKey() async throws {
    let calls = ScriptedCalls(label: "local", script: [.notChanged])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    let error = try await #require(throws: DeviceSettingNotChanged.self) { try await change(connection) }
    _ = try await change(connection)

    #expect(error.reported == "off", "the error carries what the device reported")
    #expect(await calls.asked == ["setDeviceSetting", "setDeviceSetting"], "the connection never repeats the write by itself")
    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] != keys[1])
    #expect(await connection.currentPath == "local", "an answer is not a lost path")
  }

  @Test func aKeyThatCouldChangeThePathIsInvalidAndNothingIsAsked() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.invalidSetting) { try await change(connection, key: "a/b") }
    #expect(await calls.asked.isEmpty)
  }

  @Test func aScopeTooLowIsForbiddenAndNothingIsRepeated() async throws {
    let calls = ScriptedCalls(label: "local", script: [.forbidden])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.forbidden(path: "local")) { try await change(connection) }
    #expect(await calls.asked == ["setDeviceSetting"])
  }

  @Test func aPathThatCarriesNoSettingsIsUnsupported() async throws {
    let connection = ClientConnection(paths: [EventPath("local", subscriptions: [])])

    await #expect(throws: ConnectionError.unsupported(paths: ["local"])) { try await change(connection) }
  }

  @Test func theDefaultsAreNoButtonAndTheKeyOfTheWrite() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    let outcome = try await connection.setDeviceSetting(of: lampAddress, key: "glow", value: "on")

    #expect(outcome.button == nil)
    #expect(await calls.settingKeys.count == 1)
  }

  // MARK: A lost write's key

  private func lose(_ connection: ClientConnection) async {
    _ = try? await change(connection)
  }

  @Test func aSuccessfulReadOfTheDevicesSettingsFreesTheKeyOfALostWriteSoTheSameWriteIsNewAndSendsAgain() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])
    await lose(connection)

    _ = try await connection.deviceSettings(of: lampAddress)
    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] != keys[1], "the caller has seen the truth, so the write is a new attempt")
  }

  @Test func aBlindRetryBeforeAnyReadStillCarriesTheSameKey() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])
    await lose(connection)

    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] == keys[1])
  }

  @Test func aReadThatFailedFreesNothing() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted, .interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])
    await lose(connection)

    _ = try? await connection.deviceSettings(of: lampAddress)
    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] == keys[1])
  }

  @Test func aReadOfAnotherDeviceFreesNothing() async throws {
    let calls = ScriptedCalls(label: "local", script: [.interrupted])
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])
    await lose(connection)

    _ = try await connection.deviceSettings(of: other)
    _ = try await change(connection)

    let keys = await calls.settingKeys
    #expect(keys.count == 2 && keys[0] == keys[1])
  }

  @Test func aKeyThatStartsWithADigitIsInvalidBecauseTheServiceRequiresALetterFirst() async throws {
    let calls = ScriptedCalls(label: "local")
    let connection = ClientConnection(paths: [ScriptedPath("local", calls: calls)])

    await #expect(throws: ConnectionError.invalidSetting) { try await change(connection, key: "1glow") }
    #expect(await calls.asked.isEmpty)
  }
}
