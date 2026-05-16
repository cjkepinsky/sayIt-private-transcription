import AppKit
import Foundation

let rootURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let assetsURL = rootURL.appendingPathComponent("Assets", isDirectory: true)
let iconsetURL = assetsURL.appendingPathComponent("SayItIcon.iconset", isDirectory: true)
let iconURL = assetsURL.appendingPathComponent("SayItIcon.icns")

try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let iconFiles: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, size) in iconFiles {
    let bitmap = makeIcon(size: size)
    let fileURL = iconsetURL.appendingPathComponent(name)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw IconError.couldNotEncodePNG(name)
    }

    try png.write(to: fileURL)
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", iconURL.path]
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    throw IconError.iconutilFailed(process.terminationStatus)
}

print(iconURL.path)

func makeIcon(size: Int) -> NSBitmapImageRep {
    let side = CGFloat(size)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    bitmap.size = NSSize(width: side, height: side)

    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer {
        NSGraphicsContext.restoreGraphicsState()
    }

    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()

    let inset = side * 0.055
    let bodyRect = NSRect(x: inset, y: inset, width: side - inset * 2, height: side - inset * 2)
    let cornerRadius = side * 0.22

    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -side * 0.025)
    shadow.shadowBlurRadius = side * 0.055
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
    shadow.set()

    let backgroundPath = NSBezierPath(roundedRect: bodyRect, xRadius: cornerRadius, yRadius: cornerRadius)
    let backgroundGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.08, green: 0.46, blue: 1.00, alpha: 1.0),
        NSColor(calibratedRed: 0.00, green: 0.23, blue: 0.78, alpha: 1.0)
    ])!
    backgroundGradient.draw(in: backgroundPath, angle: 90)

    NSGraphicsContext.current?.cgContext.setShadow(offset: .zero, blur: 0)

    let highlightRect = bodyRect.insetBy(dx: side * 0.075, dy: side * 0.075)
    let highlightPath = NSBezierPath(roundedRect: highlightRect, xRadius: cornerRadius * 0.78, yRadius: cornerRadius * 0.78)
    NSColor.white.withAlphaComponent(0.11).setStroke()
    highlightPath.lineWidth = max(1, side * 0.012)
    highlightPath.stroke()

    let glowPath = NSBezierPath(ovalIn: NSRect(
        x: side * 0.20,
        y: side * 0.20,
        width: side * 0.60,
        height: side * 0.60
    ))
    NSColor.white.withAlphaComponent(0.10).setFill()
    glowPath.fill()

    drawMicrophone(in: NSRect(x: 0, y: 0, width: side, height: side), scale: side)
    return bitmap
}

func drawMicrophone(in rect: NSRect, scale side: CGFloat) {
    let white = NSColor.white
    let softWhite = NSColor.white.withAlphaComponent(0.88)

    let capsuleWidth = side * 0.235
    let capsuleHeight = side * 0.405
    let capsuleRect = NSRect(
        x: rect.midX - capsuleWidth / 2,
        y: side * 0.405,
        width: capsuleWidth,
        height: capsuleHeight
    )
    let capsulePath = NSBezierPath(roundedRect: capsuleRect, xRadius: capsuleWidth / 2, yRadius: capsuleWidth / 2)
    white.setFill()
    capsulePath.fill()

    let innerRect = capsuleRect.insetBy(dx: side * 0.055, dy: side * 0.055)
    let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: innerRect.width / 2, yRadius: innerRect.width / 2)
    NSColor(calibratedRed: 0.05, green: 0.39, blue: 0.96, alpha: 1.0).setFill()
    innerPath.fill()

    let arcRect = NSRect(
        x: rect.midX - side * 0.23,
        y: side * 0.315,
        width: side * 0.46,
        height: side * 0.38
    )
    let arcPath = NSBezierPath()
    arcPath.appendArc(
        withCenter: NSPoint(x: arcRect.midX, y: arcRect.midY + side * 0.045),
        radius: side * 0.23,
        startAngle: 200,
        endAngle: 340,
        clockwise: false
    )
    softWhite.setStroke()
    arcPath.lineWidth = side * 0.055
    arcPath.lineCapStyle = .round
    arcPath.stroke()

    let stemPath = NSBezierPath()
    stemPath.move(to: NSPoint(x: rect.midX, y: side * 0.325))
    stemPath.line(to: NSPoint(x: rect.midX, y: side * 0.225))
    stemPath.lineWidth = side * 0.055
    stemPath.lineCapStyle = .round
    white.setStroke()
    stemPath.stroke()

    let basePath = NSBezierPath()
    basePath.move(to: NSPoint(x: rect.midX - side * 0.145, y: side * 0.205))
    basePath.line(to: NSPoint(x: rect.midX + side * 0.145, y: side * 0.205))
    basePath.lineWidth = side * 0.055
    basePath.lineCapStyle = .round
    basePath.stroke()

    let dotPath = NSBezierPath(ovalIn: NSRect(
        x: rect.midX - side * 0.028,
        y: side * 0.585,
        width: side * 0.056,
        height: side * 0.056
    ))
    NSColor.white.withAlphaComponent(0.95).setFill()
    dotPath.fill()
}

enum IconError: Error {
    case couldNotEncodePNG(String)
    case iconutilFailed(Int32)
}
