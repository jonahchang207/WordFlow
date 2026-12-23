import AppKit
import Observation
import WordFlowCore

/// The menu bar item and its menu.
final class StatusMenu: NSObject, NSMenuDelegate {
  private let model: AppModel
  private let openWindow: () -> Void
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

  init(model: AppModel, openWindow: @escaping () -> Void) {
    self.model = model
    self.openWindow = openWindow
    super.init()
    let menu = NSMenu()
    menu.delegate = self
    menu.autoenablesItems = false
    item.menu = menu
    observe()
  }

  private var missing: String? {
    let permissions = model.permissions
    return switch (permissions.microphone, permissions.accessibility) {
    case (false, false): "Needs microphone and accessibility access"
    case (false, true): "Needs microphone access"
    case (true, false): "Needs accessibility access"
    case (true, true): model.engineProblem
    }
  }

  private func observe() {
    withObservationTracking {
      updateIcon()
    } onChange: { [weak self] in
      Task { @MainActor in self?.observe() }
    }
  }

  private func updateIcon() {
    let (symbol, label) =
      if case .listening = model.phase {
        ("waveform.circle.fill", "WordFlow, listening")
      } else if !model.permissions.allGranted || model.engineProblem != nil {
        ("waveform.badge.exclamationmark", "WordFlow, needs attention")
      } else {
        ("waveform", "WordFlow")
      }
    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    image?.isTemplate = true
    item.button?.image = image
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    model.permissions.refresh()
    menu.removeAllItems()

    add(menu, missing ?? "Hold \(model.store.trigger.label) to talk", nil).isEnabled = false
    menu.addItem(.separator())

    add(menu, "Copy Last Dictation", #selector(copyLast)).isEnabled = !model.store.history.isEmpty

    let cleanup = NSMenu()
    cleanup.autoenablesItems = false
    for level in CleanupLevel.allCases {
      let choice = add(cleanup, level.displayName, #selector(chooseCleanup))
      choice.representedObject = level.rawValue
      choice.state = level == model.store.cleanup ? .on : .off
    }
    add(menu, "Cleanup", nil).submenu = cleanup

    menu.addItem(.separator())
    add(menu, "Open WordFlow…", #selector(showWindow), key: ",")
    add(menu, "Quit WordFlow", #selector(quit), key: "q")
  }

  @discardableResult
  private func add(_ menu: NSMenu, _ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
    let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
    entry.target = self
    menu.addItem(entry)
    return entry
  }

  @objc private func copyLast() {
    guard let text = model.store.history.first?.text else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }

  @objc private func chooseCleanup(_ sender: NSMenuItem) {
    guard let raw = sender.representedObject as? String, let level = CleanupLevel(rawValue: raw) else { return }
    model.store.cleanup = level
  }

  @objc private func showWindow() { openWindow() }
  @objc private func quit() { NSApp.terminate(nil) }
}
