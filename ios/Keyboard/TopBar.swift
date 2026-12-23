import Observation
import SwiftUI

@Observable
final class BarModel {
  var suggestions: [String] = []
  var hasFullAccess = false
  @ObservationIgnored var accept: (String) -> Void = { _ in }
}

/// The strip above the keys: suggestions and the microphone, or the dictation in progress.
struct TopBar: View {
  let bar: BarModel
  let dictation: Dictation
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Group {
      switch dictation.phase {
      case .idle: idle
      case .starting, .listening, .working: busy
      }
    }
    .frame(height: 48)
    .padding(.horizontal, 6)
    .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.18), value: dictation.phase)
    .sensoryFeedback(.impact(weight: .light), trigger: dictation.phase == .listening)
  }

  private var idle: some View {
    HStack(spacing: 6) {
      Group {
        if let message = dictation.message {
          Text(message)
            .font(.footnote.weight(.medium))
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)
        } else if dictation.unclaimed != nil {
          HStack(spacing: 4) {
            Button(action: dictation.insertUnclaimed) {
              Label("Insert last dictation", systemImage: "text.insert")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
            }
            small("xmark", "Dismiss", action: dictation.dismissUnclaimed)
          }
        } else {
          suggestions
        }
      }
      .frame(maxWidth: .infinity)
      Button(action: talk) {
        Image(systemName: "mic.fill")
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(.white)
          .frame(width: 52, height: 36)
          .background(Color.forest, in: .capsule)
          .frame(width: 56, height: 46)
          .contentShape(.rect)
      }
      .buttonStyle(BarPress())
      .accessibilityLabel("Dictate with WordFlow")
    }
  }

  private var suggestions: some View {
    HStack(spacing: 0) {
      ForEach(Array(bar.suggestions.enumerated()), id: \.offset) { index, word in
        if index > 0 { Divider().frame(height: 20) }
        Button { bar.accept(word) } label: {
          Text(word)
            .font(.system(size: 16))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(BarPress())
      }
    }
    .foregroundStyle(.primary)
  }

  private var busy: some View {
    let listening = dictation.phase == .listening
    return HStack(spacing: 10) {
      small("xmark", "Cancel dictation", action: dictation.cancel)
      HStack(spacing: 12) {
        Bars(bands: dictation.bands, hearsSpeech: dictation.hearsSpeech, working: !listening, height: 26)
        if !listening {
          Text(dictation.phase == .starting ? "Starting" : "Tidying up").font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8))
        }
      }
      .frame(maxWidth: .infinity, minHeight: 38)
      .background(Color(red: 0.07, green: 0.24, blue: 0.21), in: .capsule)
      .overlay { Capsule().strokeBorder(dictation.hearsSpeech ? Color.lit.opacity(0.7) : .clear, lineWidth: 1.5) }
      small("checkmark", "Finish and insert", prominent: true, action: dictation.finish)
        .opacity(listening ? 1 : 0.35)
        .disabled(!listening)
    }
  }

  private func talk() {
    guard bar.hasFullAccess else {
      return dictation.say("Turn on Allow Full Access: Settings, General, Keyboard, Keyboards, WordFlow.")
    }
    dictation.start()
  }

  private func small(_ symbol: String, _ label: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 15, weight: .bold))
        .foregroundStyle(prominent ? .black : .primary)
        .frame(width: 38, height: 38)
        .background(prominent ? Color.lit : colorScheme == .dark ? .white.opacity(0.2) : .black.opacity(0.1), in: .circle)
        .frame(width: 44, height: 46)
        .contentShape(.rect)
    }
    .buttonStyle(BarPress())
    .accessibilityLabel(label)
  }
}

private struct BarPress: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.6 : 1)
      .scaleEffect(configuration.isPressed ? 0.96 : 1)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}
