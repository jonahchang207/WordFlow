import XCTest

/// Follows the app's own setup steps in Settings. Runs before the typing tests, which need the keyboard on.
nonisolated final class ASetupTests: XCTestCase {
  @MainActor func testTurnOnTheKeyboard() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    let button = app.buttons["Open keyboard settings"].firstMatch
    XCTAssert(button.waitForExistence(timeout: 10))
    button.tap()

    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    for name in ["General", "Keyboard", "Keyboards"] { open(name, in: settings) }
    if !row("WordFlow", in: settings).waitForExistence(timeout: 3) {
      open("Add New Keyboard", in: settings)
      open("WordFlow", in: settings)
    }
    open("WordFlow", in: settings)
    let access = settings.switches["Allow Full Access"].firstMatch
    XCTAssert(access.waitForExistence(timeout: 10), settings.debugDescription)
    turnOn(access)
    let allow = settings.alerts.buttons["Allow"].firstMatch
    if allow.waitForExistence(timeout: 5) { allow.tap() }
    XCTAssertEqual(access.value as? String, "1")
  }

  @MainActor private func row(_ name: String, in settings: XCUIApplication) -> XCUIElement {
    settings.descendants(matching: .any)
      .matching(NSPredicate(format: "elementType IN %@ AND label BEGINSWITH %@", [XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue], name))
      .firstMatch
  }

  @MainActor private func open(_ name: String, in settings: XCUIApplication) {
    let row = row(name, in: settings)
    for _ in 0..<4 where !row.waitForExistence(timeout: 2) || !row.isHittable { settings.swipeUp(velocity: .slow) }
    XCTAssert(row.exists, "no \(name) in " + settings.debugDescription)
    row.tap()
  }

  @MainActor private func turnOn(_ toggle: XCUIElement) {
    guard toggle.value as? String != "1" else { return }
    let inner = toggle.switches.firstMatch
    (inner.exists ? inner : toggle).tap()
  }
}
