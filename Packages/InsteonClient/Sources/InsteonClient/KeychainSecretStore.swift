#if canImport(Security)
  import Foundation
  import Security

  /// A ``SecretStore`` in the Keychain of an Apple device, one generic password for each account.
  ///
  /// On iPhone and iPad a secret is readable once the device has been unlocked after it started, and
  /// never leaves it in a backup restored on another device. On a Mac the items are in the login
  /// keychain, which the person's own account protects and which moves with that account to another Mac.
  public struct KeychainSecretStore: SecretStore {

    /// Why the Keychain couldn't be read or written, with its status code.
    public struct Failure: Error, Equatable, Sendable {
      /// The status the Keychain answered.
      public let status: Int32
    }

    private let service: String

    /// Creates a store whose items are filed under `service`, such as an app's identifier.
    public init(service: String) {
      self.service = service
    }

    public func save(_ secret: String, account: String) async throws {
      let data = Data(secret.utf8)
      var status = SecItemUpdate(query(account) as CFDictionary, [kSecValueData: data] as CFDictionary)
      if status == errSecItemNotFound {
        var item = query(account)
        item[kSecValueData] = data
        // The login keychain of a Mac ignores this.
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        status = SecItemAdd(item as CFDictionary, nil)
      }
      try check(status)
    }

    public func load(account: String) async throws -> String? {
      var request = query(account)
      request[kSecReturnData] = true
      request[kSecMatchLimit] = kSecMatchLimitOne
      var found: CFTypeRef?
      let status = SecItemCopyMatching(request as CFDictionary, &found)
      if status == errSecItemNotFound { return nil }
      try check(status)
      return (found as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    public func remove(account: String) async throws {
      let status = SecItemDelete(query(account) as CFDictionary)
      if status != errSecItemNotFound { try check(status) }
    }

    private func query(_ account: String) -> [CFString: Any] {
      [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    private func check(_ status: OSStatus) throws {
      guard status == errSecSuccess else { throw Failure(status: status) }
    }

  }
#endif
