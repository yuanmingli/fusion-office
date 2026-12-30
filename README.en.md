# fusion-office

English | [中文](README.md)

Double-click Word, Excel, and PowerPoint files on macOS to open and save the original files with Windows Office running inside VMware Fusion.

A Codex skill and macOS launcher for opening Mac documents in Windows Office through VMware Fusion. Files remain on the Mac; the Windows guest edits them through SMB.

![Project icon](assets/fusion-office/icons/Office.png)

## Features

- Double-click a file in Finder and use `vmrun` to launch Office in the active Windows desktop.
- Show Fusion immediately while the document continues loading.
- Read the current Fusion NAT address dynamically, so switching between Wi-Fi and a hotspot does not require editing an IP address.
- Store credentials in the local macOS Keychain and use a stable local signature to reduce repeated authorization after updates.
- Cover 29 Office-specific extensions, including file types, default applications, and per-file icon repair.
- Include the complete Swift, Python, and PowerShell source so the project can be maintained independently of the original author's Mac.

## Requirements

- macOS 13 or later. The reference environment was Apple Silicon with Fusion 26 and Windows 11 Arm.
- VMware Fusion, VMware Tools, and an activated desktop edition of Windows Office, installed separately.
- A Windows desktop session logged in, with the virtual machine using NAT networking.
- Files stored in the current Mac user's home folder. Cloud files must be downloaded locally first.
- Apple Command Line Tools (`xcode-select --install`), Python 3, and the system signing tools for building.

NAS shares, external volumes, bridged networking, and arbitrary `.local` addresses are outside the current implementation. A Windows Hello PIN cannot replace the Windows account password.

## Install as a Codex skill

The repository root is the skill; no application build is required first. Clone it into Codex's `skills/fusion-office` directory. The default location is `~/.codex/skills/fusion-office`; if `CODEX_HOME` is set, use its `skills/` subdirectory. Do not overwrite changes in an existing skill unless they have been backed up.

```sh
git clone https://github.com/yuanmingli/fusion-office.git \
  "${CODEX_HOME:-$HOME/.codex}/skills/fusion-office"
```

Invoke it in Codex with:

> Use $fusion-office to configure or inspect the solution for opening Mac files in Windows Office by double-clicking them.

Skill entry point: [SKILL.md](SKILL.md). Run this read-only installation check:

```sh
python3 scripts/check_installation.py
```

When Codex opens a document on the user's behalf, use the explicit launcher entry point instead of relying on the current client's default file association:

```sh
python3 scripts/open_with_fusion_office.py '/Users/username/Documents/file.xlsb'
```

This calls the installed application directly and routes `xlsb` to Excel. Finder's double-click association is unchanged.

## Build and install the launcher

Run the following commands from the repository root. The build creates or reuses a local code-signing identity in the login Keychain. The private key stays on the Mac and must not be committed to GitHub.

```sh
python3 assets/fusion-office/test_bridge.py
python3 assets/fusion-office/build.py \
  --output "$PWD/work/staging/Microsoft Office From Windows.app" \
  --version 1.4.3 --build 11
```

Move the built application to `~/Applications/Microsoft Office From Windows.app`. Existing installations should back up the ZIP first and follow the [upgrade workflow](references/workflow.md), keeping the same signature. After installation, remove expanded temporary copies so Finder does not list multiple versions under “Open With”.

Open the application. In its local window, select the VM and enter the current Windows login account, the real account password, the Mac sharing account password, and the VM encryption password if required. Never send passwords to an AI assistant or place them in command-line examples. The application validates the Windows interface, SMB read/write access, and Office paths, then registers the default file associations when you choose to do so.

macOS must have File Sharing enabled, the current user's home folder shared as `FusionMacHome`, guest access disabled, and the current Mac account enabled in the sharing options. This exposes the home folder through SMB, so confirm that this is the scope you want before enabling it.

## File formats and icons

| Application | Supported extensions |
| --- | --- |
| Word | doc, docx, docm, dot, dotx, dotm |
| Excel | xls, xlsx, xlsm, xlsb, xlt, xltx, xltm, xla, xlam, xlw |
| PowerPoint | ppt, pptx, pptm, pot, potx, potm, pps, ppsx, ppsm, ppa, ppam, sldx, sldm |

![Word icon](assets/fusion-office/icons/WordDocument.png)
![Excel icon](assets/fusion-office/icons/ExcelDocument.png)
![PowerPoint icon](assets/fusion-office/icons/PowerPointDocument.png)

The public release uses original project icons distributed under the MIT license; it does not include Microsoft's official icons. Generic types such as CSV, TXT, and PDF are not reassigned automatically. Add-ins, templates, and presentation-show files follow Office's own rules.

Finder may prefer content thumbnails. If an icon looks wrong, see the [troubleshooting guide](references/troubleshooting.md). A correct icon returned by the system API does not guarantee that the current Finder window has refreshed its display.

## Credentials and data boundaries

- Configuration is stored under `~/Library/Application Support/Fusion Office/` and does not contain passwords; passwords are stored in the local Keychain.
- Original documents are edited over SMB. Path resolution prevents symbolic links from escaping the shared home folder.
- Bridge requests are passed to Python through stdin. `vmrun` authentication still uses command arguments and complete process command lines must not be logged.
- Temporary request files may briefly appear in Mac and Windows user temp directories. The launcher attempts to remove them after completion and never treats them as log files for submission.
- Default associations, SMB settings, Keychain entries, and local signing identities are changed only during explicit installation or maintenance. Read-only checks do not start the VM or read the Keychain.

## Testing and contributing

```sh
python3 assets/fusion-office/test_bridge.py
xcrun swiftc -typecheck assets/fusion-office/Launcher.swift
```

The 12 bridge tests cover path boundaries, file names, dynamic addresses, redacted authentication errors, and dispatch for all 29 extensions. macOS CI runs these tests and the Swift type check. It does not provide a real Windows VM, so it cannot replace interactive-session, SMB, or real file-opening verification. See the [tested behavior](references/tested-behavior.md) for the complete validation scope.

Regenerate the icon source with:

```sh
xcrun swift scripts/generate-icons.swift assets/fusion-office/icons
```

Issues and pull requests are welcome. For a report, include the macOS, Fusion, and Windows versions plus a redacted error message. Do not upload passwords, account email addresses, virtual-machine files, configuration files, or private documents.

## License

[MIT](LICENSE). Third-party products, trademarks, and license notices are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). This is an independent project and is not affiliated with or officially supported by Microsoft or VMware.
