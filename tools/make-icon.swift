// Draws WordFlow's app icon: a voice on the left settling into a text cursor.
// Usage: swift tools/make-icon.swift <output.iconset>
import AppKit

let output = URL(filePath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
    blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func render(_ pixels: Int) -> Data {
  let ctx = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)

  // macOS icon grid: an 824pt rounded square centred on the 1024pt canvas.
  let body = CGRect(x: 100, y: 100, width: 824, height: 824)
  let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
  ctx.addPath(shape)
  ctx.setFillColor(color(0x17463f))
  ctx.fillPath()
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(shape)
  ctx.clip()
  let ground = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
    colors: [color(0x1f5c50), color(0x0c2b29)] as CFArray, locations: [0, 1])!
  ctx.drawLinearGradient(ground, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
  ctx.restoreGState()

  func pill(_ rect: CGRect, _ fill: CGColor) {
    let radius = min(rect.width, rect.height) / 2
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(fill)
    ctx.fillPath()
  }
  for (x, height) in [(250.0, 130.0), (352.0, 300.0), (454.0, 430.0), (556.0, 220.0)] {
    pill(CGRect(x: x - 29, y: 512 - height / 2, width: 58, height: height), color(0xf4f1e6))
  }

  // The cursor: a stem with a short cap at each end.
  let amber = color(0xf2c14e)
  pill(CGRect(x: 702, y: 292, width: 44, height: 440), amber)
  for y in [714.0, 270.0] {
    pill(CGRect(x: 658, y: y, width: 132, height: 40), amber)
  }

  // A faint top edge catching the light.
  ctx.addPath(shape)
  ctx.setStrokeColor(color(0xffffff, 0.12))
  ctx.setLineWidth(3)
  ctx.strokePath()

  return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

for (name, pixels) in [
  ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
  ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024),
] {
  try render(pixels).write(to: output.appending(path: "icon_\(name).png"))
}
