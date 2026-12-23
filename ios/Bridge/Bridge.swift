import Foundation
import Security
import WordFlowCore
import notify

/// What the app and its keyboard share. It sits in a keychain group only these two can read, because a free
/// Apple account can't register an App Group from a script.
nonisolated enum Bridge {
  /// Chosen in the app, used by the keyboard.
  struct Settings: Codable, Sendable, Equatable {
    var cleanup = CleanupLevel.smart
    var words: [WordEntry] = []
    var keepHistory = true
  }

  private static let changed = "com.jonahchang207.wordflow.history"

  static var settings: Settings {
    get { read("settings").flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings() }
    set { if let data = try? JSONEncoder().encode(newValue) { write(data, "settings") } }
  }

  /// Set by the keyboard, which can only do so with Full Access.
  static var keyboardIsReady: Bool {
    get { read("keyboard") != nil }
    set { if newValue, read("keyboard") == nil { write(Data([1]), "keyboard") } }
  }

  // MARK: History

  /// Each dictation is its own keychain item, so the keyboard adding one never collides with the app taking others.
  static func leave(_ item: HistoryItem) {
    guard let data = try? JSONEncoder().encode(item) else { return }
    write(data, item.id.uuidString, service: "WordFlow.history")
    notify_post(changed)
  }

  /// Dictations the keyboard left. The caller removes each one once it is safely stored.
  static func waiting() -> [HistoryItem] {
    var query = base("WordFlow.history")
    query[kSecMatchLimit] = kSecMatchLimitAll
    query[kSecReturnData] = true
    query[kSecReturnAttributes] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return [] }
    return ((found as? [[CFString: Any]]) ?? []).compactMap {
      ($0[kSecValueData] as? Data).flatMap { try? JSONDecoder().decode(HistoryItem.self, from: $0) }
    }
  }

  static func remove(_ items: [HistoryItem]) {
    for item in items {
      var query = base("WordFlow.history")
      query[kSecAttrAccount] = item.id.uuidString
      SecItemDelete(query as CFDictionary)
    }
  }

  /// Calls back on the main queue when the keyboard leaves something. Lasts as long as the process.
  static func onHistory(_ changed: @escaping @MainActor @Sendable () -> Void) {
    var token: Int32 = 0
    notify_register_dispatch(Self.changed, &token, .main) { _ in MainActor.assumeIsolated { changed() } }
  }

  // MARK: Keychain

  private static func base(_ service: String) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: service,
      kSecAttrAccessGroup: Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String ?? "",
    ]
  }

  private static func write(_ data: Data, _ account: String, service: String = "WordFlow") {
    var item = base(service)
    item[kSecAttrAccount] = account
    guard SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary) == errSecItemNotFound else { return }
    item[kSecValueData] = data
    item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(item as CFDictionary, nil)
  }

  private static func read(_ account: String) -> Data? {
    var query = base("WordFlow")
    query[kSecAttrAccount] = account
    query[kSecReturnData] = true
    var found: CFTypeRef?
    return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
  }
}
