// Makes the 1024 px app icon master from a square logo: the logo clipped to the macOS icon
// shape (824 px rounded square, the standard grid) inside a transparent margin.
// Usage: swift Scripts/make-icon.swift <logo image> <output.png>
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let logo = NSImage(contentsOfFile: arguments[1]) else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <logo image> <output.png>\n".utf8))
    exit(1)
}

let canvas = 1024
let side: CGFloat = 824
let cornerRadius: CGFloat = 185

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
) else { exit(1) }
bitmap.size = NSSize(width: canvas, height: canvas)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSGraphicsContext.current?.imageInterpolation = .high
let body = NSRect(x: (CGFloat(canvas) - side) / 2, y: (CGFloat(canvas) - side) / 2, width: side, height: side)
NSBezierPath(roundedRect: body, xRadius: cornerRadius, yRadius: cornerRadius).addClip()
logo.draw(in: body)
NSGraphicsContext.restoreGraphicsState()

guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(filePath: arguments[2]))
