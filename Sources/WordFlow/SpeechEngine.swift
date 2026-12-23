import AVFoundation
import Speech
import WordFlowCore

/// Apple's on-device speech model, checked once at launch.
nonisolated struct SpeechEngine: Sendable {
  enum Problem: LocalizedError {
    case unsupported
    case noMicrophone

    var errorDescription: String? {
      switch self {
      case .unsupported: "This Mac's speech model doesn't support your language."
      case .noMicrophone: "No microphone found."
      }
    }
  }

  let locale: Locale
  let format: AVAudioFormat

  /// Finds the model for the user's language. macOS downloads it from Apple if it isn't on this Mac yet.
  static func prepare() async throws -> SpeechEngine {
    guard SpeechTranscriber.isAvailable else { throw Problem.unsupported }
    var match = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
    if match == nil { match = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) }
    guard let locale = match else { throw Problem.unsupported }
    let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
      try await request.downloadAndInstall()
    }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
      throw Problem.unsupported
    }
    return SpeechEngine(locale: locale, format: format)
  }
}

/// One dictation, transcribed while the user talks so the text is ready moments after they stop.
/// Audio is only ever held in memory.
actor Recording {
  /// The last syllable is still in the audio buffers when the key comes up.
  private static let tail = Duration.milliseconds(180)
  private static let patience = Duration.seconds(20)

  nonisolated let meter: AsyncStream<Spectrum.Reading>
  /// The whole transcript so far, each time more of it is settled.
  nonisolated let progress: AsyncStream<String>

  private let progressed: AsyncStream<String>.Continuation
  private let analyzer: SpeechAnalyzer
  private let transcriber: SpeechTranscriber
  private let inputs: AsyncStream<AnalyzerInput>
  private let feed: AudioFeed
  private var audio: AVAudioEngine?
  private var transcript: Task<String, any Error>?

  init(engine: SpeechEngine) {
    transcriber = SpeechTranscriber(locale: engine.locale, preset: .transcription)
    analyzer = SpeechAnalyzer(
      modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
    let (inputs, inputContinuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
    let (meter, meterContinuation) = AsyncStream.makeStream(
      of: Spectrum.Reading.self, bufferingPolicy: .bufferingNewest(4))
    self.inputs = inputs
    self.meter = meter
    (progress, progressed) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
    feed = AudioFeed(format: engine.format, inputs: inputContinuation, meter: meterContinuation)
  }

  /// Opens the microphone first and the model second: what is said meanwhile waits in the stream.
  func startMicrophone() async throws {
    let audio = AVAudioEngine()
    let input = audio.inputNode
    guard input.outputFormat(forBus: 0).sampleRate > 0, input.outputFormat(forBus: 0).channelCount > 0 else {
      throw SpeechEngine.Problem.noMicrophone
    }
    // Called on Core Audio's own thread.
    try input.installAudioTap(onBus: 0, bufferSize: 1024, format: nil) { [feed] buffer, _ in
      feed.push(AVAudioPCMBuffer(copying: buffer))
    }
    audio.prepare()
    do {
      try audio.start()
    } catch {
      input.removeTap(onBus: 0)
      throw error
    }
    self.audio = audio
    try await startAnalysis()
  }

  func startAnalysis() async throws {
    transcript = Task { [transcriber, progressed] in
      defer { progressed.finish() }
      var text = ""
      for try await result in transcriber.results where result.isFinal {
        text += String(result.text.characters)
        progressed.yield(text)
      }
      return text
    }
    try await analyzer.start(inputSequence: inputs)
  }

  /// For tests: audio from a file through the same path as the microphone.
  nonisolated func push(_ buffer: AVAudioPCMBuffer) { feed.push(buffer) }

  func finish() async throws -> String {
    if audio != nil { try? await Task.sleep(for: Self.tail) }
    stopAudio()
    guard try feed.finish() else {
      // With no audio at all, finalizing would wait forever.
      await analyzer.cancelAndFinishNow()
      return ""
    }
    // Later dictations wait for this one, so it must end even if the model stalls.
    let watchdog = Task { [analyzer] in
      try await Task.sleep(for: Self.patience)
      await analyzer.cancelAndFinishNow()
    }
    defer { watchdog.cancel() }
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    return try await transcript?.value.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  func cancel() async {
    stopAudio()
    _ = try? feed.finish()
    await analyzer.cancelAndFinishNow()
    transcript?.cancel()
  }

  private func stopAudio() {
    audio?.inputNode.removeTap(onBus: 0)
    audio?.stop()
    audio = nil
  }
}

/// Converts microphone buffers for the model and measures them for the overlay.
/// @unchecked: Core Audio's thread and the recording both use it, and every access holds the lock.
nonisolated final class AudioFeed: @unchecked Sendable {
  private let lock = NSLock()
  private let converter: AnalyzerInputConverter
  private let spectrum = Spectrum()
  private let inputs: AsyncStream<AnalyzerInput>.Continuation
  private let meter: AsyncStream<Spectrum.Reading>.Continuation
  private var failure: (any Error)?
  private var finished = false
  private var sentAudio = false

  init(
    format: AVAudioFormat, inputs: AsyncStream<AnalyzerInput>.Continuation,
    meter: AsyncStream<Spectrum.Reading>.Continuation
  ) {
    converter = AnalyzerInputConverter(analyzerFormat: format)
    self.inputs = inputs
    self.meter = meter
  }

  func push(_ buffer: AVAudioPCMBuffer) {
    lock.withLock {
      guard !finished else { return }
      do {
        for input in try converter.convert(buffer, at: nil) { send(input) }
      } catch {
        failure = error
      }
      for reading in spectrum.read(buffer) { meter.yield(reading) }
    }
  }

  /// Sends what the converter still holds. Throws if any audio could not be converted.
  /// Returns whether the model got any audio.
  func finish() throws -> Bool {
    try lock.withLock {
      guard !finished else { return sentAudio }
      finished = true
      defer {
        inputs.finish()
        meter.finish()
      }
      if let failure { throw failure }
      for input in try converter.flush() { send(input) }
      return sentAudio
    }
  }

  private func send(_ input: AnalyzerInput) {
    sentAudio = true
    inputs.yield(input)
  }
}
