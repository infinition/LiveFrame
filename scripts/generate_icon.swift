#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let outPNG = args.count > 1 ? args[1] : "icon_1024.png"

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create CGContext")
}

let rect = CGRect(x: 0, y: 0, width: size, height: size)
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Outer macOS squircle background
let insetRect = rect.insetBy(dx: 72, dy: 72)
let bgPath = CGPath(roundedRect: insetRect, cornerWidth: 196, cornerHeight: 196, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let bgColors = [
    CGColor(red: 0.13, green: 0.15, blue: 0.23, alpha: 1.0),
    CGColor(red: 0.06, green: 0.08, blue: 0.13, alpha: 1.0)
] as CFArray
if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: 0, y: CGFloat(size)),
        end: CGPoint(x: CGFloat(size), y: 0),
        options: []
    )
}
ctx.restoreGState()

// Subtle outer hairline border
ctx.saveGState()
ctx.addPath(bgPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

// Back stacked widget card (gives depth like a photo stack)
let backCard = CGRect(x: 226, y: 214, width: 616, height: 556)
let backPath = CGPath(roundedRect: backCard, cornerWidth: 74, cornerHeight: 74, transform: nil)
ctx.saveGState()
ctx.addPath(backPath)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
ctx.fillPath()
ctx.addPath(backPath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
ctx.setLineWidth(4)
ctx.strokePath()
ctx.restoreGState()

// Main foreground desktop widget photo frame
let frameRect = CGRect(x: 182, y: 256, width: 616, height: 556)
let framePath = CGPath(roundedRect: frameRect, cornerWidth: 74, cornerHeight: 74, transform: nil)

ctx.saveGState()
ctx.addPath(framePath)
ctx.clip()

// Warm golden-hour dusk sky gradient inside photo frame
let skyColors = [
    CGColor(red: 0.24, green: 0.36, blue: 0.64, alpha: 1.0),
    CGColor(red: 0.85, green: 0.48, blue: 0.42, alpha: 1.0),
    CGColor(red: 0.98, green: 0.78, blue: 0.45, alpha: 1.0)
] as CFArray
if let skyGrad = CGGradient(colorsSpace: colorSpace, colors: skyColors, locations: [0.0, 0.58, 1.0]) {
    ctx.drawLinearGradient(
        skyGrad,
        start: CGPoint(x: frameRect.midX, y: frameRect.maxY),
        end: CGPoint(x: frameRect.midX, y: frameRect.minY),
        options: []
    )
}

// Soft sun glow
let sunCenter = CGPoint(x: frameRect.minX + 420, y: frameRect.minY + 265)
let sunColors = [
    CGColor(red: 1.0, green: 0.96, blue: 0.82, alpha: 0.95),
    CGColor(red: 1.0, green: 0.84, blue: 0.50, alpha: 0.30),
    CGColor(red: 1.0, green: 0.72, blue: 0.35, alpha: 0.0)
] as CFArray
if let sunGrad = CGGradient(colorsSpace: colorSpace, colors: sunColors, locations: [0.0, 0.45, 1.0]) {
    ctx.drawRadialGradient(
        sunGrad,
        startCenter: sunCenter,
        startRadius: 0,
        endCenter: sunCenter,
        endRadius: 185,
        options: []
    )
}

// Distant silhouette hill
ctx.setFillColor(CGColor(red: 0.16, green: 0.17, blue: 0.28, alpha: 0.72))
ctx.move(to: CGPoint(x: frameRect.minX - 20, y: frameRect.minY))
ctx.addLine(to: CGPoint(x: frameRect.minX - 20, y: frameRect.minY + 210))
ctx.addQuadCurve(
    to: CGPoint(x: frameRect.maxX + 20, y: frameRect.minY + 185),
    control: CGPoint(x: frameRect.minX + 280, y: frameRect.minY + 340)
)
ctx.addLine(to: CGPoint(x: frameRect.maxX + 20, y: frameRect.minY))
ctx.closePath()
ctx.fillPath()

// Foreground silhouette hill
ctx.setFillColor(CGColor(red: 0.09, green: 0.11, blue: 0.18, alpha: 0.92))
ctx.move(to: CGPoint(x: frameRect.minX - 20, y: frameRect.minY))
ctx.addLine(to: CGPoint(x: frameRect.minX - 20, y: frameRect.minY + 135))
ctx.addQuadCurve(
    to: CGPoint(x: frameRect.maxX + 20, y: frameRect.minY + 160),
    control: CGPoint(x: frameRect.minX + 430, y: frameRect.minY + 285)
)
ctx.addLine(to: CGPoint(x: frameRect.maxX + 20, y: frameRect.minY))
ctx.closePath()
ctx.fillPath()

// Top-left Live Photo concentric indicator pill
let badgeRect = CGRect(x: frameRect.minX + 44, y: frameRect.maxY - 122, width: 120, height: 74)
let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 37, cornerHeight: 37, transform: nil)
ctx.setFillColor(CGColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.42))
ctx.addPath(badgePath)
ctx.fillPath()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
ctx.setLineWidth(3)
ctx.addPath(badgePath)
ctx.strokePath()

// Live Photo concentric rings inside pill
let ringCenter = CGPoint(x: badgeRect.midX, y: badgeRect.midY)
ctx.setStrokeColor(CGColor(red: 1.0, green: 0.95, blue: 0.72, alpha: 0.96))
ctx.setLineWidth(4.5)
ctx.addArc(center: ringCenter, radius: 11, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()

ctx.setLineWidth(3.5)
ctx.addArc(center: ringCenter, radius: 20, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()

ctx.setLineDash(phase: 0, lengths: [6, 7])
ctx.setLineWidth(4.0)
ctx.addArc(center: ringCenter, radius: 29, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])

ctx.restoreGState()

// Crisp glass rim on main widget frame
ctx.saveGState()
ctx.addPath(framePath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.42))
ctx.setLineWidth(6)
ctx.strokePath()
ctx.restoreGState()

guard let cgImg = ctx.makeImage() else { fatalError("Failed to create image") }
let rep = NSBitmapImageRep(cgImage: cgImg)
guard let pngData = rep.representation(using: .png, properties: [:]) else { fatalError("Failed to encode PNG") }
try pngData.write(to: URL(fileURLWithPath: outPNG))
print("Generated icon PNG: \(outPNG)")
