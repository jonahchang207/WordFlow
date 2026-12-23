import AppKit
import SwiftUI
import WordFlowCore

/// `WordFlow --snapshot <dir>` renders the pill and each window section to PNGs, so the design can be
/// checked without clicking. Uses made-up data in a temporary directory; nothing appears on screen.
/// Glass materials don't render this way, so flat colours stand in for them.
enum Snapshot {
  static func run(directory: URL) {
    _ = NSApplication.shared
    let temporary = FileManager.default.temporaryDirectory.appending(path: "wordflow-snapshot-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: temporary) }
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    pills(to: directory, data: temporary)
    windows(to: directory, data: temporary)
  }

  private static let schemes: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

  private static func pills(to directory: URL, data: URL) {
    let speech: [Float] = [0.3, 0.55, 0.8, 0.95, 0.7, 0.85, 0.6, 0.45, 0.65, 0.5, 0.35, 0.4, 0.25, 0.3, 0.18, 0.1]
    let silence = [Float](repeating: 0, count: AppModel.bandCount)
    let states: [(name: String, phase: AppModel.Phase, speaking: Bool, hint: String?)] = [
      ("pill-silent", .listening(handsFree: false), false, nil),
      ("pill-speaking", .listening(handsFree: false), true, nil),
      ("pill-hint", .listening(handsFree: false), false, "I can't hear anything. Check your microphone."),
      ("pill-handsfree", .listening(handsFree: true), true, nil),
      ("pill-handsfree-hint", .listening(handsFree: true), true, "Press Fn to finish"),
      ("pill-working", .working, false, nil),
      ("pill-failed", .failed("Didn't catch that"), false, nil),
      ("pill-failed-long", .failed("Couldn't insert the text. It is in History, so you can copy it from there."), false, nil),
    ]
    let model = AppModel(store: Store(directory: data.appending(path: "pill")))
    for item in states {
      model.hearsSpeech = item.speaking
      model.bands = item.speaking ? speech : silence
      model.hint = item.hint
      let state = PillState()
      state.content = item.phase
      state.shown = true
      for (scheme, appearance) in schemes {
        // A stand-in desktop: the pill is always dark, so check it against light and dark behind it.
        let view = PillView(model: model, state: state, still: true)
          .background(scheme == "light" ? Color(white: 0.93) : Color(white: 0.16))
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: PillMetrics.panel)
        let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        write(hosting, to: directory.appending(path: "\(item.name)-\(scheme).png"))
      }
    }
  }

  private static func windows(to directory: URL, data: URL) {
    let full = AppModel(store: Store(directory: data.appending(path: "full")))
    full.store.words = [
      WordEntry(written: "Priya Raman"),
      WordEntry(written: "Kubernetes", heard: ["cooper netties", "kuber nets"]),
      WordEntry(written: "sam@example.com", heard: ["my email"]),
      WordEntry(written: "Thanks,\nSam", heard: ["sign off"]),
    ]
    for text in [
      "Can we move the review to Thursday afternoon?",
      "The draft looks good. I left two comments on the second section, mostly about the order of the steps, and one question about where the numbers came from.",
      "Running ten minutes late, start without me.",
    ].reversed() {
      full.store.remember(text, raw: "Um, " + text)
    }
    let empty = AppModel(store: Store(directory: data.appending(path: "empty")))
    let off = AppModel(store: Store(directory: data.appending(path: "off")))
    off.store.keepHistory = false
    let trouble = AppModel(store: Store(directory: data.appending(path: "trouble")))
    trouble.engineProblem = "The speech model isn't on this Mac yet."

    let setup = MainPreview(microphone: true, accessibility: false, globeKeyBusy: true)
    let ready = MainPreview()
    let states: [(String, AppModel, MainSection, MainPreview, String?)] = [
      ("history-filled", full, .history, ready, nil),
      ("history-empty", empty, .history, ready, nil),
      ("history-off", off, .history, ready, nil),
      ("history-setup", trouble, .history, setup, nil),
      ("words-filled", full, .words, ready, nil),
      ("words-empty", empty, .words, ready, nil),
      ("settings-ready", full, .settings, ready, nil),
      ("settings-setup", full, .settings, setup, "Apple Intelligence is turned off, so Light cleanup is used."),
    ]
    for (name, model, section, preview, reason) in states {
      for (scheme, appearance) in schemes {
        let content = NSHostingController(
          rootView: MainView(
            model: model, smartUnavailableReason: reason, drafts: WordDrafts(store: model.store),
            section: section, preview: preview))
        content.sceneBridgingOptions = [.title, .toolbars]
        content.sizingOptions = []
        let size = NSSize(width: 780, height: 600)
        let window = ParkedWindow(
          contentRect: NSRect(origin: .zero, size: size),
          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.appearance = NSAppearance(named: appearance)
        window.contentViewController = content
        window.setContentSize(size)
        // The sidebar only draws in an ordered-in window, so park it far outside every display.
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        // The frame view, so the title bar and toolbar are in the picture.
        let view = content.view.superview ?? content.view
        write(view, to: directory.appending(path: "\(name)-\(scheme).png"))
        window.orderOut(nil)
        window.contentViewController = nil
      }
    }
  }

  /// Glass is drawn by the window server, so a flat window colour stands in for it, and the sidebar
  /// list (skipped along with its glass) is drawn on top with a plain selection highlight.
  private static func addMaterials(behind bitmap: NSBitmapImageRep, of view: NSView) {
    let size = view.bounds.size
    guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    // Painted underneath what is already there.
    context.compositingOperation = .destinationOver
    NSColor.windowBackgroundColor.setFill()
    NSRect(origin: .zero, size: size).fill(using: .destinationOver)
    context.compositingOperation = .sourceOver

    let list = tables(in: view).min { $0.convert($0.bounds, to: view).minX < $1.convert($1.bounds, to: view).minX }
    guard let list, list.convert(list.bounds, to: view).minX < 40,
      let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds)
    else { return }
    func place(_ rect: NSRect) -> NSRect {
      var rect = list.convert(rect, to: view)
      if view.isFlipped { rect.origin.y = size.height - rect.maxY }
      return rect
    }
    if list.selectedRow >= 0 {
      NSColor.quaternaryLabelColor.setFill()
      let row = place(list.rect(ofRow: list.selectedRow)).insetBy(dx: 10, dy: 0)
      NSBezierPath(roundedRect: row, xRadius: 8, yRadius: 8).fill()
    }
    list.selectionHighlightStyle = .none
    // Without the glass behind it, vibrant text comes out unreadable in dark mode.
    list.appearance = view.window?.appearance
    list.cacheDisplay(in: list.bounds, to: rows)
    // The rows are monochrome, so recolour them with the label colour for this appearance.
    if let tint = NSGraphicsContext(bitmapImageRep: rows) {
      NSGraphicsContext.current = tint
      NSColor.labelColor.setFill()
      NSRect(origin: .zero, size: rows.size).fill(using: .sourceAtop)
      NSGraphicsContext.current = context
    }
    rows.draw(
      in: place(list.bounds), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
  }

  private static func tables(in view: NSView) -> [NSTableView] {
    if let table = view as? NSTableView { return [table] }
    return view.subviews.flatMap { tables(in: $0) }
  }

  private static func write(_ view: NSView, to url: URL) {
    view.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: .now.addingTimeInterval(0.4))
    let size = view.bounds.size
    guard
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return }
    bitmap.size = size
    view.effectiveAppearance.performAsCurrentDrawingAppearance {
      view.cacheDisplay(in: view.bounds, to: bitmap)
      if view.window?.styleMask.contains(.titled) == true { addMaterials(behind: bitmap, of: view) }
    }
    do {
      guard let png = bitmap.representation(using: .png, properties: [:]) else { return }
      try png.write(to: url)
      print(url.path)
    } catch {
      print("Couldn't write \(url.path): \(error.localizedDescription)")
    }
  }
}

/// AppKit normally pulls titled windows back onto a display.
private final class ParkedWindow: NSWindow {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
