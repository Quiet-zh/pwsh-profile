<#
.SYNOPSIS
    一键配置 PowerShell 7 个人环境：oh-my-posh 主题 / Terminal-Icons / 历史搜索 / WinGet.CommandNotFound / 执行策略。
.DESCRIPTION
    在新主机上运行本脚本即可复现本机 pwsh 配置。

    交互方式：以 TUI 多选框列出全部可安装项，支持上下键移动、空格勾选、
    A 全选、N 取消全选、Enter 确认、Esc 退出。双击「启动配置.cmd」可弹出终端窗口。

    进度反馈：下载任务显示真实字节百分比进度条；静默命令（winget/msiexec）显示旋转指示器；
    整体流程显示 [i/N] 阶段进度。非交互终端自动降级为普通文本输出。

    冗余策略：每个依赖都准备了多条安装通道，前一条失败会自动尝试下一条，
    全部失败时才提示手动处理，不会因为单一渠道（如 winget 源异常）而中断。

    脚本若从 Windows PowerShell 5.1 启动，会自动切换到 PowerShell 7 执行，
    以保证模块安装到正确的目录。
.PARAMETER Theme
    oh-my-posh 主题名，默认 neko.omp.json。
.PARAMETER DryRun
    只预览将要执行的操作，不安装、不写文件、不修改 PATH；跳过 TUI，默认全选。
.PARAMETER SkipPwshPrompt
    跳过 PowerShell 7 安装/更新询问。
.PARAMETER NoTui
    不使用 TUI，改为默认全选全部依赖（适合脚本化调用）。
.NOTES
    版本: 1.2.0
    用法: powershell -ExecutionPolicy Bypass -File .\install.ps1
          pwsh -File ./install.ps1
#>
[CmdletBinding()]
param(
    [string]$Theme = 'neko.omp.json',
    [switch]$DryRun,
    [switch]$SkipPwshPrompt,
    [switch]$NoTui
)

$Script:Version = '1.2.0'
$ErrorActionPreference = 'Stop'
$Script:Failed = @()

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

function Draw-Selector {
    param(
        [object[]]$Items,
        [int]$Index,
        [hashtable]$Checked,
        [string]$Version
    )

    $W = 70
    $border = '+' + ('-' * ($W - 2)) + '+'
    Clear-Tui
    Write-Host $border -ForegroundColor DarkCyan
    Write-Host ('| ' + (Format-Display "pwsh-profile 一键配置 v$Version" ($W - 4)) + ' |') -ForegroundColor Magenta
    Write-Host $border -ForegroundColor DarkCyan
    Write-Host ('| ' + (Format-Display '[↑↓] 移动   [空格] 勾选/取消   [A] 全选   [N] 取消全选   [Enter] 确认   [Esc] 退出' ($W - 4)) + ' |') -ForegroundColor DarkGray
    Write-Host $border -ForegroundColor DarkCyan

    for ($i = 0; $i -lt $Items.Count; $i++) {
        $item = $Items[$i]
        $mark = if ($Checked[$item.Key]) { '[✓]' } else { '[ ]' }
        $pointer = if ($i -eq $Index) { '>' } else { ' ' }
        $line = "$pointer $mark " + (Format-Display $item.Name 20) + (Format-Display $item.Status 39)
        $color = if ($i -eq $Index) { 'Cyan' } else { 'Gray' }
        Write-Host ('| ' + $line + ' |') -ForegroundColor $color
    }

    Write-Host $border -ForegroundColor DarkCyan
    $count = @($Items | Where-Object { $Checked[$_.Key] }).Count
    Write-Host ('| ' + (Format-Display "已选 $count / $($Items.Count) 项，按 Enter 开始安装" ($W - 4)) + ' |') -ForegroundColor Yellow
    Write-Host $border -ForegroundColor DarkCyan
}

function Show-DependencySelector {
    param([object[]]$Items, [string]$Version)

    $checked = @{}
    foreach ($item in $Items) { $checked[$item.Key] = $true }
    $index = 0

    if (-not [Environment]::UserInteractive) {
        Write-Tip '非交互环境：跳过 TUI，默认全选全部依赖'
        return @($Items | ForEach-Object { $_.Key })
    }

    try {
        Set-TuiCursor -Visible $false
    } catch {
        Write-Tip '当前终端不支持隐藏光标：跳过 TUI，默认全选'
        return @($Items | ForEach-Object { $_.Key })
    }

    try {
        while ($true) {
            Draw-Selector -Items $Items -Index $index -Checked $checked -Version $Version
            $key = Read-TuiKey
            switch ($key.Key.ToString()) {
                'UpArrow' {
                    $index = if ($index -le 0) { $Items.Count - 1 } else { $index - 1 }
                }
                'DownArrow' {
                    $index = if ($index -ge $Items.Count - 1) { 0 } else { $index + 1 }
                }
                'Spacebar' {
                    $keyName = $Items[$index].Key
                    $checked[$keyName] = -not $checked[$keyName]
                }
                'A' {
                    foreach ($item in $Items) { $checked[$item.Key] = $true }
                }
                'N' {
                    foreach ($item in $Items) { $checked[$item.Key] = $false }
                }
                'Enter' {
                    return @($Items | Where-Object { $Checked[$_.Key] } | ForEach-Object { $_.Key })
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
    if ($LASTEXITCODE -ne 0) {
        throw "命令失败（退出码 $LASTEXITCODE）: $Exe $($Arguments -join ' ')"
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

function Install-PwshFromMsi {
    $arch = Get-Architecture
    $headers = @{ 'User-Agent' = 'pwsh-profile-bootstrap' }
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' -Headers $headers
    $asset = $release.assets | Where-Object { $_.name -match "^PowerShell-.*-win-$arch\.msi$" } | Select-Object -First 1
    if (-not $asset) { throw "GitHub 最新发布中未找到 $arch 架构的 MSI 安装包" }
    $msi = Join-Path $env:TEMP $asset.name
    Invoke-DownloadWithProgress -Uri $asset.browser_download_url -OutFile $msi -Label '下载 PowerShell 7 安装包'
    Invoke-Native -Exe 'msiexec' -Arguments @('/i', $msi, '/qn', '/norestart') -ProgressLabel '安装 PowerShell 7（静默）'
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
            Name = '官方 MSI 安装（GitHub 最新版）'
            Script = { Install-PwshFromMsi }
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
            Name = '官方 MSI 覆盖安装（GitHub 最新版，MSI 升级会保留配置）'
            Script = { Install-PwshFromMsi }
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
    $zipName = if ($arch -eq 'arm64') { 'oh-my-posh-windows-arm64.zip' } else { 'oh-my-posh-windows-amd64.zip' }
    $url = "https://github.com/JanDeDobbeleer/oh-my-posh/releases/latest/download/$zipName"
    $zip = Join-Path $env:TEMP $zipName
    Invoke-DownloadWithProgress -Uri $url -OutFile $zip -Label '下载 oh-my-posh'

    $bin = Join-Path $env:LOCALAPPDATA 'Programs\oh-my-posh\bin'
    if (-not (Test-Path -LiteralPath $bin)) {
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $bin -Force
    $env:PATH = "$env:PATH;$bin"

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($userPath -notlike "*$bin*") {
        [Environment]::SetEnvironmentVariable('Path', "$userPath;$bin", 'User')
        Write-Tip '已将 oh-my-posh 目录加入用户 PATH（新终端生效）'
    }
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
        & $exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File $MyInvocation.MyCommand.Path @passThru
        exit $LASTEXITCODE
    }
    Write-Host '无法继续：未安装 PowerShell 7。请手动安装后重试。' -ForegroundColor Red
    exit 1
}

# ---------------- 主流程 ----------------
Write-Host "`npwsh-profile 一键配置 v$Script:Version" -ForegroundColor Magenta
if ($DryRun) {
    Write-Host '  *** DryRun 模式：不会安装任何依赖，也不会修改任何文件 ***' -ForegroundColor Yellow
}
if ($PSEdition -ne 'Core') {
    Write-Tip '当前为 Windows PowerShell 5.1 的 DryRun 预览；实际运行会自动切换到 PowerShell 7'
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

$items = @(
    @{
        Key = 'pwsh'
        Name = 'PowerShell 7'
        Status = $(if ($pwshExe) { "已安装 $pwshVersion（可检查更新）" } else { '未安装，将安装' })
    },
    @{
        Key = 'omp'
        Name = 'oh-my-posh'
        Status = $(if ($ompInstalled) { "已安装 $ompVersion（主题 $Theme）" } else { "未安装，将安装（主题 $Theme）" })
    },
    @{
        Key = 'ti'
        Name = 'Terminal-Icons'
        Status = $(if ($tiInstalled) { '已安装' } else { '未安装，将安装' })
    },
    @{
        Key = 'cnf'
        Name = 'WinGet 命令提示'
        Status = $(if ($cnfInstalled) { '已安装' } else { '未安装，将安装' })
    },
    @{
        Key = 'profile'
        Name = '部署 profile'
        Status = '将写入用户 PowerShell 配置目录'
    },
    @{
        Key = 'execpolicy'
        Name = 'ExecutionPolicy'
        Status = $(if ($currentPolicy) { "当前 $currentPolicy → 将设为 RemoteSigned" } else { '将设为 RemoteSigned' })
    }
)

if ($DryRun -or $NoTui) {
    $selectedKeys = @($items | ForEach-Object { $_.Key })
    Write-Tip "$(if ($DryRun) { 'DryRun' } else { 'NoTui' }): 默认全选全部依赖"
} else {
    $selectedKeys = Show-DependencySelector -Items $items -Version $Script:Version
    if ($null -eq $selectedKeys) {
        Write-Host '已取消配置。' -ForegroundColor Yellow
        exit 0
    }
}

$do = @{}
foreach ($selectedKey in $selectedKeys) { $do[$selectedKey] = $true }

# 整体阶段进度：N = 勾选的项数
$script:StageTotal = @($selectedKeys).Count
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
if ($do['pwsh']) {
    Write-Stage '检查 PowerShell 7'
    if ($pwshExe) {
        Write-Ok "已安装 PowerShell 7 ($pwshVersion)  [$pwshExe]"
        if (-not $SkipPwshPrompt) {
            if (Confirm-YesNo '是否检查并更新 PowerShell 7？' 'N') {
                $null = Invoke-WithFallback -Title '更新 PowerShell 7' -Strategies (Get-PwshUpgradeStrategies)
            } else {
                Write-Skip '按要求跳过更新'
            }
        } else {
            Write-Skip '按参数要求跳过更新询问'
        }
    } else {
        Write-Tip '未检测到 PowerShell 7'
        if ($SkipPwshPrompt) {
            Write-Skip '按参数要求跳过安装'
        } elseif (Confirm-YesNo '是否安装 PowerShell 7？' 'Y') {
            $null = Invoke-WithFallback -Title '安装 PowerShell 7' -Strategies (Get-PwshInstallStrategies)
        }
    }
}

# 2. oh-my-posh
if ($do['omp']) {
    Write-Stage '检查 oh-my-posh'
    if ($ompInstalled) {
        Write-Ok "已安装 oh-my-posh ($ompVersion)"
    } else {
        $null = Invoke-WithFallback -Title '安装 oh-my-posh' -Strategies (Get-OhMyPoshStrategies)
    }

    Write-Step "检查主题 '$Theme'"
    $themeDirs = @()
    if ($env:POSH_THEMES_PATH) { $themeDirs += $env:POSH_THEMES_PATH }
    $themeDirs += Join-Path $env:LOCALAPPDATA 'oh-my-posh\themes'
    $themeFile = $themeDirs | ForEach-Object { Join-Path $_ $Theme } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($themeFile) {
        Write-Ok "主题已就绪：$themeFile"
    } else {
        Write-Tip "未找到主题 '$Theme'。新安装的 oh-my-posh 需重开终端才会设置 POSH_THEMES_PATH；也可在 https://ohmyposh.dev/docs/themes 挑选其他主题后用 -Theme 指定。"
    }
}

# 3. PowerShell 模块
if ($do['ti']) {
    Write-Stage '检查模块 Terminal-Icons'
    if ($tiInstalled) {
        Write-Ok '模块 Terminal-Icons 已安装'
    } else {
        $null = Invoke-WithFallback -Title '安装模块 Terminal-Icons' -Strategies (Get-ModuleStrategies -Name 'Terminal-Icons')
    }
}
if ($do['cnf']) {
    Write-Stage '检查模块 Microsoft.WinGet.CommandNotFound'
    if ($cnfInstalled) {
        Write-Ok '模块 Microsoft.WinGet.CommandNotFound 已安装'
    } else {
        $null = Invoke-WithFallback -Title '安装模块 Microsoft.WinGet.CommandNotFound' -Strategies (Get-ModuleStrategies -Name 'Microsoft.WinGet.CommandNotFound')
    }
}

# 4. 部署 profile
if ($do['profile']) {
    Write-Stage '部署 profile'
    if (-not (Test-Path -LiteralPath $docRoot) -and -not $DryRun) {
        New-Item -ItemType Directory -Path $docRoot -Force | Out-Null
    }
    if (Test-Path -LiteralPath $targetProfile) {
        $backup = "$targetProfile.bak-" + (Get-Date -Format 'yyyyMMdd-HHmmss')
        if ($DryRun) {
            Write-Tip "DryRun: 将备份现有 profile -> $backup"
        } else {
            Copy-Item -LiteralPath $targetProfile -Destination $backup -Force
            Write-Ok "已备份现有 profile -> $backup"
        }
    }
    $content = Get-Content -LiteralPath $profileSource -Raw -Encoding UTF8
    if ($Theme -ne 'neko.omp.json') {
        $content = $content -replace "(\`$OMP_THEME\s*=\s*)'[^']*'", "`$1'$Theme'"
    }
    if ($DryRun) {
        Write-Tip "DryRun: 将写入 $targetProfile（主题 $Theme）"
    } else {
        Set-Content -LiteralPath $targetProfile -Value $content -Encoding UTF8 -NoNewline
        Write-Ok "已写入 $targetProfile"
    }
}

# 5. ExecutionPolicy
if ($do['execpolicy']) {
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
    if ($DryRun) {
        Write-Tip "DryRun: 将写入 $configPath -> $configJson"
    } else {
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
    Write-Host '所选步骤已完成。重新打开 PowerShell 7 终端即可生效。' -ForegroundColor Green
} else {
    Write-Host "以下步骤的自动方案全部失败，请手动处理后重新运行脚本：" -ForegroundColor Red
    $Script:Failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
}
Write-Host "查看当前配置: pwsh -NoProfile -Command `"`$PROFILE`"" -ForegroundColor DarkGray
