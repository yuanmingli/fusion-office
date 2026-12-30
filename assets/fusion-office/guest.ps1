param([string]$RequestFile, [string]$ResponseFile)
$ErrorActionPreference = 'Stop'
$result = @{ ok = $false }
try {
    $request = Get-Content -LiteralPath $RequestFile -Raw -Encoding UTF8 | ConvertFrom-Json
    Remove-Item -LiteralPath $RequestFile -Force -ErrorAction SilentlyContinue
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    if ($session -eq 0 -or -not (Get-Process explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session)) {
        throw '接口没有进入已登录的 Windows 桌面会话。请使用正在登录 Windows 桌面的账户运行设置，并保持该用户登录。'
    }

    # Use PowerShell's built-in FileSystem provider. This avoids compiling C#
    # with a C# type compilation on every request, which could make vmrun appear to hang.
    $remote = '\\' + $request.host + '\' + $request.share
    $secure = ConvertTo-SecureString $request.macPassword -AsPlainText -Force
    $credential = New-Object System.Management.Automation.PSCredential($request.macUser, $secure)
    $driveName = 'FO' + ([Guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        New-PSDrive -Name $driveName -PSProvider FileSystem -Root $remote -Credential $credential -Scope Global -ErrorAction Stop | Out-Null
    } catch {
        $detail = $_.Exception.Message
        if ($detail -match '1219|Multiple connections|multiple connections') {
            throw "SMB 错误 1219：Windows 已用另一个账号连接这个 Mac。请在 Windows 断开到 $($request.host) 的旧共享连接后重试；不需要断开其他 NAS。"
        }
        throw "Mac 文件共享登录失败：$detail。请在 Mac 的文件共享 → 选项中，启用当前 Mac 账号的 Windows 文件共享，并核对 Mac 登录密码。"
    }
    $request.macPassword = $null

    function Find-Office([string]$name) {
        foreach ($prefix in @('Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\',
                               'Registry::HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\',
                               'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\')) {
            $key = Get-Item -LiteralPath ($prefix + $name) -ErrorAction SilentlyContinue
            if ($key) {
                $candidate = [Environment]::ExpandEnvironmentVariables([string]$key.GetValue('')).Trim('"')
                if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate }
            }
        }
        $roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, ${env:ProgramW6432}) | Where-Object { $_ } | Select-Object -Unique
        foreach ($root in $roots) {
            foreach ($folder in @('Microsoft Office\root\Office16', 'Microsoft Office\Office16', 'Microsoft Office\Office15')) {
                $candidate = Join-Path (Join-Path $root $folder) $name
                if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
            }
        }
        throw "在 Windows 中未找到 $name。请先安装桌面版 Microsoft Office 并完成激活。"
    }

    if ($request.action -eq 'verify') {
        $text = [IO.File]::ReadAllText($request.path)
        if ($text -ne $request.token) { throw '共享路径读到了不匹配的文件，验证未通过。' }
        [IO.File]::WriteAllText($request.path, ($request.token + ':windows-write-ok'), (New-Object Text.UTF8Encoding($false)))
        $powerpoint = $null
        try { $powerpoint = Find-Office 'POWERPNT.EXE' } catch { }
        $result = @{ok = $true; word = (Find-Office 'WINWORD.EXE'); excel = (Find-Office 'EXCEL.EXE'); powerpoint = $powerpoint; session = $session}
    } else {
        # Validate the whole batch before launching any document.
        $jobs = @()
        foreach ($file in $request.files) {
            if (-not (Test-Path -LiteralPath $file.path -PathType Leaf)) {
                throw "Windows 无法读取文件：$($file.path)。请检查该目录的共享权限，以及云盘文件是否已下载到 Mac。"
            }
            $exe = switch ($file.kind) {
                'excel' { Find-Office 'EXCEL.EXE' }
                'word' { Find-Office 'WINWORD.EXE' }
                'powerpoint' { Find-Office 'POWERPNT.EXE' }
                default { throw '无法识别的 Office 文档类型。' }
            }
            $jobs += @{exe = $exe; path = $file.path}
        }
        foreach ($job in $jobs) {
            # Filenames are data; no cmd.exe, Invoke-Expression, or script interpolation.
            $quotedPath = '"' + $job.path + '"'
            $process = Start-Process -FilePath $job.exe -ArgumentList $quotedPath -PassThru
            Start-Sleep -Milliseconds 250
            if ($process.HasExited -and $process.ExitCode -ne 0) {
                throw "Office 启动失败，退出码：$($process.ExitCode)。请在 Windows 中手动打开 Office 检查激活状态。"
            }
        }
        $result = @{ok = $true; count = $jobs.Count; session = $session}
    }
} catch {
    $result = @{ok = $false; error = $_.Exception.Message}
} finally {
    Remove-Item -LiteralPath $RequestFile -Force -ErrorAction SilentlyContinue
    $json = $result | ConvertTo-Json -Depth 8 -Compress
    [IO.File]::WriteAllText($ResponseFile, $json, (New-Object Text.UTF8Encoding($false)))
}
