import InsteonLinking
import InsteonProtocol

/// A scene a device is in, as a scene listing shows it.
public struct DeviceScene: Hashable, Sendable {

  /// What the device is in the scene.
  public enum Role: String, Hashable, Sendable, CaseIterable {

    /// The device answers the scene.
    case member

    /// The device starts the scene, and other devices answer it.
    case source

  }

  /// The scene's ALL-Link group, from 1 through 254.
  public var number: UInt8

  /// What the device is in the scene.
  public var role: Role

  /// Who controls the scene: the modem, or the device that does. Two devices that each control a scene of the same number are two scenes.
  public var controller: LinkEndpoint

  /// Creates a scene.
  ///
  /// - Parameters:
  ///   - number: The scene's group.
  ///   - role: What the device is in the scene.
  ///   - controller: Who controls it.
  public init(number: UInt8, role: Role, controller: LinkEndpoint) {

    self.number = number
    self.role = role
    self.controller = controller

  }

}

/// The scenes a device is in, and why that list may say less than the truth.
public struct DeviceScenes: Hashable, Sendable {

  /// Why a list can't be trusted to be whole.
  public enum Gap: String, Hashable, Sendable, CaseIterable {

    /// The catalog gives no links between the device and a Hub, so the groups the modem controls for the device's own links
    /// can't be told from scenes. The list is empty.
    case linksNotDescribed

    /// A database was not read whole, or a record has no other half, so the device may be in scenes the list doesn't show.
    case listingIncomplete

  }

  /// The scenes, in the order of their numbers, the modem's first for a number.
  public var scenes: [DeviceScene]

  /// Why the list may be incomplete, or `nil` when the reading was whole and the catalog describes the device's links.
  public var gap: Gap?

}

extension SceneListing {

  /// The scenes a device is in: each group from 1 through 254 that it answers, or that it starts and other devices answer.
  ///
  /// A group the modem controls in the catalog's links between the device and a Hub is the device's link, not a scene, unless
  /// another device is a member of it too. Group 0 and group 255 are never scenes.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - hubControlledGroups: ``RegisteredDevice/hubControlledGroups``, or `nil` when the catalog doesn't give them. Then no
  ///     list is made, because a link can't be told from a scene.
  /// - Returns: The scenes and why they may not be all.
  public func scenes(of device: InsteonAddress, hubControlledGroups: Set<UInt8>?) -> DeviceScenes {

    guard let linkGroups = hubControlledGroups else {

      return DeviceScenes(scenes: [], gap: .linksNotDescribed)

    }

    var found: [DeviceScene] = []

    for scene in scenes where (1...254).contains(scene.number) {

      let role: DeviceScene.Role

      if scene.controller == .device(device) {

        guard !scene.members.isEmpty else {

          continue

        }

        role = .source

      } else if scene.members.contains(where: { (member: Member) -> Bool in member.address == device }) {

        if scene.controller == .modem, linkGroups.contains(scene.number), Set(scene.members.map(\.address)) == [device] {

          continue

        }

        role = .member

      } else {

        continue

      }

      let entry: DeviceScene = DeviceScene(number: scene.number, role: role, controller: scene.controller)

      if !found.contains(entry) {

        found.append(entry)

      }

    }

    found.sort { (first: DeviceScene, second: DeviceScene) -> Bool in

      if first.number != second.number {

        return first.number < second.number

      }

      switch (first.controller, second.controller) {
      case (.modem, .device):
        return true
      case let (.device(one), .device(two)):
        return one.bytes.lexicographicallyPrecedes(two.bytes)
      default:
        return false
      }

    }

    return DeviceScenes(scenes: found, gap: isWhole ? nil : .listingIncomplete)

  }

}
