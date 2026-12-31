import Foundation
import InsteonClient
import Testing

@testable import InsteonAppUI

/// Pairing the app with a service, keeping the pairing and forgetting it.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PairingTests {

  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pairing-" + UUID().uuidString, isDirectory: true)
  private let secrets = InMemorySecretStore()

  private func model() -> AppModel {
    AppModel(arguments: [], store: PairingStore(directory: directory, secrets: secrets)) { _ in ClientConnection(paths: []) }
  }

  private func document(id: String = "service-1", name: String = "Cabin", version: Int = 1, url: String = "http://insteon.local:8080") -> String {
    """
    {"version": \(version), "serviceId": "\(id)", "name": "\(name)", "credential": "invented-token", "scope": "control",
     "routes": [{"kind": "lan", "url": "\(url)"}]}
    """
  }

  @Test func aPastedDocumentRunsTheAppOnItsNetwork() async {
    let model = model()

    await model.pair("\n" + document() + "\n")

    #expect(model.devices != nil)
    #expect(model.pairedName == "Cabin")
    #expect(model.pairingNotice == nil)
  }

  @Test func theNextLaunchRunsOnTheSavedPairing() async {
    await model().pair(document())
    let next = model()

    await next.restore()

    #expect(next.pairedName == "Cabin")
  }

  @Test func pairingAgainReplacesTheEarlierPairing() async {
    let first = model()
    await first.pair(document())
    await first.pair(document(id: "service-2", name: "Office"))
    let next = model()

    await next.restore()

    #expect(next.pairedName == "Office")
    #expect(await secrets.accounts() == ["service-2"])
  }

  @Test func forgettingRemovesTheCredentialAndAsksAgain() async {
    let model = model()
    await model.pair(document())

    await model.forget()

    #expect(model.devices == nil)
    #expect(model.pairedName == nil)
    #expect(await secrets.accounts().isEmpty)
  }

  @Test(arguments: [("not a document", "That isn't a pairing document."), ("", "That isn't a pairing document.")])
  func textThatIsNoDocumentIsRefused(text: String, notice: String) async {
    let model = model()

    await model.pair(text)

    #expect(model.devices == nil)
    #expect(model.pairingNotice?.hasPrefix(notice) == true)
  }

  @Test func aDocumentWithNoReachableAddressIsRefusedAndKeepsTheEarlierPairing() async {
    let model = model()
    await model.pair(document())

    await model.pair(document(id: "service-2", name: "Office", url: "http://server.example.com:8080"))

    #expect(model.pairedName == "Cabin")
    #expect(model.pairingNotice?.hasPrefix("That document has no address this app can reach.") == true)
  }

  @Test func pairingAgainReplacesADamagedFile() async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("damaged".utf8).write(to: directory.appendingPathComponent("pairings.json"))
    let damaged = model()
    await damaged.restore()
    #expect(damaged.pairingNotice == "The saved pairing is damaged. Pairing again replaces it.")

    await damaged.pair(document())
    let next = model()
    await next.restore()

    #expect(next.pairedName == "Cabin")
  }

  @Test func aNewerDocumentSaysToUpdateTheApp() async {
    let model = model()

    await model.pair(document(version: 2))

    #expect(model.pairingNotice == "That pairing document is from a newer version. Update the app.")
  }

}
