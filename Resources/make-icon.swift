// Draws the app icon. Usage: swift make-icon.swift <folder.iconset> <folder for the web page>
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
}

/// The rounded square of macOS icons: its corners bend gradually, unlike those of a plain rounded rectangle.
func plate(_ rect: CGRect) -> CGPath {
    let r = rect.width * 0.225
    let path = CGMutablePath()
    for quarter in 0..<4 {
        let turn = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: CGFloat(quarter) * .pi / 2)
        func p(_ fromRight: CGFloat, _ fromTop: CGFloat) -> CGPoint {
            CGPoint(x: rect.width / 2 - fromRight * r, y: rect.width / 2 - fromTop * r).applying(turn)
        }
        if quarter == 0 { path.move(to: p(0, 1.528665)) } else { path.addLine(to: p(0, 1.528665)) }
        path.addCurve(to: p(0.074911, 0.631494), control1: p(0, 1.088493), control2: p(0, 0.868407))
        path.addCurve(to: p(0.631494, 0.074911), control1: p(0.169060, 0.372824), control2: p(0.372824, 0.169060))
        path.addCurve(to: p(1.528665, 0), control1: p(0.868407, 0), control2: p(1.088493, 0))
    }
    path.closeSubpath()
    return path
}

/// The letter L, which is a window with its list at the left and its terminal below, and in the room it leaves a line that goes and one that comes.
struct Drawing {
    /// The length of a side of the icon, and the room around the plate.
    var units: CGFloat, inset: CGFloat
    var letter: CGRect, stroke: CGFloat
    /// The radius of the two ends, and how far the bend reaches at its outer and its inner side.
    var end: CGFloat, outerBend: CGFloat, innerBend: CGFloat
    var removed: CGRect, added: CGRect
}

let detailed = Drawing(units: 1024, inset: 100, letter: CGRect(x: 212, y: 212, width: 600, height: 600), stroke: 124, end: 48, outerBend: 130, innerBend: 60,
                       removed: CGRect(x: 411, y: 340, width: 193, height: 73), added: CGRect(x: 411, y: 483, width: 334, height: 73))

/// Units are points at 32 pt; every line is on whole pixels there.
let simple = Drawing(units: 32, inset: 3, letter: CGRect(x: 7, y: 7, width: 18, height: 18), stroke: 4, end: 1.5, outerBend: 4, innerBend: 2,
                     removed: CGRect(x: 13, y: 11, width: 6, height: 2), added: CGRect(x: 13, y: 15, width: 10, height: 2))

/// Units are points at 16 pt, where macOS leaves a smaller margin.
let tiny = Drawing(units: 16, inset: 1, letter: CGRect(x: 3, y: 3, width: 10, height: 10), stroke: 2, end: 0.5, outerBend: 2, innerBend: 1,
                   removed: CGRect(x: 7, y: 5, width: 3, height: 1), added: CGRect(x: 7, y: 8, width: 5, height: 1))

/// Its bend is gradual, as the corners of the plate are.
func letter(_ drawing: Drawing) -> CGPath {
    let box = drawing.letter, right = box.minX + drawing.stroke, top = box.maxY - drawing.stroke, tight: CGFloat = 0.36
    let outer = drawing.outerBend, inner = drawing.innerBend, path = CGMutablePath()
    path.move(to: CGPoint(x: box.minX, y: box.maxY - outer))
    path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: right, y: box.minY), radius: drawing.end)
    path.addArc(tangent1End: CGPoint(x: right, y: box.minY), tangent2End: CGPoint(x: right, y: top), radius: drawing.end)
    path.addLine(to: CGPoint(x: right, y: top - inner))
    path.addCurve(to: CGPoint(x: right + inner, y: top), control1: CGPoint(x: right, y: top - inner * tight), control2: CGPoint(x: right + inner * tight, y: top))
    path.addArc(tangent1End: CGPoint(x: box.maxX, y: top), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: drawing.end)
    path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY), radius: drawing.end)
    path.addLine(to: CGPoint(x: box.minX + outer, y: box.maxY))
    path.addCurve(to: CGPoint(x: box.minX, y: box.maxY - outer), control1: CGPoint(x: box.minX + outer * tight, y: box.maxY), control2: CGPoint(x: box.minX, y: box.maxY - outer * tight))
    path.closeSubpath()
    return path
}

/// `isFull`: without margins and corners, for phones, which cut their icons themselves.
func icon(points: Int, pixels: Int, isFull: Bool = false) -> CGImage {
    let drawing = points == 16 ? tiny : points == 32 ? simple : detailed
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / drawing.units, side = drawing.units - 2 * drawing.inset
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    let frame = isFull ? CGRect(x: 0, y: 0, width: drawing.units, height: drawing.units) : CGRect(x: drawing.inset, y: drawing.inset, width: side, height: side)
    context.addPath(isFull ? CGPath(rect: frame, transform: nil) : plate(frame))
    context.setFillColor(color(0x1A1B20))
    context.fillPath()

    context.addPath(letter(drawing))
    context.setFillColor(color(0xEE4F93))
    context.fillPath()

    for (line, fill) in [(drawing.removed, 0xFF5D6C), (drawing.added, 0x3DD37F)] as [(CGRect, UInt32)] {
        context.setFillColor(color(fill))
        // Round ends need more pixels than there are.
        if pixels > 32 { context.addPath(CGPath(roundedRect: line, cornerWidth: line.height / 2, cornerHeight: line.height / 2, transform: nil)) } else { context.addRect(line) }
        context.fillPath()
    }
    return context.makeImage()!
}

guard CommandLine.arguments.count == 3 else {
    print("Usage: swift make-icon.swift <folder.iconset> <folder for the web page>")
    exit(1)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func write(_ image: CGImage, _ file: URL) {
    let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Could not write \(file.path)") }
}
for points in [16, 32, 128, 256, 512] {
    for (pixels, suffix) in [(points, ""), (points * 2, "@2x")] {
        write(icon(points: points, pixels: pixels), folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
let web = URL(fileURLWithPath: CommandLine.arguments[2])
write(icon(points: 512, pixels: 192, isFull: true), web.appendingPathComponent("remote.png"))
write(icon(points: 512, pixels: 512, isFull: true), web.appendingPathComponent("remote-512.png"))
