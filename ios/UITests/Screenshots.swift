import XCTest

/// Takes the pictures in brand/, with made-up dictations. ios/screenshots.sh runs it.
nonisolated final class Screenshots: XCTestCase {
  @MainActor private func shoot(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  @MainActor func testApp() async throws {
    continueAfterFailure = false
    let folder = FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: Self.library).write(to: folder.appending(path: "wordflow.json"))
    let app = XCUIApplication()
    app.launchEnvironment["WORDFLOW_DATA_DIR"] = folder.path
    app.launch()
    try await Task.sleep(for: .seconds(2))
    shoot("home")
    for tab in ["History", "Words", "Settings"] {
      app.tabBars.buttons[tab].firstMatch.tap()
      try await Task.sleep(for: .seconds(1))
      shoot(tab.lowercased())
    }
  }

  /// In Messages, to show that it works in other apps.
  @MainActor func testKeyboard() async throws {
    continueAfterFailure = false
    let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")
    for (name, text) in [("listening", " "), ("typed", "Running ten minutes late. Can you save me a seat near the front?")] {
      messages.terminate()
      // No recipient, and a space rather than nothing, or an old draft comes back.
      var link = URLComponents(string: "sms:")!
      link.queryItems = [URLQueryItem(name: "body", value: text)]
      let box = messages.descendants(matching: .any)["messageBodyField"].firstMatch
      // Right after it was closed, the first link can get lost.
      for _ in 0..<3 {
        XCUIDevice.shared.system.open(link.url!)
        if messages.wait(for: .runningForeground, timeout: 10), box.waitForExistence(timeout: 10) { break }
      }
      XCTAssert(box.exists, "no message field")
      try await Task.sleep(for: .seconds(1))
      box.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.85)).tap()
      let space = messages.descendants(matching: .any)["wordflow-space"].firstMatch
      for _ in 0..<4 where !space.waitForExistence(timeout: 4) {
        messages.coordinate(withNormalizedOffset: CGVector(dx: 0.105, dy: 0.953)).tap()
      }
      XCTAssert(space.exists, messages.debugDescription)
      if name == "listening" {
        messages.buttons["Dictate with WordFlow"].firstMatch.tap()
        XCTAssert(messages.buttons["Finish and insert"].firstMatch.waitForExistence(timeout: 8))
      }
      try await Task.sleep(for: .seconds(2))
      shoot(name)
    }
  }

  private static var library: [String: Any] {
    let said: [(String, String, Double)] = [
      ("Can we move the call to Friday at 3:30? I still need the numbers from Maya.",
       "Can we move the call to Thursday, no wait, Friday at 330? I still need, like, the numbers from Maya.", 4),
      ("The new keyboard works in every app, so I can talk instead of typing with my thumbs.",
       "The new keyboard, you know, works in every app, so I can, um, talk instead of typing with my thumbs.", 32),
      ("Remind me to pick up the package before the shop closes at six.",
       "Remind me to, uh, pick up the package before the shop closes at six.", 95),
      ("I like the second design more. The colors are calmer and the button is easier to reach.",
       "I like the second design more. The colors are, calmer and, the button is easier to reach.", 190),
      ("Thanks for the notes. I'll send the next version tomorrow morning.",
       "Um, thanks for the notes. I'll send the next version tomorrow morning.", 1500),
    ]
    func id() -> String { UUID().uuidString }
    return [
      "trigger": "fn", "cleanup": "smart", "keepHistory": true,
      "words": [
        ["id": id(), "written": "WordFlow", "heard": []],
        ["id": id(), "written": "Priya Raman", "heard": []],
        ["id": id(), "written": "hello@example.com", "heard": ["my email"]],
        ["id": id(), "written": "Thanks for reaching out! I'll get back to you today.", "heard": ["quick reply"]],
      ],
      "history": said.map { text, raw, minutes in
        ["id": id(), "text": text, "raw": raw, "date": Date.now.addingTimeInterval(-60 * minutes).timeIntervalSinceReferenceDate]
      },
    ]
  }
}
