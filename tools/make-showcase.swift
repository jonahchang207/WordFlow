// Draws brand/iphone.png and brand/stats.png. Run ios/screenshots.sh first, then: swift tools/make-showcase.swift
// The numbers come from tools/speech-bench.swift and from `--transcribe <91 s recording> smart live` on an M1.
import AppKit

let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let shots = root.appending(path: "build/ios/screens"), brand = root.appending(path: "brand")
func color(_ hex: UInt32, _ alpha: Double = 1) -> NSColor {
  NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
}
let cream = color(0xf4f1e6), amber = color(0xf2c14e), top = color(0x1f5c50), bottom = color(0x0c2b29)

func font(_ size: Double, _ weight: NSFont.Weight) -> NSFont {
  let plain = NSFont.systemFont(ofSize: size, weight: weight)
  return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
}

func text(_ string: String, _ font: NSFont, _ color: NSColor, centre x: Double, top y: Double, width: Double) {
  let style = NSMutableParagraphStyle()
  style.alignment = .center
  let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
  let height = line.boundingRect(with: NSSize(width: width, height: 1000), options: .usesLineFragmentOrigin).height
  line.draw(with: NSRect(x: x - width / 2, y: y - height, width: width, height: height), options: .usesLineFragmentOrigin)
}

func draw(_ name: String, _ width: Int, _ height: Int, _ body: () throws -> Void) throws {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  NSGraphicsContext.current?.imageInterpolation = .high
  let card = NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: height), xRadius: 48, yRadius: 48)
  card.addClip()
  NSGradient(starting: top, ending: bottom)!.draw(in: card, angle: -90)
  try body()
  try bitmap.representation(using: .png, properties: [:])!.write(to: brand.appending(path: name))
}

let phones = [
  ("listening", "Tap and talk, in any app"), ("typed", "Clean text at your cursor"),
  ("history", "Every dictation, searchable"), ("words", "Your names and shortcuts"),
]
try draw("iphone.png", 2400, 1330) {
  let width = 480.0, height = width * 2622 / 1206, gap = (2400 - 4 * width) / 5
  for (index, (file, caption)) in phones.enumerated() {
    guard let shot = NSImage(contentsOf: shots.appending(path: file + ".png")) else { fatalError("run ios/screenshots.sh first") }
    let frame = NSRect(x: gap + Double(index) * (width + gap), y: 60, width: width, height: height)
    color(0x050f0e).setFill()
    NSBezierPath(roundedRect: frame.insetBy(dx: -11, dy: -11), xRadius: 83, yRadius: 83).fill()
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: frame, xRadius: 72, yRadius: 72).addClip()
    shot.draw(in: frame)
    NSGraphicsContext.restoreGraphicsState()
    NSColor.black.setFill()
    NSBezierPath(roundedRect: NSRect(x: frame.midX - 73, y: frame.maxY - 60, width: 146, height: 43), xRadius: 21.5, yRadius: 21.5).fill()
    text(caption, font(37, .semibold), cream, centre: frame.midX, top: 1270, width: width + gap)
  }
}

let stats = [
  ("99%", "of words right when\ntalking very fast"), ("98%", "of words right when\nwhispering fast"),
  ("0.2 s", "wait after talking\nfor 91 seconds"), ("0", "recordings or words\nsent anywhere"),
]
try draw("stats.png", 2400, 470) {
  for (index, (number, label)) in stats.enumerated() {
    let x = 300 + Double(index) * 600
    text(number, font(136, .bold), amber, centre: x, top: 400, width: 580)
    text(label, font(42, .medium), cream, centre: x, top: 215, width: 560)
    if index > 0 {
      cream.withAlphaComponent(0.15).setFill()
      NSBezierPath(rect: NSRect(x: x - 301, y: 90, width: 2, height: 290)).fill()
    }
  }
}
