import Observation
import SwiftUI
import WordFlowCore

@main
struct WordFlowApp: App {
  @State private var library = Library()
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      TabView {
        Tab("Home", systemImage: "waveform") { HomeView(store: library.store) }
        Tab("History", systemImage: "clock") { HistoryView(store: library.store) }
        Tab("Words", systemImage: "character.book.closed") { WordsView(store: library.store) }
        Tab("Settings", systemImage: "gearshape") { SettingsView(store: library.store) }
      }
      .tint(colorScheme == .dark ? Color(red: 0.45, green: 0.78, blue: 0.68) : .forest)
      .onChange(of: scenePhase) { if scenePhase == .active { library.collect() } }
    }
  }
}

/// Keeps the app's store and what the keyboard sees of it in step.
@Observable
final class Library {
  let store = Store()

  init() {
    collect()
    Bridge.onHistory { [weak self] in self?.collect() }
    Task { [store] in
      for await settings in Observations({
        Bridge.Settings(cleanup: store.cleanup, words: store.words, keepHistory: store.keepHistory)
      }) { Bridge.settings = settings }
    }
  }

  /// Moves dictations made with the keyboard into the history.
  func collect() {
    let items = Bridge.waiting()
    guard !items.isEmpty else { return }
    store.add(items)
    Bridge.remove(items)
  }
}
