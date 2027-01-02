import Foundation
import InsteonProtocol
import Testing
@testable import InsteonCore

/// A person sees which devices a change can take out of a scene, and which numbers are free.
@Suite(.timeLimit(.minutes(1)))
struct SceneDevicesTests {
  private let modem = InsteonAddress(0x11, 0x22, 0x33)
  private let both = InsteonAddress(0x1A, 0x00, 0x01)
  private let modemOnly = InsteonAddress(0x1A, 0x00, 0x02)
  private let deviceOnly = InsteonAddress(0x1A, 0x00, 0x03)
  private let unread = InsteonAddress(0x1A, 0x00, 0x04)
  private let other = InsteonAddress(0x1A, 0x00, 0x05)

  private func record(_ role: BackupRecordRole, group: UInt8, _ address: InsteonAddress) -> BackupRecord {
    BackupRecord(state: .inUse, role: role, group: group, address: address, data: [0, 0, 0], memoryAddress: nil)
  }

  private func device(_ address: InsteonAddress, _ records: [BackupRecord]) -> BackupDevice {
    BackupDevice(address: address, allLinkDatabase: BackupDatabase(delta: 1, records: records))
  }

  private var backup: NetworkBackup {
    network(modemRecords: [record(.controller, group: 1, both), record(.controller, group: 1, modemOnly), record(.controller, group: 1, unread), record(.controller, group: 2, unread)])
  }

  private func network(modemRecords: [BackupRecord]?) -> NetworkBackup {
    NetworkBackup(
      createdAt: Date(timeIntervalSince1970: 1_800_000_000),
      source: .service,
      modem: modemRecords.map { BackupModem(address: modem, allLinkDatabase: $0) } ?? BackupModem(address: modem, unreadable: BackupUnreadable(reason: .notCached)),
      devices: [
        device(both, [record(.responder, group: 1, modem)]),
        device(modemOnly, []),
        device(deviceOnly, [record(.responder, group: 1, modem)]),
        BackupDevice(address: unread, unreadable: BackupUnreadable(reason: .notCached)),
        // A record that names another controller puts a device in no scene of the modem's.
        device(other, [record(.responder, group: 1, both), record(.controller, group: 3, modem)])
      ]
    )
  }

  @Test func theDevicesOfASceneAreSortedByTheRecordsThatPutThemThere() {
    #expect(backup.sceneDevices(1) == SceneDevices(linked: [both], partlyLinked: [modemOnly, deviceOnly], unread: [unread]))
  }

  @Test func aNewSceneTakesANumberNoRecordNames() {
    // Group 2 is only on a modem record of a device that wasn't read, and 3 only on a device.
    #expect(backup.unusedSceneNumber == 4)
  }

  @Test func noNumberIsOfferedWithoutTheModemsDatabase() {
    #expect(network(modemRecords: nil).unusedSceneNumber == nil)
  }
}
