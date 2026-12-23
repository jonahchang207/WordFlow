import UIKit

enum Key: Equatable {
  case text(String), shift, delete, letters, numbers, symbols, space, enter, globe
}

/// The keys. One view follows every finger itself, so quick two-thumb typing never drops a letter and
/// a touch between two keys goes to the nearer one.
final class KeysView: UIView {
  enum Shift { case off, on, locked }

  /// A key was typed. Text already has the right case.
  var onKey: (Key) -> Void = { _ in }
  /// Sliding on the space bar moves the cursor by this many characters.
  var onCursor: (Int) -> Void = { _ in }
  /// Delete has been held for a while: take whole words.
  var onDeleteWord: () -> Void = {}

  var shift = Shift.off { didSet { if shift != oldValue { refreshLetters() } } }
  var page = Key.letters { didSet { if page != oldValue { rebuild() } } }
  var returnTitle: String? { didSet { if returnTitle != oldValue { rebuild() } } }
  /// "@" and "." next to space, for addresses.
  var extras: [String] = [] { didSet { if extras != oldValue { rebuild() } } }
  var showsGlobe = false { didSet { if showsGlobe != oldValue { rebuild() } } }
  /// While dictating, the keys rest.
  var isResting = false {
    didSet {
      guard isResting != oldValue else { return }
      if isResting { releaseAll() }
      UIView.animate(withDuration: 0.18) { self.alpha = self.isResting ? 0.35 : 1 }
    }
  }

  private var caps: [Cap] = []
  private var fingers: [UITouch: Finger] = [:]
  private let popup = Popup()
  private var lastShiftTap = 0.0
  private var repeating: Task<Void, Never>?

  private struct Finger {
    var cap: Cap
    var start: CGPoint
    /// Set once a held space bar has become a trackpad.
    var trackpadX: CGFloat?
    var holding: Task<Void, Never>?
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    isMultipleTouchEnabled = true
    clipsToBounds = false
    popup.isHidden = true
    addSubview(popup)
    rebuild()
  }

  required init?(coder: NSCoder) { fatalError() }

  // MARK: Layout

  private static let gap: CGFloat = 6
  private static let side: CGFloat = 4

  private var rows: [[Key]] {
    func text(_ letters: String) -> [Key] { letters.map { .text(String($0)) } }
    let bottom: [Key] = [page == .letters ? .numbers : .letters] + (showsGlobe ? [.globe] : []) + [.space] + extras.map { .text($0) } + [.enter]
    return switch page {
    case .numbers: [text("1234567890"), text("-/:;()$&@\""), [.symbols] + text(".,?!'") + [.delete], bottom]
    case .symbols: [text("[]{}#%^*+="), text("_\\|~<>€£¥•"), [.numbers] + text(".,?!'") + [.delete], bottom]
    default: [text("qwertyuiop"), text("asdfghjkl"), [.shift] + text("zxcvbnm") + [.delete], bottom]
    }
  }

  private func rebuild() {
    releaseAll()
    caps.forEach { $0.removeFromSuperview() }
    caps = rows.enumerated().flatMap { row, keys in
      keys.map { key in
        let cap = Cap(key: key, row: row)
        cap.activate = { [weak self] in self?.commit(key) }
        insertSubview(cap, belowSubview: popup)
        return cap
      }
    }
    accessibilityElements = caps
    refreshLetters()
    setNeedsLayout()
  }

  private func refreshLetters() {
    for cap in caps { cap.show(title(cap.key), shift: shift) }
  }

  private func title(_ key: Key) -> String {
    switch key {
    case .text(let text): page == .letters && shift != .off ? text.uppercased() : text
    case .letters: "ABC"
    case .numbers: "123"
    case .symbols: "#+="
    case .space: "space"
    case .enter: returnTitle ?? ""
    default: ""
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard bounds.width > 0 else { return }
    let unit = (bounds.width - 2 * Self.side - 9 * Self.gap) / 10
    let rowHeight = bounds.height / 4
    for (row, keys) in Dictionary(grouping: caps, by: \.row) {
      let widths = keys.map { cap -> CGFloat in
        switch cap.key {
        case .shift, .delete: unit * 1.32
        case .symbols: unit * 1.32
        case .letters, .numbers: row == 2 ? unit * 1.32 : unit * 2.2
        case .enter: unit * 2.2
        case .globe: unit * 1.2
        case .space: 0
        case .text: row == 2 && page != .letters ? unit * 1.38 : unit
        }
      }
      let used = widths.reduce(0, +) + CGFloat(keys.count - 1) * Self.gap
      let spare = bounds.width - 2 * Self.side - used
      let hasSpace = keys.contains { $0.key == .space }
      // The outer keys of the third row sit at the edges, with the letters centred between them.
      let edged = row == 2
      var x = Self.side + (hasSpace || edged ? 0 : spare / 2)
      for (index, cap) in keys.enumerated() {
        if edged, index == 1 || index == keys.count - 1 { x += spare / 2 }
        let width = cap.key == .space ? spare : widths[index]
        cap.frame = CGRect(x: x, y: CGFloat(row) * rowHeight + 5, width: width, height: rowHeight - 11)
        x += width + Self.gap
      }
    }
  }

  // MARK: Touches

  private func cap(at point: CGPoint, textOnly: Bool = false) -> Cap? {
    func distance(_ rect: CGRect) -> CGFloat {
      hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }
    return caps.filter { !textOnly || $0.isText }.min { distance($0.frame) < distance($1.frame) }
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard !isResting else { return }
    for touch in touches {
      // The other thumb is already on the next key: the first letter is finished.
      for (other, finger) in fingers where finger.cap.isText {
        release(other)
        commit(finger.cap.key)
      }
      let point = touch.location(in: self)
      guard let cap = cap(at: point) else { continue }
      UIDevice.current.playInputClick()
      cap.isPressed = true
      var finger = Finger(cap: cap, start: point)
      switch cap.key {
      case .text: show(cap)
      case .shift: tapShift()
      case .delete: startDeleting()
      case .letters, .numbers, .symbols:
        page = cap.key
        continue
      case .space:
        finger.holding = Task { [weak self] in
          try? await Task.sleep(for: .milliseconds(380))
          guard !Task.isCancelled, let self, let held = fingers[touch] else { return }
          fingers[touch]?.trackpadX = held.start.x
          UIView.animate(withDuration: 0.15) { self.caps.forEach { $0.isBlank = true } }
        }
      default: break
      }
      fingers[touch] = finger
    }
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      guard let finger = fingers[touch] else { continue }
      let point = touch.location(in: self)
      if let from = finger.trackpadX {
        let steps = Int((point.x - from) / 9)
        if steps != 0 {
          onCursor(steps)
          fingers[touch]?.trackpadX = from + CGFloat(steps) * 9
        }
      } else if finger.cap.isText, let next = cap(at: point, textOnly: true), next !== finger.cap {
        finger.cap.isPressed = false
        next.isPressed = true
        fingers[touch]?.cap = next
        show(next)
      }
    }
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      guard let finger = release(touch), finger.trackpadX == nil else { continue }
      switch finger.cap.key {
      case .text, .space, .enter, .globe: commit(finger.cap.key)
      default: break
      }
    }
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    touches.forEach { release($0) }
  }

  @discardableResult
  private func release(_ touch: UITouch) -> Finger? {
    guard let finger = fingers.removeValue(forKey: touch) else { return nil }
    finger.holding?.cancel()
    finger.cap.isPressed = false
    if finger.cap.key == .delete { repeating?.cancel() }
    if finger.trackpadX != nil { UIView.animate(withDuration: 0.15) { self.caps.forEach { $0.isBlank = false } } }
    if finger.cap.isText { popup.isHidden = true }
    return finger
  }

  private func releaseAll() {
    Array(fingers.keys).forEach { release($0) }
    repeating?.cancel()
  }

  // MARK: Actions

  private func commit(_ key: Key) {
    guard !isResting else { return }
    switch key {
    case .text(let text): onKey(.text(page == .letters && shift != .off ? text.uppercased() : text))
    case .shift: tapShift()
    case .letters, .numbers, .symbols: page = key
    default: onKey(key)
    }
  }

  private func tapShift() {
    let now = CACurrentMediaTime()
    shift = shift == .on && now - lastShiftTap < 0.35 ? .locked : shift == .off ? .on : .off
    lastShiftTap = now
  }

  private func startDeleting() {
    onKey(.delete)
    repeating?.cancel()
    repeating = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(420))
      var count = 0
      while !Task.isCancelled, let self {
        if count < 18 { onKey(.delete) } else { onDeleteWord() }
        count += 1
        try? await Task.sleep(for: .milliseconds(count < 18 ? 85 : 240))
      }
    }
  }

  private func show(_ cap: Cap) {
    popup.show(title(cap.key), over: cap.frame, within: bounds)
    popup.isHidden = false
  }
}

// MARK: - One key

private final class Cap: UIView {
  let key: Key
  let row: Int
  var activate: () -> Void = {}
  var isText: Bool { if case .text = key { true } else { false } }
  var isPressed = false { didSet { paint() } }
  /// Letters step aside while the space bar is a trackpad.
  var isBlank = false { didSet { label.alpha = isBlank ? 0 : 1; icon.alpha = isBlank ? 0 : 1 } }

  private let label = UILabel()
  private let icon = UIImageView()
  private var shift = KeysView.Shift.off
  private var isAction = false

  init(key: Key, row: Int) {
    self.key = key
    self.row = row
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    isAccessibilityElement = true
    accessibilityTraits = .keyboardKey
    layer.cornerRadius = 8.5
    layer.cornerCurve = .continuous
    layer.shadowOffset = CGSize(width: 0, height: 1)
    layer.shadowRadius = 0
    layer.shadowOpacity = 0.22
    label.textAlignment = .center
    label.adjustsFontSizeToFitWidth = true
    icon.contentMode = .center
    for view in [label, icon] { addSubview(view) }
    registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cap: Cap, _: UITraitCollection) in cap.paint() }
  }

  required init?(coder: NSCoder) { fatalError() }

  override func layoutSubviews() {
    super.layoutSubviews()
    label.frame = bounds.insetBy(dx: 3, dy: 0)
    icon.frame = bounds
    layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 8.5).cgPath
  }

  override func accessibilityActivate() -> Bool {
    activate()
    return true
  }

  func show(_ title: String, shift: KeysView.Shift) {
    self.shift = shift
    label.text = title
    label.font = isText ? .systemFont(ofSize: 23, weight: title == title.lowercased() ? .light : .regular) : .systemFont(ofSize: 16)
    isAction = key == .enter && !title.isEmpty
    let symbol: String? = switch key {
    case .shift: shift == .locked ? "capslock.fill" : shift == .on ? "shift.fill" : "shift"
    case .delete: "delete.left"
    case .enter: title.isEmpty ? "return" : nil
    case .globe: "globe"
    default: nil
    }
    icon.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)) }
    accessibilityLabel = switch key {
    case .shift: shift == .locked ? "Caps lock" : "Shift"
    case .delete: "Delete"
    case .enter: title.isEmpty ? "Return" : title
    case .globe: "Next keyboard"
    case .numbers: "Numbers"
    case .symbols: "Symbols"
    case .letters: "Letters"
    default: title
    }
    // Lets the tests tell this keyboard from Apple's.
    accessibilityIdentifier = key == .space ? "wordflow-space" : nil
    accessibilityValue = key == .shift && shift != .off ? "On" : nil
    paint()
  }

  private func paint() {
    let dark = traitCollection.userInterfaceStyle == .dark
    let light = isText || key == .space || (key == .shift && shift != .off)
    let plain = dark ? UIColor(white: 1, alpha: 0.3) : .white
    let special = dark ? UIColor(white: 1, alpha: 0.13) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1)
    if isAction {
      backgroundColor = UIColor(red: 0.12, green: 0.36, blue: 0.31, alpha: isPressed ? 0.7 : 1)
    } else {
      // Letters answer with the popup, the others by swapping shades.
      backgroundColor = light != (isPressed && !isText) ? plain : special
    }
    let ink: UIColor = isAction || (dark && !(key == .shift && shift != .off)) ? .white : key == .shift && shift != .off && dark ? .white : .black
    label.textColor = ink
    icon.tintColor = ink
  }
}

/// The enlarged letter above a finger.
private final class Popup: UIView {
  private let label = UILabel()

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    accessibilityElementsHidden = true
    layer.cornerRadius = 12
    layer.cornerCurve = .continuous
    layer.shadowOpacity = 0.25
    layer.shadowRadius = 5
    layer.shadowOffset = CGSize(width: 0, height: 2)
    backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.42, alpha: 1) : .white }
    label.font = .systemFont(ofSize: 33, weight: .light)
    label.textAlignment = .center
    addSubview(label)
  }

  required init?(coder: NSCoder) { fatalError() }

  func show(_ text: String, over key: CGRect, within bounds: CGRect) {
    label.text = text
    let size = CGSize(width: key.width + 20, height: 54)
    let x = min(max(key.midX - size.width / 2, 2), bounds.width - size.width - 2)
    frame = CGRect(origin: CGPoint(x: x, y: key.minY - size.height - 4), size: size)
    label.frame = self.bounds
  }
}
