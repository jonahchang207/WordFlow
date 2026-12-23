import AVFoundation
import AppKit
import WordFlowCore

final class AppDelegate: NSObject, NSApplicationDelegate {
  private let model = AppModel(store: Store())
  private let cleaner = SmartCleaner()
  private var pill: PillController?
  private var menu: StatusMenu?
  private var window: MainWindow?
  private var controller: Controller?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let window = MainWindow(model: model, smartUnavailableReason: { [cleaner] in cleaner.unavailableReason })
    self.window = window
    pill = PillController(model: model)
    menu = StatusMenu(model: model, openWindow: { window.show() })
    let controller = Controller(model: model, cleaner: cleaner, showWindow: { window.show() })
    self.controller = controller
    controller.run()
    if !model.permissions.allGranted { window.show() }
  }

  /// Opening the app again (Finder, Spotlight) brings up its window.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    window?.show()
    return false
  }
}

/// `--transcribe <audio file> [off|light|smart] [live]` runs a file through the whole pipeline and prints each stage.
/// With `live` the audio arrives at speaking speed, so the times are what the user would wait.
func transcribe(_ path: String, level: CleanupLevel, live: Bool) async throws {
  let clock = ContinuousClock()
  let engine = try await SpeechEngine.prepare()
  let cleaner = SmartCleaner()
  if level == .smart { cleaner.prewarm() }
  let recording = Recording(engine: engine)
  let draft = SmartCleaner.Draft()
  if level == .smart {
    Task { for await heard in recording.progress { cleaner.cleanAhead(TextCleanup.light(heard), into: draft) } }
  }
  try await recording.startAnalysis()
  let file = try AVAudioFile(forReading: URL(filePath: path))
  while file.framePosition < file.length {
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else { break }
    try file.read(into: buffer)
    recording.push(buffer)
    if live { try await Task.sleep(for: .seconds(Double(buffer.frameLength) / file.processingFormat.sampleRate)) }
  }
  let spoken = clock.now
  let heard = try await recording.finish()
  let recognized = clock.now
  let text = await Controller.polish(heard, level: level, words: Store().words, cleaner: cleaner, draft: draft)
  var lit = 0, total = 0
  for await reading in recording.meter { total += 1; lit += reading.hearsSpeech ? 1 : 0 }
  print("heard (\(recognized - spoken)): \(heard)")
  print("text  (\(clock.now - recognized)): \(text)")
  print("speech lit in \(lit) of the last \(total) readings")
}

/// `--clean <text file>` runs each line through Smart cleanup as if it had just been heard.
func clean(_ path: String) async throws {
  let cleaner = SmartCleaner()
  for line in try String(contentsOf: URL(filePath: path), encoding: .utf8).split(separator: "\n") {
    let start = ContinuousClock.now
    cleaner.prewarm()
    let text = await Controller.polish(String(line), level: .smart, words: Store().words, cleaner: cleaner)
    print("heard: \(line)\ntext (\(ContinuousClock.now - start)): \(text)\n")
  }
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--snapshot"), arguments.indices.contains(index + 1) {
  Snapshot.run(directory: URL(filePath: arguments[index + 1], directoryHint: .isDirectory))
} else if let index = arguments.firstIndex(of: "--transcribe"), arguments.indices.contains(index + 1) {
  let level = arguments.indices.contains(index + 2) ? CleanupLevel(rawValue: arguments[index + 2]) : nil
  do {
    try await transcribe(arguments[index + 1], level: level ?? .smart, live: arguments.last == "live")
  } catch {
    print("failed: \(error.localizedDescription)")
    exit(1)
  }
} else if let index = arguments.firstIndex(of: "--clean"), arguments.indices.contains(index + 1) {
  do {
    try await clean(arguments[index + 1])
  } catch {
    print("failed: \(error.localizedDescription)")
    exit(1)
  }
} else {
  let app = NSApplication.shared
  let delegate = AppDelegate()
  app.delegate = delegate
  app.setActivationPolicy(.accessory)
  app.run()
}
