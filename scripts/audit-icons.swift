import Cocoa
import UniformTypeIdentifiers

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let installed = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Microsoft Office From Windows.app")
let resources = installed.appendingPathComponent("Contents/Resources")
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
let bundle = Bundle(url: installed)!
let types = bundle.infoDictionary!["CFBundleDocumentTypes"] as! [[String: Any]]

func png(_ icon: NSImage, size: CGFloat = 96) -> Data {
    let canvas = NSImage(size: NSSize(width: size, height: size))
    canvas.lockFocus()
    icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    canvas.unlockFocus()
    return NSBitmapImageRep(data: canvas.tiffRepresentation!)!.representation(using: .png, properties: [:])!
}
// Icon Services may resample an ICNS representation or change PNG metadata.
// Compare visible pixels on white, allowing small resampling differences.
func pixelDifference(_ first: Data, _ second: Data) -> Double {
    let a = NSBitmapImageRep(data: first)!, b = NSBitmapImageRep(data: second)!
    guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return 1 }
    var error = 0.0
    for y in 0..<a.pixelsHigh {
        for x in 0..<a.pixelsWide {
            let ac = a.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            let bc = b.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            let av = [ac.redComponent, ac.greenComponent, ac.blueComponent].map { $0 * ac.alphaComponent + 1 - ac.alphaComponent }
            let bv = [bc.redComponent, bc.greenComponent, bc.blueComponent].map { $0 * bc.alphaComponent + 1 - bc.alphaComponent }
            error += zip(av, bv).map { Double(abs($0 - $1)) }.reduce(0, +)
        }
    }
    return error / Double(a.pixelsWide * a.pixelsHigh * 3)
}

let columns = 6, cellWidth = 150, cellHeight = 145
let rows = (types.count + columns - 1) / columns
let sheet = NSImage(size: NSSize(width: columns * cellWidth, height: rows * cellHeight))
sheet.lockFocus()
NSColor.white.setFill()
NSRect(origin: .zero, size: sheet.size).fill()
sheet.unlockFocus()
var report: [[String: Any]] = []
var failures: [String] = []
for (index, document) in types.enumerated() {
    let ext = (document["CFBundleTypeExtensions"] as! [String])[0]
    let expectedType = (document["LSItemContentTypes"] as! [String])[0]
    let iconName = document["CFBundleTypeIconFile"] as! String
    let file = root.appendingPathComponent("sample." + ext)
    if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
    let resolvedType = try file.resourceValues(forKeys: [.contentTypeKey]).contentType?.identifier ?? "unknown"
    let handler = NSWorkspace.shared.urlForApplication(toOpen: file)?.standardizedFileURL.path ?? "none"
    let icon = NSWorkspace.shared.icon(forFile: file.path)
    let rendered = png(icon)
    let expected = png(NSImage(contentsOf: resources.appendingPathComponent(iconName))!)
    let difference = pixelDifference(rendered, expected)
    let matches = difference < 0.025
    if handler != installed.path { failures.append(ext + ": incorrect default app") }
    if !matches { failures.append(ext + ": icon differs from family asset") }
    report.append(["extension": ext, "type": resolvedType, "declaredType": expectedType,
                   "defaultApp": handler, "expectedIcon": iconName, "matchesIconAsset": matches,
                   "meanVisiblePixelDifference": difference])
    let x = CGFloat((index % columns) * cellWidth)
    let y = CGFloat((rows - 1 - index / columns) * cellHeight)
    sheet.lockFocus()
    icon.draw(in: NSRect(x: x + 27, y: y + 38, width: 96, height: 96))
    ("." + ext as NSString).draw(at: NSPoint(x: x + 48, y: y + 12), withAttributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black])
    sheet.unlockFocus()
}
let bitmap = NSBitmapImageRep(data: sheet.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("all-office-icons.png"))
try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: root.appendingPathComponent("report.json"))
print("Checked \(report.count) file extensions; \(failures.count) failures")
for failure in failures { print(failure) }
if !failures.isEmpty { exit(1) }
