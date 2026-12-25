import AppKit

// The App Store pictures: a screenshot in a plain frame under a headline.
// swift scripts/store_shot.swift <screenshot.png> <out.png> <headline, | breaks the line> [x,y,w,h: part to magnify, as shares from the top left]
let arguments = CommandLine.arguments
guard arguments.count >= 4, let shot = NSImage(contentsOfFile: arguments[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("usage: store_shot.swift <screenshot> <out> <headline> [part]"); exit(64)
}
let width = CGFloat(shot.width), height = CGFloat(shot.height)
let isTablet = width / height > 0.6
let headline = arguments[3].replacingOccurrences(of: "|", with: "\n")
let background = NSColor(srgbRed: 0.04, green: 0.357, blue: 1, alpha: 1)

let context = CGContext(data: nil, width: shot.width, height: shot.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
background.setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()

let scale: CGFloat = isTablet ? 0.75 : 0.8
let bezel = width * (isTablet ? 0.012 : 0.0135)
let screen = NSRect(x: (width - width * scale) / 2, y: isTablet ? height * 0.035 : -height * 0.012, width: width * scale, height: height * scale)
let radius = width * scale * (isTablet ? 0.03 : 0.141)
NSColor.black.setFill()
NSBezierPath(roundedRect: screen.insetBy(dx: -bezel, dy: -bezel), xRadius: radius + bezel, yRadius: radius + bezel).fill()
context.saveGState()
NSBezierPath(roundedRect: screen, xRadius: radius, yRadius: radius).addClip()
context.interpolationQuality = .high
context.draw(shot, in: screen)
context.restoreGState()

if arguments.count > 4 {
    let part = arguments[4].split(separator: ",").map { CGFloat(Double($0)!) }
    let piece = shot.cropping(to: CGRect(x: part[0] * width, y: part[1] * height, width: part[2] * width, height: part[3] * height))!
    let wide = width * (isTablet ? 0.86 : 0.94), tall = wide * CGFloat(piece.height) / CGFloat(piece.width)
    let frame = NSRect(x: (width - wide) / 2, y: screen.maxY - (part[1] + part[3]) * screen.height + tall * 0.06, width: wide, height: tall)
    let edge = NSBezierPath(roundedRect: frame, xRadius: tall * 0.28, yRadius: tall * 0.28)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -width * 0.008), blur: width * 0.04, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    NSColor.white.setFill()
    edge.fill()
    context.restoreGState()
    context.saveGState()
    edge.addClip()
    context.draw(piece, in: frame)
    context.restoreGState()
}

let style = NSMutableParagraphStyle()
style.alignment = .center
style.lineHeightMultiple = 0.98
let size = width * (isTablet ? 0.062 : 0.085)
let text = NSAttributedString(string: headline, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: style, .kern: -size * 0.018])
let room = NSRect(x: width * 0.05, y: screen.maxY + bezel, width: width * 0.9, height: height - screen.maxY - bezel)
let needed = text.boundingRect(with: room.size, options: .usesLineFragmentOrigin).height
text.draw(with: NSRect(x: room.minX, y: room.minY + (room.height - needed) / 2 - height * 0.004, width: room.width, height: needed), options: .usesLineFragmentOrigin)

let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[2]))
