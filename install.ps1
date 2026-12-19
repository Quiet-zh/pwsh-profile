<#
.SYNOPSIS
    一键配置 PowerShell 7 个人环境：oh-my-posh 主题 / Terminal-Icons / 历史搜索 / WinGet.CommandNotFound / 执行策略。
.DESCRIPTION
    在新主机上运行本脚本即可复现本机 pwsh 配置。

    冗余策略：每个依赖都准备了多条安装通道，前一条失败会自动尝试下一条，
    全部失败时才提示手动处理，不会因为单一渠道（如 winget 源异常）而中断。

    脚本若从 Windows PowerShell 5.1 启动，会自动切换到 PowerShell 7 执行，
    以保证模块安装到正确的目录。
.PARAMETER Theme
    oh-my-posh 主题名，默认 neko.omp.json。
.PARAMETER DryRun
    只预览将要执行的操作，不安装、不写文件、不修改 PATH。
.PARAMETER SkipPwshPrompt
    跳过 PowerShell 7 安装/更新询问。
.NOTES
    版本: 1.0.1
    用法: powershell -ExecutionPolicy Bypass -File .\install.ps1
          pwsh -File ./install.ps1
#>
[CmdletBinding()]
param(
    [string]$Theme = 'neko.omp.json',
    [switch]$DryRun,
    [switch]$SkipPwshPrompt
)

$Script:Version = '1.0.1'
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

# ---------------- 外部命令 / 多方案回退 ----------------
function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)
    if ($DryRun) {
        Write-Tip "DryRun: $Exe $($Arguments -join ' ')"
        return
    }
    $global:LASTEXITCODE = 0
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "命令失败（退出码 $LASTEXITCODE）: $Exe $($Arguments -join ' ')"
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
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $msi -UseBasicParsing -Headers $headers
    Invoke-Native -Exe 'msiexec' -Arguments @('/i', $msi, '/qn', '/norestart')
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
                )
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
                )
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
                )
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
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing

    $bin = Join-Path $env:LOCALAPPDATA 'Programs\oh-my-posh\bin'
    if (-not (Test-Path -LiteralPath $bin)) {
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $bin -Force
    $env:PATH = "$env:PATH;$bin"

    # 持久化到用户 PATH，保证新终端可用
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
                )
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
    Invoke-WebRequest -Uri "https://www.powershellgallery.com/api/v2/package/$Name" -OutFile $nupkg -UseBasicParsing

    # 使用随机目录，避免清理/覆盖已有内容
    $extract = Join-Path $env:TEMP ("nupkg-" + [guid]::NewGuid().ToString('N'))
    Expand-Archive -LiteralPath $nupkg -DestinationPath $extract -Force
    Copy-Item -Path (Join-Path $extract '*') -Destination $dest -Recurse -Force
}

function Get-ModuleStrategies {
    param([string]$Name)

    # 用 GetNewClosure 固定 $Name，避免 scriptblock 在回退执行器里取不到外层变量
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
        # 该模块随 WinGet 客户端分发，PSGallery 上不一定存在
        $strategies += @{
            Name = 'winget 安装 WinGet 客户端（附带 CommandNotFound 模块）'
            Script = {
                if (-not (Test-Winget)) { throw 'winget 不可用' }
                Invoke-Native -Exe 'winget' -Arguments @(
                    'install', '--id', 'Microsoft.WinGet.Client', '-e', '--source', 'winget',
                    '--accept-package-agreements', '--accept-source-agreements', '--silent'
                )
            }.GetNewClosure()
        }
    } else {
        $strategies += @{
            Name = 'GitHub 源码解压安装'
            Script = {
                $zip = Join-Path $env:TEMP 'Terminal-Icons-main.zip'
                Invoke-WebRequest -Uri 'https://github.com/devblackops/Terminal-Icons/archive/refs/heads/main.zip' -OutFile $zip -UseBasicParsing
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

# 1. PowerShell 7：询问安装/更新
Write-Step '检查 PowerShell 7'
$pwshExe = Get-PwshExe
if ($pwshExe) {
    $version = Get-PwshVersion
    Write-Ok "已安装 PowerShell 7 ($version)  [$pwshExe]"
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

# 2. oh-my-posh
Write-Step '检查 oh-my-posh'
if (Get-Command oh-my-posh -ErrorAction SilentlyContinue) {
    $ompVersion = & oh-my-posh --version 2>$null
    Write-Ok "已安装 oh-my-posh ($ompVersion)"
} else {
    $null = Invoke-WithFallback -Title '安装 oh-my-posh' -Strategies (Get-OhMyPoshStrategies)
}

# 3. 主题文件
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

# 4. PowerShell 模块
foreach ($moduleName in @('Terminal-Icons', 'Microsoft.WinGet.CommandNotFound')) {
    Write-Step "检查模块 $moduleName"
    if (Get-Module -ListAvailable -Name $moduleName -ErrorAction SilentlyContinue) {
        Write-Ok "模块 $moduleName 已安装"
    } else {
        $null = Invoke-WithFallback -Title "安装模块 $moduleName" -Strategies (Get-ModuleStrategies -Name $moduleName)
    }
}

# 5. 部署 profile（先备份）
Write-Step '部署 profile'
$docRoot = Join-Path $env:USERPROFILE 'Documents\PowerShell'
$targetProfile = Join-Path $docRoot 'Microsoft.PowerShell_profile.ps1'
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

# 6. ExecutionPolicy 配置（保留已有键）
Write-Step '写入 powershell.config.json'
$configPath = Join-Path $docRoot 'powershell.config.json'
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

# ---------------- 汇总 ----------------
Write-Host "`n---------------- 配置汇总 ----------------" -ForegroundColor Magenta
if ($Script:Failed.Count -eq 0) {
    Write-Host '全部步骤完成。重新打开 PowerShell 7 终端即可生效。' -ForegroundColor Green
} else {
    Write-Host "以下步骤的自动方案全部失败，请手动处理后重新运行脚本：" -ForegroundColor Red
    $Script:Failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
}
Write-Host "查看当前配置: pwsh -NoProfile -Command `"`$PROFILE`"" -ForegroundColor DarkGray
