import Foundation

/// Turns presses of the trigger key into recording actions: hold to talk, or double-tap for hands-free.
/// Time is monotonic seconds supplied by the caller.
public struct TriggerGesture: Sendable {
  public enum Input: Equatable, Sendable { case triggerDown, triggerUp, otherKeyDown, escapeDown, deadline }
  public enum Action: Equatable, Sendable { case start, becameHandsFree, finish, cancel }

  private enum State: Sendable {
    case idle
    case holding(since: TimeInterval)
    case awaitingSecondTap(until: TimeInterval)
    case handsFree
  }

  private static let holdThreshold: TimeInterval = 0.3
  private static let secondTapWindow: TimeInterval = 0.35
  /// So that "exactly 0.3 s" is not lost to floating-point subtraction.
  private static let slack: TimeInterval = 1e-6

  private var state = State.idle
  /// Tracked apart from `state` so that after a cancel or reset nothing restarts until the key comes up.
  private var isHeld = false

  public init() {}

  /// When the owner must send `.deadline`, or nil. Read after every handle call.
  public var deadline: TimeInterval? {
    if case .awaitingSecondTap(let until) = state { until } else { nil }
  }

  /// Returns what to do, if anything.
  public mutating func handle(_ input: Input, at time: TimeInterval) -> Action? {
    switch input {
    case .triggerDown:
      guard !isHeld else { return nil }
      isHeld = true
      switch state {
      case .idle:
        state = .holding(since: time)
        return .start
      case .awaitingSecondTap(let until):
        guard time <= until + Self.slack else { return abort() }
        state = .handsFree
        return .becameHandsFree
      case .handsFree:
        state = .idle
        return .finish
      case .holding:
        return nil
      }

    case .triggerUp:
      isHeld = false
      guard case .holding(let since) = state else { return nil }
      if time - since >= Self.holdThreshold - Self.slack {
        state = .idle
        return .finish
      }
      state = .awaitingSecondTap(until: time + Self.secondTapWindow)
      return nil

    case .otherKeyDown:
      if case .handsFree = state { return nil }
      return abort()

    case .escapeDown:
      return abort()

    case .deadline:
      guard let deadline, time >= deadline - Self.slack else { return nil }
      return abort()
    }
  }

  /// The recording ended for another reason (error, the pill's buttons).
  public mutating func reset() {
    state = .idle
  }

  private mutating func abort() -> Action? {
    if case .idle = state { return nil }
    state = .idle
    return .cancel
  }
}
