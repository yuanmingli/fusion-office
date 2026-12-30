---
name: fusion-office
description: 在 macOS 中配置、维护和排查 Microsoft Office From Windows，通过 VMware Fusion 调用 Windows Word、Excel、PowerPoint 打开 Mac 原文件。适用于稳定共享、vmrun 交互会话、钥匙串授权、升级和文件图标问题；不用于编辑文档内容。
---

# Microsoft Office From Windows

配置或维护 Office 桥接方案，使用附带源码构建应用。目标是双击 Mac 文档后立即显示 Fusion，让 Windows Office 直接编辑原文件。

## 选择工作入口

- 已安装应用的问题：先运行 `python3 <skill目录>/scripts/check_installation.py`，按需读取[排查方法](references/troubleshooting.md)。检查只读，不访问钥匙串、不启动虚拟机。
- 安装、重建、升级或增加格式：读取[工作流程与架构](references/workflow.md)。工程在 `assets/fusion-office/`，编辑前复制到任务工作目录。
- 了解已验证的边界：读取[验证范围](references/tested-behavior.md)，再核对当前机器，不把参考环境的历史记录当作当前诊断结论。
- 图标问题：按[图标排查](references/troubleshooting.md#finder-图标)处理。系统接口返回正确图标不代表 Finder 实际显示正确。

## 从 Codex 打开文件

当 Codex 代用户打开本机文档时，使用显式应用入口，不要只调用 `open <文件>` 依赖当前客户端的默认关联：

```sh
python3 <skill目录>/scripts/open_with_fusion_office.py '/Users/用户名/Documents/文件.xlsb'
```

该入口直接指定正式启动器，立即返回并把文件交给 Windows Office；`xlsb` 会按 Excel 路由。Finder 中的双击行为仍由 macOS 文件关联控制，两条路径互不覆盖。

## 保持已验证行为

- 正式应用为 `~/Applications/Microsoft Office From Windows.app`，标识 `local.ymli.fusion-office`。更新沿用本机固定签名、配置和钥匙串记录，不退回临时签名。
- 根据 `.vmx` 中网卡配置找到 NAT 网络，再读对应 `nat.conf` 的 `hostIp`，每次打开重新读取。不硬编码 Wi-Fi IP，不依赖曾返回 `127.0.0.1` 的 `.local` 名称。
- `FusionMacHome` 共享当前个人文件夹，关闭访客访问。解析符号链接后文档仍须在共享范围内；NAS 和外部卷不属于当前实现。
- Windows Office 在当前已登录用户的交互会话运行。PIN、Windows 账户密码、Mac 密码和 VM 加密密码不可混用。秘密通过应用本地窗口输入，不索要聊天中的密码，不导出已有钥匙串内容。
- 保持一次合并钥匙串读取和进程内缓存；先激活 Fusion，再等待认证及加载，不在完成时重新抢焦点。
- 图标声明、关联、文件选择和程序分发共用 `office-formats.json`，当前 29 种专用后缀。CSV、TXT、PDF 等通用类型按用户意图另行处理。
- 新版只保留一份展开的正式应用。备份使用 ZIP，临时构建副本用完取消注册并删除，避免“打开方式”重复。
- 图标修复前后核对文档字节不变。仅对用户指定或认可的文件写自定义图标，不全盘批量覆盖。参考环境中 Finder `update` 会清除自定义图标标记，修复后避免调用。

## 可复用资源

- `assets/fusion-office/`：Swift 启动器、Python 桥接、PowerShell 客户端、固定签名构建工具、29 种格式清单、12 个桥接用例及项目原创图标。
- `scripts/check_installation.py`：不输出账号或密码的状态检查。
- `scripts/repair-file-icons.swift <文件>…`：给指定文件设置图标，核对内容并检查自定义标记，不调用 Finder `update`。
- `scripts/audit-icons.swift <临时目录>`：创建 29 个空白样本，检查系统图标和关联，生成联系表；不验证 Finder 当前显示。
- `scripts/check-real-icon.swift <文件> <输出PNG>`：读取实际文件的系统图标与默认程序，不修改原文件。
- `scripts/list-registrations.swift`：列出已注册的同标识应用副本。
- `scripts/set-folder-icons.applescript <文件夹>`：仅关闭指定文件夹窗口的内容预览，不使用 `update`。

## 完成标准

按当前任务验证相关行为，不为打包或诊断重复启动 Office、读取真实密码或重装应用。升级核对签名、资源、相关测试及副本清理；接口问题区分 Windows 与 SMB 认证阶段；图标在系统检查通过后仍需真实 Finder 显示或用户确认。报告实际验证范围，不把元数据检查描述为完整端到端成功。
