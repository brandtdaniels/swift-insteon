import InsteonLinking
import InsteonProtocol

extension RegisteredDevice {

  /// The groups the modem controls in the catalog's links between the device and a Hub, from 0 through 255 as the modem's
  /// records hold them. A device in one of them is linked to the modem, not in a scene a person made. Empty when the
  /// catalog doesn't give the device's links.
  public var hubControlledGroups: Set<UInt8> {

    Set((HubLinkingLeg.legs(of: deviceDescription, device: address) ?? []).filter { (leg: HubLinkingLeg) -> Bool in leg.modemRole == .controller }.map { (leg: HubLinkingLeg) -> UInt8 in leg.modemGroup.rawValue })

  }

}
