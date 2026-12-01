import InsteonLinking
import InsteonProtocol

extension RegisteredDevice {

  /// The groups the modem controls in the catalog's links between the device and a Hub, from 0 through 255 as the modem's
  /// records hold them. A device alone in one of them is linked to the modem, not in a scene a person made. `nil` when the
  /// catalog doesn't give the device's links, and then a link can't be told from a scene.
  public var hubControlledGroups: Set<UInt8>? {

    HubLinkingLeg.legs(of: deviceDescription, device: address).map { (legs: [HubLinkingLeg]) -> Set<UInt8> in Set(legs.filter { (leg: HubLinkingLeg) -> Bool in leg.modemRole == .controller }.map { (leg: HubLinkingLeg) -> UInt8 in leg.modemGroup.rawValue }) }

  }

}
