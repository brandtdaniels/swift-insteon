#if canImport(Security)
  import Foundation
  import InsteonClient
  import Testing

  @Suite(.timeLimit(.minutes(1)))
  struct KeychainSecretStoreTests {

    @Test func aSavedSecretIsReadBackReplacedAndRemoved() async throws {
      // A service of its own, so a run never touches another's items.
      let store = KeychainSecretStore(service: "swift-insteon.tests." + UUID().uuidString)

      #expect(try await store.load(account: "network") == nil)
      try await store.save("first", account: "network")
      try await store.save("second", account: "network")
      #expect(try await store.load(account: "network") == "second")
      try await store.remove(account: "network")
      try await store.remove(account: "network")
      #expect(try await store.load(account: "network") == nil)
    }

  }
#endif
