import Cocoa
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let url = URL(fileURLWithPath: CommandLine.arguments[1])
print("Actual default app: " + (NSWorkspace.shared.urlForApplication(toOpen: url)?.path ?? "none"))
let icon = NSWorkspace.shared.icon(forFile: url.path)
icon.size = NSSize(width: 256, height: 256)
let image = NSImage(size: icon.size)
image.lockFocus()
icon.draw(in: NSRect(origin: .zero, size: icon.size))
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
