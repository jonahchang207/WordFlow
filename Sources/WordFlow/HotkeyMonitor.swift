import AppKit
import WordFlowCore

/// Watches the trigger key everywhere on the Mac through an event tap and reports gestures.
final class HotkeyMonitor {
  var trigger: TriggerKey {
    didSet { if trigger != oldValue { abandon() } }
  }
  var onAction: (TriggerGesture.Action) -> Void = { _ in }
  var isRunning: Bool { tap != nil }

  private var gesture = TriggerGesture()
  private var deadlineTask: Task<Void, Never>?
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?

  private static let escapeKeyCode: Int64 = 53
  /// The Globe key's own key code, which some Macs send alongside its flagsChanged.
  private static let globeKeyCode: Int64 = 179

  init(trigger: TriggerKey) {
    self.trigger = trigger
  }

  // The tap holds an unretained pointer to self, so it must not outlive us.
  isolated deinit {
    removeTap()
  }

  /// False without Accessibility permission; safe to call again later.
  @discardableResult
  func start() -> Bool {
    if tap != nil { return true }
    guard AXIsProcessTrusted() else { return false }
    let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue | 1 << CGEventType.keyDown.rawValue)
    guard let tap = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
      eventsOfInterest: mask, callback: hotkeyTapCallback,
      userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return false }
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    self.tap = tap
    self.source = source
    return true
  }

  func stop() {
    // No key-up can arrive any more, so an active recording would never end.
    abandon()
    removeTap()
  }

  func reset() {
    gesture.reset()
    scheduleDeadline()
  }

  /// Decides what one tapped event means. Returns true to swallow it.
  /// Must stay quick: the whole Mac's keyboard waits on it.
  func handle(
    type: CGEventType, keyCode: Int64, flags: CGEventFlags, isRepeat: Bool, userData: Int64, time: TimeInterval
  ) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      resume()
      return false
    }
    if userData == TextInserter.eventTag { return false }

    if trigger == .fn, keyCode == Self.globeKeyCode { return true }

    switch type {
    case .flagsChanged:
      if keyCode == trigger.keyCode {
        feed(Self.isDown(keyCode, in: flags) ? .triggerDown : .triggerUp, at: time)
        // Swallowing Fn stops the emoji picker and input switching. The others pass so none gets stuck.
        return trigger == .fn
      }
      if Self.isDown(keyCode, in: flags) { feed(.otherKeyDown, at: time) }
      return false
    case .keyDown:
      if isRepeat { return false }
      if keyCode == Self.escapeKeyCode {
        // Escape cancels only an active dictation, and only then is it ours to keep.
        return feed(.escapeDown, at: time) == .cancel
      }
      feed(.otherKeyDown, at: time)
      return false
    default:
      return false
    }
  }

  /// Device-dependent bits tell left from right. A sibling's bit alone means this side is up;
  /// neither bit (some synthetic sources) falls back to the shared mask.
  private static func isDown(_ keyCode: Int64, in flags: CGEventFlags) -> Bool {
    let (shared, own, sibling): (CGEventFlags, UInt64, UInt64)
    switch keyCode {
    case 54: (shared, own, sibling) = (.maskCommand, 0x10, 0x08)
    case 55: (shared, own, sibling) = (.maskCommand, 0x08, 0x10)
    case 56: (shared, own, sibling) = (.maskShift, 0x02, 0x04)
    case 60: (shared, own, sibling) = (.maskShift, 0x04, 0x02)
    case 58: (shared, own, sibling) = (.maskAlternate, 0x20, 0x40)
    case 61: (shared, own, sibling) = (.maskAlternate, 0x40, 0x20)
    case 59: (shared, own, sibling) = (.maskControl, 0x01, 0x2000)
    case 62: (shared, own, sibling) = (.maskControl, 0x2000, 0x01)
    case 63: (shared, own, sibling) = (.maskSecondaryFn, 0, 0)
    case 57: return true  // Caps Lock toggles, so every change is a press.
    default: return false
    }
    return flags.contains(shared) && (flags.rawValue & own != 0 || flags.rawValue & sibling == 0)
  }

  private func resume() {
    // Re-enabling after permission was revoked can wedge input system-wide.
    guard AXIsProcessTrusted() else { return stop() }
    if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    // The release may have happened while the tap was off. A stray triggerUp is ignored by the gesture.
    if !Self.isDown(trigger.keyCode, in: CGEventSource.flagsState(.combinedSessionState)) {
      feed(.triggerUp, at: ProcessInfo.processInfo.systemUptime)
    }
  }

  @discardableResult
  private func feed(_ input: TriggerGesture.Input, at time: TimeInterval) -> TriggerGesture.Action? {
    // A busy main thread can get here before an overdue deadline task, so settle that first.
    if let deadline = gesture.deadline, time > deadline {
      emit(gesture.handle(.deadline, at: time))
    }
    let action = gesture.handle(input, at: time)
    emit(action)
    scheduleDeadline()
    return action
  }

  /// Runs `onAction` after the tap callback has returned; the main queue keeps the order.
  private func emit(_ action: TriggerGesture.Action?) {
    guard let action else { return }
    DispatchQueue.main.async { self.onAction(action) }
  }

  private func scheduleDeadline() {
    deadlineTask?.cancel()
    deadlineTask = nil
    guard let deadline = gesture.deadline else { return }
    deadlineTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0, deadline - ProcessInfo.processInfo.systemUptime)))
      guard !Task.isCancelled else { return }
      // If the timer was early, feed() simply schedules it again.
      self?.feed(.deadline, at: ProcessInfo.processInfo.systemUptime)
    }
  }

  /// Cancels any active recording and forgets the key's state.
  private func abandon() {
    emit(gesture.handle(.escapeDown, at: ProcessInfo.processInfo.systemUptime))
    gesture = TriggerGesture()
    scheduleDeadline()
  }

  private func removeTap() {
    deadlineTask?.cancel()
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
      CFMachPortInvalidate(tap)
    }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil
    source = nil
  }
}

private nonisolated func hotkeyTapCallback(
  proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
  let pass = Unmanaged.passUnretained(event)
  guard let refcon else { return pass }
  let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()

  let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
  let flags = event.flags
  let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
  let userData = event.getIntegerValueField(.eventSourceUserData)
  // Time the key by when it was pressed, not when a busy main thread got to it.
  // Fall back to now if the stamp is missing or not in uptime nanoseconds.
  let now = ProcessInfo.processInfo.systemUptime
  let stamp = Double(event.timestamp) / 1e9
  let time = stamp > now - 5 && stamp <= now ? stamp : now

  // The source is on the main run loop, so this is the main thread.
  let swallow = MainActor.assumeIsolated {
    monitor.handle(type: type, keyCode: keyCode, flags: flags, isRepeat: isRepeat, userData: userData, time: time)
  }
  return swallow ? nil : pass
}
