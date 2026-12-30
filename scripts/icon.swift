// Draw each icon size directly into its own pixel buffer.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let mint = CGColor(red: 0.41, green: 0.98, blue: 0.77, alpha: 1)
let orange = CGColor(red: 1, green: 0.66, blue: 0.38, alpha: 1)

// Each ICNS record has a four-byte type and a big-endian length including the header.
func record(_ identifier: String, _ data: Data) -> Data {
    var length = UInt32(data.count + 8).bigEndian
    return Data(identifier.utf8) + withUnsafeBytes(of: &length) { Data($0) } + data
}
var icons = Data()
for (size, ordinary, retina) in [(16, "icp4", "ic11"), (32, "icp5", "ic12"),
                                  (128, "ic07", "ic13"), (256, "ic08", "ic14"), (512, "ic09", "ic10")] {
    for scale in [1, 2] {
        let pixels = size * scale, factor = CGFloat(pixels) / 1024
        let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: factor, y: factor)
        let plate = CGPath(roundedRect: CGRect(x: 98, y: 98, width: 828, height: 828),
                           cornerWidth: 192, cornerHeight: 192, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12 * factor), blur: 26 * factor,
                      color: CGColor(gray: 0, alpha: 0.42))
        ctx.addPath(plate)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(plate)
        ctx.clip()
        let colors = [CGColor(red: 0.16, green: 0.20, blue: 0.23, alpha: 1),
                      CGColor(red: 0.04, green: 0.045, blue: 0.066, alpha: 1)]
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 220, y: 915),
                               end: CGPoint(x: 660, y: 90), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.addPath(plate)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.2))
        ctx.setLineWidth(9)
        ctx.strokePath()
        let island = CGPath(roundedRect: CGRect(x: 194, y: 372, width: 636, height: 280),
                            cornerWidth: 140, cornerHeight: 140, transform: nil)
        ctx.addPath(island)
        ctx.setFillColor(CGColor(gray: 0.025, alpha: 1))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.85))
        ctx.setLineWidth(28)
        ctx.drawPath(using: .fillStroke)
        ctx.setStrokeColor(mint)
        ctx.setLineWidth(41)
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: 352, y: 512), radius: 70,
                   startAngle: .pi * 0.47, endAngle: .pi * 2.02, clockwise: false)
        ctx.strokePath()
        ctx.setStrokeColor(orange)
        for (x, length) in [(566, 45), (632, 131), (698, 76)] {
            ctx.move(to: CGPoint(x: x, y: 512 - length / 2))
            ctx.addLine(to: CGPoint(x: x, y: 512 + length / 2))
        }
        ctx.strokePath()
        let png = NSMutableData()
        let output = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, ctx.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(output), "Unable to write icon")
        icons.append(record(scale == 2 ? retina : ordinary, png as Data))
    }
}
let container = record("icns", icons)
try container.write(to: destination, options: .atomic)
