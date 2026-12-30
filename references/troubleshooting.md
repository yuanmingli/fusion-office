# 排查方法

按出错阶段定位。不要把 Windows 登录错误归咎于 Mac SMB，也不要因一次失败要求重置所有凭据。

## 只读检查

`scripts/check_installation.py` 输出安装版本、配置是否验证、VM 是否存在、动态 NAT 地址、共享状态和签名元数据存在性，不读钥匙串或输出账号。配置里的历史 `verified=true` 不等于本次端到端成功。

必要时在本地读取 `.vmx` 和 Fusion `nat.conf`；不要打印加密 VM 内容、密码或 `vmrun` 完整命令行。仅为确认当前故障而读取 `last-result.json` 中的错误，并避免把敏感字段直接回显。

## 常见错误

| 现象或错误 | 针对性处理 |
| --- | --- |
| `Invalid user name or password for the guest OS` | 尚未进入共享认证阶段。核对 Windows 真实账户密码，而非 PIN、Mac 密码或 VM 加密密码；Microsoft 账户可能需要 `MicrosoftAccount\邮箱`。用密码实际登录一次，再通过本机窗口更新 |
| `The specified guest user does not match the user currently logged in interactively` | `-interactive` 账户必须对应当前 Windows 桌面用户，不是任意管理员或服务账户；不要为绕过错误新建另一身份 |
| `A specified logon session does not exist` | 区分是 SMB 凭据流程还是 vmrun 阶段；当前实现走 NAT 地址、明确 Mac 账户和 PowerShell FileSystem provider，不依赖有问题的 `.local` 或 Windows 凭据弹窗 |
| 双击文件后 PowerShell 长时间卡住 | 当前实现使用 `New-PSDrive -PSProvider FileSystem -Credential` 建立 SMB 连接，不再在每次请求执行 `Add-Type` 编译 C#。若仍然超过等待上限，按 VMware Tools、Windows 桌面会话和 SMB 错误分别排查，不要把等待窗口当成 Office 死锁 |
| SMB 错误 86 | Windows 认证已经通过；检查 Mac“文件共享 → 选项”是否启用该账号及 Mac 登录密码，不要改 Windows 密码 |
| SMB 错误 1219 | 仅断开到当前 Mac NAT 地址的冲突共享连接；不要用 `net use * /delete` 影响其他 NAS |
| `.local` 返回 `127.0.0.1` | 不继续把它作为共享地址；从当前 Fusion NAT 配置动态读取 hostIp |
| VMware Tools 未就绪或超时 | 启动 VM 并登录，核对 Tools；等待有界，不无限重试密码 |
| 共享验证成功，但特定目录无法打开 | 检查文件真实位置、云端是否下载、SMB 权限和 macOS 隐私权限。Public 中测试成功不代表所有个人目录均可访问 |
| Office 找不到或启动失败 | 在 Windows 内确认安装、激活及首次运行；PowerPoint 缺失时只保留 Word/Excel，不谎报 PPT 支持 |

虚拟机加密密码使用已保存且有效的凭据；未知密码不能通过本工程直接读取恢复。当前不需要重设已成功的 Microsoft 账户格式。

## 多次钥匙串提示

核对应用是否有多个展开副本、Bundle ID 是否不变、是否使用了新的临时签名；固定签名公开元数据在 `~/Library/Application Support/Fusion Office/signing/identity.json`。不要删除这个目录或导出私钥。

确认单条合并记录和常驻缓存仍在。必要时运行 `--credentials-check`，它只打印一次读取和缓存计数，但会真实访问凭据，可能触发系统授权。解锁或一次性“始终允许”应由用户在本机系统窗口完成。

## Finder 图标

先分清类型图标、内容缩略图、自定义图标和 Finder 当前显示，不能只看 NSWorkspace 的返回值就宣称修复成功。

1. 对指定文件检查后缀、默认应用、`xattr` 名称及系统图标。可用 `check-real-icon.swift` 输出 PNG；不用打开或改写文档内容。
2. 核对统一格式清单和构建后的 `CFBundleDocumentTypes` / `UTImportedTypeDeclarations`。`audit-icons.swift` 会创建 29 种样本并检查系统返回图标和关联，只用于这个层面。
3. 文件夹启用“显示图标预览”时，Finder 可能优先画缩略图。用户希望固定类型图标时，运行 `osascript <skill目录>/scripts/set-folder-icons.applescript <指定文件夹>`；它不全局修改其他文件夹，不调用 `update`。
4. 必要时重启 Finder 刷新其内存缓存，但这是一个排查动作，不是已解决的证据。用户正在复制文件时避免重启。退出后立即 `open` 可能报 `-600`，等退出完成再打开，不无限循环。
5. 系统图标正确但 Finder 仍为空白时，可仅对用户指定的文件设置自定义图标：

```sh
xcrun swift "$office_skill/scripts/repair-file-icons.swift" '/实际路径/文件.xlsx' '/实际路径/文件.pptx'
```

脚本从规范安装应用读取对应 ICNS，核对文档内容哈希，保存并复查 FinderInfo 标记，不使用 Finder `update`。更改自定义图标会写入资源叉和元数据，原文档数据不变。不要为了图标问题重新保存文档、把文件改成另一种 Office 格式，或覆盖已有文档。

6. 本机已复现 Finder `update` 清除自定义图标标记，因此修复后不要对文件或父目录调用该操作，也不要调用旧版包含该步骤的脚本。
7. 用单独一次读取复查标记是否持续，再让用户确认真实 Finder 显示。不要多次“修好”后才发现只是接口返回成功。

### 元数据细节

`com.apple.FinderInfo` 是 32 字节，第 8–9 字节为大端标记；自定义图标位为 `0x0400`。设置时保留其他字节。读取资源叉时，`xattr -p` 的二进制显示容易被 NUL 截断，使用 `xattr -px` 后解码十六进制。有效图标资源通常包含 `icns`、资源 ID `-16455`。

撤销自定义图标时，用 `NSWorkspace.setIcon(nil, forFile:…, options:[])` 恢复类型图标，并核对标记。不要无差别删除整个资源叉，它可能含有文件原有的其他资源。

## 发布与完成验证

维持只一份展开的正式 `.app`，ZIP 备份不展开。系统图标检查、窗口切换、Windows 认证、共享读写和真实 Office 文档打开属于不同验证点，只报告本次实际检查的部分。修改 Skill 文档时无需重新读取密码、修改共享或启动 Office。
