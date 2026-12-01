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

/// The scenes a device is in, and why that list may say less or more than the truth.
public struct DeviceScenes: Hashable, Sendable {

  /// Why a list can't be trusted to be exact.
  public enum Gap: String, Hashable, Sendable, CaseIterable {

    /// The catalog gives no links between the device and a Hub, so the groups the modem controls for the device's own links
    /// can't be told from scenes. Every group the modem controls that the device is in is listed, and may be its own link.
    case linksNotDescribed

    /// A database was not read whole, or a record has no other half, so the device may be in scenes the list doesn't show.
    case listingIncomplete

  }

  /// The scenes, in the order of their numbers, the modem's first for a number.
  public var scenes: [DeviceScene]

  /// Why the list may be inexact, in the order of the cases of ``Gap``, or empty when the reading was whole and the catalog describes
  /// the device's links.
  public var gaps: [Gap]

  /// Creates a list.
  ///
  /// - Parameters:
  ///   - scenes: The scenes.
  ///   - gaps: Why the list may be inexact.
  public init(scenes: [DeviceScene], gaps: [Gap]) {

    self.scenes = scenes
    self.gaps = gaps

  }

}

extension SceneListing {

  /// The scenes a device is in: each group from 1 through 254 that it answers, or that it starts and other devices answer.
  ///
  /// A group the modem controls in the catalog's links between the device and a Hub is the device's link, not a scene, while
  /// the device is alone in it: the modem's records of the group name only the device, and no record of another device
  /// names the group, whether or not that device's database was read. Group 0 and group 255 are never scenes.
  ///
  /// - Parameters:
  ///   - device: The device.
  ///   - hubControlledGroups: ``RegisteredDevice/hubControlledGroups``, or `nil` when the catalog doesn't give them. Then
  ///     every group the modem controls that the device is in is listed, and may be its own link.
  ///   - modem: The modem's address, or `nil` when it isn't known.
  ///   - modemRecords: The records of the modem's database, from the cache, or `nil` when they aren't held. Then no group is
  ///     taken for the device's own link, and the list is marked incomplete.
  /// - Returns: The scenes and why they may not be exact.
  public func scenes(of device: InsteonAddress, hubControlledGroups: Set<UInt8>?, modem: InsteonAddress?, modemRecords: [BackupRecord]?) -> DeviceScenes {

    let linkGroups: Set<UInt8> = hubControlledGroups ?? []
    let halfLinks: [AllLinkGroupReading.HalfLink] = looseHalfLinks + scenes.flatMap(\.halfLinks)
    var found: [DeviceScene] = []

    for scene in scenes where (1...254).contains(scene.number) {

      let role: DeviceScene.Role

      if scene.controller == .device(device) {

        guard !scene.members.isEmpty else {

          continue

        }

        role = .source

      } else if scene.members.contains(where: { (member: Member) -> Bool in member.address == device }) {

        if scene.controller == .modem, linkGroups.contains(scene.number), isAlone(device, in: scene.number, modem: modem, modemRecords: modemRecords, halfLinks: halfLinks), Set(scene.members.map(\.address)) == [device] {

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

    var gaps: [DeviceScenes.Gap] = []

    if hubControlledGroups == nil {

      gaps.append(.linksNotDescribed)

    }

    if !isWhole || modemRecords == nil {

      gaps.append(.listingIncomplete)

    }

    return DeviceScenes(scenes: found, gaps: gaps)

  }

  /// Whether nothing but the device is in a group of the modem's: the modem's records of the group name only the device, and
  /// no half of a link in the group names another device or is held by another device. A record the device holds that
  /// answers another device in the group, and not the modem, counts. Without the modem's records nothing is known, so the
  /// answer is no.
  private func isAlone(_ device: InsteonAddress, in group: UInt8, modem: InsteonAddress?, modemRecords: [BackupRecord]?, halfLinks: [AllLinkGroupReading.HalfLink]) -> Bool {

    guard let modemRecords else {

      return false

    }

    if modemRecords.contains(where: { (record: BackupRecord) -> Bool in record.isInUse && record.group == group && record.address != device }) {

      return false

    }

    return !halfLinks.contains { (half: AllLinkGroupReading.HalfLink) -> Bool in

      guard half.record.group.rawValue == group else {

        return false

      }

      switch half.endpoint {
      case .modem:
        return half.record.address != device
      case let .device(holder):
        guard holder == device else {

          return true

        }

        // The device's own responder record that answers a device other than the modem.
        return !half.record.flags.contains(.controller) && half.record.address != modem

      }

    }

  }

}
