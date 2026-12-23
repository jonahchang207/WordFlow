import Observation
import SwiftUI
import UIKit
import WordFlowCore

final class KeyboardViewController: UIInputViewController {
  private let keys = KeysView()
  private let bar = BarModel()
  private let dictation = Dictation()
  private lazy var typing = Typing { [unowned self] in textDocumentProxy }
  private var isShowing = false
  private var suggesting: Task<Void, Never>?

  override func loadView() {
    // There is a microphone of our own, so iOS leaves its one out.
    hasDictationKey = true
    // A view of this kind may play the system's key clicks.
    inputView = ClickingInputView(frame: CGRect(x: 0, y: 0, width: 390, height: 268), inputViewStyle: .keyboard)
    view = inputView
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    let host = UIHostingController(rootView: TopBar(bar: bar, dictation: dictation))
    host.view.backgroundColor = .clear
    host.safeAreaRegions = []
    addChild(host)
    for piece in [host.view!, keys] {
      piece.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(piece)
    }
    let height = view.heightAnchor.constraint(equalToConstant: 268)
    height.priority = .init(999)
    NSLayoutConstraint.activate([
      height,
      host.view.topAnchor.constraint(equalTo: view.topAnchor),
      host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      host.view.heightAnchor.constraint(equalToConstant: 48),
      keys.topAnchor.constraint(equalTo: host.view.bottomAnchor),
      keys.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      keys.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      keys.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    host.didMove(toParent: self)
    dictation.mic.attach(to: view)

    keys.onKey = { [weak self] in self?.press($0) }
    keys.onCursor = { [weak self] in self?.textDocumentProxy.adjustTextPosition(byCharacterOffset: $0) }
    keys.onDeleteWord = { [weak self] in
      self?.typing.deleteWord()
      self?.refresh()
    }
    bar.accept = { [weak self] in
      self?.typing.accept($0)
      self?.refresh()
    }
    dictation.field = { [weak self] in
      guard let self, isShowing else { return nil }
      return textDocumentProxy.documentIdentifier
    }
    dictation.insert = { [weak self] in
      self?.typing.insertDictation($0)
      self?.refresh()
    }
    observe()
    // iOS answers on a queue of its own.
    requestSupplementaryLexicon { @Sendable [weak self] lexicon in
      let entries = lexicon.entries.map { ($0.userInput, $0.documentText) }
      Task { @MainActor in self?.typing.learn(entries) }
    }
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    isShowing = true
    bar.hasFullAccess = hasFullAccess
    keys.showsGlobe = needsInputModeSwitchKey
    if hasFullAccess {
      Bridge.keyboardIsReady = true
      typing.learn(Bridge.settings.words.map(\.written))
      dictation.warmUp()
    }
    adapt()
    refresh()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    // Otherwise iOS holds back touches near the screen edges, and Q, P and A feel late.
    view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    isShowing = false
    dictation.leave()
  }

  override func textDidChange(_ textInput: (any UITextInput)?) {
    super.textDidChange(textInput)
    adapt()
    refresh()
  }

  // MARK: Typing

  private func press(_ key: Key) {
    switch key {
    case .text(let text):
      typing.type(text)
      if keys.shift == .on { keys.shift = .off }
      // As on Apple's keyboard, an apostrophe goes back to the letters.
      if text == "'", keys.page != .letters { keys.page = .letters }
    case .space:
      typing.space()
      keys.page = .letters
    case .enter:
      typing.enter()
      keys.page = .letters
    case .delete: typing.delete()
    case .globe: advanceToNextInputMode()
    case .shift, .letters, .numbers, .symbols: break
    }
    if key != .delete || keys.shift != .locked { refresh() }
  }

  /// Capitals and suggestions for where the cursor is now.
  private func refresh() {
    if keys.shift != .locked { keys.shift = typing.wantsCapital ? .on : .off }
    suggesting?.cancel()
    suggesting = Task { [weak self] in
      // Looking words up takes a moment, so not between quick letters.
      try? await Task.sleep(for: .milliseconds(50))
      guard !Task.isCancelled, let self else { return }
      bar.suggestions = typing.suggestions()
    }
  }

  /// Follows what the text field asks for.
  private func adapt() {
    let proxy = textDocumentProxy
    overrideUserInterfaceStyle = proxy.keyboardAppearance == .dark ? .dark : .unspecified
    keys.returnTitle = switch proxy.returnKeyType ?? .default {
    case .go: "go"
    case .search, .google, .yahoo: "search"
    case .send: "send"
    case .next: "next"
    case .done: "done"
    case .join: "join"
    case .route: "route"
    case .continue: "continue"
    default: nil
    }
    switch proxy.keyboardType ?? .default {
    case .emailAddress: keys.extras = ["@", "."]
    case .URL: keys.extras = ["/", "."]
    case .webSearch: keys.extras = ["."]
    case .numberPad, .decimalPad, .numbersAndPunctuation, .asciiCapableNumberPad:
      keys.extras = []
      if !isAdapted { keys.page = .numbers }
    default: keys.extras = []
    }
    isAdapted = true
  }
  private var isAdapted = false

  private func observe() {
    withObservationTracking {
      keys.isResting = dictation.phase != .idle
    } onChange: { [weak self] in
      Task { @MainActor in self?.observe() }
    }
  }
}

private final class ClickingInputView: UIInputView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }
}
