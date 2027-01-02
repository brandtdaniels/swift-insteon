import InsteonProtocol

/// The devices of a scene the modem controls, as the records a change can add or remove put them in
/// it: the modem's record of a device, and the device's record that names the modem.
public struct SceneDevices: Hashable, Sendable {

  /// The devices that hold both records.
  public var linked: [InsteonAddress]

  /// The devices with only one of the two, whose database was read.
  public var partlyLinked: [InsteonAddress]

  /// The devices the modem's records name whose database isn't held, so their half isn't known.
  public var unread: [InsteonAddress]

  /// Creates the devices of a scene.
  ///
  /// - Parameters:
  ///   - linked: The devices that hold both records.
  ///   - partlyLinked: The devices with only one of the two.
  ///   - unread: The devices whose database isn't held.
  public init(linked: [InsteonAddress] = [], partlyLinked: [InsteonAddress] = [], unread: [InsteonAddress] = []) {

    self.linked = linked
    self.partlyLinked = partlyLinked
    self.unread = unread

  }

}

extension NetworkBackup {

  /// The devices of the modem's scene with this number, by these records.
  ///
  /// - Parameter number: The scene's group.
  /// - Returns: The devices, in the order of the modem's records and then of the databases.
  public func sceneDevices(_ number: UInt8) -> SceneDevices {

    var named: [InsteonAddress] = []

    for record in modem?.allLinkDatabase ?? [] where record.isInUse && record.role == .controller && record.group == number && !named.contains(record.address) {

      named.append(record.address)

    }

    var found = SceneDevices()

    for address in named where !devices.contains(where: { (device: BackupDevice) -> Bool in device.address == address && device.allLinkDatabase != nil }) {

      found.unread.append(address)

    }

    for device in devices {

      guard let database = device.allLinkDatabase else {

        continue

      }

      let responds: Bool = database.records.contains { (record: BackupRecord) -> Bool in
        record.isInUse && record.role == .responder && record.group == number && record.address == modem?.address
      }

      if responds && named.contains(device.address) {

        found.linked.append(device.address)

      } else if responds || named.contains(device.address) {

        found.partlyLinked.append(device.address)

      }

    }

    return found

  }

  /// The lowest group from 1 through 254 that no record in use names, for a new scene, or `nil`
  /// when the modem's database isn't held. A record of a database that wasn't read can't be seen.
  public var unusedSceneNumber: UInt8? {

    guard let modemRecords = modem?.allLinkDatabase else {

      return nil

    }

    var used: Set<UInt8> = []

    for record in modemRecords + devices.flatMap({ (device: BackupDevice) -> [BackupRecord] in device.allLinkDatabase?.records ?? [] }) where record.isInUse {

      used.insert(record.group)

    }

    return (1...254).first { (number: UInt8) -> Bool in !used.contains(number) }

  }

}
