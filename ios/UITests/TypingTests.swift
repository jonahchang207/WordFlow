import XCTest

/// Types on the real keyboard in the app's own text field. ASetupTests turns the keyboard on first.
nonisolated final class TypingTests: XCTestCase {
  @MainActor private var app: XCUIApplication!
  @MainActor private var field: XCUIElement!

  @MainActor override func setUp() async throws {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launch()
    field = app.descendants(matching: .any).matching(identifier: "sample").firstMatch
    XCTAssert(field.waitForExistence(timeout: 10))
    field.tap()
    // The globe goes to the next keyboard. Stop at ours.
    for _ in 0..<4 where !space.waitForExistence(timeout: 3) {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.105, dy: 0.953)).tap()
    }
    XCTAssert(space.exists, "WordFlow's keyboard is not showing\n" + app.debugDescription)
  }

  @MainActor private var space: XCUIElement { app.descendants(matching: .any)["wordflow-space"].firstMatch }

  /// Where a key is, from the same layout as KeysView: 268 points tall, 48 of them the top bar.
  @MainActor private func tap(_ key: Character) {
    let size = app.frame.size
    let bottom = keyboardBottom
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    let unit = (size.width - 62) / 10
    var point = CGPoint(x: size.width / 2, y: bottom - 27)
    for (row, letters) in rows.enumerated() {
      guard let index = letters.firstIndex(of: key) else { continue }
      let column = CGFloat(letters.distance(from: letters.startIndex, to: index))
      let width = CGFloat(letters.count) * unit + CGFloat(letters.count - 1) * 6
      point = CGPoint(x: (size.width - width) / 2 + column * (unit + 6) + unit / 2, y: bottom - 220 + CGFloat(row) * 55 + 27)
    }
    if key == "<" { point = CGPoint(x: size.width - 25, y: bottom - 82) }
    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
  }

  /// iOS puts its own strip with the globe key below a custom keyboard.
  @MainActor private var keyboardBottom: CGFloat {
    space.frame.maxY + 6
  }

  @MainActor private func type(_ text: String) { text.forEach { tap($0) } }

  /// The keyboard edits the field from another process, one change at a time, so give it a moment.
  @MainActor private func expect(_ text: String, line: UInt = #line) {
    let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: field)
    let result = XCTWaiter().wait(for: [arrived], timeout: 3)
    XCTAssert(result == .completed, "expected \"\(text)\", got \"\(field.value ?? "")\"", line: line)
  }

  @MainActor func testTypingCorrectingAndDeleting() throws {
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.lifetime = .keepAlways
    add(shot)
    type("hello teh ")
    expect("Hello the ")
    // Delete right after a correction brings back what was typed.
    type("<")
    expect("Hello teh")
    type(" quick")
    // Single taps come too slowly here to count as a double tap.
    space.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
    type("i ")
    expect("Hello teh quick. I ")
  }

  /// The whole point: tap, talk, tap, and the text arrives without leaving the app one is in.
  @MainActor func testDictatingStaysInPlace() async throws {
    XCTAssert(app.buttons["Dictate with WordFlow"].firstMatch.waitForExistence(timeout: 5))
    app.buttons["Dictate with WordFlow"].firstMatch.tap()
    let finish = app.buttons["Finish and insert"].firstMatch
    let listening = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: finish)
    let result = await XCTWaiter().fulfillment(of: [listening], timeout: 12)
    let shot = XCTAttachment(screenshot: app.screenshot())
    shot.lifetime = .keepAlways
    add(shot)
    XCTAssert(result == .completed, "not listening\n" + app.debugDescription)
    try await Task.sleep(for: .seconds(3))
    XCTAssertEqual(app.state, .runningForeground)
    finish.tap()
    let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value MATCHES 'Heard [2-9] seconds.'"), object: field)
    let typed = await XCTWaiter().fulfillment(of: [arrived], timeout: 5)
    XCTAssert(typed == .completed, "field has: \(field.value ?? "")")
  }
}
