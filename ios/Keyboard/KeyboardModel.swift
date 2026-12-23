import Foundation
import Observation

@Observable
final class KeyboardModel {
  private(set) var status = Bridge.Status()
  private(set) var isLive = false
  private(set) var bands = [Float](repeating: 0, count: Bridge.Levels.count)
  private(set) var hearsSpeech = false
  private(set) var fullAccess = false
  private(set) var showsGlobe = true
  /// Finished while this keyboard was away, so the user decides where it goes.
  private(set) var unclaimed: Bridge.Result?

  @ObservationIgnored var insert: (String) -> Void = { _ in }
  @ObservationIgnored var type: (String) -> Void = { _ in }
  @ObservationIgnored var delete: () -> Void = {}
  @ObservationIgnored var nextKeyboard: () -> Void = {}

  @ObservationIgnored private let levels = Bridge.Levels()
  @ObservationIgnored private var awaiting: UUID?
  @ObservationIgnored private var claimed: UUID?
  @ObservationIgnored private var polling: Task<Void, Never>?

  init() { Bridge.listen(to: .status) { [weak self] in self?.refresh() } }

  func appear(fullAccess: Bool, showsGlobe: Bool) {
    self.fullAccess = fullAccess
    self.showsGlobe = showsGlobe
    if fullAccess, Bridge.read(Bool.self, from: .keyboardReady) != true { Bridge.write(true, to: .keyboardReady) }
    refresh()
    polling?.cancel()
    polling = Task { [weak self] in
      var ticks = 0
      while !Task.isCancelled {
        guard let self else { return }
        let listening = isLive && status.phase == .listening
        if listening { (bands, hearsSpeech) = levels.read() }
        ticks += 1
        // Notices when the app was closed without saying so.
        if ticks % (listening ? 30 : 2) == 0 { refresh() }
        try? await Task.sleep(for: .milliseconds(listening ? 50 : 500))
      }
    }
  }

  func disappear() {
    polling?.cancel()
    polling = nil
    // The text field is gone, so the text must not land in the next one by itself.
    awaiting = nil
  }

  func start() { send(.start) }
  func cancel() { send(.cancel) }
  func finish() { awaiting = send(.finish) }

  func insertUnclaimed() {
    guard let unclaimed else { return }
    claim(unclaimed)
  }

  @discardableResult
  private func send(_ action: Bridge.Request.Action) -> UUID {
    let request = Bridge.Request(action: action)
    Bridge.write(request, to: .request)
    return request.id
  }

  private func refresh() {
    status = Bridge.read(Bridge.Status.self, from: .status) ?? Bridge.Status()
    isLive = status.isLive
    if status.phase != .listening { (bands, hearsSpeech) = ([Float](repeating: 0, count: Bridge.Levels.count), false) }
    guard let result = status.result, result.id != claimed else {
      unclaimed = nil
      return
    }
    if result.id == awaiting { claim(result) } else { unclaimed = result }
  }

  private func claim(_ result: Bridge.Result) {
    claimed = result.id
    awaiting = nil
    unclaimed = nil
    insert(result.text)
    send(.received)
  }
}
