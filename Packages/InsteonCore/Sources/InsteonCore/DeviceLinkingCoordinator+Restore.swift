import InsteonDeviceCatalog
import InsteonLinking
import InsteonModem
import InsteonProtocol

/// What restoring a device's links to the modem did.
public struct ModemLinkRestoration: Equatable, Sendable {

  /// How many links were made again.
  public let linksMade: Int

  /// How many links the modem holds records for that weren't made again.
  public let linksNotMade: Int

  /// Whether every responder record made holds the link data the catalog gives. Otherwise it holds the level the
  /// device happened to be at.
  public let isLinkDataWritten: Bool

  /// Whether every link was made with its link data.
  public var isComplete: Bool { linksNotMade == 0 && isLinkDataWritten }

  /// Creates a restoration.
  public init(linksMade: Int, linksNotMade: Int, isLinkDataWritten: Bool = true) {

    self.linksMade = linksMade
    self.linksNotMade = linksNotMade
    self.isLinkDataWritten = isLinkDataWritten

  }

}

extension DeviceLinkingCoordinator {

  /// Makes again the links the modem still holds records for, when a device has lost its record
  /// of the modem and rejects it as not linked. Nothing needs pressing on the device.
  ///
  /// The modem's ALL-Link database says which devices a person added: a device the modem holds no
  /// record for, such as one that was removed, is left alone. The links are the catalog's legs of
  /// linking from a Hub, or a link with the modem as controller of group 0 for a device without
  /// legs, and only those the modem holds a record for, the ones with the modem as controller
  /// first. Each is made with Enter Linking Mode. Once the modem is the controller of a link, the
  /// responder record is written with the link data the catalog gives, since linking records the
  /// level the device happens to be at. A device without legs also gets back each link it controls that the modem
  /// holds a responder record for. Scene links aren't restored. An i2CS on/off module running firmware 0x48
  /// that had lost the modem took Enter Linking Mode from it; other devices are unverified.
  ///
  /// - Parameter device: The device.
  /// - Returns: What was made, or `nil` if there's nothing to restore or no link can be made
  ///   without a person, in which case nothing is sent to the device.
  /// - Throws: The errors of the first link, which the modem and the device are taken out of
  ///   linking mode after, and `CancellationError` if the task is canceled.
  public func restoreModemLink(_ device: InsteonAddress) async throws -> ModemLinkRestoration? {

    try await inTurn(changing: device) { () async throws -> ModemLinkRestoration? in

      guard let description = await network.registry.device(device)?.deviceDescription else { return nil }

      guard description.hubLinking?.isDeviceFirst != true else { return nil }

      let held: [AllLinkRecord] = try await network.modem.allLinkRecords().filter { (record: AllLinkRecord) -> Bool in

        record.flags.contains(.inUse) && record.address == device

      }

      // Without catalog legs: the modem controlling the device, and each group of the device the modem responds to.
      let legs: [HubLinkingLeg] = HubLinkingLeg.legs(of: description, device: device) ?? (
        [HubLinkingLeg(device: device, index: 0, count: 1, modemRole: .controller, modemGroup: Self.defaultModemGroup, deviceGroup: Self.respondingDeviceGroup)]
          + held.filter { !$0.flags.contains(.controller) }.map { (record: AllLinkRecord) -> HubLinkingLeg in
            HubLinkingLeg(device: device, index: 0, count: 1, modemRole: .responder, modemGroup: record.group, deviceGroup: record.group)
          }
      )

      let lost: [HubLinkingLeg] = legs.filter { (leg: HubLinkingLeg) -> Bool in

        held.contains { (record: AllLinkRecord) -> Bool in

          // The modem's responder record names the device's group, and its controller record its own.
          leg.modemRole == .controller
            ? record.flags.contains(.controller) && record.group == leg.modemGroup
            : !record.flags.contains(.controller) && record.group == leg.deviceGroup

        }

      }

      // Without a link the modem controls, the device wouldn't take the command anyway.
      let ordered: [HubLinkingLeg] = lost.filter { $0.modemRole == .controller } + lost.filter { $0.modemRole != .controller }

      guard ordered.first?.modemRole == .controller else { return nil }

      let usable: [HubLinkingLeg] = ordered.filter { $0.remoteEnterLinkingMode != .no }

      guard usable.first?.modemRole == .controller else { return nil }

      let linker: Linker = makeLinker()
      var made: Int = 0
      var isLinkDataWritten: Bool = true

      for leg in usable {

        do {

          try await linker.linkModemFirst(device, modemRole: leg.modemRole, modemGroup: leg.modemGroup, deviceGroup: leg.deviceGroup)

        } catch {

          // The modem may have linked another device while it waited, whose records changed too.
          if let reported = Self.reportedLink(in: error) {

            await network.recordLinkChange(of: reported.address, answered: true)

            // Its report names the device, as the turn records it when the error goes on.
            if let identity = ReportedIdentity(reported) {

              await network.registry.record(identity, for: reported.address)

            }

          }

          // The links already made are returned, so they are reported, even when the task is canceled.
          guard made > 0 else { throw error }

          break

        }

        // The link is made from here on, whatever happens to its data.
        made += 1
        await network.recordLinkChange(of: device, answered: true)

        guard leg.modemRole == .controller else { continue }

        do {

          let data: [UInt8] = try Self.responderData(description, device: device, deviceGroup: leg.deviceGroup)

          try await linker.link(AllLinkGroup(controller: .modem, number: leg.modemGroup, responders: [
            .init(.device(device), data1: data[0], data2: data[1], data3: data[2])
          ]))
          await network.recordLinkChange(of: device, answered: true)

        } catch {

          isLinkDataWritten = false

          // A canceled task and a closed connection end the repair here.
          if error is CancellationError || (error as? ModemError) == .connectionClosed { break }

        }

      }

      return ModemLinkRestoration(linksMade: made, linksNotMade: lost.count - made, isLinkDataWritten: isLinkDataWritten)

    }

  }

}
