import SwiftUI

extension Color {
  static let lit = Color(red: 0.95, green: 0.76, blue: 0.31)
  static let forest = Color(red: 0.12, green: 0.36, blue: 0.31)
}

/// The voice, as in the logo and on the Mac.
struct Bars: View {
  var bands: [Float]
  var hearsSpeech: Bool
  var working = false
  var height: CGFloat = 34
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: !working || reduceMotion)) { context in
      let time = context.date.timeIntervalSinceReferenceDate
      HStack(spacing: 3) {
        ForEach(bands.indices, id: \.self) { index in
          let wave = reduceMotion ? 0.2 : 0.06 + 0.34 * pow(0.5 + 0.5 * sin(time * 5 - Double(index) * 0.42), 2)
          let level = working ? wave : hearsSpeech ? pow(Double(bands[index]), 0.8) : 0
          Capsule().frame(width: 4, height: 5 + (height - 5) * level)
        }
      }
      .frame(height: height)
      .foregroundStyle(hearsSpeech && !working ? Color.lit : .white.opacity(0.6))
    }
    .animation(.easeOut(duration: 0.1), value: bands)
    .accessibilityElement()
    .accessibilityLabel(working ? "Working" : hearsSpeech ? "Listening, hearing you" : "Listening")
  }
}
