import Cocoa
import Security
import CoreServices
import UniformTypeIdentifiers

let title = "Microsoft Office From Windows"
let bundleID = "local.ymli.fusion-office"
let vmrunPath = "/Applications/VMware Fusion.app/Contents/Library/vmrun"
let supportURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Fusion Office", isDirectory: true)
let configURL = supportURL.appendingPathComponent("config.json")

struct OfficeFamily: Decodable {
    var label: String
    var icon: String
    var extensions: [String]
}

enum OfficeFormats {
    static let catalog: [String: OfficeFamily] = {
        guard let url = Bundle.main.url(forResource: "office-formats", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: OfficeFamily].self, from: data) else { return [:] }
        return decoded
    }()
    static func extensions(includePowerPoint: Bool = true) -> [String] {
        return ["word", "excel", "powerpoint"].filter { includePowerPoint || $0 != "powerpoint" }
            .flatMap { catalog[$0]?.extensions ?? [] }
    }
    static func typeIdentifier(_ ext: String) -> String? {
        let records = Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        for record in records {
            if (record["CFBundleTypeExtensions"] as? [String])?.contains(ext) == true {
                return (record["LSItemContentTypes"] as? [String])?.first
            }
        }
        return UTType(filenameExtension: ext)?.identifier
    }
}

struct Configuration: Codable {
    var vmPath: String
    var guestUser: String
    var associate: Bool
    var verified: Bool
    var powerpointAvailable: Bool? = nil
}

struct ProcessOutput {
    var status: Int32
    var text: String
}

func run(_ executable: String, _ arguments: [String], input: Data? = nil) throws -> ProcessOutput {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    var inputPipe: Pipe?
    if input != nil {
        inputPipe = Pipe()
        process.standardInput = inputPipe
    } else {
        process.standardInput = FileHandle.nullDevice
    }
    try process.run()
    if let input = input, let pipe = inputPipe {
        try pipe.fileHandleForWriting.write(contentsOf: input)
        try pipe.fileHandleForWriting.close()
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return ProcessOutput(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
}

enum Credentials {
    static var cache: [String: [String: String]] = [:]
    static var readOperations = 0
    static let keys = ["vmPassword", "guestPassword", "macPassword"]

    static func lookup(_ account: String) throws -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundleID, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        readOperations += 1
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(domain: bundleID, code: Int(status), userInfo: [NSLocalizedDescriptionKey:
                "未能读取本应用保存的钥匙串记录（\(status)）。若系统要求授权，请输入 Mac 登录密码，并选择“始终允许”。"])
        }
        return data
    }

    static func all(_ config: Configuration) throws -> [String: String] {
        if let values = cache[config.vmPath] { return values }
        if let data = try lookup(config.vmPath + ":credentials-v2") {
            let values = try JSONDecoder().decode([String: String].self, from: data)
            cache[config.vmPath] = values
            return values
        }
        // Older versions used three separate entries. Read them once, then keep
        // the encrypted consolidated entry tied to this app's stable signature.
        var values: [String: String] = [:]
        for key in keys {
            if let data = try lookup(config.vmPath + ":" + key) {
                values[key] = String(decoding: data, as: UTF8.self)
            }
        }
        if !(values["guestPassword"] ?? "").isEmpty && !(values["macPassword"] ?? "").isEmpty {
            try saveAll(config, values)
        } else { cache[config.vmPath] = values }
        return values
    }

    static func saveAll(_ config: Configuration, _ values: [String: String]) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: bundleID, kSecAttrAccount as String: config.vmPath + ":credentials-v2"]
        let attributes: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(values)]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item.merge(attributes) { _, new in new }
            var trusted: SecTrustedApplication?
            var access: SecAccess?
            let trustedStatus = SecTrustedApplicationCreateFromPath(nil, &trusted)
            guard trustedStatus == errSecSuccess, let trusted = trusted else {
                throw NSError(domain: bundleID, code: Int(trustedStatus), userInfo: [NSLocalizedDescriptionKey: "无法为本应用建立钥匙串授权。"])
            }
            let accessStatus = SecAccessCreate("虚拟机 Office 登录信息" as CFString, [trusted] as CFArray, &access)
            guard accessStatus == errSecSuccess, let access = access else {
                throw NSError(domain: bundleID, code: Int(accessStatus), userInfo: [NSLocalizedDescriptionKey: "无法建立钥匙串访问控制。"])
            }
            item[kSecAttrAccess as String] = access
            item[kSecAttrLabel as String] = title + " · 登录信息"
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status != errSecSuccess {
            throw NSError(domain: bundleID, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "无法保存到本机钥匙串（\(status)）。"])
        }
        cache[config.vmPath] = values
    }

    static func save(_ config: Configuration, _ key: String, _ value: String) throws {
        var values = try all(config)
        values[key] = value
        try saveAll(config, values)
    }
}

func saveConfig(_ config: Configuration) throws {
    try FileManager.default.createDirectory(at: supportURL, withIntermediateDirectories: true,
                                          attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(config).write(to: configURL, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
}

func loadConfig() -> Configuration? {
    guard let data = try? Data(contentsOf: configURL) else { return nil }
    return try? JSONDecoder().decode(Configuration.self, from: data)
}

func defaultVMPath() -> String {
    if let output = try? run(vmrunPath, ["list"]),
       let path = output.text.components(separatedBy: .newlines).first(where: { $0.hasSuffix(".vmx") }) { return path }
    return FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Virtual Machines.localized/Windows 11 64-bit Arm.vmwarevm/Windows 11 64-bit Arm.vmx").path
}

func activate() { NSApp.activate(ignoringOtherApps: true) }

func alert(_ heading: String, _ message: String, buttons: [String] = ["好"]) -> Int {
    activate()
    let dialog = NSAlert()
    dialog.messageText = heading
    dialog.informativeText = message
    for button in buttons { dialog.addButton(withTitle: button) }
    return Int(dialog.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
}

func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
func appleQuote(_ value: String) -> String {
    "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var pending: [URL] = []
    var busy = false
    var launched = false
    var progress: NSPanel?

    func showProgress(_ text: String) {
        progress?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 110), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = title
        let label = NSTextField(wrappingLabelWithString: text)
        label.frame = NSRect(x: 22, y: 48, width: 376, height: 42)
        let bar = NSProgressIndicator(frame: NSRect(x: 22, y: 24, width: 376, height: 14))
        bar.style = .bar
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(bar)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        progress = panel
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        launched = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if !self.busy {
                if CommandLine.arguments.contains("--verify-saved"), let config = loadConfig() {
                    self.busy = true
                    self.verify(config)
                }
                else if CommandLine.arguments.contains("--windows-credentials") { self.windowsCredentials() }
                else if self.pending.isEmpty { self.showControl() } else { self.processPending() }
            }
        }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        pending += filenames.map { URL(fileURLWithPath: $0) }
        sender.reply(toOpenOrPrint: .success)
        if launched && !busy { processPending() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if !self.busy && self.pending.isEmpty && !flag { self.showControl() }
        }
        return true
    }

    func windowsCredentials() {
        guard var config = loadConfig() else { configure(); return }
        busy = true
        activate()
        let dialog = NSAlert()
        dialog.messageText = "更新 Microsoft 账户登录信息"
        dialog.informativeText = "请使用刚才在 Windows 中成功登录的微软账户邮箱和密码。不能使用 PIN。其他 Mac 共享设置和虚拟机密码会保留。"
        dialog.addButton(withTitle: "保存并重新验证")
        dialog.addButton(withTitle: "取消")
        let view = NSStackView()
        view.orientation = .vertical
        view.alignment = .leading
        view.spacing = 8
        view.frame = NSRect(x: 0, y: 0, width: 490, height: 132)
        view.addArrangedSubview(NSTextField(labelWithString: "Windows 的微软账户登录邮箱"))
        let user = NSTextField(string: config.guestUser.contains("@") ? config.guestUser : "")
        user.placeholderString = "你的微软账户邮箱；程序会添加 MicrosoftAccount 前缀"
        user.translatesAutoresizingMaskIntoConstraints = false
        user.widthAnchor.constraint(equalToConstant: 490).isActive = true
        view.addArrangedSubview(user)
        view.addArrangedSubview(NSTextField(labelWithString: "微软账户密码（不是 PIN）"))
        let password = NSSecureTextField(string: "")
        password.translatesAutoresizingMaskIntoConstraints = false
        password.widthAnchor.constraint(equalToConstant: 490).isActive = true
        view.addArrangedSubview(password)
        dialog.accessoryView = view
        guard dialog.runModal() == .alertFirstButtonReturn else { busy = false; NSApp.terminate(nil); return }
        var name = user.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.contains("@"), !password.stringValue.isEmpty else {
            _ = alert("登录信息尚未完整", "请填写 Windows 的 Microsoft 账户邮箱和真实账户密码。")
            busy = false; windowsCredentials(); return
        }
        if !name.contains("\\") { name = "MicrosoftAccount\\" + name }
        config.guestUser = name
        config.verified = false
        do {
            try Credentials.save(config, "guestPassword", password.stringValue)
            try saveConfig(config)
        } catch { showFailure(error.localizedDescription, setup: true); return }
        verify(config)
    }

    func showControl() {
        guard let config = loadConfig(), config.verified else { configure(); return }
        let choice = alert(title, "双击 Word、Excel、PowerPoint 文件时，可通过此入口在 Fusion 内打开同一份文件。\n\n需要更换账号、更新密码或重新验证时，选择“设置”。", buttons: ["选择文件", "设置", "退出"])
        if choice == 1 { configure(); return }
        if choice != 0 { NSApp.terminate(nil); return }
        let picker = NSOpenPanel()
        picker.title = "选择要用 Windows Office 打开的文档"
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = true
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        picker.allowedContentTypes = OfficeFormats.extensions().compactMap { OfficeFormats.typeIdentifier($0).flatMap(UTType.init) }
        if picker.runModal() == .OK { pending += picker.urls; processPending() }
        else { NSApp.terminate(nil) }
    }

    func configure() {
        busy = true
        activate()
        let old = loadConfig()
        let provisional = old ?? Configuration(vmPath: defaultVMPath(), guestUser: "", associate: true, verified: false)
        let saved = (try? Credentials.all(provisional)) ?? [:]
        let dialog = NSAlert()
        dialog.messageText = "设置 " + title
        dialog.informativeText = "将当前个人文件夹共享为 FusionMacHome（关闭访客访问）。密码仅保存在本机钥匙串中。\nMicrosoft 账户：用户名填写 MicrosoftAccount\\登录邮箱，密码填写微软账户密码。若平时只用 PIN，请先在 Windows 中用账户密码成功登录一次。"
        dialog.addButton(withTitle: "保存并验证")
        dialog.addButton(withTitle: "取消")
        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 6
        form.frame = NSRect(x: 0, y: 0, width: 590, height: 358)
        func field(_ label: String, _ value: String, secret: Bool = false) -> NSTextField {
            let caption = NSTextField(labelWithString: label)
            caption.font = NSFont.systemFont(ofSize: 12)
            form.addArrangedSubview(caption)
            let entry: NSTextField = secret ? NSSecureTextField(string: value) : NSTextField(string: value)
            entry.translatesAutoresizingMaskIntoConstraints = false
            entry.widthAnchor.constraint(equalToConstant: 590).isActive = true
            entry.heightAnchor.constraint(equalToConstant: 24).isActive = true
            form.addArrangedSubview(entry)
            return entry
        }
        let vm = field("虚拟机 .vmx 路径", provisional.vmPath)
        let user = field("Windows 用户名（微软账户：MicrosoftAccount\\邮箱；本地账户：whoami 的结果）", provisional.guestUser)
        user.placeholderString = "MicrosoftAccount\\你的登录邮箱"
        let guestPassword = field("Windows 账户密码", saved["guestPassword"] ?? "", secret: true)
        let vmPassword = field("虚拟机加密密码（未加密可留空；与 Windows 密码不同）", saved["vmPassword"] ?? "", secret: true)
        let macPassword = field("Mac 账号 \(NSUserName()) 的登录密码（用于共享认证）", saved["macPassword"] ?? "", secret: true)
        let associate = NSButton(checkboxWithTitle: "验证成功后，将 Word、Excel、PowerPoint 文档设为由此入口打开", target: nil, action: nil)
        associate.state = provisional.associate ? .on : .off
        form.addArrangedSubview(associate)
        dialog.accessoryView = form
        guard dialog.runModal() == .alertFirstButtonReturn else { busy = false; NSApp.terminate(nil); return }
        let vmPath = NSString(string: vm.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: vmPath), vmPath.hasSuffix(".vmx"),
              !user.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !guestPassword.stringValue.isEmpty, !macPassword.stringValue.isEmpty else {
            _ = alert("设置尚未完整", "请核对虚拟机路径，并填写 Windows 用户名、Windows 账户密码和 Mac 登录密码。")
            busy = false; configure(); return
        }
        let config = Configuration(vmPath: vmPath, guestUser: user.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), associate: associate.state == .on, verified: false)
        do {
            try Credentials.saveAll(config, ["guestPassword": guestPassword.stringValue,
                "vmPassword": vmPassword.stringValue, "macPassword": macPassword.stringValue])
            try saveConfig(config)
        } catch { showFailure(error.localizedDescription, setup: true); return }
        engine(config, action: "preflight", files: []) { result in
            guard result["ok"] as? Bool == true else { self.showFailure(result["error"] as? String ?? "无法检查配置。", setup: true); return }
            if result["shareReady"] as? Bool != true {
                do { try self.createShare() }
                catch { self.showFailure(error.localizedDescription, setup: true); return }
            }
            self.verify(config)
        }
    }

    func createShare() throws {
        // The user authenticates through the native macOS authorization dialog.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let command = "/usr/sbin/sharing -a " + shellQuote(home) + " -n FusionOfficeHome -S FusionMacHome -s 001 -g 000"
        let script = NSAppleScript(source: "do shell script " + appleQuote(command) + " with administrator privileges")!
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        if let error = error {
            throw NSError(domain: bundleID, code: 1, userInfo: [NSLocalizedDescriptionKey: error[NSAppleScript.errorMessage] as? String ?? "未能创建个人文件夹共享。"])
        }
    }

    func verify(_ config: Configuration) {
        engine(config, action: "verify", files: []) { result in
            guard result["ok"] as? Bool == true else { self.showFailure(result["error"] as? String ?? "验证未通过。", setup: true); return }
            var ready = config
            ready.verified = true
            ready.powerpointAvailable = (result["powerpoint"] as? String)?.isEmpty == false
            do { try saveConfig(ready) }
            catch { self.showFailure(error.localizedDescription, setup: true); return }
            var associationWarning = ""
            if ready.associate {
                let failed = self.associateDocuments(includePowerPoint: ready.powerpointAvailable == true)
                if !failed.isEmpty { associationWarning = "\n以下类型需要在 Finder 的“显示简介 → 打开方式”中手动选择本应用：" + failed.joined(separator: "、") }
            }
            let officeMessage = ready.powerpointAvailable == true
                ? "已确认 Fusion 接口可执行程序、Windows 可读写 Mac 原文件，并已找到 Word、Excel 和 PowerPoint。"
                : "已确认 Fusion 接口可执行程序、Windows 可读写 Mac 原文件，并已找到 Word 和 Excel。未检测到 PowerPoint，暂未设置 PPT 关联；在 Windows 安装后可重新验证。"
            _ = alert("验证通过", officeMessage + associationWarning)
            self.busy = false
            if !self.pending.isEmpty { self.processPending() }
        }
    }

    func cleanupOldApplications() {
        let current = Bundle.main.bundleURL.standardizedFileURL.resolvingSymlinksInPath()
        let canonical = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Microsoft Office From Windows.app").standardizedFileURL
        guard current == canonical else { return }
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL] else { return }
        let register = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        var removed: [String] = []
        var failures: [String] = []
        for candidate in urls {
            let old = candidate.standardizedFileURL.resolvingSymlinksInPath()
            guard old != current else { continue }
            if !FileManager.default.fileExists(atPath: old.path) {
                _ = try? run(register, ["-u", old.path])
                continue
            }
            guard old.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path + "/"),
                  old.pathExtension == "app", let info = Bundle(url: old)?.infoDictionary,
                  info["CFBundleIdentifier"] as? String == bundleID else { continue }
            let version = info["CFBundleShortVersionString"] as? String ?? "0"
            guard version.compare(currentVersion, options: .numeric) != .orderedDescending else { continue }
            do {
                _ = try run(register, ["-u", old.path])
                try FileManager.default.trashItem(at: old, resultingItemURL: nil)
                removed.append(old.path)
            } catch { failures.append(old.path + ": " + error.localizedDescription) }
        }
        if let data = try? JSONSerialization.data(withJSONObject: ["removed": removed, "failures": failures], options: .prettyPrinted) {
            try? data.write(to: supportURL.appendingPathComponent("registration-cleanup.json"), options: .atomic)
        }
    }

    func associateDocuments(includePowerPoint: Bool) -> [String] {
        cleanupOldApplications()
        _ = LSRegisterURL(Bundle.main.bundleURL as CFURL, true)
        var failed: [String] = []
        for ext in OfficeFormats.extensions(includePowerPoint: includePowerPoint) {
            guard let identifier = OfficeFormats.typeIdentifier(ext) else { failed.append(ext); continue }
            let status = LSSetDefaultRoleHandlerForContentType(identifier as CFString, .all, bundleID as CFString)
            if status != noErr { failed.append(ext) }
        }
        return failed
    }

    func processPending() {
        guard !busy, !pending.isEmpty else { return }
        guard let config = loadConfig(), config.verified else { configure(); return }
        let files = pending
        pending.removeAll()
        busy = true
        // Activate Fusion before reading credentials or waiting for any guest work.
        let opening = NSWorkspace.OpenConfiguration()
        opening.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/VMware Fusion.app"), configuration: opening)
        engine(config, action: "open", files: files) { result in
            guard result["ok"] as? Bool == true else {
                self.showFailure(result["error"] as? String ?? "无法打开文件。", setup: false)
                return
            }
            self.busy = false
            if !self.pending.isEmpty { self.processPending() }
        }
    }

    func engine(_ config: Configuration, action: String, files: [URL], completion: @escaping ([String: Any]) -> Void) {
        if action != "open" {
            showProgress("正在验证 Fusion 接口、文件共享和 Office…\n首次验证可能需要一分钟。")
        }
        var request: [String: Any] = ["action": action, "vmPath": config.vmPath,
            "guestUser": config.guestUser, "files": files.map(\.path)]
        if action != "preflight" {
            do {
                let values = try Credentials.all(config)
                guard !(values["guestPassword"] ?? "").isEmpty, !(values["macPassword"] ?? "").isEmpty else {
                    throw NSError(domain: bundleID, code: 4, userInfo: [NSLocalizedDescriptionKey: "保存的登录信息不完整，请重新设置 Windows 账户密码和 Mac 登录密码。"])
                }
                for key in Credentials.keys { request[key] = values[key] ?? "" }
            } catch {
                progress?.close(); progress = nil
                DispatchQueue.main.async { completion(["ok": false, "error": error.localizedDescription]) }
                return
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var result: [String: Any]
            do {
                guard let script = Bundle.main.url(forResource: "bridge", withExtension: "py") else {
                    throw NSError(domain: bundleID, code: 2, userInfo: [NSLocalizedDescriptionKey: "应用文件不完整，请重新安装。"])
                }
                let input = try JSONSerialization.data(withJSONObject: request)
                let output = try run("/usr/bin/python3", [script.path], input: input)
                guard let data = output.text.data(using: .utf8), let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw NSError(domain: bundleID, code: 3, userInfo: [NSLocalizedDescriptionKey: "启动器没有收到有效结果。请确认 Mac 的命令行工具仍然可用。"])
                }
                result = decoded
            } catch { result = ["ok": false, "error": error.localizedDescription] }
            // Only public outcome data is persisted; credentials never enter this file.
            if let data = try? JSONSerialization.data(withJSONObject: ["action": action, "result": result, "time": Date().timeIntervalSince1970], options: .prettyPrinted) {
                try? FileManager.default.createDirectory(at: supportURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let statusURL = supportURL.appendingPathComponent("last-result.json")
                try? data.write(to: statusURL, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: statusURL.path)
            }
            DispatchQueue.main.async {
                self.progress?.close()
                self.progress = nil
                completion(result)
            }
        }
    }

    func showFailure(_ message: String, setup: Bool) {
        let choice = alert(setup ? "设置尚未通过验证" : "文档尚未打开", message,
                           buttons: ["重新设置", "打开文件共享设置", "退出"])
        busy = false
        if choice == 0 { configure() }
        else if choice == 1 {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension") { NSWorkspace.shared.open(url) }
            _ = alert("检查 Mac 文件共享", "请开启文件共享，并在“选项 → Windows 文件共享”中勾选账号 \(NSUserName())。完成后重新打开本应用进行验证。")
            NSApp.terminate(nil)
        } else { NSApp.terminate(nil) }
    }
}

if CommandLine.arguments.contains("--self-check") {
    let resources = Bundle.main.resourceURL
    let complete = ["bridge.py", "guest.ps1", "office-formats.json"].allSatisfy { name in
        resources.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent(name).path) } ?? false
    }
    print(complete ? "Application resources OK" : "Application resources missing")
    exit(complete ? 0 : 1)
}

if CommandLine.arguments.contains("--keychain-self-test") {
    let config = Configuration(vmPath: "fusion-office-self-test:" + UUID().uuidString, guestUser: "test", associate: false, verified: false)
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: bundleID, kSecAttrAccount as String: config.vmPath + ":credentials-v2"]
    do {
        defer { SecItemDelete(query as CFDictionary) }
        let values = ["guestPassword": "test-guest", "macPassword": "test-mac", "vmPassword": "test-vm"]
        try Credentials.saveAll(config, values)
        Credentials.cache.removeAll()
        let before = Credentials.readOperations
        let first = try Credentials.all(config)
        let afterFirst = Credentials.readOperations
        let second = try Credentials.all(config)
        guard first == values, second == first, afterFirst == before + 1, Credentials.readOperations == afterFirst else {
            throw NSError(domain: bundleID, code: 5, userInfo: [NSLocalizedDescriptionKey: "钥匙串合并读取或内存缓存检查未通过。"])
        }
        print("Consolidated keychain storage OK; first load: 1 read; repeated load: 0 reads")
        exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}

if CommandLine.arguments.contains("--credentials-check") {
    guard let config = loadConfig() else { print("No saved configuration"); exit(1) }
    do {
        let values = try Credentials.all(config)
        guard !(values["guestPassword"] ?? "").isEmpty, !(values["macPassword"] ?? "").isEmpty else {
            print("Saved credentials incomplete"); exit(1)
        }
        let reads = Credentials.readOperations
        _ = try Credentials.all(config)
        print("Saved credentials available; keychain reads: \(reads); repeated load cached: \(Credentials.readOperations == reads)")
        exit(0)
    } catch { print(error.localizedDescription); exit(1) }
}

if CommandLine.arguments.contains("--install-associations") {
    guard let config = loadConfig(), config.verified else { print("Configuration not verified"); exit(1) }
    let delegate = AppDelegate()
    let failed = delegate.associateDocuments(includePowerPoint: config.powerpointAvailable == true)
    print(failed.isEmpty ? "Document associations refreshed" : "Failed extensions: " + failed.joined(separator: ", "))
    exit(failed.isEmpty ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
