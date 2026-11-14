import Cocoa
import CoreServices
import UniformTypeIdentifiers
let bundle = "local.ymli.fusion-office" as CFString
if let urls = LSCopyApplicationURLsForBundleIdentifier(bundle, nil)?.takeRetainedValue() as? [URL] {
    print("Registered copies:")
    for url in urls {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
        print(url.path + " | version=" + (info?["CFBundleShortVersionString"] as? String ?? "unknown"))
    }
}
for ext in ["doc", "docx", "xlsx", "pptx", "pptm"] {
    if let type = UTType(filenameExtension: ext), let url = NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: "/tmp/sample." + ext)) {
        print(ext + " | " + type.identifier + " | " + url.path)
    }
}
