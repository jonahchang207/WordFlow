import AppKit
import Observation
import SwiftUI

/// Owns the floating pill at the bottom centre of the screen; shows and hides itself by observing model.phase.
final class PillController {
  private let model: AppModel
  private let state = PillState()
  private let panel: PillPanel
  private var hideTask: Task<Void, Never>?
  private var hitTask: Task<Void, Never>?

  init(model: AppModel) {
    self.model = model
    panel = PillPanel(
      contentRect: NSRect(origin: .zero, size: PillMetrics.panel),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isFloatingPanel = true
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.animationBehavior = .none
    panel.ignoresMouseEvents = true
    let hosting = FirstMouseHostingView(rootView: PillView(model: model, state: state))
    hosting.sizingOptions = []
    panel.contentView = hosting
    observe()
  }

  private func observe() {
    let phase = withObservationTracking {
      model.phase
    } onChange: { [weak self] in
      // onChange fires before the new value lands, so read it on the next turn.
      Task { @MainActor in self?.observe() }
    }
    apply(phase)
  }

  private func apply(_ phase: AppModel.Phase) {
    hitTask?.cancel()
    panel.ignoresMouseEvents = true

    guard phase != .idle else {
      guard state.shown else { return }
      state.shown = false
      hideTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(PillMetrics.fadeOut + 0.02))
        guard !Task.isCancelled, let self else { return }
        panel.orderOut(nil)
        // Removing the content also removes the bar timeline, so idle costs nothing.
        state.content = nil
      }
      return
    }

    hideTask?.cancel()
    // Only move when appearing: a pill that jumps between screens mid-dictation is distracting.
    if !state.shown { place() }
    state.content = phase
    state.shown = true
    panel.orderFrontRegardless()
    if phase == .listening(handsFree: true) { trackButtons() }
    if case .failed(let message) = phase { PillView.announce(message) }
  }

  private func place() {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    guard let visible = screen?.visibleFrame else { return }
    panel.setFrameOrigin(
      NSPoint(
        x: (visible.midX - PillMetrics.panel.width / 2).rounded(),
        y: visible.minY + PillMetrics.bottomGap - PillMetrics.shadowRoom))
  }

  /// The panel ignores the mouse except while the pointer is over a button, so clicks on the rest of
  /// the pill reach the app underneath. Polls only while the buttons are on screen.
  private func trackButtons() {
    hitTask = Task { [weak self] in
      while !Task.isCancelled, let self {
        let frame = panel.frame
        let over = PillMetrics.buttonFrames.contains {
          $0.offsetBy(dx: frame.minX, dy: frame.minY).contains(NSEvent.mouseLocation)
        }
        if panel.ignoresMouseEvents == over { panel.ignoresMouseEvents = !over }
        try? await Task.sleep(for: .milliseconds(33))
      }
    }
  }
}

private final class PillPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// The panel is never key, so without this the first click on a button would be swallowed.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

enum PillMetrics {
  static let panel = CGSize(width: 380, height: 136)
  static let bottomGap: CGFloat = 24
  static let shadowRoom: CGFloat = 22
  static let button: CGFloat = 32
  static let inset: CGFloat = 4
  static let listeningWidth: CGFloat = 100
  static let handsFreeWidth: CGFloat = 160
  static let textWidth: CGFloat = 280
  static let fadeIn = 0.13
  static let fadeOut = 0.09

  /// Cancel and finish, in panel coordinates (origin bottom left). The button row stays at the bottom
  /// centre however wide a hint makes the capsule, so these never move.
  static var buttonFrames: [CGRect] {
    let left = (panel.width - handsFreeWidth) / 2 + inset
    let right = (panel.width + handsFreeWidth) / 2 - inset - button
    return [left, right].map { CGRect(x: $0, y: shadowRoom + inset, width: button, height: button) }
  }
}

@Observable
final class PillState {
  /// What is drawn. Kept through the fade out, then cleared.
  var content: AppModel.Phase?
  var shown = false
}

private let lit = Color(red: 0.95, green: 0.76, blue: 0.31)

struct PillView: View {
  let model: AppModel
  let state: PillState
  /// Draws the bars at a fixed instant, for snapshots.
  var still = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  static func announce(_ message: String) {
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
  }

  var body: some View {
    let shown = state.shown
    ZStack(alignment: .bottom) {
      Color.clear
      if let content = state.content {
        capsule(content)
          .padding(.bottom, PillMetrics.shadowRoom)
      }
    }
    .frame(width: PillMetrics.panel.width, height: PillMetrics.panel.height)
    .opacity(shown ? 1 : 0)
    .scaleEffect(
      shown || reduceMotion ? 1 : 0.92,
      anchor: UnitPoint(x: 0.5, y: 1 - PillMetrics.shadowRoom / PillMetrics.panel.height)
    )
    .animation(
      .timingCurve(0.23, 1, 0.32, 1, duration: shown ? PillMetrics.fadeIn : PillMetrics.fadeOut), value: shown
    )
    .environment(\.colorScheme, .dark)
    .onChange(of: model.hint) { _, hint in
      if let hint, state.shown { Self.announce(hint) }
    }
  }

  private func capsule(_ content: AppModel.Phase) -> some View {
    let listening = if case .listening = content { true } else { false }
    let glowing = listening && model.hearsSpeech
    let hint = listening ? model.hint : nil
    // Half the short row's height; a larger continuous corner distorts it.
    let short = hint == nil && (content == .working || content == .listening(handsFree: false))
    // Continuous corners at exactly half the height leave hairlines past the ends, so pills use circular.
    let shape = RoundedRectangle(cornerRadius: short ? 17 : 20, style: hint == nil ? .circular : .continuous)
    return Group {
      if case .failed(let message) = content {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.circle.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.yellow)
            .accessibilityHidden(true)
          messageText(message)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 40)
      } else {
        VStack(spacing: 0) {
          if let hint {
            messageText(hint)
              .foregroundStyle(.white.opacity(0.88))
              .padding(.horizontal, 14)
              .padding(.top, 9)
              .padding(.bottom, content == .listening(handsFree: true) ? 2 : 0)
              .transition(.opacity)
          }
          controls(content)
        }
      }
    }
    .foregroundStyle(.white)
    .clipShape(shape)
    .background {
      shape.fill(Color(white: 0.09).opacity(0.97))
        .overlay { shape.strokeBorder(glowing ? lit.opacity(0.55) : .white.opacity(0.16), lineWidth: 1) }
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .shadow(color: lit.opacity(glowing ? 0.3 : 0), radius: 9)
        .animation(.easeOut(duration: 0.14), value: glowing)
    }
    .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: content)
    .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: hint)
  }

  /// Hugs short text on one line; wraps longer text to two.
  private func messageText(_ text: String) -> some View {
    let label = Text(text)
      .font(.system(size: 12.5, weight: .medium))
      .multilineTextAlignment(.center)
    return ViewThatFits(in: .horizontal) {
      label.fixedSize()
      label.lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(width: PillMetrics.textWidth)
    }
    .frame(maxWidth: PillMetrics.textWidth)
    .fixedSize(horizontal: true, vertical: false)
  }

  private func controls(_ content: AppModel.Phase) -> some View {
    let handsFree = content == .listening(handsFree: true)
    return HStack(spacing: 0) {
      if handsFree {
        PillButton(symbol: "xmark", label: "Cancel dictation", prominent: false) { model.cancel() }
        Spacer(minLength: 0)
      }
      SpectrumBars(model: model, working: content == .working, still: still)
      if handsFree {
        Spacer(minLength: 0)
        PillButton(symbol: "checkmark", label: "Finish and insert", prominent: true) { model.finish() }
      }
    }
    .padding(.horizontal, PillMetrics.inset)
    .frame(
      width: handsFree ? PillMetrics.handsFreeWidth : PillMetrics.listeningWidth,
      height: handsFree ? PillMetrics.button + PillMetrics.inset * 2 : 34)
  }
}

private struct PillButton: View {
  let symbol: String
  let label: String
  let prominent: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12, weight: .bold))
        .foregroundStyle(prominent ? .black : .white)
        .frame(width: 28, height: 28)
        .background(prominent ? Color.white : .white.opacity(0.16), in: .circle)
        .frame(width: PillMetrics.button, height: PillMetrics.button)
        .contentShape(.rect)
    }
    .buttonStyle(PillPressStyle())
    .accessibilityLabel(label)
    .help(label)
  }
}

private struct PillPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.12), value: configuration.isPressed)
  }
}

/// Frame-to-frame smoothing for the spectrum. Not observed: the timeline already redraws.
private final class BarMotion {
  private var envelopes = [Double](repeating: 0, count: AppModel.bandCount)
  private var voice = 0.0
  private var thinking = 0.0
  private var last: TimeInterval?

  struct Frame {
    var heights: [CGFloat]
    /// 0 dim, 1 fully lit.
    var light: Double
    var thinking: Double
  }

  func frame(
    time: TimeInterval, bands: [Float], hearsSpeech: Bool, working: Bool, reduceMotion: Bool, settled: Bool
  ) -> Frame {
    let step = min(time - (last ?? time - 1 / 60), 0.1)
    last = time
    func approach(_ value: inout Double, _ target: Double, _ constant: Double) {
      value += settled ? target - value : (target - value) * (1 - exp(-step / constant))
    }
    let speaking = hearsSpeech && !working
    approach(&voice, speaking ? 1 : 0, speaking ? 0.04 : 0.09)
    approach(&thinking, working ? 1 : 0, 0.12)

    let heights = envelopes.indices.map { index in
      let target = speaking && index < bands.count ? max(0, min(Double(bands[index]), 1)) : 0
      // Rise quickly so speech registers, fall slowly so the bars don't flicker.
      approach(&envelopes[index], target, target > envelopes[index] ? 0.035 : 0.12)
      // A slow travelling swell reads as thinking. Held flat with Reduce Motion.
      let wave = reduceMotion ? 0.18 : 0.04 + 0.3 * pow(0.5 + 0.5 * sin(time * 5 - Double(index) * 0.42), 2)
      return 3 + 19 * CGFloat(pow(envelopes[index], 0.8) * (1 - thinking) + wave * thinking)
    }
    return Frame(heights: heights, light: voice, thinking: thinking)
  }
}

private struct SpectrumBars: View {
  let model: AppModel
  let working: Bool
  let still: Bool
  @State private var motion = BarMotion()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 60, paused: still)) { context in
      let time = still ? 1.0 : context.date.timeIntervalSinceReferenceDate
      let frame = motion.frame(
        time: time, bands: model.bands, hearsSpeech: model.hearsSpeech, working: working,
        reduceMotion: reduceMotion, settled: still)
      // Without movement, a slow fade is what says it is still busy.
      let pulse = reduceMotion ? 0.15 * sin(time * 3) : 0
      HStack(spacing: 2) {
        ForEach(frame.heights.indices, id: \.self) { index in
          Capsule().frame(width: 2.5, height: frame.heights[index])
        }
      }
      .frame(height: 22)
      .foregroundStyle(Color.white.mix(with: lit, by: frame.light))
      .opacity(0.38 + 0.62 * frame.light + (0.34 + pulse) * frame.thinking)
    }
    .accessibilityElement()
    .accessibilityLabel(working ? "Working" : model.hearsSpeech ? "Listening, hearing you" : "Listening")
  }
}
