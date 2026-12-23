import AVFoundation
import SwiftUI
import UIKit
import WordFlowCore

/// Setup, and a place to try the keyboard. Dictation itself happens in the keyboard, in any app.
struct HomeView: View {
  let store: Store
  @Environment(\.scenePhase) private var scenePhase
  @State private var microphone = AVAudioApplication.shared.recordPermission
  @State private var keyboard = Bridge.keyboardIsReady
  @State private var speech = Speech.checking
  @State private var sample = ""
  @FocusState private var typing: Bool

  private enum Speech: Equatable { case checking, ready, failed(String) }

  private var isSetUp: Bool { microphone == .granted && keyboard && speech == .ready }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          banner
          // Out of the way while typing, so the text box stays above the keyboard.
          if !isSetUp, !typing { setup }
          tryIt
        }
        .padding(20)
      }
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("WordFlow")
      .onChange(of: scenePhase, initial: true) { refresh() }
      .onChange(of: typing) { refresh() }
      .task { await prepareSpeech() }
      .task(id: typing) {
        // The keyboard reports in once it has appeared with Full Access.
        while typing, !keyboard, !Task.isCancelled {
          try? await Task.sleep(for: .seconds(1))
          refresh()
        }
      }
    }
  }

  private var banner: some View {
    VStack(alignment: .leading, spacing: 14) {
      Bars(bands: [0.2, 0.45, 0.8, 0.6, 1, 0.75, 0.9, 0.5, 0.65, 0.35, 0.55, 0.8, 0.45, 0.3, 0.15], hearsSpeech: true, height: 44)
        .accessibilityHidden(true)
      Text(isSetUp ? "Tap the microphone on the WordFlow keyboard and talk." : "A few steps, then you can talk in any app.")
        .font(.title3.weight(.semibold))
    }
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(24)
    .background(
      LinearGradient(colors: [.forest, Color(red: 0.05, green: 0.17, blue: 0.16)], startPoint: .top, endPoint: .bottom),
      in: .rect(cornerRadius: 28))
  }

  private var setup: some View {
    VStack(alignment: .leading, spacing: 18) {
      step("Microphone", "So the keyboard can hear you.", done: microphone == .granted) {
        Button(microphone == .denied ? "Settings" : "Allow") {
          if microphone == .denied { return openSettings() }
          Task {
            _ = await AVAudioApplication.requestRecordPermission()
            refresh()
          }
        }
      }
      step(
        "Keyboard", "In Settings: General, Keyboard, Keyboards, Add New Keyboard, WordFlow. Then tap WordFlow there and turn on Allow Full Access.",
        done: keyboard
      ) { Button("Settings", action: openSettings).accessibilityLabel("Open keyboard settings") }
      switch speech {
      case .checking: step("Speech model", "Getting it ready on this iPhone.", done: false) { ProgressView() }
      case .ready: step("Speech model", "Ready on this iPhone.", done: true) {}
      case .failed(let reason):
        step("Speech model", reason, done: false) { Button("Retry") { Task { await prepareSpeech() } } }
      }
    }
    .buttonStyle(.bordered)
    .padding(18)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
  }

  private func step(_ title: String, _ detail: String, done: Bool, @ViewBuilder action: () -> some View) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: done ? "checkmark.circle.fill" : "circle")
        .font(.title3)
        .foregroundStyle(done ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
        .accessibilityLabel(done ? "Done" : "To do")
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.headline)
        Text(detail).font(.subheadline).foregroundStyle(.secondary)
      }
      Spacer(minLength: 0)
      if !done { action() }
    }
  }

  private var tryIt: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Try it here").font(.headline)
      TextField("Tap, then switch to WordFlow with the globe key", text: $sample, axis: .vertical)
        .lineLimit(4...10)
        .focused($typing)
        .accessibilityIdentifier("sample")
        .padding(14)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
      if !sample.isEmpty { Button("Clear") { sample = "" }.font(.subheadline) }
    }
  }

  private func refresh() {
    microphone = AVAudioApplication.shared.recordPermission
    keyboard = Bridge.keyboardIsReady
  }

  private func prepareSpeech() async {
    speech = .checking
    #if targetEnvironment(simulator)
      // The simulator has no speech model, and its keyboard only pretends to listen.
      speech = .ready
      return
    #endif
    do {
      _ = try await SpeechEngine.prepare()
      speech = .ready
    } catch {
      speech = .failed(error.localizedDescription)
    }
  }

  private func openSettings() {
    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
  }
}
