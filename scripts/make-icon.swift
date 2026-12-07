import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make-icon.swift <output.png>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024
let rect = CGRect(x: 0, y: 0, width: size, height: size)

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
          data: nil,
          width: size,
          height: size,
          bitsPerComponent: 8,
          bytesPerRow: 0,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
else {
    fputs("Failed to create graphics context\n", stderr)
    exit(1)
}

// Rounded-square macOS icon background with deep slate gradient
let inset: CGFloat = 64
let iconRect = rect.insetBy(dx: inset, dy: inset)
let cornerRadius: CGFloat = 200
let bgPath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.10, green: 0.15, blue: 0.20, alpha: 1.0),
    CGColor(red: 0.05, green: 0.08, blue: 0.12, alpha: 1.0),
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: CGFloat(size)),
        end: CGPoint(x: CGFloat(size), y: 0),
        options: []
    )
}

// Isometric stacked strata layers (bedrock -> deepslate -> stone -> grass)
struct Layer {
    let yOffset: CGFloat
    let thickness: CGFloat
    let top: CGColor
    let left: CGColor
    let right: CGColor
}

let layers: [Layer] = [
    Layer(
        yOffset: 240,
        thickness: 86,
        top: CGColor(red: 0.26, green: 0.29, blue: 0.34, alpha: 1.0),
        left: CGColor(red: 0.19, green: 0.21, blue: 0.26, alpha: 1.0),
        right: CGColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1.0)
    ),
    Layer(
        yOffset: 365,
        thickness: 96,
        top: CGColor(red: 0.45, green: 0.49, blue: 0.54, alpha: 1.0),
        left: CGColor(red: 0.35, green: 0.39, blue: 0.44, alpha: 1.0),
        right: CGColor(red: 0.27, green: 0.30, blue: 0.35, alpha: 1.0)
    ),
    Layer(
        yOffset: 505,
        thickness: 96,
        top: CGColor(red: 0.62, green: 0.45, blue: 0.31, alpha: 1.0),
        left: CGColor(red: 0.49, green: 0.34, blue: 0.23, alpha: 1.0),
        right: CGColor(red: 0.38, green: 0.26, blue: 0.17, alpha: 1.0)
    ),
    Layer(
        yOffset: 645,
        thickness: 78,
        top: CGColor(red: 0.36, green: 0.75, blue: 0.43, alpha: 1.0),
        left: CGColor(red: 0.27, green: 0.59, blue: 0.34, alpha: 1.0),
        right: CGColor(red: 0.20, green: 0.46, blue: 0.26, alpha: 1.0)
    ),
]

let cx: CGFloat = 512
let halfW: CGFloat = 310
let halfH: CGFloat = 148

for layer in layers {
    let topCenterY = layer.yOffset + layer.thickness
    let topPt = CGPoint(x: cx, y: topCenterY + halfH)
    let rightPt = CGPoint(x: cx + halfW, y: topCenterY)
    let bottomPt = CGPoint(x: cx, y: topCenterY - halfH)
    let leftPt = CGPoint(x: cx - halfW, y: topCenterY)

    let rightLow = CGPoint(x: rightPt.x, y: rightPt.y - layer.thickness)
    let bottomLow = CGPoint(x: bottomPt.x, y: bottomPt.y - layer.thickness)
    let leftLow = CGPoint(x: leftPt.x, y: leftPt.y - layer.thickness)

    // Left face
    ctx.setFillColor(layer.left)
    ctx.beginPath()
    ctx.move(to: leftPt)
    ctx.addLine(to: bottomPt)
    ctx.addLine(to: bottomLow)
    ctx.addLine(to: leftLow)
    ctx.closePath()
    ctx.fillPath()

    // Right face
    ctx.setFillColor(layer.right)
    ctx.beginPath()
    ctx.move(to: bottomPt)
    ctx.addLine(to: rightPt)
    ctx.addLine(to: rightLow)
    ctx.addLine(to: bottomLow)
    ctx.closePath()
    ctx.fillPath()

    // Top face
    ctx.setFillColor(layer.top)
    ctx.beginPath()
    ctx.move(to: topPt)
    ctx.addLine(to: rightPt)
    ctx.addLine(to: bottomPt)
    ctx.addLine(to: leftPt)
    ctx.closePath()
    ctx.fillPath()
}

// Compass waypoint dot on top stratum
let markerCenter = CGPoint(x: cx, y: 723)
ctx.setFillColor(CGColor(red: 1.0, green: 0.85, blue: 0.28, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: markerCenter.x - 36, y: markerCenter.y - 24, width: 72, height: 48))
ctx.setFillColor(CGColor(red: 0.12, green: 0.16, blue: 0.20, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: markerCenter.x - 14, y: markerCenter.y - 9, width: 28, height: 18))

ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to render image\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

do {
    try pngData.write(to: URL(fileURLWithPath: outputPath))
} catch {
    fputs("Failed to write PNG: \(error)\n", stderr)
    exit(1)
}
