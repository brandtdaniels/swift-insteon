import InsteonLinking
import InsteonProtocol
import Testing
@testable import InsteonCore

/// The scenes a device is in, from a listing, with every address made up.
@Suite(.timeLimit(.minutes(1)))
struct DeviceScenesTests {
  let lamp = InsteonAddress(0x1A, 0x2B, 0x3C)
  let porch = InsteonAddress(0x4D, 0x5E, 0x6F)
  let remote = InsteonAddress(0x7A, 0x8B, 0x9C)
  let other = InsteonAddress(0x0A, 0x0B, 0x0C)
  let modem = InsteonAddress(0x11, 0x22, 0x33)

  private func scene(_ number: UInt8, _ controller: LinkEndpoint, _ members: [InsteonAddress]) -> SceneListing.Scene {
    SceneListing.Scene(number: number, controller: controller, members: members.map { SceneListing.Member(address: $0, data: [0, 0, 0]) })
  }

  @Test func listsEachSceneTheDeviceAnswersOrStartsInTheOrderOfTheirNumbers() {
    let listing = SceneListing(scenes: [scene(9, .device(lamp), [porch]), scene(5, .modem, [lamp, porch]), scene(7, .device(remote), [lamp])])

    let found = listing.scenes(of: lamp, hubControlledGroups: [0], modem: modem, modemRecords: [])

    #expect(found.scenes == [
      DeviceScene(number: 5, role: .member, controller: .modem),
      DeviceScene(number: 7, role: .member, controller: .device(remote)),
      DeviceScene(number: 9, role: .source, controller: .device(lamp))
    ])
    #expect(found.gaps.isEmpty)
  }

  @Test func keepsTwoDevicesScenesOfTheSameNumberApart() {
    let listing = SceneListing(scenes: [scene(3, .device(remote), [lamp]), scene(3, .device(other), [lamp]), scene(3, .modem, [lamp, porch])])

    let found = listing.scenes(of: lamp, hubControlledGroups: [0], modem: modem, modemRecords: [])

    #expect(found.scenes.count == 3)
    #expect(found.scenes.first?.controller == .modem)
  }

  @Test func leavesOutTheDevicesOwnLinkButNotAGroupAnotherDeviceJoined() {
    let alone = SceneListing(scenes: [scene(0, .modem, [lamp]), scene(4, .modem, [lamp])])
    let shared = SceneListing(scenes: [scene(4, .modem, [lamp, porch])])

    #expect(alone.scenes(of: lamp, hubControlledGroups: [0, 4], modem: modem, modemRecords: []).scenes.isEmpty)
    #expect(shared.scenes(of: lamp, hubControlledGroups: [0, 4], modem: modem, modemRecords: []).scenes == [DeviceScene(number: 4, role: .member, controller: .modem)])
  }

  @Test func neverCountsGroupZeroOrGroup255OrAGroupTheDeviceStartsWithNoMemberAsAScene() {
    let listing = SceneListing(scenes: [scene(0, .modem, [lamp]), scene(255, .modem, [lamp]), scene(1, .device(lamp), [])])

    #expect(listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: []).scenes.isEmpty)
  }

  @Test func listsEveryGroupTheModemControlsWhenTheCatalogGivesNoLinksAndSaysTheyMayBeItsOwn() {
    let listing = SceneListing(scenes: [scene(0, .modem, [lamp]), scene(5, .modem, [lamp])])

    let found = listing.scenes(of: lamp, hubControlledGroups: nil, modem: modem, modemRecords: [])

    #expect(found.scenes == [DeviceScene(number: 5, role: .member, controller: .modem)])
    #expect(found.gaps == [.linksNotDescribed])
  }

  private func modemRecord(_ group: UInt8, naming address: InsteonAddress) -> BackupRecord {
    BackupRecord(state: .inUse, role: .controller, group: group, address: address, data: [0, 0, 0])
  }

  @Test func countsALinkGroupAsASceneWhenTheModemHoldsARecordOfAnotherDeviceInItEvenWithNoResponderHalf() {
    // The porch's database was not read, so the listing's members hold only the lamp.
    let listing = SceneListing(scenes: [scene(4, .modem, [lamp])], unreadable: [porch])

    let found = listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: [modemRecord(4, naming: lamp), modemRecord(4, naming: porch)])

    #expect(found.scenes == [DeviceScene(number: 4, role: .member, controller: .modem)])
    #expect(found.gaps == [.listingIncomplete])
  }

  @Test func countsALinkGroupAsASceneWhenAnotherDevicesHalfLinkNamesIt() {
    let half = AllLinkGroupReading.HalfLink(endpoint: .device(porch), record: AllLinkRecord(flags: .linked(isController: false), group: AllLinkGroupNumber(rawValue: 4), address: modem, data1: 0, data2: 0, data3: 0))
    let listing = SceneListing(scenes: [scene(4, .modem, [lamp])], looseHalfLinks: [half])

    let found = listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: [modemRecord(4, naming: lamp)])

    #expect(found.scenes == [DeviceScene(number: 4, role: .member, controller: .modem)])
  }

  @Test func countsALinkGroupAsASceneWhenTheDevicesOwnRecordAnswersAnotherDevice() {
    // The lamp holds a responder record of the group that names the porch, whose controller record is not in a database that was read.
    let half = AllLinkGroupReading.HalfLink(endpoint: .device(lamp), record: AllLinkRecord(flags: .linked(isController: false), group: AllLinkGroupNumber(rawValue: 4), address: porch, data1: 0, data2: 0, data3: 0))
    let listing = SceneListing(scenes: [scene(4, .modem, [lamp])], looseHalfLinks: [half])

    let found = listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: [modemRecord(4, naming: lamp)])

    #expect(found.scenes == [DeviceScene(number: 4, role: .member, controller: .modem)])
  }

  @Test func doesNotCountTheDevicesOwnRecordOfTheModemOrItsOwnControllerRecordAsAnotherDevice() {
    let toModem = AllLinkGroupReading.HalfLink(endpoint: .device(lamp), record: AllLinkRecord(flags: .linked(isController: false), group: AllLinkGroupNumber(rawValue: 4), address: modem, data1: 0, data2: 0, data3: 0))
    let controls = AllLinkGroupReading.HalfLink(endpoint: .device(lamp), record: AllLinkRecord(flags: .linked(isController: true), group: AllLinkGroupNumber(rawValue: 4), address: porch, data1: 0, data2: 0, data3: 0))
    let listing = SceneListing(scenes: [scene(4, .modem, [lamp])], looseHalfLinks: [toModem, controls])

    #expect(listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: [modemRecord(4, naming: lamp)]).scenes.isEmpty)
  }

  @Test func countsALinkGroupAsASceneAndMarksTheListIncompleteWhenTheModemsRecordsAreNotHeld() {
    let listing = SceneListing(scenes: [scene(4, .modem, [lamp])])

    let found = listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: nil)

    #expect(found.scenes == [DeviceScene(number: 4, role: .member, controller: .modem)])
    #expect(found.gaps == [.listingIncomplete])
  }

  @Test func leavesALinkGroupOutWhenNothingButTheDeviceIsInIt() {
    let listing = SceneListing(scenes: [scene(4, .modem, [lamp])])

    #expect(listing.scenes(of: lamp, hubControlledGroups: [4], modem: modem, modemRecords: [modemRecord(4, naming: lamp)]).scenes.isEmpty)
  }

  @Test(arguments: [0, 1, 2, 3])
  func saysTheListingMayBeIncompleteWhenTheReadingWasNotWhole(_ reason: Int) {
    let listing: SceneListing
    let scenes = [scene(5, .modem, [lamp])]
    switch reason {
    case 0: listing = SceneListing(scenes: scenes, unreadable: [remote])
    case 1: listing = SceneListing(scenes: scenes, unlisted: [remote])
    case 2: listing = SceneListing(scenes: scenes, isModemUnread: true)
    default: listing = SceneListing(scenes: scenes, looseHalfLinks: [AllLinkGroupReading.HalfLink(endpoint: .device(lamp), record: AllLinkRecord(flags: .linked(isController: false), group: AllLinkGroupNumber(rawValue: 7), address: remote, data1: 0, data2: 0, data3: 0))])
    }

    let found = listing.scenes(of: lamp, hubControlledGroups: [0], modem: modem, modemRecords: [])

    #expect(found.gaps == [.listingIncomplete])
    #expect(found.scenes == [DeviceScene(number: 5, role: .member, controller: .modem)])
  }
}
