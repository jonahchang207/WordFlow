import SwiftUI
import UIKit

final class KeyboardViewController: UIInputViewController {
  private let model = KeyboardModel()

  override func viewDidLoad() {
    super.viewDidLoad()
    model.insert = { [weak self] text in
      guard let proxy = self?.textDocumentProxy else { return }
      let before = proxy.documentContextBeforeInput?.last
      let needsSpace = before.map { $0.isLetter || $0.isNumber || ".,!?;:)]}\"”’%".contains($0) } ?? false
      proxy.insertText(needsSpace ? " " + text : text)
    }
    model.type = { [weak self] in self?.textDocumentProxy.insertText($0) }
    model.delete = { [weak self] in self?.textDocumentProxy.deleteBackward() }
    model.nextKeyboard = { [weak self] in self?.advanceToNextInputMode() }

    let host = UIHostingController(rootView: KeyboardView(model: model))
    host.view.backgroundColor = .clear
    host.view.translatesAutoresizingMaskIntoConstraints = false
    addChild(host)
    view.addSubview(host.view)
    let height = view.heightAnchor.constraint(equalToConstant: 232)
    height.priority = .defaultHigh
    NSLayoutConstraint.activate([
      height,
      host.view.topAnchor.constraint(equalTo: view.topAnchor), host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
    host.didMove(toParent: self)
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    model.appear(fullAccess: hasFullAccess, showsGlobe: needsInputModeSwitchKey)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    model.disappear()
  }
}
