// Draws the application icon at every size macOS asks for and writes Resources/AppIcon/Revue.iconset.
// Run it with `swift scripts/make-icon.swift` after changing the drawing; build.sh turns the iconset into
// an icns. The icon is code because there is no design tool on this machine and a drawing can be reviewed.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// Everything is drawn on a 1024 point canvas with the origin at the top left, then scaled.
func draw(in context: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)

    // The plate: the size and corner macOS icons use, with room around it for the shadow.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: color(0x000000, alpha: 0.35))
    context.addPath(shape)
    context.setFillColor(color(0x1B2040))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shape)
    context.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let gradient = CGGradient(colorsSpace: space, colors: [color(0x39407F), color(0x161A36)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    context.restoreGState()

    // A diff: an added line, a removed line, a line left alone.
    func bar(_ rect: CGRect, _ fill: CGColor) {
        context.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
        context.setFillColor(fill)
        context.fillPath()
    }
    bar(CGRect(x: 232, y: 286, width: 560, height: 104), color(0x3FCF7C))
    bar(CGRect(x: 232, y: 460, width: 392, height: 104), color(0xF2596B))
    bar(CGRect(x: 232, y: 634, width: 250, height: 104), color(0xFFFFFF, alpha: 0.32))

    // The verdict: an approval.
    let badge = CGRect(x: 556, y: 540, width: 268, height: 268)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -6 * scale), blur: 18 * scale, color: color(0x000000, alpha: 0.35))
    context.setFillColor(color(0xFFFFFF))
    context.fillEllipse(in: badge)
    context.restoreGState()
    context.setStrokeColor(color(0x2F6BEA))
    context.setLineWidth(40)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 628, y: 680))
    context.addLine(to: CGPoint(x: 676, y: 728))
    context.addLine(to: CGPoint(x: 756, y: 626))
    context.strokePath()
}

func png(pixels: Int, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    draw(in: context, pixels: pixels)
    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = root.appending(path: "Resources/AppIcon/Revue.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try png(pixels: points, to: iconset.appending(path: "icon_\(points)x\(points).png"))
    try png(pixels: points * 2, to: iconset.appending(path: "icon_\(points)x\(points)@2x.png"))
}
print(iconset.path)
