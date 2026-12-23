import Foundation
import Security
import notify

/// How the app and its keyboard talk. A keyboard may not use the microphone, so the app listens and the
/// keyboard sends requests and types the result. Values sit in a keychain group only these two can read,
/// because a free Apple account can't register an App Group from a script.
nonisolated enum Bridge {
  struct Status: Codable, Sendable {
    enum Phase: String, Codable, Sendable { case off, ready, listening, working }
    var phase = Phase.off
    var updated = Date.now
    var message: String?
    var result: Result?
    /// The app renews its status every 2 seconds while a session runs, so an old one means it was closed.
    var isLive: Bool { phase != .off && updated.timeIntervalSinceNow > -6 }
  }

  struct Result: Codable, Sendable {
    /// The id of the request that finished the dictation.
    var id: UUID
    var text: String
  }

  struct Request: Codable, Sendable {
    enum Action: String, Codable, Sendable {
      case start, finish, cancel
      /// The result was typed, so the app can forget it.
      case received
    }
    var id = UUID()
    var date = Date.now
    var action: Action
  }

  enum Slot: String, Sendable {
    case status, request
    /// Written by the keyboard, which shows it is switched on with Full Access.
    case keyboardReady

    fileprivate var signal: String { "com.jonahchang207.wordflow.\(rawValue)" }
  }

  @discardableResult
  static func write(_ value: some Encodable, to slot: Slot) -> Bool {
    guard let data = try? JSONEncoder().encode(value) else { return false }
    let query = query(slot)
    var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
    if status == errSecItemNotFound {
      var item = query
      item[kSecValueData] = data
      item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      status = SecItemAdd(item as CFDictionary, nil)
    }
    guard status == errSecSuccess else { return false }
    notify_post(slot.signal)
    return true
  }

  static func read<Value: Decodable>(_ type: Value.Type, from slot: Slot) -> Value? {
    var query = query(slot)
    query[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
    return try? JSONDecoder().decode(type, from: data)
  }

  /// Calls back on the main queue whenever the other side writes. Lasts as long as the process.
  static func listen(to slot: Slot, _ changed: @escaping @MainActor @Sendable () -> Void) {
    var token: Int32 = 0
    notify_register_dispatch(slot.signal, &token, .main) { _ in MainActor.assumeIsolated { changed() } }
  }

  private static func query(_ slot: Slot) -> [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "WordFlow", kSecAttrAccount: slot.rawValue,
      kSecAttrAccessGroup: Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String ?? "",
    ]
  }

  /// The live spectrum, squeezed into the 64 bits a system notification can carry: 15 bars of 4 bits, and
  /// whether a voice is heard. Far too frequent for the keychain.
  final class Levels {
    static let count = 15
    private var token: Int32 = 0

    init() { notify_register_check("com.jonahchang207.wordflow.levels", &token) }
    deinit { notify_cancel(token) }

    func send(_ bands: [Float], hearsSpeech: Bool) {
      var packed: UInt64 = hearsSpeech ? 1 : 0
      for (index, band) in bands.prefix(Self.count).enumerated() {
        packed |= UInt64(min(max(band, 0), 1) * 15) << UInt64(4 + index * 4)
      }
      notify_set_state(token, packed)
    }

    func read() -> (bands: [Float], hearsSpeech: Bool) {
      var packed: UInt64 = 0
      notify_get_state(token, &packed)
      return ((0..<Self.count).map { Float((packed >> UInt64(4 + $0 * 4)) & 15) / 15 }, packed & 1 == 1)
    }
  }
}
