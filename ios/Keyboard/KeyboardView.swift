import SwiftUI

struct KeyboardView: View {
  let model: KeyboardModel
  @Environment(\.colorScheme) private var colorScheme

  private var listening: Bool { model.isLive && model.status.phase == .listening }
  private var working: Bool { model.isLive && model.status.phase == .working }

  var body: some View {
    VStack(spacing: 10) {
      Text(caption)
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(2)
        .multilineTextAlignment(.center)
        .frame(height: 34)
      HStack(spacing: 14) {
        if listening {
          round("xmark", "Cancel dictation", action: model.cancel)
        }
        center
        if listening {
          round("checkmark", "Finish and insert", prominent: true, action: model.finish)
        }
      }
      .frame(height: 76)
      .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: listening)
      HStack(spacing: 6) {
        if model.showsGlobe { key(symbol: "globe", label: "Next keyboard", action: model.nextKeyboard).frame(width: 52) }
        key(text: "space") { model.type(" ") }
        key(symbol: "delete.left", label: "Delete", action: model.delete).frame(width: 52).buttonRepeatBehavior(.enabled)
        key(symbol: "return", label: "Return") { model.type("\n") }.frame(width: 76)
      }
      .frame(height: 46)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 8)
    .sensoryFeedback(.impact, trigger: listening)
  }

  private var caption: String {
    if !model.fullAccess { return "Turn on Allow Full Access for WordFlow in Settings, General, Keyboard, Keyboards." }
    if !model.isLive { return model.status.message ?? "Opens WordFlow for a moment. Then come back here to talk." }
    if model.unclaimed != nil { return "Your last dictation is ready." }
    return switch model.status.phase {
    case .listening: model.hearsSpeech ? "Listening" : "Say something"
    case .working: "Tidying up"
    default: model.status.message ?? "Tap to talk"
    }
  }

  @ViewBuilder private var center: some View {
    if !model.fullAccess {
      pill { Image(systemName: "lock.fill").font(.title3) }.opacity(0.5)
    } else if !model.isLive, let url = URL(string: "wordflow://session") {
      Link(destination: url) { pill { Label("Start WordFlow", systemImage: "play.fill").font(.headline) } }
        .buttonStyle(KeyStyle())
    } else if model.unclaimed != nil {
      Button(action: model.insertUnclaimed) { pill { Label("Insert It", systemImage: "text.insert").font(.headline) } }
        .buttonStyle(KeyStyle())
    } else if listening || working {
      pill(lit: model.hearsSpeech) { Bars(bands: model.bands, hearsSpeech: model.hearsSpeech, working: working) }
    } else {
      Button(action: model.start) { pill { Image(systemName: "mic.fill").font(.title2) } }
        .buttonStyle(KeyStyle())
        .accessibilityLabel("Dictate")
    }
  }

  private func pill(lit: Bool = false, @ViewBuilder _ content: () -> some View) -> some View {
    content()
      .foregroundStyle(.white)
      .frame(maxWidth: 260, minHeight: 68)
      .background(Color(red: 0.07, green: 0.24, blue: 0.21), in: .capsule)
      .overlay { Capsule().strokeBorder(lit ? Color.lit.opacity(0.7) : .white.opacity(0.12), lineWidth: 1.5) }
      .contentShape(.capsule)
  }

  private func round(_ symbol: String, _ label: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.title3.weight(.bold))
        .foregroundStyle(prominent ? .black : .primary)
        .frame(width: 58, height: 58)
        .background(prominent ? AnyShapeStyle(Color.lit) : AnyShapeStyle(.quaternary), in: .circle)
    }
    .buttonStyle(KeyStyle())
    .accessibilityLabel(label)
    .transition(.scale(scale: 0.9).combined(with: .opacity))
  }

  private func key(text: String? = nil, symbol: String = "", label: String = "", action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Group { if let text { Text(text) } else { Image(systemName: symbol).accessibilityLabel(label) } }
        .font(.body)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white.opacity(colorScheme == .dark ? 0.2 : 0.85), in: .rect(cornerRadius: 9))
        .contentShape(.rect)
    }
    .buttonStyle(KeyStyle())
  }
}

private struct KeyStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.96 : 1)
      .opacity(configuration.isPressed ? 0.8 : 1)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}
