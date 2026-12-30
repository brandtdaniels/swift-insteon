@testable import InsteonCore
import InsteonDeviceCatalog

extension DeviceCatalog {

  /// A made-up catalog with no profiles, which says only how to control a dimming device of
  /// category `0x01`.
  static let madeUpFallback = DeviceCatalog(
    profiles: [],
    commandSets: [
      CommandSet(
        id: "madeUpDimming",
        name: "Made-Up Dimming",
        summary: "A made-up fallback.",
        standardCommands: [
          DeviceStandardCommand(name: "lightOn", summary: "Turns on.", command1: 0x11, command2: .parameter(MessageField(name: "onLevel", summary: "The level.", location: .command2, range: 0...255)), effect: .actuation),
          DeviceStandardCommand(name: "lightOff", summary: "Turns off.", command1: 0x13, command2: .fixed(0x00), effect: .actuation),
          DeviceStandardCommand(name: "readStatus", summary: "Reads the level.", command1: 0x19, command2: .fixed(0x00), reply: MessageField(name: "onLevel", summary: "The level.", location: .command2, kind: .number(isSigned: false, scale: 100.0 / 255.0, unit: .percent)), effect: .readOnly, isIdempotent: true)
        ],
        groupTypes: [
          GroupType(
            name: "lamp",
            label: "Light",
            kind: .dimmer,
            state: GroupType.State(command: "readStatus"),
            actions: [GroupType.Action(name: "on", label: "On", command: "lightOn"), GroupType.Action(name: "off", label: "Off", command: "lightOff")]
          )
        ],
        categoryFallback: CategoryFallbackRule(category: 0x01, linksAtLoadLevel: true)
      )
    ]
  )

}

extension ProductCatalog {

  static let madeUpFallback = ProductCatalog(.madeUpFallback)

}
