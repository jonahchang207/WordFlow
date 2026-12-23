import AppKit
import Observation
import ServiceManagement
import SwiftUI
import WordFlowCore

extension CleanupLevel {
  var displayName: String {
    switch self {
    case .off: "Off"
    case .light: "Light"
    case .smart: "Smart"
    }
  }

  var explanation: String {
    switch self {
    case .off: "Exactly what was heard."
    case .light: "Removes um and uh, instantly."
    case .smart:
      "Also removes filler phrases and fixes what you corrected mid-sentence, using Apple's on-device model. Adds a second or two."
    }
  }
}

enum MainSection: String, CaseIterable {
  case history, words, settings

  var title: String { rawValue.capitalized }
  var symbol: String {
    switch self {
    case .history: "clock"
    case .words: "character.book.closed"
    case .settings: "gearshape"
    }
  }
}

/// Fixed state for `--snapshot`, so it never depends on or changes the real system.
struct MainPreview {
  var microphone = true
  var accessibility = true
  var globeKeyBusy = false
}

struct MainView: View {
  private let model: AppModel
  private let smartUnavailableReason: String?
  private let preview: MainPreview?
  @State private var section: MainSection
  @State private var drafts: WordDrafts
  @State private var globeKeyBusy = false
  @State private var loginStatus = SMAppService.Status.notRegistered

  init(model: AppModel, smartUnavailableReason: String?) {
    self.init(model: model, smartUnavailableReason: smartUnavailableReason, drafts: WordDrafts(store: model.store))
  }

  init(
    model: AppModel, smartUnavailableReason: String?, drafts: WordDrafts,
    section: MainSection = .history, preview: MainPreview? = nil
  ) {
    self.model = model
    self.smartUnavailableReason = smartUnavailableReason
    self.preview = preview
    _section = State(initialValue: section)
    _drafts = State(initialValue: drafts)
  }

  private var microphone: Bool { preview?.microphone ?? model.permissions.microphone }
  private var accessibility: Bool { preview?.accessibility ?? model.permissions.accessibility }

  var body: some View {
    NavigationSplitView {
      List(MainSection.allCases, id: \.self, selection: $section) { item in
        Label(item.title, systemImage: item.symbol)
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
    } detail: {
      VStack(spacing: 0) {
        if !microphone || !accessibility || model.engineProblem != nil {
          SetupCard(model: model, microphone: microphone, accessibility: accessibility)
        }
        Group {
          switch section {
          case .history: HistorySection(store: model.store)
          case .words: WordsSection(drafts: drafts)
          case .settings:
            SettingsSection(
              store: model.store, smartUnavailableReason: smartUnavailableReason,
              globeKeyBusy: preview?.globeKeyBusy ?? globeKeyBusy, loginStatus: $loginStatus)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .navigationTitle(section.title)
    }
    .frame(minWidth: 680, minHeight: 480)
    // The window tears this view down on close, which ends the loop.
    .task {
      guard preview == nil else { return }
      while !Task.isCancelled {
        model.permissions.refresh()
        let usage = UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int
        globeKeyBusy = usage != 0
        loginStatus = SMAppService.mainApp.status
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }
}

/// Creates and shows the main window, bringing it to the front (this is an LSUIElement app).
final class MainWindow: NSObject, NSWindowDelegate {
  private let model: AppModel
  private let smartUnavailableReason: () -> String?
  // Outlives the window's content, so a half-filled row is still there next time.
  private let drafts: WordDrafts
  private var window: NSWindow?

  init(model: AppModel, smartUnavailableReason: @escaping () -> String?) {
    self.model = model
    self.smartUnavailableReason = smartUnavailableReason
    drafts = WordDrafts(store: model.store)
    super.init()
  }

  func show() {
    let window = window ?? makeWindow()
    self.window = window
    if window.contentViewController == nil {
      model.permissions.refresh()
      let frame = window.frame
      let content = NSHostingController(
        rootView: MainView(model: model, smartUnavailableReason: smartUnavailableReason(), drafts: drafts))
      // Lets the split view supply the window title and the search field in the toolbar.
      content.sceneBridgingOptions = [.title, .toolbars]
      content.sizingOptions = [.minSize]
      window.contentViewController = content
      // Assigning a content controller resizes the window to fit it; keep the size it had.
      window.setFrame(frame, display: false)
    }
    installEditMenuIfNeeded()
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
  }

  private func makeWindow() -> NSWindow {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = "WordFlow"
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.center()
    window.setFrameAutosaveName("WordFlowMain")
    return window
  }

  func windowWillClose(_ notification: Notification) {
    window?.contentViewController = nil
  }

  /// A menu bar app has no main menu, and without one Command-C, V, X, A, Z and W do nothing in text fields.
  private func installEditMenuIfNeeded() {
    guard NSApp.mainMenu == nil else { return }
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    let item = NSMenuItem()
    item.submenu = edit
    let main = NSMenu()
    main.addItem(item)
    NSApp.mainMenu = main
  }
}

// MARK: Shared

// No fixedSize on wrapping text here: the split view measures its detail at zero width, and a
// fixed-height paragraph then reports an enormous minimum height.

private struct Note: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(.callout)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct Warning: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(.orange)
        .accessibilityHidden(true)
      Text(text)
        .font(.callout)
      Spacer(minLength: 0)
    }
  }
}

// MARK: Setup

private struct SetupCard: View {
  let model: AppModel
  let microphone: Bool
  let accessibility: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if !microphone || !accessibility {
        Text("Finish setting up")
          .font(.headline)
        row("Microphone", "So WordFlow can hear you while you hold the key.", microphone) {
          model.permissions.requestMicrophone()
        }
        Divider()
        row("Accessibility", "So it can notice the key and type into other apps.", accessibility) {
          model.permissions.requestAccessibility()
        }
      }
      if let problem = model.engineProblem { Warning(problem) }
    }
    .padding(14)
    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12, style: .continuous))
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
  }

  private func row(
    _ title: String, _ why: String, _ granted: Bool, allow: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Note(why)
      }
      if granted {
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 17))
          .foregroundStyle(.green)
          .accessibilityLabel("\(title) allowed")
      } else {
        Button("Allow…", action: allow)
          .accessibilityLabel("Allow \(title.lowercased())")
      }
    }
  }
}

// MARK: History

private struct HistorySection: View {
  let store: Store
  @State private var query = ""
  @State private var confirmingClear = false
  @State private var confirmingOff = false

  private struct Day: Identifiable {
    let id: Date
    var items: [HistoryItem]
  }

  private var days: [Day] {
    var days: [Day] = []
    // History is already newest first, so each day is one run.
    for item in store.history where query.isEmpty || item.text.localizedStandardContains(query) {
      let day = Calendar.current.startOfDay(for: item.date)
      if days.last?.id == day { days[days.count - 1].items.append(item) } else { days.append(Day(id: day, items: [item])) }
    }
    return days
  }

  var body: some View {
    let days = days
    VStack(spacing: 0) {
      Group {
        if store.history.isEmpty {
          ContentUnavailableView(
            store.keepHistory ? "No dictations yet" : "History is off",
            systemImage: store.keepHistory ? "clock" : "clock.badge.xmark",
            description: Text(
              store.keepHistory
                ? "Hold \(store.trigger.label) and talk. What you say shows up here."
                : "New dictations are not saved."))
        } else if days.isEmpty {
          ContentUnavailableView.search(text: query)
        } else {
          List {
            ForEach(days) { day in
              Section(Self.title(day.id)) {
                ForEach(day.items) { item in
                  HistoryRow(item: item) { store.deleteHistory(item.id) }
                }
              }
            }
          }
          .listStyle(.inset)
          .scrollContentBackground(.hidden)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      Divider()
      footer
    }
    .searchable(text: $query, placement: .toolbar, prompt: "Search history")
    .alert("Clear all history?", isPresented: $confirmingClear) {
      Button("Clear History", role: .destructive) { store.clearHistory() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This erases every saved dictation. You can't undo it.")
    }
    .alert("Turn off history?", isPresented: $confirmingOff) {
      Button("Turn Off and Erase", role: .destructive) { store.keepHistory = false }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This also erases the saved dictations. You can't undo it.")
    }
  }

  private var footer: some View {
    HStack(spacing: 12) {
      Toggle(
        "Keep history",
        isOn: Binding(
          get: { store.keepHistory },
          set: { on in
            if !on && !store.history.isEmpty { confirmingOff = true } else { store.keepHistory = on }
          })
      )
      .toggleStyle(.switch)
      .controlSize(.small)
      .fixedSize()
      Text("Stored only on this Mac.")
        .font(.callout)
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
      Button("Clear…") { confirmingClear = true }
        .disabled(store.history.isEmpty)
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 10)
  }

  private static func title(_ day: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(day) { return "Today" }
    if calendar.isDateInYesterday(day) { return "Yesterday" }
    let style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
    return day.formatted(calendar.isDate(day, equalTo: .now, toGranularity: .year) ? style : style.year())
  }
}

private struct HistoryRow: View {
  let item: HistoryItem
  let delete: () -> Void
  @State private var copies = 0
  @State private var copied = false
  @State private var showsOriginal = false

  private var text: String { showsOriginal ? item.raw ?? item.text : item.text }

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      VStack(alignment: .leading, spacing: 3) {
        Text(text)
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
          // The day header already dates older items, so a clock time is what's useful there.
          if Calendar.current.isDateInToday(item.date) {
            Text(item.date, format: .relative(presentation: .named))
          } else {
            Text(item.date, format: .dateTime.hour().minute())
          }
          if let raw = item.raw, raw != item.text {
            Button(showsOriginal ? "Show Cleaned Up" : "Show Original") { showsOriginal.toggle() }
              .buttonStyle(.link)
              .help("Switch between the cleaned text and exactly what was heard")
          }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      button(copied ? "checkmark" : "doc.on.doc", copied ? "Copied" : "Copy") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        copies += 1
      }
      button("trash", "Delete", action: delete)
    }
    .padding(.vertical, 5)
    .task(id: copies) {
      try? await Task.sleep(for: .seconds(1.2))
      if !Task.isCancelled { copied = false }
    }
  }

  private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .contentTransition(.symbolEffect(.replace))
        .frame(width: 26, height: 26)
        .contentShape(.rect)
    }
    .buttonStyle(.borderless)
    .accessibilityLabel(label)
    .help(label)
  }
}

// MARK: Words

/// The rows as typed. Only rows with something to write reach the store, on every keystroke.
@Observable
final class WordDrafts {
  struct Row: Identifiable, Equatable {
    var id = UUID()
    var written = ""
    var heard = ""
  }

  var rows: [Row] { didSet { commit() } }
  @ObservationIgnored private let store: Store

  init(store: Store) {
    self.store = store
    rows = store.words.map { Row(id: $0.id, written: $0.written, heard: $0.heard.joined(separator: ", ")) }
  }

  private func commit() {
    let words = rows.compactMap { row -> WordEntry? in
      let written = row.written.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !written.isEmpty else { return nil }
      let heard = row.heard.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      return WordEntry(id: row.id, written: written, heard: heard)
    }
    if words != store.words { store.words = words }
  }

  func add() -> Row.ID {
    // Reuse an untouched row rather than stacking blanks.
    if let last = rows.last, last.written.isEmpty, last.heard.isEmpty { return last.id }
    let row = Row()
    rows.append(row)
    return row.id
  }
}

private struct WordsSection: View {
  @Bindable var drafts: WordDrafts
  @FocusState private var focused: WordDrafts.Row.ID?

  private static let explanation =
    "Leave the second box empty for names it should spell right. Fill it to fix a repeated mistake or make a shortcut, for example \u{201C}my email\u{201D}."

  var body: some View {
    if drafts.rows.isEmpty {
      ContentUnavailableView {
        Label("No words yet", systemImage: "character.book.closed")
      } description: {
        Text(Self.explanation)
      } actions: {
        Button("Add Word", action: add)
      }
    } else {
      Form {
        Section {
          columns {
            Text("Write")
          } second: {
            Text("When it hears (optional, separate with commas)")
          } trailing: {
            Color.clear.frame(height: 1)
          }
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)

          ForEach($drafts.rows) { $row in
            columns {
              TextField("Write", text: $row.written, prompt: Text("Word or text"), axis: .vertical)
                .lineLimit(1...6)
                .focused($focused, equals: row.id)
            } second: {
              TextField("When it hears", text: $row.heard, prompt: Text("Optional"), axis: .vertical)
                .lineLimit(1...3)
            } trailing: {
              Button {
                drafts.rows.removeAll { $0.id == row.id }
              } label: {
                Image(systemName: "minus.circle")
                  .frame(width: 24, height: 24)
                  .contentShape(.rect)
              }
              .buttonStyle(.borderless)
              .accessibilityLabel(row.written.isEmpty ? "Delete empty row" : "Delete \(row.written)")
              .help("Delete")
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
          }

          Button("Add Word", systemImage: "plus", action: add)
            .buttonStyle(.borderless)
        } footer: {
          Note(Self.explanation + " Option-Return starts a new line.")
        }
      }
      .formStyle(.grouped)
    }
  }

  private func columns(
    @ViewBuilder first: () -> some View, @ViewBuilder second: () -> some View,
    @ViewBuilder trailing: () -> some View
  ) -> some View {
    HStack(alignment: .top, spacing: 8) {
      first().frame(maxWidth: .infinity, alignment: .leading)
      second().frame(maxWidth: .infinity, alignment: .leading)
      trailing().frame(width: 24)
    }
  }

  private func add() {
    let id = drafts.add()
    // The field has to exist before it can take focus.
    Task { focused = id }
  }
}

// MARK: Settings

private struct SettingsSection: View {
  @Bindable var store: Store
  let smartUnavailableReason: String?
  let globeKeyBusy: Bool
  @Binding var loginStatus: SMAppService.Status
  @State private var loginError: String?

  var body: some View {
    Form {
      Section {
        Picker("Dictation key", selection: $store.trigger) {
          ForEach(TriggerKey.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        if store.trigger == .fn && globeKeyBusy {
          VStack(alignment: .leading, spacing: 8) {
            Note("If the emoji picker appears, set \u{201C}Press Globe key to\u{201D} to \u{201C}Do Nothing\u{201D}.")
            Button("Open Keyboard Settings") {
              if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                NSWorkspace.shared.open(url)
              }
            }
          }
        }
      } footer: {
        Note("Hold to talk, let go to insert. Double-tap to keep listening, tap again to finish. Esc cancels.")
      }

      Section {
        Picker("Cleanup", selection: $store.cleanup) {
          ForEach(CleanupLevel.allCases, id: \.self) { level in
            VStack(alignment: .leading, spacing: 2) {
              Text(level.displayName)
              Note(level.explanation)
            }
            .padding(.bottom, 4)
            .tag(level)
          }
        }
        .pickerStyle(.radioGroup)
        if store.cleanup == .smart, let smartUnavailableReason {
          Warning(smartUnavailableReason)
        }
      }

      Section {
        Toggle("Open at login", isOn: Binding(get: { loginStatus == .enabled }, set: setOpensAtLogin))
        if loginStatus == .requiresApproval {
          VStack(alignment: .leading, spacing: 8) {
            Note("Waiting for you to allow WordFlow in Login Items.")
            Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
          }
        }
        if let loginError { Warning(loginError) }
      }
    }
    .formStyle(.grouped)
  }

  private func setOpensAtLogin(_ on: Bool) {
    loginError = nil
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch {
      loginError = "Couldn't change this: \(error.localizedDescription)"
    }
    loginStatus = SMAppService.mainApp.status
  }
}
