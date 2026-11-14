import Cocoa
import CryptoKit
import Darwin

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let resources = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Microsoft Office From Windows.app/Contents/Resources")
struct Family: Decodable { let icon: String; let extensions: [String] }
let catalog = try JSONDecoder().decode([String: Family].self, from: Data(contentsOf: resources.appendingPathComponent("office-formats.json")))
var failures = 0
if CommandLine.arguments.count < 2 {
    print("Usage: xcrun swift repair-file-icons.swift /absolute/path/file.xlsx [...]")
    exit(0)
}
for path in CommandLine.arguments.dropFirst() {
    let file = URL(fileURLWithPath: path)
    guard let family = catalog.values.first(where: { $0.extensions.contains(file.pathExtension.lowercased()) }),
          let icon = NSImage(contentsOf: resources.appendingPathComponent(family.icon)) else {
        print("Unsupported file type: " + file.lastPathComponent); failures += 1; continue
    }
    let before = SHA256.hash(data: try Data(contentsOf: file))
    let success = NSWorkspace.shared.setIcon(icon, forFile: file.path, options: [])
    guard success else {
        print(file.lastPathComponent + ": icon API failed; custom marker not forced")
        failures += 1
        continue
    }
    var finderInfo = [UInt8](repeating: 0, count: 32)
    let readCount = finderInfo.withUnsafeMutableBytes {
        getxattr(file.path, "com.apple.FinderInfo", $0.baseAddress, $0.count, 0, 0)
    }
    guard readCount == 32 || (readCount == -1 && errno == ENOATTR) else {
        print(file.lastPathComponent + ": cannot read Finder metadata; no further metadata changes")
        failures += 1
        continue
    }
    finderInfo[8] |= 0x04
    let saved = finderInfo.withUnsafeBytes {
        setxattr(file.path, "com.apple.FinderInfo", $0.baseAddress, $0.count, 0, 0)
    }
    var verifiedInfo = [UInt8](repeating: 0, count: 32)
    let verifiedSize = verifiedInfo.withUnsafeMutableBytes {
        getxattr(file.path, "com.apple.FinderInfo", $0.baseAddress, $0.count, 0, 0)
    }
    let marker = saved == 0 && verifiedSize == 32 && (verifiedInfo[8] & 0x04) != 0
    let after = SHA256.hash(data: try Data(contentsOf: file))
    guard before == after else { fatalError("Document content changed") }
    if !success || !marker { failures += 1 }
    print(file.lastPathComponent + ": icon set=" + String(success) + "; marker verified=" + String(marker) + "; document bytes unchanged")
}
exit(failures == 0 ? 0 : 1)
