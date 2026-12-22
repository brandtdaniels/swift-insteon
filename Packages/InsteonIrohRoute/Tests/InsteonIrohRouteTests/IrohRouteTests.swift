import Foundation
import InsteonClient
import Testing

@testable import InsteonIrohRoute

private let endpoint = "io9eqhr6dcprmdk339oi88xw6s5somikztzfkztxr8zygse8p43o"

/// A tunnel that records what it was asked to open and answers a fixed address.
private actor RecordingTunnel: IrohTunneling {
  private(set) var opened: [IrohTicket] = []
  let address: URL
  let failure: (any Error)?

  init(address: URL = URL(string: "http://127.0.0.1:9100")!, failure: (any Error)? = nil) {
    self.address = address
    self.failure = failure
  }

  func openTunnel(to ticket: IrohTicket) async throws -> URL {
    opened.append(ticket)
    if let failure { throw failure }
    return address
  }
}

private struct Refused: Error {}

@Suite("The iroh route", .timeLimit(.minutes(1)))
struct IrohRouteTests {

  // MARK: Ticket

  @Test func aTicketNamesTheEndpointItsRelaysAndItsDirectAddresses() throws {
    let ticket = try IrohTicket(parsing: "iroh1:\(endpoint),r=https://relay.example/,i=192.0.2.20:49694,i=[2001:db8::1]:49694")

    #expect(ticket.endpointID == endpoint)
    #expect(ticket.relays == [URL(string: "https://relay.example/")!])
    #expect(ticket.directAddresses == ["192.0.2.20:49694", "[2001:db8::1]:49694"])
  }

  @Test func aTicketWithOnlyTheEndpointIsValid() throws {
    let ticket = try IrohTicket(parsing: "iroh1:\(endpoint)")
    #expect(ticket.relays.isEmpty && ticket.directAddresses.isEmpty)
  }

  @Test func escapedCommasAndPercentsInARelayAreRestored() throws {
    let ticket = try IrohTicket(parsing: "iroh1:\(endpoint),r=https://relay.example/a%2Cb%25c")
    #expect(ticket.relays == [URL(string: "https://relay.example/a,b%25c")!])
  }

  @Test(arguments: [
    "",
    "iroh2:\(endpoint)",
    "tcp:\(endpoint)",
    "iroh1:",
    "iroh1:tooshort",
    "iroh1:\(endpoint)l",
    "iroh1:\(endpoint),x=1",
    "iroh1:\(endpoint),r=not a url",
    "iroh1:\(endpoint),r=ftp://relay.example/",
    "iroh1:\(endpoint),i=192.0.2.20",
    "iroh1:\(endpoint),i=192.0.2.20:0",
    "iroh1:\(endpoint),i=192.0.2.20:70000",
    "iroh1:\(endpoint),r=https://relay.example/%",
    "iroh1:\(endpoint),r=https://relay.example/%41",
    "iroh1:\(endpoint) ",
    "iroh1:\(endpoint),r=https://relay.example/é"
  ])
  func aTicketThatBreaksTheFormatIsRefused(text: String) {
    #expect(throws: IrohTicket.Invalid.self) { try IrohTicket(parsing: text) }
  }

  @Test func aTicketPastTheServiceLimitIsRefused() {
    let long = "iroh1:\(endpoint)" + String(repeating: ",i=192.0.2.20:1", count: 100)
    #expect(long.utf8.count > IrohTicket.maximumLength)
    #expect(throws: IrohTicket.Invalid.self) { try IrohTicket(parsing: long) }
  }

  // MARK: Opener

  @Test func theOpenerServesTheIrohKind() {
    #expect(IrohRouteOpener(tunnel: RecordingTunnel()).kind == "iroh")
  }

  @Test func theOpenerHandsTheParsedTicketToTheTunnelAndReturnsItsAddress() async throws {
    let tunnel = RecordingTunnel(address: URL(string: "http://127.0.0.1:9777")!)
    let opener = IrohRouteOpener(tunnel: tunnel)

    let address = try await opener.open(ticket: "iroh1:\(endpoint),r=https://relay.example/")

    #expect(address == URL(string: "http://127.0.0.1:9777")!)
    #expect(await tunnel.opened.map(\.endpointID) == [endpoint])
  }

  @Test func noTicketOrABadOneNeverReachesTheTunnel() async {
    let tunnel = RecordingTunnel()
    let opener = IrohRouteOpener(tunnel: tunnel)

    await #expect(throws: IrohTicket.Invalid.self) { try await opener.open(ticket: nil) }
    await #expect(throws: IrohTicket.Invalid.self) { try await opener.open(ticket: "iroh2:\(endpoint)") }
    #expect(await tunnel.opened.isEmpty)
  }

  @Test func aTunnelFailureIsPassedOnSoThePathCanSayTheRouteDidntOpen() async {
    let opener = IrohRouteOpener(tunnel: RecordingTunnel(failure: Refused()))
    await #expect(throws: Refused.self) { try await opener.open(ticket: "iroh1:\(endpoint)") }
  }

  @Test func aConnectionTriesTheIrohRouteAfterTheLanAndSkipsItWithoutAnOpener() throws {
    let pairing = try ClientPairing(decoding: Data(#"{"version":1,"serviceId":"svc-1","name":"Example Network","credential":"tok","scope":"control","api":"/api/v1","routes":[{"kind":"lan","url":"http://192.0.2.20:8080"},{"kind":"iroh","ticket":"iroh1:\#(endpoint)"}]}"#.utf8))

    let with = pairing.paths(transports: [IrohRouteOpener(tunnel: RecordingTunnel())])
    let without = pairing.paths(transports: [])

    #expect(with.map(\.name) == ["lan", "iroh"])
    #expect(without.map(\.name) == ["lan"])
  }
}
