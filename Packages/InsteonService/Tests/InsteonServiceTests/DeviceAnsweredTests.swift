import Foundation
import InsteonCore
import InsteonLinkingTestSupport
import InsteonProtocol
import Testing
@testable import InsteonService

/// Which listed devices the service has identified or had an answer from, and which only the modem's records name.
@Suite(.timeLimit(.minutes(1)))
struct DeviceAnsweredTests {
  let identified = InsteonAddress(0x1A, 0x2B, 0x3C)
  let answeredOnly = InsteonAddress(0x2A, 0x2B, 0x3C)
  let leftover = InsteonAddress(0xAA, 0xBB, 0xCC)

  private func service() -> InsteonService {
    let snapshot = NetworkSnapshot(
      registry: DeviceRegistrySnapshot(identities: [identified: ReportedIdentity(category: 1, subcategory: 125, firmwareVersion: 69)]),
      devices: [answeredOnly: NetworkDeviceState(lastSeen: Date(timeIntervalSince1970: 1_800_000_000))],
      modemDatabase: [AllLinkRecord(flags: [.inUse, .controller], group: 1, address: leftover, data1: 0, data2: 0, data3: 0)]
    )
    return InsteonService(network: DeviceNetwork(modem: InMemoryModem(), catalog: nil, snapshot: snapshot, now: { Date(timeIntervalSince1970: 1_800_000_000) }))
  }

  @Test func aDeviceIsIdentifiedWhenTheServiceHoldsItsIdentityEvenWithNoProductForIt() async throws {
    let devices = try await service().devices()
    #expect(devices.first { $0.address == identified }?.isIdentified == true)
    #expect(devices.first { $0.address == identified }?.productName == nil)
  }

  @Test func aDeviceHasAnsweredWhenItIsIdentifiedOrHasAnsweredTheService() async throws {
    let devices = try await service().devices()
    #expect(devices.filter(\.hasAnswered).map(\.address).sorted { $0.description < $1.description } == [identified, answeredOnly])
    #expect(devices.first { $0.address == leftover }?.hasAnswered == false)
  }

  @Test func anAddressOnlyALinkRecordNamesIsNotIdentified() async throws {
    let device = try await service().devices().first { $0.address == leftover }
    #expect(device?.isIdentified == false)
    #expect(device?.hasAnswered == false)
  }

  @Test func aCallerThatLeavesOutTheIdentifiedFlagGetsItFromTheProductOrAnAnswer() {
    let answered = ServiceDevice(address: identified, productName: nil, canTurnOnAndOff: false, canDim: false, value: nil, lastAnsweredAt: Date(timeIntervalSince1970: 1))
    let named = ServiceDevice(address: identified, productName: "Example", canTurnOnAndOff: false, canDim: false, value: nil, lastAnsweredAt: nil)
    let neither = ServiceDevice(address: identified, productName: nil, canTurnOnAndOff: false, canDim: false, value: nil, lastAnsweredAt: nil)
    #expect([answered, named, neither].map(\.isIdentified) == [true, true, false])
  }
}
