import SwiftUI
import UIKit
import WordFlowCore

struct HistoryView: View {
  let store: Store
  @State private var query = ""
  @State private var confirmingClear = false

  var body: some View {
    let items = store.history.filter { query.isEmpty || $0.text.localizedStandardContains(query) }
    NavigationStack {
      List(items) { item in
        HistoryRow(item: item)
          .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { store.deleteHistory(item.id) } }
      }
      .overlay {
        if store.history.isEmpty {
          ContentUnavailableView("No dictations yet", systemImage: "clock", description: Text("What you say shows up here, only on this iPhone."))
        } else if items.isEmpty {
          ContentUnavailableView.search(text: query)
        }
      }
      .navigationTitle("History")
      .searchable(text: $query)
      .toolbar { Button("Clear") { confirmingClear = true }.disabled(store.history.isEmpty) }
      .alert("Clear all history?", isPresented: $confirmingClear) {
        Button("Clear History", role: .destructive) { store.clearHistory() }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("This erases every saved dictation. You can't undo it.")
      }
    }
  }
}

private struct HistoryRow: View {
  let item: HistoryItem
  @State private var showsOriginal = false

  private var text: String { showsOriginal ? item.raw ?? item.text : item.text }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(text).textSelection(.enabled)
      HStack(spacing: 16) {
        Text(item.date, format: .dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
        Spacer()
        if let raw = item.raw, raw != item.text {
          Button(showsOriginal ? "Cleaned Up" : "Original") { showsOriginal.toggle() }
        }
        Button("Copy") { UIPasteboard.general.string = text }
      }
      .font(.footnote)
      .buttonStyle(.borderless)
    }
    .padding(.vertical, 4)
  }
}

struct WordsView: View {
  let store: Store
  @State private var editing: WordEntry?

  var body: some View {
    NavigationStack {
      List {
        ForEach(store.words) { word in
          Button { editing = word } label: {
            VStack(alignment: .leading, spacing: 3) {
              Text(word.written).foregroundStyle(.primary)
              if !word.heard.isEmpty {
                Text("When it hears: " + word.heard.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
              }
            }
          }
          .tint(.primary)
        }
        .onDelete { store.words.remove(atOffsets: $0) }
      }
      .overlay {
        if store.words.isEmpty {
          ContentUnavailableView(
            "No words yet", systemImage: "character.book.closed",
            description: Text("Add names to spell right, or shortcuts such as \u{201C}my email\u{201D}."))
        }
      }
      .navigationTitle("Words")
      .toolbar { Button("Add Word", systemImage: "plus") { editing = WordEntry(written: "") } }
      .sheet(item: $editing) { word in
        WordEditor(word: word) { saved in
          if let index = store.words.firstIndex(where: { $0.id == saved.id }) {
            store.words[index] = saved
          } else {
            store.words.append(saved)
          }
        }
      }
    }
  }
}

private struct WordEditor: View {
  @State var word: WordEntry
  let save: (WordEntry) -> Void
  @State private var heard = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      Form {
        Section("Write") { TextField("Word or text", text: $word.written, axis: .vertical) }
        Section {
          TextField("Optional", text: $heard, axis: .vertical)
        } header: {
          Text("When it hears")
        } footer: {
          Text("Leave empty for a name to spell right. Separate several with commas.")
        }
      }
      .onAppear { heard = word.heard.joined(separator: ", ") }
      .navigationTitle("Word")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") {
            word.heard = heard.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            save(word)
            dismiss()
          }
          .disabled(word.written.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .presentationDetents([.medium])
  }
}

struct SettingsView: View {
  @Bindable var store: Store
  private let smartProblem = SmartCleaner().unavailableReason

  var body: some View {
    NavigationStack {
      Form {
        Section {
          Picker("Cleanup", selection: $store.cleanup) {
            Text("Off").tag(CleanupLevel.off)
            Text("Light").tag(CleanupLevel.light)
            Text("Smart").tag(CleanupLevel.smart)
          }
          .pickerStyle(.segmented)
        } header: {
          Text("Cleanup")
        } footer: {
          Text(
            smartProblem.map { $0 + " Light cleanup is used until then." }
              ?? "Light drops um and uh. Smart also removes filler phrases and pause commas, and applies what you corrected.")
        }
        Section {
          Toggle("Keep history", isOn: $store.keepHistory)
        } footer: {
          Text("Stored only on this iPhone. Turning it off erases what is saved.")
        }
        Section("Privacy") {
          Text("The keyboard listens only between the microphone and the checkmark. Sound is never saved, and nothing you say or type leaves this iPhone.")
            .foregroundStyle(.secondary)
        }
      }
      .navigationTitle("Settings")
    }
  }
}
