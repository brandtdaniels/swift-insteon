/// The result of ALL-Linking the modem with another device.
public struct AllLinkingCompleted: Hashable, Sendable {

  /// The link code the modem reports: `0x00` when it became a responder, `0x01` when it became
  /// a controller, and `0xFF` when the link was deleted. A Hub 2's modem has also been seen to
  /// report `0xFE` when its linking mode timed out with no link, which ``endedWithoutLink`` reads.
  public var linkCode: UInt8

  /// The ALL-Link group that was linked.
  public var group: AllLinkGroupNumber

  /// The address of the other device.
  public var address: InsteonAddress

  /// The other device's category, reported only when the modem became its controller.
  public var category: DeviceCategory?

  /// The other device's subcategory, reported only when the modem became its controller.
  public var subcategory: DeviceSubcategory?

  /// The other device's firmware version, reported when the modem became its controller by a
  /// device that doesn't answer ``StandardDirectCommand/productDataRequest``. Other devices
  /// send `0xFF`, which reads as `nil`.
  public var firmwareVersion: FirmwareVersion?

  /// Creates a linking result.
  ///
  /// - Parameters:
  ///   - linkCode: The link code the modem reported.
  ///   - group: The ALL-Link group.
  ///   - address: The other device's address.
  ///   - category: The other device's category, if reported.
  ///   - subcategory: The other device's subcategory, if reported.
  ///   - firmwareVersion: The other device's firmware version, if reported.
  public init(
    linkCode: UInt8,
    group: AllLinkGroupNumber,
    address: InsteonAddress,
    category: DeviceCategory?,
    subcategory: DeviceSubcategory?,
    firmwareVersion: FirmwareVersion?
  ) {

    self.linkCode = linkCode
    self.group = group
    self.address = address
    self.category = category
    self.subcategory = subcategory
    self.firmwareVersion = firmwareVersion

  }

  /// The modem's role in the link, or `nil` for a link code this package doesn't recognize.
  public var mode: AllLinkMode? {

    AllLinkMode(rawValue: linkCode)

  }

  /// Whether the modem is reporting that its linking mode timed out, so no link was made or
  /// removed.
  ///
  /// Seen on a Hub 2 about 4 minutes after Start ALL-Linking with nothing pressed: link code
  /// `0xFE`, group 0, the address of the device linked last, and no category, subcategory or
  /// firmware version. No Insteon document checked says so, and other modems are unverified.
  public var endedWithoutLink: Bool {

    linkCode == 0xFE

  }

}
