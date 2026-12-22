import Testing
import InsteonProtocol

struct ModemInfoTests {

  private let address = InsteonAddress(0x11, 0x22, 0x33)

  @Test func anAnswerWithTheNetworkBridgesCategoryIsAModems() {

    let info = ModemInfo(address: address, category: .networkBridges, subcategory: 0x7E, firmwareVersion: 0x10)

    #expect(info.isModem)

  }

  @Test func anAnswerWithAnyOtherCategoryIsNotAModems() {

    let info = ModemInfo(address: address, category: .dimmableLightingControl, subcategory: 0x7E, firmwareVersion: 0x10)

    #expect(!info.isModem)

  }

}
