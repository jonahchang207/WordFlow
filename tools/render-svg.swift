// Renders brand/*.svg to PNG next to them. Usage: swift tools/render-svg.swift
import AppKit

let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "brand")
for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
where file.pathExtension == "svg" {
  guard let image = NSImage(contentsOf: file) else { fatalError("can't read \(file.lastPathComponent)") }
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(image.size.width), pixelsHigh: Int(image.size.height), bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  image.draw(in: NSRect(origin: .zero, size: image.size))
  try bitmap.representation(using: .png, properties: [:])!
    .write(to: file.deletingPathExtension().appendingPathExtension("png"))
}
