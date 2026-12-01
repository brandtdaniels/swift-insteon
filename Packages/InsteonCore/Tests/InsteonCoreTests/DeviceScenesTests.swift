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

  private func scene(_ number: UInt8, _ controller: LinkEndpoint, _ members: [InsteonAddress]) -> SceneListing.Scene {
    SceneListing.Scene(number: number, controller: controller, members: members.map { SceneListing.Member(address: $0, data: [0, 0, 0]) })
  }

  @Test func listsEachSceneTheDeviceAnswersOrStartsInTheOrderOfTheirNumbers() {
    let listing = SceneListing(scenes: [scene(9, .device(lamp), [porch]), scene(5, .modem, [lamp, porch]), scene(7, .device(remote), [lamp])])

    let found = listing.scenes(of: lamp, hubControlledGroups: [0])

    #expect(found.scenes == [
      DeviceScene(number: 5, role: .member, controller: .modem),
      DeviceScene(number: 7, role: .member, controller: .device(remote)),
      DeviceScene(number: 9, role: .source, controller: .device(lamp))
    ])
    #expect(found.gap == nil)
  }

  @Test func keepsTwoDevicesScenesOfTheSameNumberApart() {
    let listing = SceneListing(scenes: [scene(3, .device(remote), [lamp]), scene(3, .device(other), [lamp]), scene(3, .modem, [lamp, porch])])

    let found = listing.scenes(of: lamp, hubControlledGroups: [0])

    #expect(found.scenes.count == 3)
    #expect(found.scenes.first?.controller == .modem)
  }

  @Test func leavesOutTheDevicesOwnLinkButNotAGroupAnotherDeviceJoined() {
    let alone = SceneListing(scenes: [scene(0, .modem, [lamp]), scene(4, .modem, [lamp])])
    let shared = SceneListing(scenes: [scene(4, .modem, [lamp, porch])])

    #expect(alone.scenes(of: lamp, hubControlledGroups: [0, 4]).scenes.isEmpty)
    #expect(shared.scenes(of: lamp, hubControlledGroups: [0, 4]).scenes == [DeviceScene(number: 4, role: .member, controller: .modem)])
  }

  @Test func neverCountsGroupZeroOrGroup255OrAGroupTheDeviceStartsWithNoMemberAsAScene() {
    let listing = SceneListing(scenes: [scene(0, .modem, [lamp]), scene(255, .modem, [lamp]), scene(1, .device(lamp), [])])

    #expect(listing.scenes(of: lamp, hubControlledGroups: [4]).scenes.isEmpty)
  }

  @Test func saysTheLinksAreNotDescribedAndListsNothingWhenTheCatalogGivesNone() {
    let listing = SceneListing(scenes: [scene(5, .modem, [lamp])])

    let found = listing.scenes(of: lamp, hubControlledGroups: nil)

    #expect(found.scenes.isEmpty)
    #expect(found.gap == .linksNotDescribed)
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

    let found = listing.scenes(of: lamp, hubControlledGroups: [0])

    #expect(found.gap == .listingIncomplete)
    #expect(found.scenes == [DeviceScene(number: 5, role: .member, controller: .modem)])
  }
}
