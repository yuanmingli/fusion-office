# fusion-office

中文 | [English](README.en.md)

在 Mac 中双击 Word、Excel、PowerPoint 文件，直接用 VMware Fusion 内的 Windows Office 打开和保存原文件。

A Codex skill and macOS launcher for opening Mac documents in Windows Office through VMware Fusion. Files stay on the Mac; the guest edits them through SMB.

![Project icon](assets/fusion-office/icons/Office.png)

## 能做什么

- 在 Finder 双击文件，通过 `vmrun` 调用当前 Windows 桌面的 Office。
- 开始打开时立即显示 Fusion，文档继续加载。
- 动态读取 Fusion NAT 地址，切换 Wi-Fi 或热点无需手改 IP。
- 使用本机钥匙串保存凭据，固定本机签名，减少更新后的重复授权。
- 覆盖 29 种 Office 专用后缀，包含类型图标、默认打开方式和指定文件的图标修复。
- 附带完整 Swift / Python / PowerShell 源码，可独立维护，无需依赖原作者机器。

## 适用环境

- macOS 13 或更新版本；参考环境实际验证为 Apple Silicon、Fusion 26、Windows 11 Arm。
- VMware Fusion、VMware Tools 和已激活的 Windows 桌面版 Office，需要自行安装。
- 虚拟机使用 NAT，并登录 Windows 桌面。
- 文件实际位于当前 Mac 用户的个人文件夹；云盘文件需先下载。
- 构建需要 Apple Command Line Tools（`xcode-select --install`）、Python 3 和系统签名工具。

NAS、外部卷、桥接网络以及任意 `.local` 地址不属于当前实现。Windows Hello PIN 不能替代 Windows 账户密码。

## 安装为 Codex Skill

本仓库根目录就是 Skill，不需要先构建应用。把仓库克隆到 Codex 的 `skills/fusion-office` 目录；默认位置为 `~/.codex/skills/fusion-office`，若设置了 `CODEX_HOME`，使用其 `skills/` 子目录。不要覆盖已有 Skill 中尚未备份的修改。

```sh
git clone https://github.com/yuanmingli/fusion-office.git \
  "${CODEX_HOME:-$HOME/.codex}/skills/fusion-office"
```

在 Codex 中调用：

> 使用 $fusion-office 配置或检查 Mac 双击文件调用 Windows Office 的方案。

Skill 入口：[SKILL.md](SKILL.md)。只读安装检查：

```sh
python3 scripts/check_installation.py
```

如果由 Codex 代为打开文件，使用显式启动器入口，避免依赖当前客户端的默认文件关联：

```sh
python3 scripts/open_with_fusion_office.py '/Users/用户名/Documents/文件.xlsb'
```

这个入口直接指定本应用，`xlsb` 按 Excel 路由；Finder 中的双击关联不受影响。

## 构建并安装启动器

下面命令在仓库根目录执行。构建会在登录钥匙串创建或复用本机代码签名身份；私钥留在本机，不要提交到 GitHub。

```sh
python3 assets/fusion-office/test_bridge.py
python3 assets/fusion-office/build.py \
  --output "$PWD/work/staging/Microsoft Office From Windows.app" \
  --version 1.4.3 --build 11
```

把构建产物移到 `~/Applications/Microsoft Office From Windows.app`。已安装用户先备份 ZIP 并按[升级步骤](references/workflow.md#构建和升级)操作，保持同一签名；安装后移除展开的临时副本，避免“打开方式”出现多个版本。

打开应用，在本机窗口选择 VM 并填写当前 Windows 登录账户、真实账户密码、Mac 共享账户密码和必要的 VM 加密密码。不要把密码发给 AI 或写进命令行示例。应用会验证 Windows 接口、共享读写和 Office 路径，然后按选择注册默认打开方式。

macOS 需要开启“文件共享”，将当前个人文件夹共享为 `FusionMacHome`，关闭访客，并在共享选项中启用当前 Mac 账户。此共享范围覆盖个人文件夹，请在设置前确认这是你希望的范围。

## 文件格式和图标

| 应用 | 专用后缀 |
| --- | --- |
| Word | doc、docx、docm、dot、dotx、dotm |
| Excel | xls、xlsx、xlsm、xlsb、xlt、xltx、xltm、xla、xlam、xlw |
| PowerPoint | ppt、pptx、pptm、pot、potx、potm、pps、ppsx、ppsm、ppa、ppam、sldx、sldm |

![Word icon](assets/fusion-office/icons/WordDocument.png)
![Excel icon](assets/fusion-office/icons/ExcelDocument.png)
![PowerPoint icon](assets/fusion-office/icons/PowerPointDocument.png)

公开版本使用项目原创图标，随代码使用 MIT 许可，不包含 Microsoft 官方图标。通用类型 CSV、TXT、PDF 等不会自动改关联。加载项、模板和放映文件按 Office 自身规则处理。

Finder 可能优先显示内容缩略图。图标异常时看[排查方法](references/troubleshooting.md#finder-图标)；系统 API 返回正确图标不代表 Finder 当前窗口一定正确显示。

## 凭据与数据边界

- 配置在 `~/Library/Application Support/Fusion Office/`，不包含密码；密码保存于本机钥匙串。
- 通过 SMB 编辑原文档，路径解析会阻止符号链接逃出共享的个人文件夹。
- 桥接请求通过 stdin 传给 Python；`vmrun` 认证仍须使用其命令参数，不应记录完整进程命令行。
- Mac 和 Windows 用户临时目录中会短暂创建请求文件，完成后尽力清理，不把这些文件作为日志提交。
- 默认关联、SMB 设置、钥匙串和本机签名只在明确执行安装或维护时修改；只读检查不会启动虚拟机或读取钥匙串。

## 测试和贡献

```sh
python3 assets/fusion-office/test_bridge.py
xcrun swiftc -typecheck assets/fusion-office/Launcher.swift
```

12 项桥接用例覆盖路径边界、文件名、动态地址、认证错误脱敏和 29 种后缀分发。macOS CI 运行这些测试及 Swift 类型检查；它不提供真实 Windows VM，不能代替交互会话、SMB 和实际文件打开验证。完整验证范围见[参考结果](references/tested-behavior.md)。

图标源码可重建：

```sh
xcrun swift scripts/generate-icons.swift assets/fusion-office/icons
```

欢迎 issue 和 pull request。报错请提供 macOS / Fusion / Windows 版本和已脱敏错误，不上传密码、账户邮箱、虚拟机文件、配置或私人文档。

## License

[MIT](LICENSE)。第三方产品、商标和授权说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。这是独立项目，与 Microsoft 或 VMware 无隶属或官方支持关系。
