import SwiftUI

@main
struct WordFlowApp: App {
  @State private var session = Session()
  @Environment(\.colorScheme) private var colorScheme

  var body: some Scene {
    WindowGroup {
      TabView {
        Tab("Dictate", systemImage: "waveform") { DictateView(session: session) }
        Tab("History", systemImage: "clock") { HistoryView(store: session.store) }
        Tab("Words", systemImage: "character.book.closed") { WordsView(store: session.store) }
        Tab("Settings", systemImage: "gearshape") { SettingsView(session: session) }
      }
      .tint(colorScheme == .dark ? Color(red: 0.45, green: 0.78, blue: 0.68) : .forest)
      .onOpenURL { url in
        if url.host() == "session" { Task { await session.begin(fromKeyboard: true) } }
      }
    }
  }
}
