<#
    pwsh-profile - 个人 PowerShell 7 配置
    版本: 1.0.1
    来源: 由 install.ps1 部署到 $PROFILE.CurrentUserCurrentHost

    修改主题：改下面的 $OMP_THEME 即可（主题文件来自 oh-my-posh 的 themes 目录）
    依赖缺失时本文件会自动跳过对应功能，不会让终端启动报错。
#>

# ---------- 可配置项 ----------
$OMP_THEME = 'neko.omp.json'

# ---------- PowerToys CommandNotFound ----------
# 下面这两行 GUID 标记是 PowerToys 用来识别「已注入」的，请勿删除。
#f45873b3-b655-43a6-b217-97c00aa0db58 PowerToys CommandNotFound module
if (Get-Module -ListAvailable -Name Microsoft.WinGet.CommandNotFound) {
    Import-Module -Name Microsoft.WinGet.CommandNotFound
}
#f45873b3-b655-43a6-b217-97c00aa0db58

# ---------- oh-my-posh 主题提示符 ----------
$ompCmd = Get-Command oh-my-posh -ErrorAction SilentlyContinue
if ($ompCmd) {
    $themeCandidates = @()
    if ($env:POSH_THEMES_PATH) {
        $themeCandidates += Join-Path $env:POSH_THEMES_PATH $OMP_THEME
    }
    $themeCandidates += Join-Path $env:LOCALAPPDATA "oh-my-posh\themes\$OMP_THEME"
    $themeFile = $themeCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

    if ($themeFile) {
        oh-my-posh init pwsh --config "$themeFile" | Invoke-Expression
    } else {
        Write-Host "[pwsh-profile] 未找到主题 '$OMP_THEME'，已跳过提示符初始化。" -ForegroundColor Yellow
    }
}

# ---------- Terminal-Icons ----------
if (Get-Module -ListAvailable -Name Terminal-Icons) {
    Import-Module -Name Terminal-Icons -ErrorAction SilentlyContinue
}

# ---------- PSReadLine：上下方向键搜索历史 ----------
if (Get-Module -ListAvailable -Name PSReadLine) {
    Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward -ErrorAction SilentlyContinue
    Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward -ErrorAction SilentlyContinue
}
