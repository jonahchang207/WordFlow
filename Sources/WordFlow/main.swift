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

/// `--transcribe <audio file> [off|light|smart]` runs a file through the whole pipeline and prints each stage.
func transcribe(_ path: String, level: CleanupLevel) async throws {
  let clock = ContinuousClock()
  let engine = try await SpeechEngine.prepare()
  let cleaner = SmartCleaner()
  if level == .smart { cleaner.prewarm() }
  let recording = Recording(engine: engine)
  try await recording.startAnalysis()
  let file = try AVAudioFile(forReading: URL(filePath: path))
  while file.framePosition < file.length {
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else { break }
    try file.read(into: buffer)
    recording.push(buffer)
  }
  let spoken = clock.now
  let heard = try await recording.finish()
  let recognized = clock.now
  let text = await Controller.polish(heard, level: level, words: Store().words, cleaner: cleaner)
  var lit = 0, total = 0
  for await reading in recording.meter { total += 1; lit += reading.hearsSpeech ? 1 : 0 }
  print("heard (\(recognized - spoken)): \(heard)")
  print("text  (\(clock.now - recognized)): \(text)")
  print("speech lit in \(lit) of the last \(total) readings")
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--snapshot"), arguments.indices.contains(index + 1) {
  Snapshot.run(directory: URL(filePath: arguments[index + 1], directoryHint: .isDirectory))
} else if let index = arguments.firstIndex(of: "--transcribe"), arguments.indices.contains(index + 1) {
  let level = arguments.indices.contains(index + 2) ? CleanupLevel(rawValue: arguments[index + 2]) : nil
  do {
    try await transcribe(arguments[index + 1], level: level ?? .smart)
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
