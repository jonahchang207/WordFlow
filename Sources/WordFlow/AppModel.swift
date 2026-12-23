import Foundation
import Observation
import WordFlowCore

/// What the UI reads and calls.
@Observable
final class AppModel {
  enum Phase: Equatable {
    case idle
    case listening(handsFree: Bool)
    /// Speech has ended; the text is being cleaned up and inserted.
    case working
    /// Shown briefly in the pill, then back to idle.
    case failed(String)
  }

  let store: Store
  let permissions = Permissions()
  var phase = Phase.idle
  static let bandCount = 16
  /// Live spectrum while listening: `bandCount` values 0...1, low to high voice frequencies, about 30 times a
  /// second. All zero in silence.
  var bands = [Float](repeating: 0, count: AppModel.bandCount)
  /// True while a voice is being picked up, so the pill can light up.
  var hearsSpeech = false
  /// A short instruction or warning to show in the pill while listening, such as "Press Fn to finish".
  var hint: String?
  /// Set once the speech model is confirmed on this Mac; a message when it is not.
  var engineProblem: String?

  /// Wired by the controller.
  @ObservationIgnored var finish: () -> Void = {}
  @ObservationIgnored var cancel: () -> Void = {}

  init(store: Store) { self.store = store }
}
