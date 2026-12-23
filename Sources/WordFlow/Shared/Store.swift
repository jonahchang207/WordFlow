import Foundation
import Observation
import WordFlowCore

/// Settings, words and history, saved as one JSON file on this Mac. Nothing leaves the machine.
@Observable
final class Store {
  static let historyLimit = 1000

  private struct Saved: Codable {
    var trigger = TriggerKey.fn
    var cleanup = CleanupLevel.smart
    var keepHistory = true
    var words: [WordEntry] = []
    var history: [HistoryItem] = []
  }

  private var saved: Saved { didSet { save() } }
  private let file: URL

  var trigger: TriggerKey {
    get { saved.trigger }
    set { saved.trigger = newValue }
  }
  var cleanup: CleanupLevel {
    get { saved.cleanup }
    set { saved.cleanup = newValue }
  }
  /// Turning this off also erases what is stored.
  var keepHistory: Bool {
    get { saved.keepHistory }
    set {
      saved.keepHistory = newValue
      if !newValue { saved.history = [] }
    }
  }
  var words: [WordEntry] {
    get { saved.words }
    set { saved.words = newValue }
  }
  /// Newest first.
  var history: [HistoryItem] { saved.history }

  init(directory: URL = Store.defaultDirectory) {
    file = directory.appending(path: "wordflow.json")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    guard let data = try? Data(contentsOf: file) else {
      saved = Saved()
      return
    }
    if let decoded = try? JSONDecoder().decode(Saved.self, from: data) {
      saved = decoded
    } else {
      // Unreadable: keep it aside rather than overwrite the user's words.
      let aside = directory.appending(path: "wordflow-unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
      try? FileManager.default.moveItem(at: file, to: aside)
      saved = Saved()
    }
  }

  static var defaultDirectory: URL {
    if let path = ProcessInfo.processInfo.environment["WORDFLOW_DATA_DIR"] {
      return URL(filePath: path, directoryHint: .isDirectory)
    }
    return URL.applicationSupportDirectory.appending(path: "WordFlow", directoryHint: .isDirectory)
  }

  func remember(_ text: String, raw: String) {
    guard saved.keepHistory else { return }
    saved.history = Array(([HistoryItem(text: text, raw: raw)] + saved.history).prefix(Self.historyLimit))
  }

  /// Dictations made elsewhere, such as in the iPhone keyboard.
  func add(_ items: [HistoryItem]) {
    guard saved.keepHistory, !items.isEmpty else { return }
    saved.history = Array((items + saved.history).sorted { $0.date > $1.date }.prefix(Self.historyLimit))
  }

  func deleteHistory(_ id: HistoryItem.ID) { saved.history.removeAll { $0.id == id } }
  func clearHistory() { saved.history = [] }

  private func save() {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(saved) else { return }
    try? data.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
}
