# 工作流程与架构

## 调用链与工程

Finder 打开事件 → Swift 常驻启动器立即激活 Fusion → 从合并钥匙串读取凭据 → stdin 启动 Python → 动态获取 NAT 地址 → `vmrun` 进入 Windows 桌面会话 → PowerShell 建立 SMB 连接 → Office 打开同一 UNC 原文件。不复制文档到 Windows，不依赖 HGFS 共享文件夹 UI。

Codex 代用户打开文件时使用 `scripts/open_with_fusion_office.py`，显式指定正式启动器；这样不依赖 Codex 客户端自己的默认文件关联，`.xlsb` 也会按 Excel 路由。Finder 双击仍使用 macOS 的 Launch Services 关联。

| 文件 | 职责 |
| --- | --- |
| `Launcher.swift` | Cocoa 窗口、打开事件、钥匙串、配置、焦点及关联 |
| `bridge.py` | NAT 地址、路径边界、共享、vmrun 和临时文件回收 |
| `guest.ps1` | 桌面会话、PowerShell FileSystem provider SMB 连接、Office 路径查找和启动 |
| `office-formats.json` | 三类应用的后缀与图标映射，当前 29 种 |
| `build.py` | 逐后缀生成类型声明、编译、固定签名及自检 |
| `prepare_signer.py` | 首次创建本机签名身份；存在时复用 |
| `test_bridge.py` | 路径边界、动态地址、错误脱敏、认证及所有后缀路由 |

`config.json` 只含 `vmPath`、`guestUser`、`associate`、`verified` 和可选 `powerpointAvailable`。`last-result.json` 是最近结果，`registration-cleanup.json` 是副本清理记录。凭据为钥匙串中的合并 JSON，含 `vmPassword`、`guestPassword`、`macPassword`；旧版三条记录只用于迁移。

## 安装和恢复

1. 先复用已有应用、配置、VM 和签名身份，避免重新索要已验证凭据。
2. Windows 内安装激活桌面 Office，登录桌面，保持 VMware Tools 运行，网卡使用 NAT。
3. macOS 开启文件共享，`FusionMacHome` 指向个人文件夹并关闭访客；在“文件共享 → 选项”启用当前 Mac 账号的 Windows 文件共享。
4. 构建安装后用 `open -a 'Microsoft Office From Windows'` 打开本机设置界面。需要重新验证已有设置时用 `--verify-saved`。
5. 密码只在本机窗口输入。验证覆盖 Windows 认证、共享读写和 Office 安装路径，检测到 PowerPoint 后才关联其类型。
6. 只有任务需要真实打开时，才用用户认可的样例验证双击和原文件保存。

PIN 不等于账户密码；Microsoft 账户常使用 `MicrosoftAccount\邮箱`，以真实交互登录身份和验证结果为准。工程无法恢复遗失的 Windows 密码或虚拟机加密密码。

## 构建和升级

复制 `assets/fusion-office/` 到当前任务 `work/` 后修改；完成修订后有意同步回 Skill，避免源码漂移。下面变量指向实际工作目录，不能把占位符逐字使用：

```sh
python3 "$office_source/test_bridge.py"
python3 "$office_source/build.py" --output "$office_staging/Microsoft Office From Windows.app" --version 1.4.3 --build 11
```

修改功能时递增 version/build。构建依赖 macOS Command Line Tools 的 Swift、系统 Python 和签名工具，首次构建会创建本机身份；只打包文档时不必重新构建或访问钥匙串。

升级前校验 Bundle ID，现有应用备份为 ZIP。确认启动器无未完成任务后再替换规范路径。沿用相同签名身份并检查 `codesign --verify --deep --strict` 与 `--self-check`。

正式安装后取消临时构建包的注册并移除本次创建的展开副本，再运行正式应用 `--install-associations`。未注册副本执行 `lsregister -u` 可能返回 `-10814`；仅在确认为未注册时视为非阻塞。不要保留展开的备份。

正式程序注册关联时会把个人目录内相同标识、不高于当前版本的副本取消注册并移到废纸篓；操作前了解此影响。不通过删除签名目录或重建已有证书解决普通构建问题，私钥不进入备份或 Skill。

## 应用内置参数

以下参数传给正式应用 `Contents/MacOS/FusionOffice`：

| 参数 | 作用 |
| --- | --- |
| `--self-check` | 校验应用资源 |
| `--credentials-check` | 真实读取凭据，仅输出可用性及缓存计数，可能触发系统授权 |
| `--keychain-self-test` | 写入并删除测试钥匙串项，仅在专项排查使用 |
| `--install-associations` | 清理旧副本并重设类型关联 |
| `--verify-saved` | 实际执行 Windows 和 SMB 验证并显示结果 |
| `--windows-credentials` | 打开本地 Windows 账户修改窗口 |

## 扩展格式与秘密边界

扩展时修改统一 JSON，构建器优先使用系统 UTI，未知后缀使用稳定的 `local.ymli.fusion-office.<ext>`。运行相关路由测试和系统图标检查。用户未要求时，不把通用格式 CSV、TXT、PDF 等关联到本应用。

Swift 向 Python 通过 stdin 传秘密，但 `vmrun` 的认证参数会出现在其进程参数中；不要宣称全链路从无参数密码，不记录其完整命令行。Mac SMB 密码通过 PowerShell `New-PSDrive -Credential` 传入 FileSystem provider，不进入 `net use` 或 `cmd.exe` 参数。这样每次请求不再运行 `Add-Type` 编译 C# 网络连接代码，避免该编译阶段偶发拖慢 `vmrun runProgramInGuest`。

桥接创建短期请求文件：Mac 端 `0600`，Windows 端使用认证用户临时目录，完成或失败都会尽力清理。不要把真实请求、响应、临时文件或已有配置打包；共享验证使用随机标记并在完成后删除。

## 图标与授权

公开仓库附带项目原创的 W、X、P 文档图标及桥接应用图标，随代码使用 MIT 许可。用 `scripts/generate-icons.swift` 和 macOS `iconutil` 可再生成图标；不分发 Microsoft 标志或其他官方品牌素材。Office、Windows、Microsoft、VMware 等名称用于说明兼容性，不代表官方支持或关联。
