import AppKit
import WordFlowCore

/// Runs a dictation from key press to inserted text.
final class Controller {
  private static let longestDictation = Duration.seconds(15 * 60)

  private let model: AppModel
  private let hotkeys: HotkeyMonitor
  private let cleaner: SmartCleaner
  private let showWindow: () -> Void

  private var engine: SpeechEngine?
  private var current: Dictation?
  /// Dictations finish in the order they were spoken, even when the next one starts early.
  private var delivery: Task<Void, Never>?
  private var message: Task<Void, Never>?

  private struct Dictation {
    let recording: Recording
    let started: Task<Void, any Error>
    let meter: Task<Void, Never>
    let draft: SmartCleaner.Draft
  }

  init(model: AppModel, cleaner: SmartCleaner, showWindow: @escaping () -> Void) {
    self.model = model
    self.cleaner = cleaner
    self.showWindow = showWindow
    hotkeys = HotkeyMonitor(trigger: model.store.trigger)
    hotkeys.onAction = { [weak self] in self?.handle($0) }
    model.finish = { [weak self] in
      self?.hotkeys.reset()
      self?.finish()
    }
    model.cancel = { [weak self] in
      self?.hotkeys.reset()
      self?.cancel()
    }
  }

  func run() {
    Task { await prepareEngine() }
    Task { await startHotkeys() }
    Task { [weak self, store = model.store] in
      for await trigger in Observations({ store.trigger }) { self?.hotkeys.trigger = trigger }
    }
  }

  private func prepareEngine() async {
    do {
      engine = try await SpeechEngine.prepare()
      model.engineProblem = nil
    } catch {
      model.engineProblem = "Speech recognition isn't ready: \(error.localizedDescription)"
    }
  }

  /// Waits for the user to grant Accessibility, then stops checking.
  private func startHotkeys() async {
    while !hotkeys.start() {
      try? await Task.sleep(for: .seconds(1))
      model.permissions.refresh()
    }
    model.permissions.refresh()
  }

  private func handle(_ action: TriggerGesture.Action) {
    switch action {
    case .start: start()
    case .becameHandsFree:
      guard current != nil else { return }
      model.phase = .listening(handsFree: true)
      model.hint = "Press \(model.store.trigger.shortLabel) to finish"
    case .finish: finish()
    case .cancel: cancel()
    }
  }

  private func start() {
    guard current == nil else { return }
    model.permissions.refresh()
    guard model.permissions.microphone else {
      hotkeys.reset()
      fail("WordFlow needs the microphone. Allow it in the window that just opened.")
      showWindow()
      return
    }
    guard let engine else {
      hotkeys.reset()
      fail(model.engineProblem ?? "Still getting the speech model ready. Try again in a moment.")
      if model.engineProblem != nil { Task { await prepareEngine() } }
      return
    }
    message?.cancel()
    model.hint = nil
    model.bands = [Float](repeating: 0, count: AppModel.bandCount)
    model.hearsSpeech = false
    model.phase = .listening(handsFree: false)
    if model.store.cleanup == .smart { cleaner.prewarm() }

    let recording = Recording(engine: engine)
    let draft = SmartCleaner.Draft()
    if model.store.cleanup == .smart {
      Task { for await heard in recording.progress { cleaner.cleanAhead(TextCleanup.light(heard), into: draft) } }
    }
    let started = Task { try await recording.startMicrophone() }
    current = Dictation(recording: recording, started: started, meter: Task { await follow(recording) }, draft: draft)
    Task {
      do {
        try await started.value
      } catch {
        guard current?.recording === recording else { return }
        hotkeys.reset()
        cancel()
        fail("The microphone didn't start: \(error.localizedDescription)")
      }
    }
  }

  /// Feeds the overlay while one recording runs.
  private func follow(_ recording: Recording) async {
    let clock = ContinuousClock()
    let start = clock.now
    var heardAnything = false
    let warning = "I can't hear anything. Check your microphone."
    for await reading in recording.meter {
      guard current?.recording === recording else { return }
      model.bands = reading.bands
      if model.hearsSpeech != reading.hearsSpeech { model.hearsSpeech = reading.hearsSpeech }
      if reading.hearsSpeech, !heardAnything {
        heardAnything = true
        if model.hint == warning { model.hint = nil }
      }
      let elapsed = clock.now - start
      if !heardAnything, elapsed > .seconds(3), model.hint != warning { model.hint = warning }
      if elapsed > Self.longestDictation {
        hotkeys.reset()
        finish()
        return
      }
      // Audio arrives in 0.1 s blocks of several readings: spread them out so the bars move smoothly.
      try? await Task.sleep(for: .milliseconds(28))
    }
  }

  private func finish() {
    guard let dictation = current else { return }
    endListening()
    model.phase = .working
    let earlier = delivery
    delivery = Task {
      do {
        try await dictation.started.value
        let heard = try await dictation.recording.finish()
        await earlier?.value
        await deliver(heard, draft: dictation.draft)
      } catch {
        await dictation.recording.cancel()
        await earlier?.value
        settle(failure: "That didn't work: \(error.localizedDescription)")
      }
    }
  }

  private func cancel() {
    guard let dictation = current else { return }
    endListening()
    dictation.draft.stop()
    model.phase = .idle
    Task {
      _ = try? await dictation.started.value
      await dictation.recording.cancel()
    }
  }

  private func endListening() {
    current?.meter.cancel()
    current = nil
    model.hint = nil
    model.hearsSpeech = false
  }

  private func deliver(_ heard: String, draft: SmartCleaner.Draft) async {
    let text = await Self.polish(
      heard, level: model.store.cleanup, words: model.store.words, cleaner: cleaner, draft: draft)
    guard !text.isEmpty else {
      settle(failure: "I didn't catch any words.")
      return
    }
    model.store.remember(text, raw: heard)
    let spaced = CursorContext.needsSpaceBeforeText() ? " " + text : text
    switch await TextInserter.insert(spaced) {
    case .pasted: settle(failure: nil)
    case .copiedOnly: settle(failure: "Copied. Press Command-V to paste it.")
    }
  }

  static func polish(
    _ heard: String, level: CleanupLevel, words: [WordEntry], cleaner: SmartCleaner, draft: SmartCleaner.Draft? = nil
  ) async -> String {
    var text = heard
    if level != .off { text = TextCleanup.light(text) }
    if level == .smart, !text.isEmpty {
      // Long dictations need longer: the model writes a little over 100 characters a second.
      let patience = Duration.seconds(min(max(6, text.count / 80), 25))
      text = await cleaner.clean(text, timeout: patience, draft: draft) ?? text
    }
    return TextCleanup.applyWords(text, words)
  }

  /// Ends the "working" state, unless the user is already talking again.
  private func settle(failure: String?) {
    guard current == nil else { return }
    if let failure { fail(failure) } else { model.phase = .idle }
  }

  private func fail(_ text: String) {
    message?.cancel()
    model.phase = .failed(text)
    message = Task {
      try? await Task.sleep(for: .seconds(3.5))
      if !Task.isCancelled, case .failed = model.phase { model.phase = .idle }
    }
  }
}

/// Looks at the text around the cursor so two dictations in a row don't run together.
enum CursorContext {
  /// False whenever the app doesn't say what is before the cursor.
  static func needsSpaceBeforeText() -> Bool {
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, 0.25)
    guard let focused = copy(system, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID()
    else { return false }
    let element = unsafeDowncast(focused, to: AXUIElement.self)
    AXUIElementSetMessagingTimeout(element, 0.25)
    guard let selection = copy(element, kAXSelectedTextRangeAttribute), CFGetTypeID(selection) == AXValueGetTypeID()
    else { return false }
    var range = CFRange()
    guard AXValueGetValue(unsafeDowncast(selection, to: AXValue.self), .cfRange, &range), range.location > 0
    else { return false }
    var before = CFRange(location: range.location - 1, length: 1)
    guard let query = AXValueCreate(.cfRange, &before) else { return false }
    var result: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(
        element, kAXStringForRangeParameterizedAttribute as CFString, query, &result) == .success,
      let character = (result as? String)?.first
    else { return false }
    return character.isLetter || character.isNumber || ".,!?;:)]}\"”’%".contains(character)
  }

  private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
  }
}
