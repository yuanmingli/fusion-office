// Original project artwork. MIT License. No Microsoft or VMware brand assets.
import Cocoa

guard CommandLine.arguments.count == 2 else {
    print("Usage: xcrun swift scripts/generate-icons.swift /path/to/icons-output")
    exit(1)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let palette = [
    NSColor(calibratedRed: 0.22, green: 0.38, blue: 0.80, alpha: 1),
    NSColor(calibratedRed: 0.16, green: 0.52, blue: 0.36, alpha: 1),
    NSColor(calibratedRed: 0.82, green: 0.35, blue: 0.22, alpha: 1)
]

func paint(_ name: String, letter: String?, color: NSColor, points: Int, scale: Int) throws -> Data {
    let pixels = points * scale
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()
    if let letter = letter {
        let paper = NSRect(x: 160, y: 96, width: 704, height: 832)
        NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
        let shape = NSBezierPath(roundedRect: paper, xRadius: 90, yRadius: 90)
        shape.fill()
        color.withAlphaComponent(0.35).setStroke()
        shape.lineWidth = 12
        shape.stroke()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: 230, y: 190, width: 564, height: 620), xRadius: 66, yRadius: 66).fill()
        let font = NSFont.systemFont(ofSize: 380, weight: .semibold)
        let text = letter as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: (1024 - size.width) / 2, y: (1024 - size.height) / 2), withAttributes: attributes)
    } else {
        NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.25, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 210, yRadius: 210).fill()
        for index in 0..<3 {
            palette[index].setFill()
            NSBezierPath(roundedRect: NSRect(x: 190 + index * 220, y: 600, width: 180, height: 180), xRadius: 44, yRadius: 44).fill()
        }
        NSColor.white.setStroke()
        let bridge = NSBezierPath()
        bridge.move(to: NSPoint(x: 245, y: 370))
        bridge.line(to: NSPoint(x: 765, y: 370))
        bridge.lineWidth = 62
        bridge.lineCapStyle = .round
        bridge.lineJoinStyle = .round
        bridge.stroke()
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 625, y: 505))
        arrow.line(to: NSPoint(x: 765, y: 370))
        arrow.line(to: NSPoint(x: 625, y: 235))
        arrow.lineWidth = 62
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.stroke()
    }
    NSGraphicsContext.restoreGraphicsState()
    return image.representation(using: .png, properties: [:])!
}

for (name, letter, color) in [
    ("WordDocument", Optional("W"), palette[0]),
    ("ExcelDocument", Optional("X"), palette[1]),
    ("PowerPointDocument", Optional("P"), palette[2]),
    ("Office", Optional<String>.none, palette[0])
] {
    let folder = output.appendingPathComponent(name + ".iconset", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 2 ? "@2x" : ""
            let data = try paint(name, letter: letter, color: color, points: points, scale: scale)
            try data.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
            if points == 256 && scale == 1 {
                try data.write(to: output.appendingPathComponent(name + ".png"))
            }
        }
    }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    task.arguments = ["-c", "icns", folder.path, "-o", output.appendingPathComponent(name + ".icns").path]
    try task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { exit(1) }
    try FileManager.default.removeItem(at: folder)
    print("Generated original artwork: " + name + ".icns")
}
