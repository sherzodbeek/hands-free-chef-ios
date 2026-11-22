// Renders the 1024x1024 app icon: warm orange gradient with a white raised hand
// and a small fork & knife. Run from the repository root:
//   swift scripts/generate_app_icon.swift
import AppKit

let size = 1024
let output = URL(fileURLWithPath: "recipe-gesture/Assets.xcassets/AppIcon.appiconset/AppIcon.png")

// Opaque RGB (no alpha channel), as required for the App Store icon.
guard let cgContext = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
) else {
    fatalError("Could not create bitmap context")
}
NSGraphicsContext.current = NSGraphicsContext(cgContext: cgContext, flipped: false)
let canvas = NSRect(x: 0, y: 0, width: size, height: size)

let gradient = NSGradient(
    starting: NSColor(calibratedRed: 1.00, green: 0.62, blue: 0.20, alpha: 1),
    ending: NSColor(calibratedRed: 0.89, green: 0.30, blue: 0.10, alpha: 1)
)!
gradient.draw(in: canvas, angle: -60)

func drawSymbol(_ name: String, pointSize: CGFloat, center: NSPoint, alpha: CGFloat) {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.white.withAlphaComponent(alpha)]))
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
        fatalError("Missing SF Symbol \(name)")
    }
    let rect = NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
                      width: image.size.width, height: image.size.height)
    image.draw(in: rect)
}

drawSymbol("hand.raised.fill", pointSize: 520, center: NSPoint(x: 512, y: 540), alpha: 1)
drawSymbol("fork.knife", pointSize: 150, center: NSPoint(x: 790, y: 200), alpha: 0.9)

NSGraphicsContext.current = nil
guard let image = cgContext.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
    fatalError("PNG encoding failed")
}
try png.write(to: output)
print("Wrote \(output.path)")
