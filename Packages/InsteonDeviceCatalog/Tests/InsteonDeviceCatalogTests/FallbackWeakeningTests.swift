import Testing

import InsteonProtocol

@testable import InsteonDeviceCatalog

/// What a downloaded catalog may not add or take away around category fallbacks and settings.
struct FallbackWeakeningTests {

  private func set(_ category: DeviceCategory, links: Bool, writes: [SettingWrite] = []) -> CommandSet {
    CommandSet(
      id: "madeUpFallback",
      name: "Made-Up Fallback",
      summary: "A made-up fallback.",
      extendedSettings: ExtendedSettings(isPerButton: false, values: [], writes: writes),
      groupTypes: [GroupType(name: "lamp", label: "Lamp", kind: .dimmer)],
      categoryFallback: CategoryFallbackRule(category: category, linksAtLoadLevel: links)
    )
  }

  private func weakenings(_ new: [CommandSet], from old: [CommandSet]) -> [GuardWeakening.Kind] {
    DeviceCatalog(profiles: [], commandSets: new).guardWeakenings(comparedTo: DeviceCatalog(profiles: [], commandSets: old)).map(\.kind)
  }

  @Test func refusesAFallbackForACategoryTheBaselineHasNone() {

    #expect(weakenings([set(0x07, links: false)], from: []) == [.categoryFallback])

  }

  @Test func refusesAFallbackThatLinksAtTheLoadLevelWhereTheBaselineDoesNot() {

    #expect(weakenings([set(0x01, links: true)], from: [set(0x01, links: false)]) == [.categoryFallback])
    #expect(weakenings([set(0x01, links: false)], from: [set(0x01, links: true)]).isEmpty)

  }

  @Test func letsADownloadWithdrawASettingWrite() {

    let write = SettingWrite(name: "glow", summary: "Sets the glow.", selector: 0x05, isPerButton: false, bytes: [])

    #expect(weakenings([set(0x01, links: true)], from: [set(0x01, links: true, writes: [write])]).isEmpty)

  }

}
