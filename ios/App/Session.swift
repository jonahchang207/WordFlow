import AVFoundation
import Observation
import UIKit
import WordFlowCore

/// A listening session. The microphone stays open while it runs, because iOS lets an app keep recording in
/// the background but not start. Sound outside a dictation is thrown away as it arrives.
@Observable
final class Session {
  static let quietLimit: TimeInterval = 5 * 60
  private static let longestDictation = Duration.seconds(5 * 60)

  let store = Store()
  private(set) var phase = Bridge.Status.Phase.off
  private(set) var message: String?
  private(set) var bands = [Float](repeating: 0, count: Bridge.Levels.count)
  private(set) var hearsSpeech = false
  /// The keyboard opened the app, so the user wants to go straight back.
  private(set) var openedByKeyboard = false
  private(set) var isStarting = false
  let cleaner = SmartCleaner()

  @ObservationIgnored private var engine: SpeechEngine?
  @ObservationIgnored private var audio: AVAudioEngine?
  @ObservationIgnored private let router = Router()
  @ObservationIgnored private let levels = Bridge.Levels()
  @ObservationIgnored private var current: (recording: Recording, started: Task<Void, any Error>, draft: SmartCleaner.Draft)?
  @ObservationIgnored private var result: Bridge.Result?
  @ObservationIgnored private var lastUsed = Date.now
  @ObservationIgnored private var heartbeat: Task<Void, Never>?
  @ObservationIgnored private var lastRequest: UUID?

  init() {
    // Whatever is there is from an earlier run of the app.
    lastRequest = Bridge.read(Bridge.Request.self, from: .request)?.id
    publish()
    Bridge.listen(to: .request) { [weak self] in self?.handleRequest() }
    let center = NotificationCenter.default
    center.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.interrupted() }
    }
    center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.reopenMicrophone() }
    }
  }

  // MARK: Session

  func begin(fromKeyboard: Bool = false) async {
    openedByKeyboard = fromKeyboard
    guard phase == .off, !isStarting else { return }
    isStarting = true
    message = nil
    defer { isStarting = false }
    guard await AVAudioApplication.requestRecordPermission() else {
      return end("WordFlow needs the microphone. Turn it on in Settings.")
    }
    do {
      if engine == nil { engine = try await SpeechEngine.prepare() }
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker])
      try session.setActive(true)
      try openMicrophone()
    } catch {
      return end("The session didn't start: \(error.localizedDescription)")
    }
    phase = .ready
    lastUsed = .now
    publish()
    heartbeat = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        guard let self, !Task.isCancelled else { return }
        if phase == .ready, -lastUsed.timeIntervalSinceNow > Self.quietLimit { return end(nil) }
        publish()
      }
    }
  }

  func end(_ reason: String? = nil) {
    cancel()
    heartbeat?.cancel()
    audio?.inputNode.removeTap(onBus: 0)
    audio?.stop()
    audio = nil
    // First, or going inactive below would look like an interruption.
    phase = .off
    message = reason
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    openedByKeyboard = false
    publish()
  }

  func dismissReturnHint() { openedByKeyboard = false }

  private func openMicrophone() throws {
    let audio = AVAudioEngine()
    let input = audio.inputNode
    guard input.outputFormat(forBus: 0).sampleRate > 0 else { throw SpeechEngine.Problem.noMicrophone }
    try input.installAudioTap(onBus: 0, bufferSize: 1024, format: nil) { [router] buffer, _ in
      router.push(AVAudioPCMBuffer(copying: buffer))
    }
    audio.prepare()
    try audio.start()
    self.audio = audio
  }

  /// Headphones came or went. The dictation in progress carries on with the new microphone.
  private func reopenMicrophone() {
    guard phase != .off, audio?.isRunning != true else { return }
    audio?.inputNode.removeTap(onBus: 0)
    do { try openMicrophone() } catch { interrupted() }
  }

  /// A phone call, or no microphone left: keep what was said, then stop.
  private func interrupted() {
    guard phase != .off else { return }
    let reason = "Something else needed the microphone. Start again when you're ready."
    guard phase == .listening else { return end(reason) }
    Task {
      await finish()
      end(reason)
    }
  }

  // MARK: Dictation

  func start() {
    guard phase == .ready, let engine else { return }
    message = nil
    result = nil
    lastUsed = .now
    let recording = Recording(engine: engine)
    let draft = SmartCleaner.Draft()
    router.recording = recording
    current = (recording, Task { try await recording.startAnalysis() }, draft)
    phase = .listening
    if store.cleanup == .smart {
      cleaner.prewarm()
      Task { for await heard in recording.progress { cleaner.cleanAhead(TextCleanup.light(heard), into: draft) } }
    }
    Task { await follow(recording) }
    publish()
  }

  /// Returns once the text is saved and handed to the keyboard.
  func finish(request: UUID = UUID()) async {
    guard phase == .listening, let (recording, started, draft) = current else { return }
    phase = .working
    publish()
    // The last syllable is still on its way.
    try? await Task.sleep(for: .milliseconds(180))
    router.recording = nil
    current = nil
    quiet()
    do {
      try await started.value
      let heard = try await recording.finish()
      let text = await cleaner.polish(heard, level: store.cleanup, words: store.words, draft: draft)
      if text.isEmpty {
        message = "I didn't catch any words."
      } else {
        store.remember(text, raw: heard)
        result = Bridge.Result(id: request, text: text)
      }
    } catch {
      await recording.cancel()
      message = "That didn't work: \(error.localizedDescription)"
    }
    lastUsed = .now
    if phase == .working { phase = .ready }
    publish()
  }

  func cancel() {
    guard phase == .listening, let (recording, started, draft) = current else { return }
    router.recording = nil
    current = nil
    draft.stop()
    quiet()
    phase = .ready
    publish()
    Task {
      _ = try? await started.value
      await recording.cancel()
    }
  }

  private func follow(_ recording: Recording) async {
    let began = ContinuousClock.now
    for await reading in recording.meter {
      guard current?.recording === recording, phase == .listening else { return }
      bands = Array(reading.bands.prefix(Bridge.Levels.count))
      hearsSpeech = reading.hearsSpeech
      levels.send(bands, hearsSpeech: hearsSpeech)
      if ContinuousClock.now - began > Self.longestDictation { return await finish() }
      try? await Task.sleep(for: .milliseconds(28))
    }
  }

  private func quiet() {
    bands = [Float](repeating: 0, count: Bridge.Levels.count)
    hearsSpeech = false
    levels.send(bands, hearsSpeech: false)
  }

  // MARK: Keyboard

  private func handleRequest() {
    guard let request = Bridge.read(Bridge.Request.self, from: .request), request.id != lastRequest else { return }
    lastRequest = request.id
    // One left over from before the app was running is not meant for now.
    guard request.date.timeIntervalSinceNow > -5 else { return }
    switch request.action {
    case .start: start()
    case .finish: Task { await finish(request: request.id) }
    case .cancel: cancel()
    case .received:
      result = nil
      publish()
    }
  }

  private func publish() {
    Bridge.write(Bridge.Status(phase: phase, message: message, result: result), to: .status)
  }
}

/// Hands microphone buffers to the dictation in progress, if any.
/// @unchecked: Core Audio's thread and the main thread both use it, and every access holds the lock.
nonisolated private final class Router: @unchecked Sendable {
  private let lock = NSLock()
  private var target: Recording?
  var recording: Recording? {
    get { lock.withLock { target } }
    set { lock.withLock { target = newValue } }
  }
  func push(_ buffer: AVAudioPCMBuffer) { recording?.push(buffer) }
}
