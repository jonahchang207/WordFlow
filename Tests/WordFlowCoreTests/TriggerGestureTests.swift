import Foundation
import Testing

@testable import WordFlowCore

struct TriggerGestureTests {
  typealias Step = (TriggerGesture.Input, TimeInterval, TriggerGesture.Action?)

  /// Feeds each input in order and checks what comes back.
  @discardableResult
  private func run(
    _ steps: [Step], on gesture: inout TriggerGesture, sourceLocation: SourceLocation = #_sourceLocation
  ) -> TriggerGesture {
    for (index, step) in steps.enumerated() {
      let action = gesture.handle(step.0, at: step.1)
      #expect(action == step.2, "step \(index): \(step.0) at \(step.1)", sourceLocation: sourceLocation)
    }
    return gesture
  }

  private func gesture(after steps: [Step], sourceLocation: SourceLocation = #_sourceLocation) -> TriggerGesture {
    var gesture = TriggerGesture()
    return run(steps, on: &gesture, sourceLocation: sourceLocation)
  }

  private let handsFree: [Step] = [
    (.triggerDown, 0, .start), (.triggerUp, 0.1, nil),
    (.triggerDown, 0.2, .becameHandsFree), (.triggerUp, 0.3, nil),
  ]

  @Test func holdAndReleaseFinishes() {
    let g = gesture(after: [(.triggerDown, 5, .start), (.triggerUp, 7, .finish)])
    #expect(g.deadline == nil)
  }

  @Test(arguments: [0.0, 0.1, 1.0, 100.1, 12345.678, 1_000_000.2])
  func holdOfExactlyPointThreeSecondsFinishes(start: TimeInterval) {
    _ = gesture(after: [(.triggerDown, start, .start), (.triggerUp, start + 0.3, .finish)])
  }

  @Test func justUnderPointThreeIsATap() throws {
    let g = gesture(after: [(.triggerDown, 1, .start), (.triggerUp, 1.299, nil)])
    let deadline = try #require(g.deadline)
    #expect(abs(deadline - 1.649) < 1e-9)
  }

  @Test func tapThenTimeoutCancels() {
    var g = gesture(after: [(.triggerDown, 0, .start), (.triggerUp, 0.1, nil)])
    run([(.deadline, 0.45, .cancel), (.deadline, 0.5, nil)], on: &g)
    #expect(g.deadline == nil)
  }

  @Test func tapThenTimeoutThenTapStartsAfresh() {
    _ = gesture(after: [
      (.triggerDown, 0, .start), (.triggerUp, 0.1, nil), (.deadline, 0.45, .cancel),
      (.triggerDown, 1, .start), (.triggerUp, 1.1, nil),
    ])
  }

  @Test func earlyDeadlineIsHarmless() {
    var g = gesture(after: [(.triggerDown, 0, .start), (.triggerUp, 0.1, nil), (.deadline, 0.2, nil)])
    #expect(g.deadline != nil)
    run([(.triggerDown, 0.3, .becameHandsFree)], on: &g)
  }

  @Test func deadlineWhileHoldingOrHandsFreeDoesNothing() {
    _ = gesture(after: [(.triggerDown, 0, .start), (.deadline, 10, nil), (.triggerUp, 11, .finish)])
    var g = gesture(after: handsFree)
    #expect(g.deadline == nil)
    run([(.deadline, 10, nil), (.triggerDown, 11, .finish)], on: &g)
  }

  @Test func secondTapAtTheDeadlineStillCounts() {
    _ = gesture(after: [(.triggerDown, 0, .start), (.triggerUp, 0.1, nil), (.triggerDown, 0.45, .becameHandsFree)])
  }

  @Test func secondPressAfterTheWindowDoesNotGoHandsFree() {
    _ = gesture(after: [
      (.triggerDown, 0, .start), (.triggerUp, 0.1, nil),
      (.triggerDown, 0.9, .cancel), (.triggerUp, 1, nil), (.triggerDown, 2, .start),
    ])
  }

  @Test func handsFreeIgnoresReleaseThenFinishesOnNextPress() {
    var g = gesture(after: handsFree)
    run([(.triggerDown, 9, .finish), (.triggerUp, 9.8, nil), (.triggerDown, 10, .start)], on: &g)
  }

  @Test func holdingTheSecondTapStaysHandsFree() {
    _ = gesture(after: [
      (.triggerDown, 0, .start), (.triggerUp, 0.1, nil), (.triggerDown, 0.2, .becameHandsFree),
      (.triggerUp, 3, nil), (.triggerDown, 4, .finish),
    ])
  }

  @Test func tripleTapFinishes() {
    _ = gesture(after: handsFree + [(.triggerDown, 0.4, .finish), (.triggerUp, 0.5, nil), (.deadline, 2, nil)])
  }

  @Test func handsFreeLetsTheUserType() {
    var g = gesture(after: handsFree)
    run([(.otherKeyDown, 1, nil), (.otherKeyDown, 2, nil), (.triggerDown, 3, .finish)], on: &g)
  }

  @Test func escapeCancelsHandsFree() {
    var g = gesture(after: handsFree)
    run([(.escapeDown, 1, .cancel), (.triggerDown, 2, .start)], on: &g)
  }

  @Test func escapeWhileStillHoldingTheSecondTapWaitsForRelease() {
    _ = gesture(after: [
      (.triggerDown, 0, .start), (.triggerUp, 0.1, nil), (.triggerDown, 0.2, .becameHandsFree),
      (.escapeDown, 0.3, .cancel), (.triggerDown, 0.4, nil), (.triggerUp, 0.5, nil), (.triggerDown, 1, .start),
    ])
  }

  @Test(arguments: [TriggerGesture.Input.otherKeyDown, .escapeDown])
  func keyWhileHoldingCancelsAndIgnoresUntilRelease(key: TriggerGesture.Input) {
    let g = gesture(after: [
      (.triggerDown, 0, .start), (key, 0.1, .cancel),
      (.otherKeyDown, 0.2, nil), (.escapeDown, 0.3, nil), (.triggerDown, 0.4, nil), (.deadline, 0.5, nil),
      (.triggerUp, 1, nil), (.triggerDown, 2, .start),
    ])
    #expect(g.deadline == nil)
  }

  @Test(arguments: [TriggerGesture.Input.otherKeyDown, .escapeDown])
  func keyWhileWaitingForSecondTapCancels(key: TriggerGesture.Input) {
    let g = gesture(after: [(.triggerDown, 0, .start), (.triggerUp, 0.1, nil), (key, 0.2, .cancel)])
    #expect(g.deadline == nil)
  }

  @Test(arguments: [TriggerGesture.Input.otherKeyDown, .escapeDown, .triggerUp, .deadline])
  func strayInputWhenIdleDoesNothing(input: TriggerGesture.Input) {
    var g = gesture(after: [(input, 1, nil)])
    #expect(g.deadline == nil)
    run([(.triggerDown, 2, .start)], on: &g)
  }

  @Test func resetWhileHeldNeedsReleaseAndPress() {
    var g = gesture(after: [(.triggerDown, 0, .start)])
    g.reset()
    run([(.triggerDown, 1, nil), (.triggerUp, 2, nil), (.triggerDown, 3, .start)], on: &g)
  }

  @Test func resetWhileWaitingClearsTheDeadline() {
    var g = gesture(after: [(.triggerDown, 0, .start), (.triggerUp, 0.1, nil)])
    g.reset()
    #expect(g.deadline == nil)
    run([(.deadline, 1, nil), (.triggerDown, 2, .start)], on: &g)
  }

  @Test func resetInHandsFreeReturnsToIdle() {
    var g = gesture(after: handsFree)
    g.reset()
    run([(.triggerDown, 1, .start)], on: &g)
  }
}
