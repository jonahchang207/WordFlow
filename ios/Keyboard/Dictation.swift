import AVFoundation
import Observation
import OSLog
import WordFlowCore

/// One dictation at a time, from the microphone button to text in the field, all inside the keyboard.
@Observable
final class Dictation {
  enum Phase { case idle, starting, listening, working }

  static let bandCount = 15
  private static let longest = Duration.seconds(5 * 60)

  private(set) var phase = Phase.idle
  private(set) var bands = [Float](repeating: 0, count: bandCount)
  private(set) var hearsSpeech = false
  private(set) var message: String?
  /// Finished after its text field had gone, so the user decides where it goes.
  private(set) var unclaimed: String?

  /// Identifies the text field in use, or nil when there is none.
  @ObservationIgnored var field: () -> UUID? = { nil }
  @ObservationIgnored var insert: (String) -> Void = { _ in }
  @ObservationIgnored let mic = MicCapture()

  @ObservationIgnored private var engine: SpeechEngine?
  @ObservationIgnored private let cleaner = SmartCleaner()
  @ObservationIgnored private var current: Current?
  @ObservationIgnored private var clearing: Task<Void, Never>?
  @ObservationIgnored private let log = Logger(subsystem: "WordFlow", category: "keyboard")

  #if targetEnvironment(simulator)
    /// Seconds of sound. The simulator has no speech model, so its dictations say how much was heard instead.
    @ObservationIgnored private var simulated = 0.0

    private func finishSimulated() {
      phase = .working
      Task {
        try? await Task.sleep(for: .milliseconds(200))
        mic.stop()
        if let field = current?.field, field == self.field() { insert("Heard \(Int(simulated.rounded())) seconds.") }
        current = nil
        phase = .idle
      }
    }
  #endif

  private final class Current {
    let field: UUID?
    let settings = Bridge.settings
    let draft = SmartCleaner.Draft()
    var recording: Recording?
    var analysis: Task<Void, any Error>?
    init(field: UUID?) { self.field = field }
  }

  init() {
    mic.onStarted = { [weak self] in self?.started() }
    mic.onAudio = { [weak self] buffer in
      #if targetEnvironment(simulator)
        self?.simulated += Double(buffer.frameLength) / buffer.format.sampleRate
      #endif
      self?.current?.recording?.push(buffer)
    }
    mic.onEnded = { [weak self] in self?.micEnded($0) }
  }

  /// Finds the speech model ahead of the first tap.
  func warmUp() {
    guard engine == nil else { return }
    Task { engine = try? await SpeechEngine.prepare() }
  }

  // MARK: Steps

  func start() {
    guard phase == .idle else { return }
    say(nil)
    phase = .starting
    let dictation = Current(field: field())
    current = dictation
    #if targetEnvironment(simulator)
      simulated = 0
      mic.start()
      return
    #endif
    Task {
      do {
        if engine == nil { engine = try await SpeechEngine.prepare() }
        guard let engine, current === dictation else { return }
        let recording = Recording(engine: engine)
        dictation.recording = recording
        dictation.analysis = Task { try await recording.startAnalysis() }
        if dictation.settings.cleanup == .smart {
          cleaner.prewarm()
          Task { for await heard in recording.progress { cleaner.cleanAhead(TextCleanup.light(heard), into: dictation.draft) } }
        }
        mic.start()
        try await Task.sleep(for: .seconds(6))
        if current === dictation, phase == .starting { abandon("The microphone didn't start. Tap to try again.") }
      } catch {
        if current === dictation { abandon("Speech recognition isn't ready. Open WordFlow once, then try again.") }
      }
    }
  }

  private func started() {
    guard phase == .starting, let current else { return }
    phase = .listening
    #if targetEnvironment(simulator)
      bands = [0.25, 0.4, 0.7, 0.5, 0.85, 1, 0.75, 0.9, 0.6, 0.8, 0.5, 0.65, 0.4, 0.3, 0.2]
      hearsSpeech = true
    #endif
    guard let recording = current.recording else { return }
    Task {
      let began = ContinuousClock.now
      for await reading in recording.meter {
        guard self.current === current, phase == .listening else { return }
        bands = Array(reading.bands.prefix(Self.bandCount))
        hearsSpeech = reading.hearsSpeech
        if ContinuousClock.now - began > Self.longest { return finish() }
      }
    }
  }

  func finish() {
    #if targetEnvironment(simulator)
      if phase == .listening { return finishSimulated() }
    #endif
    guard phase == .listening, let current, let recording = current.recording else { return }
    phase = .working
    let done = keepAlive()
    Task {
      defer { done() }
      // The last syllable is still on its way.
      try? await Task.sleep(for: .milliseconds(200))
      mic.stop()
      quiet()
      do {
        try await current.analysis?.value
        let heard = try await recording.finish()
        let text = await cleaner.polish(
          heard, level: current.settings.cleanup, words: current.settings.words, draft: current.draft)
        guard !text.isEmpty else { return settle(current, "I didn't catch any words.") }
        if current.settings.keepHistory { Bridge.leave(HistoryItem(text: text, raw: heard)) }
        // Cancelled while working: it stays in history, but is not typed.
        guard self.current === current else { return }
        if let field = current.field, field == self.field() { insert(text) } else { unclaimed = text }
        settle(current, nil)
      } catch {
        log.error("dictation failed: \(String(describing: error), privacy: .public)")
        await recording.cancel()
        settle(current, "That didn't work. Tap to try again.")
      }
    }
  }

  func cancel() {
    guard phase != .idle else { return }
    abandon(nil)
  }

  /// The keyboard is going away. What was said is kept, for the next time it appears.
  func leave() {
    if phase == .listening { finish() } else if phase == .starting { cancel() }
  }

  func insertUnclaimed() {
    guard let text = unclaimed else { return }
    unclaimed = nil
    insert(text)
  }

  func dismissUnclaimed() { unclaimed = nil }

  func say(_ text: String?) {
    clearing?.cancel()
    message = text
    guard text != nil else { return }
    clearing = Task {
      try? await Task.sleep(for: .seconds(5))
      if !Task.isCancelled { message = nil }
    }
  }

  // MARK: Endings

  private func micEnded(_ ending: MicCapture.Ending) {
    switch ending {
    case .notAllowed: abandon("Open WordFlow once and allow the microphone.")
    case .failed(let reason):
      log.error("microphone failed: \(reason, privacy: .public)")
      abandon("The microphone isn't available here. Tap to try again.")
    case .interrupted:
      // A call, or headphones changing: use what was said so far.
      if phase == .listening { finish() } else if phase == .starting { abandon("Something else is using the microphone.") }
    }
  }

  private func settle(_ dictation: Current, _ text: String?) {
    guard current === dictation else { return }
    current = nil
    phase = .idle
    say(text)
  }

  private func abandon(_ text: String?) {
    let working = phase == .working
    let dictation = current
    current = nil
    phase = .idle
    quiet()
    mic.stop()
    say(text)
    // While working, finish() still owns the recording and completes it for the history.
    guard !working, let dictation else { return }
    dictation.draft.stop()
    Task {
      _ = try? await dictation.analysis?.value
      await dictation.recording?.cancel()
    }
  }

  private func quiet() {
    bands = [Float](repeating: 0, count: Self.bandCount)
    hearsSpeech = false
  }

  /// Asks iOS for the seconds needed to finish if the keyboard is closed meanwhile.
  private func keepAlive() -> @Sendable () -> Void {
    let finished = DispatchSemaphore(value: 0)
    ProcessInfo.processInfo.performExpiringActivity(withReason: "Finishing a dictation") { @Sendable expired in
      if !expired { _ = finished.wait(timeout: .now() + 20) }
    }
    return { finished.signal() }
  }
}
