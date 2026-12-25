import AppKit

// The app icon: an ü whose dots are two keys. swift scripts/make_icon.swift
// Full-bleed 1024 pt; iOS cuts the corners. Dark and tinted versions go on the system's own background.
let folder = "Umlaut/Assets.xcassets/AppIcon.appiconset"

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func draw(_ name: String, background: CGColor?, letter: CGColor, dots: CGColor) throws {
    let info = background == nil ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
    let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue)!
    if let background { context.setFillColor(background); context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024)) }
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)

    let left: CGFloat = 347, right: CGFloat = 677, middle: CGFloat = 512, radius: CGFloat = 165, stroke: CGFloat = 136
    context.setStrokeColor(letter)
    context.setLineWidth(stroke)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: left, y: 476))
    context.addLine(to: CGPoint(x: left, y: 606))
    context.addArc(center: CGPoint(x: middle, y: 606), radius: radius, startAngle: .pi, endAngle: 0, clockwise: true)
    context.addLine(to: CGPoint(x: right, y: 476))
    context.strokePath()

    let key: CGFloat = 156
    context.setFillColor(dots)
    for x in [left, right] {
        context.addPath(CGPath(roundedRect: CGRect(x: x - key / 2, y: 186, width: key, height: key), cornerWidth: 44, cornerHeight: 44, transform: nil))
    }
    context.fillPath()
    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(folder)/\(name).png"))
}

try draw("AppIcon", background: color(0x0A6CFF), letter: color(0xFFFFFF), dots: color(0xFFFFFF))
try draw("AppIcon-Dark", background: nil, letter: color(0xFFFFFF), dots: color(0x2E86FF))
try draw("AppIcon-Tinted", background: color(0x000000), letter: color(0xFFFFFF), dots: color(0xB8B8B8))
