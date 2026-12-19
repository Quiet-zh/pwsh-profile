<#
.SYNOPSIS
    一键配置 PowerShell 7 个人环境：oh-my-posh 主题 / Terminal-Icons / 历史搜索 / WinGet.CommandNotFound / 执行策略。
.DESCRIPTION
    在新主机上运行本脚本即可复现本机 pwsh 配置。

    交互方式：以 TUI 多选框列出全部可安装项，支持上下键移动、空格勾选、
    A 全选、N 取消全选、Enter 确认、Esc 退出。双击「启动配置.cmd」可弹出终端窗口。

    进度反馈：下载任务显示真实字节百分比进度条；静默命令（winget/msiexec）显示进度提示；
    整体流程显示 [i/N] 阶段进度。非交互终端自动降级为普通文本输出。

    冗余策略：每个依赖都准备了多条安装通道（含国内镜像兜底），前一条失败会自动尝试下一条，
    全部失败时才提示手动处理，不会因为单一渠道（如 winget 源异常、GitHub 限流）而中断。

    管理员权限：需要提权的操作（如 msiexec 安装）会检测权限；非管理员时会提示，
    可用 -Elevate 自动申请 UAC 提权，或手动以管理员身份运行。

    已安装依赖：TUI 会检测每个依赖的安装状态，已安装的项可用空格切换「跳过/重装/卸载」。
    脚本若从 Windows PowerShell 5.1 启动，会自动切换到 PowerShell 7 执行。
.PARAMETER Theme
    oh-my-posh 主题名，默认 neko.omp.json。
.PARAMETER DryRun
    只预览将要执行的操作，不安装、不写文件、不修改 PATH；跳过 TUI，默认全选。
.PARAMETER SkipPwshPrompt
    跳过 PowerShell 7 安装/更新询问。
.PARAMETER NoTui
    不使用 TUI，改为默认全选全部依赖（适合脚本化调用）。
.PARAMETER Elevate
    需要时自动通过 UAC 申请管理员权限并重新运行脚本。
.PARAMETER ForceAdmin
    内部参数：提权后标记，避免重复提权。
.NOTES
    版本: 1.4.0
    作者: GitHub Quiet-zh
    用法: powershell -ExecutionPolicy Bypass -File .\install.ps1
          pwsh -File ./install.ps1
#>
[CmdletBinding()]
param(
    [string]$Theme = 'neko.omp.json',
    [switch]$DryRun,
    [switch]$SkipPwshPrompt,
    [switch]$NoTui,
    [switch]$Elevate,
    [switch]$ForceAdmin
)

$Script:Version = '1.4.0'
$Script:Author = 'GitHub Quiet-zh'
$ErrorActionPreference = 'Stop'
$Script:Failed = @()
$Script:RestartNeeded = @()
$Script:PermissionIssues = @()

# ---------------- 管理员权限 ----------------
function Test-IsAdmin {
    try {
        $principal = New-Object System.Security.Principal.WindowsPrincipal(
            [System.Security.Principal.WindowsIdentity]::GetCurrent()
        )
        return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Request-Elevation {
    if (Test-IsAdmin) { return }
    if ($DryRun) { Write-Tip 'DryRun: 需要管理员权限（已跳过提权）'; return }
    if (-not $Elevate) {
        Write-Host "`n[需要管理员权限] 当前操作需要管理员权限，但脚本未被授予。" -ForegroundColor Yellow
        Write-Host '  请以管理员身份重新运行本脚本，或加上 -Elevate 参数自动申请。' -ForegroundColor Yellow
        throw '需要管理员权限'
    }
    Write-Host "`n正在申请管理员权限（UAC）..." -ForegroundColor Yellow
    $scriptPath = $MyInvocation.ScriptName
    if (-not $scriptPath) { $scriptPath = $MyInvocation.MyCommand.Path }
    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$scriptPath`"", '-ForceAdmin')
    if ($Theme -ne 'neko.omp.json') { $args += @('-Theme', $Theme) }
    if ($SkipPwshPrompt) { $args += '-SkipPwshPrompt' }
    if ($NoTui) { $args += '-NoTui' }
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList $args -Verb RunAs -Wait
        Write-Ok '管理员操作完成'
    } catch {
        throw "提权失败：$($_.Exception.Message)"
    }
}

# ---------------- 运行前权限预检 ----------------
# 在 TUI 交互前一次性检查所有权限敏感点，避免运行中途因权限不足中断。
$Script:Preflight = @{ Admin=$false; WritableDirs=@(); BlockedDirs=@(); Issues=@() }

function Test-DirectoryWritable {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        try {
            New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop | Out-Null
        } catch { return $false }
    }
    $probe = Join-Path $Path (".pwsh-profile-write-test-" + [guid]::NewGuid().ToString('N'))
    try {
        [System.IO.File]::WriteAllText($probe, 'test', [System.Text.Encoding]::UTF8)
        Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
        return $true
    } catch { return $false }
}

function Invoke-PermissionPreflight {
    $pf = $Script:Preflight
    $pf.Admin = Test-IsAdmin
    if ($DryRun) { Write-Tip 'DryRun: 权限预检（只读检查，不创建测试文件）' }

    # 1. 管理员状态（信息项，非阻断）
    if ($pf.Admin) { Write-Ok '权限预检：当前为管理员' }
    else { Write-Tip '权限预检：当前为标准用户（默认用户级安装无需管理员）' }

    # 2. 执行策略（非阻断，提示即可）
    try {
        $policy = Get-ExecutionPolicy -ErrorAction Stop
        if ($policy -in @('Restricted', 'Undefined')) {
            Write-Tip "执行策略为 $policy，双击 .cmd 已用 -ExecutionPolicy Bypass 绕过；命令行运行请加该参数"
            $pf.Issues += "ExecutionPolicy=$policy"
        } else {
            Write-Ok "权限预检：执行策略 $policy"
        }
    } catch { $pf.Issues += '无法读取执行策略' }

    # 3. 关键目录可写性
    $dirs = @(
        @{ Name='临时目录'; Path=$env:TEMP },
        @{ Name='用户文档'; Path=(Join-Path $env:USERPROFILE 'Documents') },
        @{ Name='PowerShell 配置'; Path=(Join-Path $env:USERPROFILE 'Documents\PowerShell') },
        @{ Name='本地程序目录'; Path=(Join-Path $env:LOCALAPPDATA 'Programs') }
    )
    foreach ($d in $dirs) {
        if (-not $d.Path) { continue }
        $writable = if ($DryRun) { Test-Path -LiteralPath $d.Path } else { Test-DirectoryWritable -Path $d.Path }
        if ($writable) {
            $pf.WritableDirs += $d.Name
            Write-Ok "权限预检：$($d.Name) 可写"
        } else {
            $pf.BlockedDirs += "$($d.Name)($($d.Path))"
            Write-Tip "权限预检：$($d.Name) 不可写：$($d.Path)"
        }
    }

    # 4. winget 可用性（信息项）
    if (Test-Winget) { Write-Ok '权限预检：winget 可用' }
    else { Write-Tip '权限预检：winget 不可用，将使用镜像/手动方案' }

    # 汇总：关键目录不可写给出明确指引
    if ($pf.BlockedDirs.Count -gt 0) {
        Write-Host "`n[权限提示] 以下目录不可写，相关依赖可能无法安装：" -ForegroundColor Yellow
        $pf.BlockedDirs | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
        Write-Host '  建议：以管理员身份运行，或检查上述目录权限。' -ForegroundColor Yellow
    }
    return $pf
}

# 安全写入：捕获权限/IO 异常，记录到权限问题列表而不中断脚本
function Invoke-SafeWrite {
    param(
        [Parameter(Mandatory)][scriptblock]$Action,
        [Parameter(Mandatory)][string]$Description
    )
    if ($DryRun) { Write-Tip "DryRun: $Description"; return $true }
    try {
        & $Action
        return $true
    } catch {
        $msg = $_.Exception.Message
        Write-Tip "写入失败（$Description）：$msg"
        $Script:PermissionIssues += "$Description - $msg"
        return $false
    }
}

# 判断指定操作是否需要管理员；若需要则按需申请（在 TUI 前调用，避免丢失选择）
function Ensure-AdminForOperations {
    param([string[]]$Needed)
    if ($Needed.Count -eq 0) { return }
    if (Test-IsAdmin) { return }
    Write-Host "`n[权限检查] 所选操作包含可能需要管理员权限的项：$($Needed -join '、')" -ForegroundColor Yellow
    if (Confirm-YesNo '  是否申请管理员权限以继续？' 'Y') {
        Request-Elevation
        exit 0
    } else {
        Write-Tip '已取消提权；相关操作可能因权限不足失败，脚本会尽量降级处理'
    }
}

# ---------------- 输出辅助 ----------------
function Write-Step { param([string]$Msg) Write-Host "`n==> $Msg" -ForegroundColor Cyan }
function Write-Ok   { param([string]$Msg) Write-Host "    [OK] $Msg" -ForegroundColor Green }
function Write-Tip  { param([string]$Msg) Write-Host "    [提示] $Msg" -ForegroundColor Yellow }
function Write-Skip { param([string]$Msg) Write-Host "    [跳过] $Msg" -ForegroundColor DarkGray }

function Confirm-YesNo {
    param([string]$Prompt, [string]$Default = 'Y')
    if ($DryRun) {
        Write-Tip "DryRun: 询问「$Prompt」，按默认 $Default 处理"
        return ($Default -eq 'Y')
    }
    $suffix = if ($Default -eq 'Y') { '[Y/n]' } else { '[y/N]' }
    $answer = Read-Host "    $Prompt $suffix"
    if ([string]::IsNullOrWhiteSpace($answer)) { return ($Default -eq 'Y') }
    return $answer.Trim().Substring(0, 1).ToUpper() -eq 'Y'
}

# ---------------- 进度条 ----------------
# 单行动画进度条：用 \r 回车到行首覆盖重绘，不换行。
# 非交互终端（输出被重定向）自动降级为普通文本，避免污染日志。
$script:ProgressEnabled = $true
try {
    $null = [Console]::CursorLeft
} catch {
    $script:ProgressEnabled = $false
}

function Write-Progress-Bar {
    param(
        [Parameter(Mandatory)][string]$Label,
        [int]$Percent = -1,
        [string]$Detail = ''
    )

    $barWidth = 24
    if ($Percent -lt 0) {
        # 不确定进度：旋转指示器
        $frame = [int]([DateTime]::Now.Milliseconds / 125) % 4
        $spinner = @('|', '/', '-', '\')
        $bar = ' ' + $spinner[$frame] + ' '
        $pctText = '  -- '
    } else {
        $filled = [int][Math]::Floor($barWidth * $Percent / 100.0)
        $bar = ('█' * $filled) + ('-' * ($barWidth - $filled))
        $pctText = ('{0,3}%' -f $Percent)
    }

    $line = "  $bar $pctText  $Label $Detail"

    if ($script:ProgressEnabled) {
        try {
            Write-Host -NoNewline ("`r" + $line.PadRight(96))
            return
        } catch {
            $script:ProgressEnabled = $false
        }
    }
    Write-Host $line
}

function Complete-Progress-Bar {
    # 结束进度行：补满 100% 并换行，恢复光标
    if ($script:ProgressEnabled) {
        try {
            Write-Host -NoNewline ("`r" + (' ' * 96) + "`r")
            return
        } catch {}
    }
}

function Invoke-DownloadWithProgress {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][string]$OutFile,
        [string]$Label = '下载中'
    )
    if ($DryRun) {
        Write-Tip "DryRun: 下载 $Uri -> $OutFile"
        return
    }

    # 用 HttpWebRequest 流式读取，实时计算字节百分比
    $request = [System.Net.HttpWebRequest]::Create($Uri)
    $request.UserAgent = 'pwsh-profile-bootstrap'
    $request.Timeout = 600000
    $response = $null
    try {
        $response = $request.GetResponse()
        $totalBytes = $response.ContentLength
        $inputStream = $response.GetResponseStream()
        $outputStream = [System.IO.File]::Create($OutFile)
        try {
            $buffer = New-Object byte[] 65536
            $downloaded = [long]0
            $lastPct = -1
            while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                $outputStream.Write($buffer, 0, $read)
                $downloaded += $read
                if ($totalBytes -gt 0) {
                    $pct = [int][Math]::Min(100, [Math]::Floor($downloaded * 100.0 / $totalBytes))
                    if ($pct -ne $lastPct) {
                        $mb = '{0:N1}/{1:N1} MB' -f ($downloaded / 1MB), ($totalBytes / 1MB)
                        Write-Progress-Bar -Label $Label -Percent $pct -Detail $mb
                        $lastPct = $pct
                    }
                } else {
                    $mb = '{0:N1} MB' -f ($downloaded / 1MB)
                    Write-Progress-Bar -Label $Label -Percent -1 -Detail $mb
                }
            }
        } finally {
            $outputStream.Dispose()
            $inputStream.Dispose()
        }
        if ($totalBytes -gt 0) {
            Write-Progress-Bar -Label $Label -Percent 100 -Detail '完成'
        }
        Complete-Progress-Bar
    } finally {
        if ($null -ne $response) { $response.Dispose() }
    }
}

# ---------------- TUI 多选框 ----------------
# 把 Console 操作抽象成函数，便于在非交互环境测试键盘逻辑
function Clear-Tui { [Console]::Clear() }
function Read-TuiKey { return [Console]::ReadKey($true) }
function Set-TuiCursor { param([bool]$Visible) [Console]::CursorVisible = $Visible }

function Get-DisplayWidth {
    param([string]$Text)
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $w += if ([int][char]$ch -gt 127) { 2 } else { 1 }
    }
    return $w
}

function Format-Display {
    param([string]$Text, [int]$Width)
    $current = 0
    $result = ''
    foreach ($ch in $Text.ToCharArray()) {
        $charWidth = if ([int][char]$ch -gt 127) { 2 } else { 1 }
        if ($current + $charWidth -gt ($Width - 1)) { break }
        $result += $ch
        $current += $charWidth
    }
    return $result + (' ' * ($Width - $current))
}

# 三态动作：skip=跳过 / install=安装或重装 / uninstall=卸载
function Get-ActionLabel {
    param([string]$Action, [bool]$Installed)
    switch ($Action) {
        'install'   { return $(if ($Installed) { '重装' } else { '安装' }) }
        'uninstall' { return '卸载' }
        default     { return '跳过' }
    }
}

function Draw-Selector {
    param(
        [object[]]$Items,
        [int]$Index,
        [hashtable]$Actions,
        [string]$Version,
        [string]$Author
    )

    $W = 74
    $border = '+' + ('-' * ($W - 2)) + '+'
    Clear-Tui
    Write-Host $border -ForegroundColor DarkCyan
    Write-Host ('| ' + (Format-Display "pwsh-profile 一键配置 v$Version" 42) + (Format-Display "作者: $Author" ($W - 44)) + ' |') -ForegroundColor Magenta
    Write-Host $border -ForegroundColor DarkCyan
    Write-Host ('| ' + (Format-Display '[↑↓]移动 [空格]切换跳过/安装/重装/卸载 [A]全选 [N]取消 [Enter]确认 [Esc]退出' ($W - 4)) + ' |') -ForegroundColor DarkGray
    Write-Host $border -ForegroundColor DarkCyan

    for ($i = 0; $i -lt $Items.Count; $i++) {
        $item = $Items[$i]
        $action = $Actions[$item.Key]
        $label = Get-ActionLabel -Action $action -Installed $item.Installed
        $mark = "[$label]"
        $pointer = if ($i -eq $Index) { '>' } else { ' ' }
        $markColor = switch ($action) { 'install' { 'Green' } 'uninstall' { 'Red' } default { 'DarkGray' } }
        $line = "$pointer " + (Format-Display $mark 8) + (Format-Display $item.Name 20) + (Format-Display $item.Status 40)
        $color = if ($i -eq $Index) { 'Cyan' } else { 'Gray' }
        Write-Host ('| ' + $line + ' |') -ForegroundColor $color
    }

    Write-Host $border -ForegroundColor DarkCyan
    $installCount = @($Items | Where-Object { $Actions[$_.Key] -eq 'install' }).Count
    $uninstallCount = @($Items | Where-Object { $Actions[$_.Key] -eq 'uninstall' }).Count
    $summary = "安装/重装 $installCount 项，卸载 $uninstallCount 项，按 Enter 执行"
    Write-Host ('| ' + (Format-Display $summary ($W - 4)) + ' |') -ForegroundColor Yellow
    Write-Host $border -ForegroundColor DarkCyan
}

function Show-DependencySelector {
    param([object[]]$Items, [string]$Version, [string]$Author)

    # 默认：已安装项=跳过，未安装项=安装
    $actions = @{}
    foreach ($item in $Items) {
        $actions[$item.Key] = if ($item.Installed) { 'skip' } else { 'install' }
    }
    $index = 0

    if (-not [Environment]::UserInteractive) {
        Write-Tip '非交互环境：跳过 TUI，默认未装项安装、已装项跳过'
        return $actions
    }

    try {
        Set-TuiCursor -Visible $false
    } catch {
        Write-Tip '当前终端不支持隐藏光标：跳过 TUI，使用默认选择'
        return $actions
    }

    # 空格循环：未装项 skip->install->skip；已装项 skip->install(重装)->uninstall->skip
    $cycle = @{
        'False' = @('skip', 'install')
        'True'  = @('skip', 'install', 'uninstall')
    }

    try {
        while ($true) {
            Draw-Selector -Items $Items -Index $index -Actions $actions -Version $Version -Author $Author
            $key = Read-TuiKey
            switch ($key.Key.ToString()) {
                'UpArrow' {
                    $index = if ($index -le 0) { $Items.Count - 1 } else { $index - 1 }
                }
                'DownArrow' {
                    $index = if ($index -ge $Items.Count - 1) { 0 } else { $index + 1 }
                }
                'Spacebar' {
                    $item = $Items[$index]
                    $states = $cycle[$item.Installed.ToString()]
                    $cur = [array]::IndexOf($states, $actions[$item.Key])
                    $actions[$item.Key] = $states[($cur + 1) % $states.Count]
                }
                'A' {
                    foreach ($item in $Items) { $actions[$item.Key] = 'install' }
                }
                'N' {
                    foreach ($item in $Items) { $actions[$item.Key] = 'skip' }
                }
                'Enter' {
                    return $actions
                }
                'Escape' {
                    return $null
                }
            }
        }
    } catch {
        Write-Tip "TUI 交互中断（$($_.Exception.Message)），已取消配置"
        return $null
    } finally {
        try { Set-TuiCursor -Visible $true } catch {}
    }
}

# ---------------- 外部命令 / 多方案回退 ----------------
function Invoke-Native {
    param(
        [string]$Exe,
        [string[]]$Arguments,
        [string]$ProgressLabel = ''
    )
    if ($DryRun) {
        Write-Tip "DryRun: $Exe $($Arguments -join ' ')"
        return
    }

    # 静默命令（winget/msiexec）内部进度不可感知：
    # 执行前显示不确定进度条 + 明确提示，完成后显示 100%，避免让用户以为卡死。
    if ($ProgressLabel -and $script:ProgressEnabled) {
        Write-Progress-Bar -Label $ProgressLabel -Percent -1 -Detail '正在执行，请稍候'
    }

    $global:LASTEXITCODE = 0
    & $Exe @Arguments
    $code = $LASTEXITCODE

    # winget 的"无适用更新/已是最新"退出码不是失败：
    # 0x8A15002B (-1978335189) = APPINSTALLER_CLI_ERROR_UPDATE_NOT_APPLICABLE
    # 0x8A15001E (-1978335202) = 已通过 store 安装（install 场景）
    $wingetOkCodes = @(0, -1978335189, -1978335202)
    $isWingetOk = ($Exe -match 'winget') -and ($code -in $wingetOkCodes)

    # 权限不足专用退出码：0x8A150019 (-1978335207) = COMMAND_REQUIRES_ADMIN
    if (($Exe -match 'winget') -and ($code -eq -1978335207)) {
        $Script:PermissionIssues += 'winget 操作需要管理员权限'
        throw "PERMISSION_DENIED: winget 需要管理员权限（可加 -Elevate 重新运行，或以管理员身份运行）"
    }

    if ($code -ne 0 -and -not $isWingetOk) {
        throw "命令失败（退出码 $code）: $Exe $($Arguments -join ' ')"
    }
    if ($isWingetOk -and $code -ne 0) {
        Write-Tip 'winget 报告无需更新或已是最新版本（视为成功）'
    }

    if ($ProgressLabel -and $script:ProgressEnabled) {
        Write-Progress-Bar -Label $ProgressLabel -Percent 100 -Detail '完成'
        Complete-Progress-Bar
    }
}

function Invoke-WithFallback {
    param(
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][object[]]$Strategies
    )
    Write-Host "`n==> $Title" -ForegroundColor Cyan
    if ($DryRun) {
        foreach ($strategy in $Strategies) {
            Write-Host "    -> 可用方案: $($strategy.Name)" -ForegroundColor DarkGray
        }
        Write-Tip 'DryRun: 仅列出方案，不执行安装'
        return $true
    }
    foreach ($strategy in $Strategies) {
        Write-Host "    -> 尝试方案: $($strategy.Name)" -ForegroundColor DarkGray
        try {
            & $strategy.Script
            Write-Ok "完成（采用方案: $($strategy.Name)）"
            return $true
        } catch {
            Write-Tip "方案失败: $($_.Exception.Message)"
        }
    }
    Write-Tip "所有自动方案均失败，需要手动处理：$Title"
    $Script:Failed += $Title
    return $false
}

function Get-Architecture {
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { return 'arm64' }
    if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') { return 'x64' }
    return 'x86'
}

function Test-Winget {
    return [bool](Get-Command winget -ErrorAction SilentlyContinue)
}

# ---------------- PowerShell 7 ----------------
function Get-PwshExe {
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $storeStub = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe'
    if (Test-Path -LiteralPath $storeStub) { return $storeStub }
    return $null
}

function Get-PwshVersion {
    $exe = Get-PwshExe
    if (-not $exe) { return $null }
    try {
        return (& $exe -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>$null | Select-Object -First 1)
    } catch {
        return $null
    }
}

# 从镜像或官网下载 PowerShell 7 便携版 ZIP（不依赖 GitHub API，避免限流）。
# 7.7+ 已取消 MSI，ZIP 便携版是可靠的兜底方案，解压到用户目录无需管理员。
function Install-PwshFromZip {
    $arch = Get-Architecture
    $version = $script:PwshTargetVersion
    if (-not $version) { throw '未确定 PowerShell 目标版本' }
    $fileName = "PowerShell-$version-win-$arch.zip"

    # 候选源：兰州大学镜像（国内）→ GitHub 官方直链
    $urls = @(
        "https://mirror4.lzu.edu.cn/github-release/PowerShell/PowerShell/v$version%20Release%20of%20PowerShell/$fileName",
        "https://github.com/PowerShell/PowerShell/releases/download/v$version/$fileName"
    )

    $zip = $null
    $lastErr = ''
    foreach ($url in $urls) {
        try {
            $zip = Join-Path $env:TEMP $fileName
            if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
            Invoke-DownloadWithProgress -Uri $url -OutFile $zip -Label "下载 PowerShell 7 ($version)"
            if ((Get-Item $zip).Length -gt 1MB) { break }
            $lastErr = '下载文件过小，可能不是有效安装包'
            $zip = $null
        } catch {
            $lastErr = $_.Exception.Message
            Write-Tip "下载失败（$($url.Split('/')[2])）：$lastErr，尝试下一个源"
            $zip = $null
        }
    }
    if (-not $zip) { throw "所有下载源均失败：$lastErr" }

    # 解压到用户目录（免管理员）
    $installDir = Join-Path $env:LOCALAPPDATA 'Programs\PowerShell-7'
    if (-not (Test-Path -LiteralPath $installDir)) {
        New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    }
    Write-Progress-Bar -Label '解压 PowerShell 7 便携版' -Percent -1 -Detail '请稍候'
    Expand-Archive -LiteralPath $zip -DestinationPath $installDir -Force
    Complete-Progress-Bar

    # 持久化 PATH
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($userPath -notlike "*$installDir*") {
        [Environment]::SetEnvironmentVariable('Path', "$userPath;$installDir", 'User')
        $env:PATH = "$env:PATH;$installDir"
        Write-Ok "已将 $installDir 加入用户 PATH（新终端生效）"
    }
    $script:RestartNeeded += 'PowerShell 7 便携版已安装，请重新打开终端使 PATH 生效'
}

# 确定 PowerShell 目标版本：优先用 winget 查询（不走 GitHub API），失败则用已知版本兜底
function Get-PwshTargetVersion {
    try {
        if (Test-Winget) {
            $out = & winget show --id Microsoft.PowerShell --exact --disable-interactivity 2>$null
            $line = $out | Where-Object { $_ -match '^Version:' } | Select-Object -First 1
            if ($line -match 'Version:\s*([\d.]+)') { return $Matches[1] }
        }
    } catch {}
    # 兜底版本（定期更新；ZIP 方案对具体小版本不敏感）
    return '7.7.1'
}

# 检测 PowerShell 7 的安装方式（MSI / MSIX / ZIP / dotnet / 未知）
function Get-PwshInstallType {
    param([string]$ExePath)
    if (-not $ExePath) { return 'none' }
    try {
        $resolved = (Resolve-Path -LiteralPath $ExePath -ErrorAction SilentlyContinue).Path
        if (-not $resolved) { $resolved = $ExePath }
        if ($resolved -match '\\WindowsApps\\') { return 'MSIX' }
        if ($resolved -match '\\\.dotnet\\tools\\') { return 'dotnet' }
        if ($resolved -match '\\Program Files\\PowerShell\\') { return 'MSI' }
        if ($resolved -match '\\AppData\\Local\\Programs\\PowerShell-7') { return 'ZIP' }
        return 'unknown'
    } catch { return 'unknown' }
}

# winget 是否能管理该安装（MSIX 商店版无法通过 winget 升级）
function Test-WingetCanManagePwsh {
    if (-not (Test-Winget)) { return $false }
    try {
        # 用 winget list 精确查询；ExitCode 非 0 表示 winget 找不到该包（如 MSIX 商店版）
        $null = & winget list --id Microsoft.PowerShell --exact 2>&1
        if ($LASTEXITCODE -ne 0) { return $false }
        return $true
    } catch { return $false }
}

# 配置 PowerShell 7 到用户 PATH
function Set-PwshUserPath {
    param([string]$PwshDir)
    if (-not $PwshDir -or -not (Test-Path -LiteralPath $PwshDir)) {
        Write-Tip "Pwsh 目录不存在，跳过 PATH 配置：$PwshDir"
        return
    }
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($userPath -like "*$PwshDir*") {
        Write-Ok 'PATH 已包含该 PowerShell 7 目录，无需修改'
        return
    }
    [Environment]::SetEnvironmentVariable('Path', "$userPath;$PwshDir", 'User')
    $env:PATH = "$env:PATH;$PwshDir"
    Write-Ok "已将 $PwshDir 加入用户 PATH（新终端生效）"
    $script:RestartNeeded += 'PATH 已更新，请重新打开终端'
}

# 创建开始菜单快捷方式（指向指定 pwsh.exe）
function New-PwshStartMenuShortcut {
    param([string]$PwshExe)
    if (-not $PwshExe -or -not (Test-Path -LiteralPath $PwshExe)) {
        Write-Tip "Pwsh 不存在，跳过快捷方式：$PwshExe"
        return
    }
    $startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    $lnkPath = Join-Path $startMenu 'PowerShell 7.lnk'
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($lnkPath)
        $shortcut.TargetPath = $PwshExe
        $shortcut.WorkingDirectory = $env:USERPROFILE
        $shortcut.IconLocation = "$PwshExe,0"
        $shortcut.Description = 'PowerShell 7'
        $shortcut.Save()
        Write-Ok "已创建开始菜单快捷方式：$lnkPath"
    } catch {
        Write-Tip "创建快捷方式失败：$($_.Exception.Message)"
    }
}

# 把 pwsh 设为 Windows Terminal 默认 profile
function Set-WindowsTerminalDefaultPwsh {
    $settingsPath = "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        Write-Tip '未检测到 Windows Terminal，跳过默认终端设置'
        return
    }
    try {
        $raw = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8
        $json = $raw | ConvertFrom-Json
        $profiles = @($json.profiles.list)
        # 找 commandline 含 pwsh，或 source 为 PowerShellCore 的 profile
        $pwshProfile = $profiles | Where-Object {
            ($_.commandline -match 'pwsh') -or ($_.source -eq 'Windows.Terminal.PowershellCore')
        } | Where-Object { $_.name -notmatch '预览|Preview' } | Select-Object -First 1
        if (-not $pwshProfile) {
            Write-Tip 'Windows Terminal 中未找到 PowerShell 7 profile，跳过'
            return
        }
        if ($json.defaultProfile -eq $pwshProfile.guid) {
            Write-Ok "Windows Terminal 默认已是 PowerShell 7（$($pwshProfile.name)）"
            return
        }
        $backup = "$settingsPath.bak-" + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Copy-Item -LiteralPath $settingsPath -Destination $backup -Force
        $json.defaultProfile = $pwshProfile.guid
        $json | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $settingsPath -Encoding UTF8
        Write-Ok "已将 PowerShell 7 设为 Windows Terminal 默认（备份：$backup）"
        $script:RestartNeeded += 'Windows Terminal 默认终端已更改，请重新打开终端'
    } catch {
        Write-Tip "设置 Windows Terminal 默认终端失败：$($_.Exception.Message)"
    }
}

function Get-PwshInstallStrategies {
    return @(
        @{
            Name = 'winget 安装'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @(
                    'install', '--id', 'Microsoft.PowerShell', '-e', '--source', 'winget',
                    '--accept-package-agreements', '--accept-source-agreements', '--silent'
                ) -ProgressLabel 'winget 安装 PowerShell 7'
            }
        },
        @{
            Name = '镜像 ZIP 便携版安装（兰州大学/github 直链，无需管理员）'
            Script = { Install-PwshFromZip }
        },
        @{
            Name = '手动安装指引'
            Script = {
                Write-Tip '请访问 https://aka.ms/pwsh 手动安装 PowerShell 7 后重新运行脚本'
                throw '需要手动安装'
            }
        }
    )
}

function Get-PwshUpgradeStrategies {
    return @(
        @{
            Name = 'winget 升级'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @(
                    'upgrade', '--id', 'Microsoft.PowerShell', '-e', '--source', 'winget',
                    '--accept-package-agreements', '--accept-source-agreements', '--silent'
                ) -ProgressLabel 'winget 升级 PowerShell 7'
            }
        },
        @{
            Name = '镜像 ZIP 覆盖安装（便携版，无需管理员）'
            Script = { Install-PwshFromZip }
        },
        @{
            Name = 'winget 以安装模式重试'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @(
                    'install', '--id', 'Microsoft.PowerShell', '-e', '--source', 'winget',
                    '--accept-package-agreements', '--accept-source-agreements', '--silent'
                ) -ProgressLabel 'winget 安装 PowerShell 7（重试）'
            }
        }
    )
}

# ---------------- oh-my-posh ----------------
function Install-OhMyPoshFromGitHub {
    $arch = Get-Architecture
    # 官方 release 提供的是单个 exe：posh-windows-amd64.exe / posh-windows-arm64.exe
    $exeName = if ($arch -eq 'arm64') { 'posh-windows-arm64.exe' } else { 'posh-windows-amd64.exe' }
    $url = "https://github.com/JanDeDobbeleer/oh-my-posh/releases/latest/download/$exeName"
    $tmpExe = Join-Path $env:TEMP $exeName
    Invoke-DownloadWithProgress -Uri $url -OutFile $tmpExe -Label '下载 oh-my-posh'

    $bin = Join-Path $env:LOCALAPPDATA 'Programs\oh-my-posh\bin'
    if (-not (Test-Path -LiteralPath $bin)) {
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
    }
    Copy-Item -LiteralPath $tmpExe -Destination (Join-Path $bin 'oh-my-posh.exe') -Force
    $env:PATH = "$env:PATH;$bin"

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($userPath -notlike "*$bin*") {
        [Environment]::SetEnvironmentVariable('Path', "$userPath;$bin", 'User')
        Write-Ok "已将 $bin 加入用户 PATH（新终端生效）"
    }
    $script:RestartNeeded += 'oh-my-posh 通过 exe 安装，请重新打开终端使 PATH 生效'
}

function Get-OhMyPoshStrategies {
    return @(
        @{
            Name = 'winget 安装'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @(
                    'install', '--id', 'JanDeDobbeleer.OhMyPosh', '-e', '--source', 'winget',
                    '--accept-package-agreements', '--accept-source-agreements', '--silent'
                ) -ProgressLabel 'winget 安装 oh-my-posh'
            }
        },
        @{
            Name = '官方 PowerShell 一键脚本'
            Script = {
                $installer = Invoke-RestMethod -Uri 'https://ohmyposh.dev/install.ps1' -UseBasicParsing
                Invoke-Expression $installer
            }
        },
        @{
            Name = 'GitHub Release 解压安装'
            Script = { Install-OhMyPoshFromGitHub }
        },
        @{
            Name = '手动安装指引'
            Script = {
                Write-Tip '请访问 https://ohmyposh.dev/docs/installation/windows 手动安装'
                throw '需要手动安装'
            }
        }
    )
}

# ---------------- PowerShell 模块 ----------------
function Install-ModuleFromNupkg {
    param([string]$Name)
    $dest = Join-Path $env:USERPROFILE "Documents\PowerShell\Modules\$Name"
    if (-not (Test-Path -LiteralPath $dest)) {
        New-Item -ItemType Directory -Path $dest -Force | Out-Null
    }
    $nupkg = Join-Path $env:TEMP "$Name.nupkg"
    Invoke-DownloadWithProgress -Uri "https://www.powershellgallery.com/api/v2/package/$Name" -OutFile $nupkg -Label "下载模块 $Name"

    $extract = Join-Path $env:TEMP ("nupkg-" + [guid]::NewGuid().ToString('N'))
    Expand-Archive -LiteralPath $nupkg -DestinationPath $extract -Force
    Copy-Item -Path (Join-Path $extract '*') -Destination $dest -Recurse -Force
}

function Get-ModuleStrategies {
    param([string]$Name)

    $strategies = @(
        @{
            Name = 'PSGallery Install-Module'
            Script = {
                if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
                    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser | Out-Null
                }
                $repo = Get-PSRepository -Name PSGallery -ErrorAction SilentlyContinue
                if ($repo -and $repo.InstallationPolicy -ne 'Trusted') {
                    Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
                }
                Install-Module -Name $Name -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop
            }.GetNewClosure()
        },
        @{
            Name = '从 PSGallery 直接下载 nupkg 并解压（绕过包管理提供程序）'
            Script = { Install-ModuleFromNupkg -Name $Name }.GetNewClosure()
        }
    )

    if ($Name -eq 'Microsoft.WinGet.CommandNotFound') {
        $strategies += @{
            Name = 'winget 安装 WinGet 客户端（附带 CommandNotFound 模块）'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @(
                    'install', '--id', 'Microsoft.WinGet.Client', '-e', '--source', 'winget',
                    '--accept-package-agreements', '--accept-source-agreements', '--silent'
                ) -ProgressLabel 'winget 安装 WinGet 客户端'
            }.GetNewClosure()
        }
    } else {
        $strategies += @{
            Name = 'GitHub 源码解压安装'
            Script = {
                $zip = Join-Path $env:TEMP 'Terminal-Icons-main.zip'
                Invoke-DownloadWithProgress -Uri 'https://github.com/devblackops/Terminal-Icons/archive/refs/heads/main.zip' -OutFile $zip -Label '下载 Terminal-Icons 源码'
                $extract = Join-Path $env:TEMP ("ti-" + [guid]::NewGuid().ToString('N'))
                Expand-Archive -LiteralPath $zip -DestinationPath $extract -Force
                $src = Join-Path $extract 'Terminal-Icons-main'
                $dest = Join-Path $env:USERPROFILE "Documents\PowerShell\Modules\Terminal-Icons"
                if (-not (Test-Path -LiteralPath $dest)) {
                    New-Item -ItemType Directory -Path $dest -Force | Out-Null
                }
                Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force
            }.GetNewClosure()
        }
    }

    $strategies += @{
        Name = '手动安装指引'
        Script = {
            Write-Tip "请在 PowerShell 7 中运行：Install-Module $Name -Scope CurrentUser"
            throw '需要手动安装'
        }.GetNewClosure()
    }

    return $strategies
}

# ---------------- 自举：确保在 PowerShell 7 下执行 ----------------
if ($PSEdition -ne 'Core' -and -not $DryRun) {
    $exe = Get-PwshExe
    if (-not $exe) {
        Write-Tip '当前为 Windows PowerShell 5.1，且未检测到 PowerShell 7。'
        if (Confirm-YesNo '是否先安装 PowerShell 7？' 'Y') {
            $script:PwshTargetVersion = Get-PwshTargetVersion
            $null = Invoke-WithFallback -Title '安装 PowerShell 7（自举）' -Strategies (Get-PwshInstallStrategies)
            $exe = Get-PwshExe
        }
    }
    if ($exe) {
        Write-Host '正在切换到 PowerShell 7 继续执行...' -ForegroundColor DarkGray
        $passThru = @()
        if ($Theme -ne 'neko.omp.json') { $passThru += @('-Theme', $Theme) }
        if ($SkipPwshPrompt) { $passThru += '-SkipPwshPrompt' }
        if ($NoTui) { $passThru += '-NoTui' }
        if ($ForceAdmin) { $passThru += '-ForceAdmin' }
        & $exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $MyInvocation.MyCommand.Path @passThru
        exit $LASTEXITCODE
    }
    Write-Host '无法继续：未安装 PowerShell 7。请手动安装后重试。' -ForegroundColor Red
    exit 1
}

# ---------------- 主流程 ----------------
Write-Host "`npwsh-profile 一键配置 v$Script:Version" -ForegroundColor Magenta
Write-Host "作者：$Script:Author" -ForegroundColor DarkGray
if ($DryRun) {
    Write-Host '  *** DryRun 模式：不会安装任何依赖，也不会修改任何文件 ***' -ForegroundColor Yellow
}
if ($PSEdition -ne 'Core') {
    Write-Tip '当前为 Windows PowerShell 5.1 的 DryRun 预览；实际运行会自动切换到 PowerShell 7'
}
# 运行前权限预检：一次性检查所有权限敏感点，避免中途因权限不足中断。
Write-Step '运行前权限预检'
Invoke-PermissionPreflight | Out-Null

# 若显式指定 -Elevate 且非管理员且尚未提权，在 TUI 之前先提权（避免丢失交互选择）
if (-not (Test-IsAdmin) -and $Elevate -and -not $ForceAdmin -and -not $DryRun) {
    Write-Tip '已指定 -Elevate，先申请管理员权限再继续'
    Request-Elevation
    exit 0
}

$scriptDir = $PSScriptRoot
$profileSource = Join-Path $scriptDir 'profile.ps1'
if (-not (Test-Path -LiteralPath $profileSource)) {
    throw "找不到 profile.ps1，请确保它与 install.ps1 位于同一目录：$scriptDir"
}

# 收集当前状态，供 TUI 展示
$pwshExe = Get-PwshExe
$pwshVersion = Get-PwshVersion
$ompInstalled = [bool](Get-Command oh-my-posh -ErrorAction SilentlyContinue)
$ompVersion = if ($ompInstalled) { (& oh-my-posh --version 2>$null | Select-Object -First 1) } else { $null }
$tiInstalled = [bool](Get-Module -ListAvailable -Name Terminal-Icons -ErrorAction SilentlyContinue)
$cnfInstalled = [bool](Get-Module -ListAvailable -Name Microsoft.WinGet.CommandNotFound -ErrorAction SilentlyContinue)
$docRoot = Join-Path $env:USERPROFILE 'Documents\PowerShell'
$targetProfile = Join-Path $docRoot 'Microsoft.PowerShell_profile.ps1'
$configPath = Join-Path $docRoot 'powershell.config.json'
$currentPolicy = $null
if (Test-Path -LiteralPath $configPath) {
    try { $currentPolicy = (Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json).'Microsoft.PowerShell:ExecutionPolicy' } catch {}
}

$profileExists = Test-Path -LiteralPath $targetProfile
$items = @(
    @{
        Key = 'pwsh'; Name = 'PowerShell 7'; Installed = [bool]$pwshExe
        Status = $(if ($pwshExe) { "已安装 $pwshVersion（可检查更新）" } else { '未安装，将安装' })
    },
    @{
        Key = 'omp'; Name = 'oh-my-posh'; Installed = $ompInstalled
        Status = $(if ($ompInstalled) { "已安装 $ompVersion（主题 $Theme）" } else { "未安装，将安装（主题 $Theme）" })
    },
    @{
        Key = 'ti'; Name = 'Terminal-Icons'; Installed = $tiInstalled
        Status = $(if ($tiInstalled) { '已安装' } else { '未安装，将安装' })
    },
    @{
        Key = 'cnf'; Name = 'WinGet 命令提示'; Installed = $cnfInstalled
        Status = $(if ($cnfInstalled) { '已安装' } else { '未安装，将安装' })
    },
    @{
        Key = 'profile'; Name = '部署 profile'; Installed = $profileExists
        Status = $(if ($profileExists) { '已存在（可重装/卸载）' } else { '将写入用户 PowerShell 配置目录' })
    },
    @{
        Key = 'execpolicy'; Name = 'ExecutionPolicy'; Installed = [bool]$currentPolicy
        Status = $(if ($currentPolicy) { "当前 $currentPolicy → 将设为 RemoteSigned" } else { '将设为 RemoteSigned' })
    }
)

if ($DryRun -or $NoTui) {
    # 预览/脚本模式：未装项=install，已装项=skip
    $actions = @{}
    foreach ($item in $items) { $actions[$item.Key] = if ($item.Installed) { 'skip' } else { 'install' } }
    Write-Tip "$(if ($DryRun) { 'DryRun' } else { 'NoTui' }): 未装项安装、已装项跳过"
} else {
    $actions = Show-DependencySelector -Items $items -Version $Script:Version -Author $Script:Author
    if ($null -eq $actions) {
        Write-Host '已取消配置。' -ForegroundColor Yellow
        exit 0
    }
}

$do = @{}
foreach ($k in $actions.Keys) { $do[$k] = $actions[$k] }

# 初始化 PowerShell 目标版本（用于镜像 ZIP 下载）
$script:PwshTargetVersion = Get-PwshTargetVersion

# 整体阶段进度：N = 有动作（install/uninstall）的项数
$activeKeys = @($actions.Keys | Where-Object { $actions[$_] -ne 'skip' })
$script:StageTotal = $activeKeys.Count
$script:StageIndex = 0
function Write-Stage {
    param([string]$Msg)
    $script:StageIndex++
    $pct = if ($script:StageTotal -gt 0) { [int](($script:StageIndex - 1) * 100 / $script:StageTotal) } else { 0 }
    Write-Host "`n==> [$script:StageIndex/$script:StageTotal] $Msg" -ForegroundColor Cyan
    Write-Progress-Bar -Label "总进度 $script:StageIndex/$script:StageTotal" -Percent $pct -Detail $Msg
    Complete-Progress-Bar
}

# 1. PowerShell 7
if ($do['pwsh'] -eq 'uninstall') {
    Write-Stage '卸载 PowerShell 7'
    $null = Invoke-WithFallback -Title '卸载 PowerShell 7' -Strategies @(
        @{
            Name = 'winget 卸载'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @('uninstall', '--id', 'Microsoft.PowerShell', '-e', '--silent') -ProgressLabel 'winget 卸载 PowerShell 7'
            }
        },
        @{
            Name = '提示手动卸载'
            Script = {
                Write-Tip '便携版请删除目录：%LOCALAPPDATA%\Programs\PowerShell-7；商店版请在设置中卸载'
                throw '需要手动卸载'
            }
        }
    )
    $script:RestartNeeded += 'PowerShell 7 已卸载，请重新打开终端'
}
elseif ($do['pwsh'] -eq 'install') {
    Write-Stage '检查 PowerShell 7'
    if ($pwshExe) {
        $installType = Get-PwshInstallType -ExePath $pwshExe
        Write-Ok "已安装 PowerShell 7 ($pwshVersion)  [$installType 方式]  [$pwshExe]"

        if ($SkipPwshPrompt) {
            Write-Skip '按参数要求跳过更新询问'
        } elseif (-not (Confirm-YesNo '是否检查并更新 PowerShell 7？' 'N')) {
            Write-Skip '按要求跳过更新'
        } else {
            # MSIX 商店版 winget 无法升级，需特殊处理
            $wingetManageable = Test-WingetCanManagePwsh
            if ($installType -eq 'MSIX' -or -not $wingetManageable) {
                Write-Host "`n[注意] 检测到 PowerShell 7 为 MSIX（商店）版，winget 无法直接升级。" -ForegroundColor Yellow
                Write-Host '  微软从 7.7.0 起取消 MSI 包，商店版需下载安装包替换（ZIP 便携版或用 winget 装 MSI）。' -ForegroundColor Yellow
                if (Confirm-YesNo '是否下载安装包来更新 PowerShell 7？' 'Y') {
                    if (Confirm-YesNo '  自动下载并运行安装？（选否则只给出手动下载链接）' 'Y') {
                        # 自动：优先 winget 装 MSI 类型（可管理），退化到 ZIP 便携版
                        $null = Invoke-WithFallback -Title '更新 PowerShell 7（安装包）' -Strategies @(
                            @{
                                Name = 'winget 安装 MSI 版（可后续 winget 升级）'
                                Script = {
                                    if (-not (Test-Winget)) { throw 'winget 不可用' }
                                    Invoke-Native -Exe 'winget' -Arguments @(
                                        'install', '--id', 'Microsoft.PowerShell', '-e', '--source', 'winget',
                                        '--installer-type', 'wix', '--force',
                                        '--accept-package-agreements', '--accept-source-agreements', '--silent'
                                    ) -ProgressLabel 'winget 安装 PowerShell 7 MSI 版'
                                }
                            },
                            @{
                                Name = '镜像 ZIP 便携版安装'
                                Script = { Install-PwshFromZip }
                            }
                        )
                    } else {
                        # 手动：给出下载链接
                        Write-Host "`n请手动下载并安装 PowerShell 7：" -ForegroundColor Cyan
                        Write-Host "  官网: https://aka.ms/pwsh" -ForegroundColor Cyan
                        Write-Host "  GitHub: https://github.com/PowerShell/PowerShell/releases/latest" -ForegroundColor Cyan
                        Write-Host "  国内镜像: https://mirror4.lzu.edu.cn/github-release/PowerShell/PowerShell/" -ForegroundColor Cyan
                        Write-Tip '安装后重新运行本脚本以完成配置'
                    }
                } else {
                    Write-Skip '跳过安装包更新'
                }
            } else {
                # MSI / ZIP / 可管理安装：走标准 winget 升级流程
                $null = Invoke-WithFallback -Title '更新 PowerShell 7' -Strategies (Get-PwshUpgradeStrategies)
            }
        }

        # 询问配置 PATH 与默认终端（安装/更新后）
        if (-not $DryRun) {
            if (Confirm-YesNo '是否将 PowerShell 7 加入用户 PATH（确保命令行可直接 pwsh）？' 'Y') {
                $newPwshDir = Split-Path -Parent (Get-PwshExe)
                Set-PwshUserPath -PwshDir $newPwshDir
            }
            if (Confirm-YesNo '是否将 PowerShell 7 设为 Windows Terminal 默认终端（影响开始菜单/Win+X 的“终端”）？' 'Y') {
                Set-WindowsTerminalDefaultPwsh
            }
            if (Confirm-YesNo '是否在开始菜单创建/更新“PowerShell 7”快捷方式？' 'N') {
                New-PwshStartMenuShortcut -PwshExe (Get-PwshExe)
            }
        } else {
            Write-Tip 'DryRun: 跳过 PATH/默认终端/快捷方式配置询问'
        }
    } else {
        Write-Tip '未检测到 PowerShell 7'
        if ($SkipPwshPrompt) {
            Write-Skip '按参数要求跳过安装'
        } elseif (Confirm-YesNo '是否安装 PowerShell 7？' 'Y') {
            $null = Invoke-WithFallback -Title '安装 PowerShell 7' -Strategies (Get-PwshInstallStrategies)
            if (-not $DryRun) {
                if (Confirm-YesNo '是否将 PowerShell 7 加入用户 PATH？' 'Y') {
                    Set-PwshUserPath -PwshDir (Split-Path -Parent (Get-PwshExe))
                }
                if (Confirm-YesNo '是否设为 Windows Terminal 默认终端？' 'Y') {
                    Set-WindowsTerminalDefaultPwsh
                }
            }
        }
    }
}

# 2. oh-my-posh
if ($do['omp'] -eq 'uninstall') {
    Write-Stage '卸载 oh-my-posh'
    $null = Invoke-WithFallback -Title '卸载 oh-my-posh' -Strategies @(
        @{
            Name = 'winget 卸载'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @('uninstall', '--id', 'JanDeDobbeleer.OhMyPosh', '-e', '--silent') -ProgressLabel 'winget 卸载 oh-my-posh'
            }
        },
        @{
            Name = '删除便携版目录'
            Script = {
                $binDir = Join-Path $env:LOCALAPPDATA 'Programs\oh-my-posh'
                if (Test-Path -LiteralPath $binDir) { Remove-Item -LiteralPath $binDir -Recurse -Force }
            }
        }
    )
    $script:RestartNeeded += 'oh-my-posh 已卸载，请重新打开终端'
}
elseif ($do['omp'] -eq 'install') {
    Write-Stage '检查 oh-my-posh'
    if ($ompInstalled) {
        Write-Ok "已安装 oh-my-posh ($ompVersion)"
    } else {
        $null = Invoke-WithFallback -Title '安装 oh-my-posh' -Strategies (Get-OhMyPoshStrategies)
    }

    Write-Step "检查主题 '$Theme'"
    # 主动探测主题目录：winget 安装后 POSH_THEMES_PATH 需重开终端才刷新
    $themeDirs = @()
    if ($env:POSH_THEMES_PATH) { $themeDirs += $env:POSH_THEMES_PATH }
    $themeDirs += Join-Path $env:LOCALAPPDATA 'oh-my-posh\themes'
    $themeDirs += Join-Path $env:APPDATA 'oh-my-posh\themes'
    $themeDirs += Join-Path $env:LOCALAPPDATA 'Programs\oh-my-posh\themes'
    $themeDirs += Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\..\oh-my-posh\themes'
    # 用 oh-my-posh 自身查询主题路径（最可靠）
    try {
        $ompHint = & oh-my-posh config path 2>$null
        if ($ompHint) { $themeDirs += $ompHint }
    } catch {}

    $themeFile = $themeDirs | ForEach-Object { Join-Path $_ $Theme } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($themeFile) {
        Write-Ok "主题已就绪：$themeFile"
        # 持久化 POSH_THEMES_PATH，避免下次仍需探测
        $themeParent = Split-Path -Parent $themeFile
        if ($env:POSH_THEMES_PATH -ne $themeParent) {
            [Environment]::SetEnvironmentVariable('POSH_THEMES_PATH', $themeParent, 'User')
            $env:POSH_THEMES_PATH = $themeParent
            Write-Ok "已持久化 POSH_THEMES_PATH=$themeParent"
        }
    } else {
        Write-Tip "未找到主题 '$Theme'。已探测路径：$($themeDirs -join '; ')"
        Write-Tip "可重开终端后重试，或在 https://ohmyposh.dev/docs/themes 挑选其他主题后用 -Theme 指定。"
        $script:RestartNeeded += 'oh-my-posh 主题未找到，请重开终端后重新运行以刷新 POSH_THEMES_PATH'
    }
}

# 3. PowerShell 模块
function Uninstall-PsModule {
    param([string]$Name)
    $moduleDirs = Get-Module -ListAvailable -Name $Name -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ModuleBase -Unique
    if (-not $moduleDirs) { Write-Tip "未找到模块 $Name 的安装目录"; return }
    foreach ($dir in $moduleDirs) {
        Write-Tip "删除模块目录：$dir"
        if (-not $DryRun) { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
}

if ($do['ti'] -eq 'uninstall') {
    Write-Stage '卸载模块 Terminal-Icons'
    Uninstall-PsModule -Name 'Terminal-Icons'
} elseif ($do['ti'] -eq 'install') {
    Write-Stage '检查模块 Terminal-Icons'
    if ($tiInstalled) { Write-Ok '模块 Terminal-Icons 已安装' }
    else { $null = Invoke-WithFallback -Title '安装模块 Terminal-Icons' -Strategies (Get-ModuleStrategies -Name 'Terminal-Icons') }
}
if ($do['cnf'] -eq 'uninstall') {
    Write-Stage '卸载模块 Microsoft.WinGet.CommandNotFound'
    Uninstall-PsModule -Name 'Microsoft.WinGet.CommandNotFound'
} elseif ($do['cnf'] -eq 'install') {
    Write-Stage '检查模块 Microsoft.WinGet.CommandNotFound'
    if ($cnfInstalled) { Write-Ok '模块 Microsoft.WinGet.CommandNotFound 已安装' }
    else { $null = Invoke-WithFallback -Title '安装模块 Microsoft.WinGet.CommandNotFound' -Strategies (Get-ModuleStrategies -Name 'Microsoft.WinGet.CommandNotFound') }
}

# 4. 部署 profile
if ($do['profile'] -eq 'uninstall') {
    Write-Stage '卸载 profile'
    if (Test-Path -LiteralPath $targetProfile) {
        $backup = "$targetProfile.bak-" + (Get-Date -Format 'yyyyMMdd-HHmmss')
        if ($DryRun) {
            Write-Tip "DryRun: 将删除 $targetProfile（备份到 $backup）"
        } else {
            Copy-Item -LiteralPath $targetProfile -Destination $backup -Force
            Remove-Item -LiteralPath $targetProfile -Force
            Write-Ok "已删除 profile（备份：$backup）"
        }
    } else {
        Write-Tip 'profile 不存在，无需卸载'
    }
    $script:RestartNeeded += 'profile 已卸载，请重新打开终端'
}
elseif ($do['profile'] -eq 'install') {
    Write-Stage '部署 profile'
    if (-not (Test-Path -LiteralPath $docRoot) -and -not $DryRun) {
        $null = Invoke-SafeWrite -Description '创建 PowerShell 配置目录' -Action {
            New-Item -ItemType Directory -Path $docRoot -Force | Out-Null
        }
    }
    if (Test-Path -LiteralPath $targetProfile) {
        $backup = "$targetProfile.bak-" + (Get-Date -Format 'yyyyMMdd-HHmmss')
        $null = Invoke-SafeWrite -Description "备份现有 profile" -Action {
            Copy-Item -LiteralPath $targetProfile -Destination $backup -Force
            Write-Ok "已备份现有 profile -> $backup"
        }
    }
    $content = Get-Content -LiteralPath $profileSource -Raw -Encoding UTF8
    if ($Theme -ne 'neko.omp.json') {
        $content = $content -replace "(\`$OMP_THEME\s*=\s*)'[^']*'", "`$1'$Theme'"
    }
    $null = Invoke-SafeWrite -Description "写入 profile ($targetProfile)" -Action {
        Set-Content -LiteralPath $targetProfile -Value $content -Encoding UTF8 -NoNewline
        Write-Ok "已写入 $targetProfile"
    }
}

# 5. ExecutionPolicy
if ($do['execpolicy'] -eq 'uninstall') {
    Write-Stage '卸载 ExecutionPolicy 配置'
    if (Test-Path -LiteralPath $configPath) {
        if ($DryRun) {
            Write-Tip "DryRun: 将删除 $configPath"
        } else {
            Remove-Item -LiteralPath $configPath -Force
            Write-Ok "已删除 $configPath"
        }
    } else {
        Write-Tip 'powershell.config.json 不存在，无需卸载'
    }
}
elseif ($do['execpolicy'] -eq 'install') {
    Write-Stage '写入 powershell.config.json'
    $config = @{ 'Microsoft.PowerShell:ExecutionPolicy' = 'RemoteSigned' }
    if (Test-Path -LiteralPath $configPath) {
        try {
            $existing = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($prop in $existing.PSObject.Properties) {
                $config[$prop.Name] = $prop.Value
            }
            $config['Microsoft.PowerShell:ExecutionPolicy'] = 'RemoteSigned'
        } catch {
            Write-Tip '原 powershell.config.json 无法解析，将仅写入执行策略配置'
        }
    }
    $configJson = $config | ConvertTo-Json -Depth 5 -Compress
    $null = Invoke-SafeWrite -Description "写入 powershell.config.json" -Action {
        Set-Content -LiteralPath $configPath -Value $configJson -Encoding UTF8
        Write-Ok "已写入 $configPath"
    }
}

# ---------------- 汇总 ----------------
if ($script:StageTotal -gt 0) {
    Write-Progress-Bar -Label '全部完成' -Percent 100 -Detail "$script:StageTotal/$script:StageTotal 项"
    Complete-Progress-Bar
}
Write-Host "`n---------------- 配置汇总 ----------------" -ForegroundColor Magenta
if ($Script:Failed.Count -eq 0) {
    Write-Host '所选步骤已完成。' -ForegroundColor Green
} else {
    Write-Host "以下步骤的自动方案全部失败，请手动处理后重新运行脚本：" -ForegroundColor Red
    $Script:Failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
}

# 权限问题提示（权限不足导致跳过的操作）
if ($Script:PermissionIssues.Count -gt 0) {
    Write-Host "`n[权限问题] 以下操作因权限不足被跳过：" -ForegroundColor Red
    $Script:PermissionIssues | Select-Object -Unique | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    Write-Host '  请以管理员身份重新运行（右键「以管理员身份运行」或加 -Elevate），' -ForegroundColor Yellow
    Write-Host '  或检查上述目录/文件的写入权限。' -ForegroundColor Yellow
}

# 重启终端提示（安装/卸载 pwsh 或 oh-my-posh 后 PATH 变化）
if ($script:RestartNeeded.Count -gt 0) {
    Write-Host "`n[需要重启终端] 以下变更需重新打开终端才能生效：" -ForegroundColor Yellow
    $script:RestartNeeded | Select-Object -Unique | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
}

Write-Host "查看当前配置: pwsh -NoProfile -Command `"`$PROFILE`"" -ForegroundColor DarkGray
Write-Host "pwsh-profile v$Script:Version  by $Script:Author" -ForegroundColor DarkGray
