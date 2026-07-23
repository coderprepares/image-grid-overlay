#!/usr/bin/env swift

import AppKit
import Foundation
import Vision

struct Settings {
    let spacing: CGFloat
    let opacity: CGFloat
    let lineWidth: CGFloat
    let majorEvery: Int
    let facePadding: CGFloat
    let color: NSColor

    static let standard = Settings(
        spacing: 44,
        opacity: 0.38,
        lineWidth: 4,
        majorEvery: 5,
        facePadding: 0.18,
        color: gridColor
    )

    static let dense = Settings(
        spacing: 18,
        opacity: 0.48,
        lineWidth: 2,
        majorEvery: 4,
        facePadding: 0.24,
        color: gridColor
    )

    private static let gridColor = NSColor(
        calibratedRed: 245.0 / 255.0,
        green: 242.0 / 255.0,
        blue: 231.0 / 255.0,
        alpha: 1
    )
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func clamped(_ rect: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
    let x = min(width, max(0, rect.origin.x))
    let y = min(height, max(0, rect.origin.y))
    let right = min(width, max(0, rect.maxX))
    let top = min(height, max(0, rect.maxY))
    return CGRect(x: x, y: y, width: max(0, right - x), height: max(0, top - y))
}

func expanded(_ rect: CGRect, padding: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
    let padX = rect.width * padding
    let padY = rect.height * padding
    return clamped(
        CGRect(
            x: rect.origin.x - padX,
            y: rect.origin.y - padY,
            width: rect.width + padX * 2,
            height: rect.height + padY * 2
        ),
        width: width,
        height: height
    )
}

func drawGrid(in rect: CGRect, canvasWidth: CGFloat, canvasHeight: CGFloat, settings: Settings) {
    guard rect.width >= 1, rect.height >= 1 else { return }

    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect: rect.integral).addClip()
    func strokeLines(major: Bool) {
        let path = NSBezierPath()
        path.lineCapStyle = .square
        path.lineJoinStyle = .miter

        var x: CGFloat = 0
        var index = 0
        while x <= canvasWidth {
            if (index % settings.majorEvery == 0) == major {
                path.move(to: NSPoint(x: x.rounded(), y: 0))
                path.line(to: NSPoint(x: x.rounded(), y: canvasHeight))
            }
            x += settings.spacing
            index += 1
        }

        var y: CGFloat = 0
        index = 0
        while y <= canvasHeight {
            if (index % settings.majorEvery == 0) == major {
                path.move(to: NSPoint(x: 0, y: y.rounded()))
                path.line(to: NSPoint(x: canvasWidth, y: y.rounded()))
            }
            y += settings.spacing
            index += 1
        }

        path.lineWidth = major
            ? max(settings.lineWidth + 1, settings.lineWidth * 1.45)
            : settings.lineWidth
        settings.color.withAlphaComponent(
            major ? min(1, settings.opacity * 1.22) : settings.opacity
        ).setStroke()
        path.stroke()
    }

    strokeLines(major: false)
    strokeLines(major: true)
    NSGraphicsContext.restoreGraphicsState()
}

let arguments = CommandLine.arguments
guard arguments.count == 3 || (arguments.count == 4 && arguments[3] == "--dense") else {
    fail("用法: swift apply-face-grid.swift <输入图片> <输出PNG> [--dense]")
}

let inputURL = URL(fileURLWithPath: arguments[1])
let outputURL = URL(fileURLWithPath: arguments[2])
guard let sourceImage = NSImage(contentsOf: inputURL),
      let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fail("无法读取输入图片: \(inputURL.path)")
}

let width = cgImage.width
let height = cgImage.height
let canvasWidth = CGFloat(width)
let canvasHeight = CGFloat(height)
let request = VNDetectFaceRectanglesRequest()

do {
    try VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:]).perform([request])
} catch {
    fail("人脸检测失败: \(error.localizedDescription)")
}

guard let observations = request.results, !observations.isEmpty else {
    fail("没有检测到人脸: \(inputURL.path)")
}

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: width,
    pixelsHigh: height,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bitmapFormat: [],
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fail("无法创建输出画布")
}

bitmap.size = NSSize(width: width, height: height)
guard let graphicsContext = NSGraphicsContext(bitmapImageRep: bitmap) else {
    fail("无法创建绘图上下文")
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = graphicsContext
graphicsContext.cgContext.setBlendMode(.copy)
graphicsContext.cgContext.draw(cgImage, in: CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
graphicsContext.cgContext.setBlendMode(.normal)

let settings = arguments.count == 4 ? Settings.dense : Settings.standard
var outputRects: [CGRect] = []
for observation in observations {
    let box = observation.boundingBox
    let detected = CGRect(
        x: box.origin.x * canvasWidth,
        y: box.origin.y * canvasHeight,
        width: box.width * canvasWidth,
        height: box.height * canvasHeight
    )
    let target = expanded(
        detected,
        padding: settings.facePadding,
        width: canvasWidth,
        height: canvasHeight
    )
    outputRects.append(target)
    drawGrid(
        in: target,
        canvasWidth: canvasWidth,
        canvasHeight: canvasHeight,
        settings: settings
    )
}
graphicsContext.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

do {
    try FileManager.default.createDirectory(
        at: outputURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        fail("无法编码PNG")
    }
    try png.write(to: outputURL, options: .atomic)
} catch {
    fail("无法写入输出图片: \(error.localizedDescription)")
}

print("检测到 \(observations.count) 张人脸，已输出: \(outputURL.path)")
for (index, rect) in outputRects.enumerated() {
    print(String(
        format: "face[%d] x=%.1f y=%.1f w=%.1f h=%.1f",
        index + 1,
        rect.origin.x,
        rect.origin.y,
        rect.width,
        rect.height
    ))
}
