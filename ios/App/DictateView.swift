import SwiftUI
import UIKit

struct DictateView: View {
  let session: Session
  @Environment(\.scenePhase) private var scenePhase
  @State private var keyboardReady = false
  @State private var copied = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 20) {
          if session.openedByKeyboard, session.phase != .off { returnHint }
          panel
          if let last = session.store.history.first { lastDictation(last.text) }
          if !keyboardReady { setup }
        }
        .padding(20)
      }
      .navigationTitle("WordFlow")
      .onChange(of: scenePhase, initial: true) { _, phase in
        if phase == .active { keyboardReady = Bridge.read(Bool.self, from: .keyboardReady) ?? false }
        if phase == .background { session.dismissReturnHint() }
      }
      .sensoryFeedback(.impact, trigger: session.phase)
    }
  }

  private var returnHint: some View {
    Label("Ready. Swipe right along the bottom edge to go back, then tap the microphone.", systemImage: "arrow.uturn.backward")
      .font(.callout.weight(.medium))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .background(Color.lit.opacity(0.22), in: .rect(cornerRadius: 18))
  }

  private var panel: some View {
    VStack(spacing: 22) {
      Bars(
        bands: session.bands, hearsSpeech: session.hearsSpeech, working: session.phase == .working || session.isStarting,
        height: 84)
      Text(title)
        .font(.title3.weight(.semibold))
        .multilineTextAlignment(.center)
      controls
    }
    .foregroundStyle(.white)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 32)
    .padding(.horizontal, 20)
    .background(
      LinearGradient(
        colors: [.forest, Color(red: 0.05, green: 0.17, blue: 0.16)], startPoint: .top, endPoint: .bottom),
      in: .rect(cornerRadius: 30))
  }

  private var title: String {
    if session.isStarting { return "Getting ready…" }
    if let message = session.message { return message }
    return switch session.phase {
    case .off: "Start a session, then dictate here or from the keyboard in any app."
    case .ready: "Ready when you are"
    case .listening: session.hearsSpeech ? "Listening" : "Say something"
    case .working: "Tidying up"
    }
  }

  @ViewBuilder private var controls: some View {
    switch session.phase {
    case .off:
      main("Start Session", "play.fill") { Task { await session.begin() } }
        .disabled(session.isStarting)
    case .ready:
      main("Dictate", "mic.fill") { session.start() }
      Button("End Session") { session.end() }
        .foregroundStyle(.white.opacity(0.75))
        .frame(minHeight: 44)
    case .listening:
      main("Finish", "checkmark") { Task { await session.finish() } }
      Button("Cancel") { session.cancel() }
        .foregroundStyle(.white.opacity(0.75))
        .frame(minHeight: 44)
    case .working:
      ProgressView().tint(.white).frame(minHeight: 52)
    }
  }

  private func main(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: symbol)
        .font(.headline)
        .foregroundStyle(.black)
        .frame(maxWidth: 260, minHeight: 52)
        .background(Color.lit, in: .capsule)
    }
    .buttonStyle(PressStyle())
  }

  private func lastDictation(_ text: String) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Last dictation").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        Spacer()
        Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
          UIPasteboard.general.string = text
          copied = true
        }
        .font(.subheadline)
        .contentTransition(.symbolEffect(.replace))
      }
      Text(text).textSelection(.enabled)
    }
    .padding(16)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
    .task(id: copied) {
      try? await Task.sleep(for: .seconds(1.5))
      if !Task.isCancelled { copied = false }
    }
    .onChange(of: text) { copied = false }
  }

  private var setup: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Turn on the keyboard").font(.headline)
      Text("1. Open Settings and tap Keyboards.\n2. Turn on WordFlow.\n3. Turn on Allow Full Access, so the keyboard can receive your text from this app.\n4. In any app, hold the globe key and pick WordFlow.")
        .foregroundStyle(.secondary)
      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      }
      .buttonStyle(.bordered)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(16)
    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
  }
}

struct PressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.14), value: configuration.isPressed)
  }
}
