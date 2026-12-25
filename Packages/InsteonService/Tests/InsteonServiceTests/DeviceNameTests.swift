import Foundation
import InsteonCore
import InsteonLinkingTestSupport
import InsteonProtocol
import Testing
@testable import InsteonService

/// What a person calls a device is kept by the service, so every client shows it.
@Suite(.timeLimit(.minutes(1)))
struct DeviceNameTests {
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)

  actor Store: DeviceNamePersisting {
    var saved: [InsteonAddress: DeviceLabel]?
    var fails = false
    func fail() { fails = true }
    func load() async throws -> [InsteonAddress: DeviceLabel]? { saved }
    func save(_ labels: [InsteonAddress: DeviceLabel]) async throws {
      if fails { throw CancellationError() }
      saved = labels
    }
  }

  private func service(_ store: Store) -> InsteonService {
    let snapshot = NetworkSnapshot(registry: DeviceRegistrySnapshot(identities: [lamp: ReportedIdentity(category: 1, subcategory: 125, firmwareVersion: 69)]))
    return InsteonService(network: DeviceNetwork(modem: InMemoryModem(), catalog: nil, snapshot: snapshot), names: store)
  }

  @Test func aNameAndRoomAreListedAndOutliveTheService() async throws {
    let store = Store()
    try await service(store).setLabel(try #require(DeviceLabel(name: "  Tree lights ", room: "Den")), for: lamp)
    let device = try #require(try await service(store).devices().first)
    #expect(device.name == "Tree lights")
    #expect(device.room == "Den")
  }

  @Test func anEmptyLabelRemovesTheName() async throws {
    let store = Store()
    let service = service(store)
    try await service.setLabel(try #require(DeviceLabel(name: "Tree", room: nil)), for: lamp)
    try await service.setLabel(try #require(DeviceLabel(name: "", room: " ")), for: lamp)
    #expect(try await service.devices().first?.name == nil)
    #expect(await store.saved?.isEmpty == true)
  }

  @Test func anUnknownDeviceIsNotNamed() async throws {
    let service = service(Store())
    let label = try #require(DeviceLabel(name: "Ghost", room: nil))
    await #expect(throws: ServiceControlError.unknownDevice) { try await service.setLabel(label, for: InsteonAddress(0xAA, 0xBB, 0xCC)) }
  }

  @Test func aNameThatCannotBeStoredChangesNothing() async throws {
    let store = Store()
    let service = service(store)
    try await service.setLabel(try #require(DeviceLabel(name: "Tree", room: nil)), for: lamp)
    await store.fail()
    let other = try #require(DeviceLabel(name: "Porch", room: nil))
    await #expect(throws: DeviceNameError.notSaved) { try await service.setLabel(other, for: lamp) }
    #expect(try await service.devices().first?.name == "Tree")
  }

  @Test func aBackupCarriesTheNames() async throws {
    let service = service(Store())
    try await service.setLabel(try #require(DeviceLabel(name: "Tree", room: "Den")), for: lamp)
    #expect(await service.networkBackup().devices.first?.name == "Tree")
  }

  /// A page left open elsewhere would show the old name and could write it back.
  @Test func aChangedNameIsPublishedAndOneThatChangesNothingIsNot() async throws {
    let service = service(Store())
    var events = await service.events().makeAsyncIterator()
    let label = try #require(DeviceLabel(name: "Tree", room: nil))
    try await service.setLabel(label, for: lamp)
    try await service.setLabel(label, for: lamp)
    try await service.setLabel(try #require(DeviceLabel(name: "Porch", room: nil)), for: lamp)
    try await service.setLabel(try #require(DeviceLabel(name: nil, room: nil)), for: lamp)
    for _ in 0..<3 { #expect(try await events.next() == .labelChanged(lamp)) }
    // Three changes and no more: the run has numbered three events, so the repeat published none.
    var after = await service.sequencedEvents(after: nil).makeAsyncIterator()
    guard case let .position(cursor)? = try await after.next() else { Issue.record("no position"); return }
    #expect(cursor.sequence == 3)
  }

  @Test func anEmojiMadeOfSeveralCharactersIsAName() {
    #expect(DeviceLabel(name: "\u{1F468}\u{200D}\u{1F469} room", room: nil) != nil)
  }

  @Test func aNameTooLongOrWithAControlCharacterIsNoLabel() {
    #expect(DeviceLabel(name: String(repeating: "a", count: 65), room: nil) == nil)
    #expect(DeviceLabel(name: nil, room: "a\nb") == nil)
  }
}
