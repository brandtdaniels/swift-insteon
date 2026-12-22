import InsteonDeviceCatalog
import InsteonHubDiscovery
import InsteonHubPro
import InsteonLinking
import InsteonModem
import InsteonProtocol

// The values InsteonCore's API takes and gives that are pure data, with no behavior to hide.
// Each is the lower-level module's type under the same name, so a front end that depends only
// on InsteonCore can name it, and code that also imports the lower-level module sees one type.

// MARK: - Addresses, groups and identities

/// A device's three-byte Insteon address, such as `1A.2B.3C`.
public typealias InsteonAddress = InsteonProtocol.InsteonAddress

/// The number of an ALL-Link group, from 0 through 255.
public typealias AllLinkGroupNumber = InsteonProtocol.AllLinkGroupNumber

/// A device's category, such as `0x01` for dimmable lighting control.
public typealias DeviceCategory = InsteonProtocol.DeviceCategory

/// A device's subcategory within its category.
public typealias DeviceSubcategory = InsteonProtocol.DeviceSubcategory

/// The firmware version a device reports.
public typealias FirmwareVersion = InsteonProtocol.FirmwareVersion

/// The product key a device reports in its Product Data Response.
public typealias ProductKey = InsteonProtocol.ProductKey

/// The Insteon engine a device runs: i1, i2 or i2CS.
public typealias InsteonEngine = InsteonProtocol.InsteonEngine

/// The category, subcategory and firmware version a device reported.
public typealias ReportedIdentity = InsteonProtocol.ReportedIdentity

/// The identity the modem reports for Get IM Info: its Insteon ID, category, subcategory and
/// firmware version.
public typealias ModemInfo = InsteonProtocol.ModemInfo

/// Why a device rejected a direct message, from the cmd2 of its NAK.
public typealias NAKReason = InsteonProtocol.NAKReason

// MARK: - Links

/// The modem's role in a link it reported: controller, responder or deleted.
public typealias AllLinkMode = InsteonProtocol.AllLinkMode

/// A link between the modem and a device, by the modem's role and group.
public typealias ModemLink = InsteonLinking.ModemLink

/// The modem's role in a link: controller or responder.
public typealias ModemRole = InsteonLinking.ModemRole

/// The modem's role in a link made with a device's SET button: controller, responder, or
/// either, as the device decides.
public typealias ManualLinkingRole = InsteonLinking.ManualLinkingRole

/// Whether a link is being made or removed.
public typealias LinkingDirection = InsteonLinking.LinkingDirection

// MARK: - The Insteon device catalog's data

/// A version of the Insteon device catalog, such as `0.6.26`.
public typealias DeviceCatalogVersion = InsteonDeviceCatalog.DeviceCatalogVersion

/// A way a catalog would let an app send or write more to a device than the copy the package
/// ships with does, such as `0x01/0x7A unlocksProtectedCommand Set Operating Flags 0x0C`, which
/// a front end reports when it keeps the bundled copy.
public typealias GuardWeakening = InsteonDeviceCatalog.GuardWeakening

/// A name the catalog gives a setting, command or flag, such as `rampRate`.
public typealias SettingName = InsteonDeviceCatalog.SettingName

/// What a message does to the device it's sent to, such as `CommandEffect.actuation`, which a
/// ``SendConsent`` grants and a refusal names.
public typealias CommandEffect = InsteonDeviceCatalog.CommandEffect

/// Which local interface a Hub answers on, as `InsteonHubDiscovery` reports it.
public typealias HubKind = InsteonHubDiscovery.HubKind

/// A Hub Pro's network settings and software versions, as it reports them.
public typealias HubProSettings = InsteonHubPro.HubProSettings

/// What a Hub Pro reports about one device it lists: its identity, SKU and the commands it lists
/// for it.
public typealias HubProDescription = InsteonHubPro.HubProDescription

/// One entry of a Hub Pro's device list.
public typealias HubProListedDevice = InsteonHubPro.HubProListedDevice

/// The versions of a Hub Pro's two pieces of software, as it reports them.
public typealias HubProVersions = InsteonHubPro.HubProSettings.Versions

// MARK: - Errors

/// An error the modem reports, such as `ModemError.deviceTimedOut` when a device doesn't
/// answer, which InsteonCore's operations pass through.
public typealias ModemError = InsteonModem.ModemError

/// An error a Hub Pro's local HTTP interface reports, such as `HubProError.unexpectedStatus(_:)`,
/// which opening and reading a Hub Pro's network pass through.
public typealias HubProError = InsteonHubPro.HubProError
