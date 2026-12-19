# PowerShell 7 配置提示词（跨电脑复刻用）

**用法**：把下面「提示词正文」代码框里的**全部内容**复制，粘贴给另一台电脑上的 AI Agent。正文是自包含的——不需要源电脑的任何文件，也不需要先把 `pwsh-profile` 文件夹拷过去。

**配置基线**：2026-12-19，来源 `pwsh-profile` v1.3.0。

---

## 提示词正文

```text
你是我的 Windows 终端配置助手。请在这台 Windows 电脑上复刻一套 PowerShell 7 个人环境。下面是完整规范，请严格按步骤执行，并在最后逐项验收。整套配置基于「用户级安装」，不依赖任何外部文件夹。

【0. 总原则】
1. 只装到当前登录用户目录（$env:USERPROFILE / $env:LOCALAPPDATA / $env:APPDATA），不要系统级安装；确需管理员权限时先告诉我原因。
2. 幂等：某项已安装且可正常使用就跳过，不重复安装、不覆盖可用版本。
3. 先备份再改动：任何已存在的文件（profile、powershell.config.json、Windows Terminal settings.json）覆盖前先复制为 `<原名>.bak-yyyyMMdd-HHmmss`。
4. 多通道回退：每个依赖按下面列出的顺序尝试，前一个通道失败就自动试下一个；全部失败时不要中断，最后统一列出需要人工处理的项目和对应链接。
5. 所有配置文件用 UTF-8 编码写入；写 profile.ps1 时用 UTF8 且不要额外追加换行。
6. 不要安装或改动与本任务无关的软件、系统设置和环境变量。
7. 先输出一份「预览」：列出每项当前状态与打算执行的动作，然后直接继续执行（不用等我确认）。

【1. 目标状态（验收标准）】
| 组件 | 目标状态 | 最终位置 | 验证命令 |
| --- | --- | --- | --- |
| PowerShell 7 | 已安装且 `pwsh` 可直接调用 | winget/MSI 或 %LOCALAPPDATA%\Programs\PowerShell-7 | pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' |
| oh-my-posh | 已安装，主题 neko.omp.json 可用 | winget 或 %LOCALAPPDATA%\Programs\oh-my-posh\bin | oh-my-posh --version |
| Terminal-Icons | PowerShell 7 模块已安装 | $HOME\Documents\PowerShell\Modules\Terminal-Icons | Get-Module -ListAvailable Terminal-Icons |
| Microsoft.WinGet.CommandNotFound | PowerShell 7 模块已安装 | $HOME\Documents\PowerShell\Modules\Microsoft.WinGet.CommandNotFound | Get-Module -ListAvailable Microsoft.WinGet.CommandNotFound |
| profile.ps1 | 内容见【3】，逐字写入 | $HOME\Documents\PowerShell\Microsoft.PowerShell_profile.ps1（即 $PROFILE.CurrentUserCurrentHost） | Get-Content $PROFILE -Raw |
| powershell.config.json | 含 "Microsoft.PowerShell:ExecutionPolicy": "RemoteSigned"，保留原有其他键 | $HOME\Documents\PowerShell\powershell.config.json | Get-Content "$HOME\Documents\PowerShell\powershell.config.json" -Raw |
| Nerd Font（推荐） | 终端已选用 Nerd Font 字体，如 JetBrains Mono NF | winget install JetBrains.JetBrainsMonoNF，并在终端设置里选用 | 终端里图标正常显示 |

【2. 执行步骤（按顺序）】

■ 步骤 1：PowerShell 7
- 检测：优先 `Get-Command pwsh`；还要检查商店版占位 `%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe`。
- 未安装 → 依次尝试：
  1) `winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements --silent`
  2) 下载 ZIP 便携版解压到 `%LOCALAPPDATA%\Programs\PowerShell-7`（免管理员）：先查目标版本（`winget show --id Microsoft.PowerShell --exact` 取 Version 行，失败则用 7.7.1），再按 CPU 架构（arm64/x64）下载 `PowerShell-<版本>-win-<架构>.zip`，候选源依次为：
     - https://mirror4.lzu.edu.cn/github-release/PowerShell/PowerShell/v<版本>%20Release%20of%20PowerShell/PowerShell-<版本>-win-<架构>.zip
     - https://github.com/PowerShell/PowerShell/releases/download/v<版本>/PowerShell-<版本>-win-<架构>.zip
     校验文件大小 > 1MB，然后解压到上面的目录，并把该目录追加到**用户 PATH**（已存在则不动）。
  3) 手动指引：https://aka.ms/pwsh
- 已安装 → 询问是否检查更新（命令行非交互时默认跳过）。更新通道：`winget upgrade` → ZIP 覆盖安装 → `winget install` 重试。注意：
  - winget 退出码 -1978335189（无适用更新）和 -1978335202（已通过商店安装）视为成功，不算失败。
  - 若检测到是 MSIX 商店版（路径含 WindowsApps），winget 无法升级：优先 `winget install --id Microsoft.PowerShell -e --installer-type wix --force` 换成可管理的 MSI 版，退化到 ZIP 便携版，或只给出下载链接。
- 安装/更新后依次询问（非交互时默认前两项是、第三项否）：
  1) 把 pwsh 所在目录加入用户 PATH（确保命令行可直接 `pwsh`）；
  2) 设为 Windows Terminal 默认终端：编辑 `%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json`，找到 commandline 含 pwsh 或 source 为 `Windows.Terminal.PowershellCore`、且名称不含「预览/Preview」的 profile，把 `defaultProfile` 设为它的 guid（先备份）；找不到就跳过；
  3) 在开始菜单创建「PowerShell 7.lnk」快捷方式（可选，指向 pwsh.exe，工作目录 %USERPROFILE%）。

■ 步骤 2：oh-my-posh
- 未安装 → 依次尝试：
  1) `winget install --id JanDeDobbeleer.OhMyPosh -e --source winget --accept-package-agreements --accept-source-agreements --silent`
  2) 官方一键脚本：`Invoke-RestMethod https://ohmyposh.dev/install.ps1` 后 `Invoke-Expression`
  3) GitHub Release 单文件：按架构下载 `posh-windows-amd64.exe` / `posh-windows-arm64.exe`（https://github.com/JanDeDobbeleer/oh-my-posh/releases/latest/download/<文件名>），另存为 `%LOCALAPPDATA%\Programs\oh-my-posh\bin\oh-my-posh.exe`，并把 bin 目录加入用户 PATH。
  4) 手动指引：https://ohmyposh.dev/docs/installation/windows
- 主题 neko.omp.json：依次探测这些目录下的 `neko.omp.json`——`$env:POSH_THEMES_PATH`、`%LOCALAPPDATA%\oh-my-posh\themes`、`%APPDATA%\oh-my-posh\themes`、`%LOCALAPPDATA%\Programs\oh-my-posh\themes`、`oh-my-posh config path` 的输出。找到后把主题目录持久化为用户级环境变量 `POSH_THEMES_PATH`。找不到时提示重开终端后重试，或从 https://ohmyposh.dev/docs/themes 换主题（换主题需同步改【3】里的 `$OMP_THEME`）。

■ 步骤 3：Terminal-Icons 模块
- 已安装则跳过；未安装依次尝试：
  1) PSGallery：必要时先 `Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope CurrentUser`，必要时 `Set-PSRepository -Name PSGallery -InstallationPolicy Trusted`，再 `Install-Module Terminal-Icons -Scope CurrentUser -Force -AllowClobber`
  2) 直接下载 https://www.powershellgallery.com/api/v2/package/Terminal-Icons 存为临时 .nupkg，解压到 `$HOME\Documents\PowerShell\Modules\Terminal-Icons`
  3) 下载 https://github.com/devblackops/Terminal-Icons/archive/refs/heads/main.zip，解压后把 Terminal-Icons-main 里的文件复制到同一模块目录
  4) 手动指引：在 PowerShell 7 里运行 `Install-Module Terminal-Icons -Scope CurrentUser`

■ 步骤 4：Microsoft.WinGet.CommandNotFound 模块
- 已安装则跳过；未安装依次尝试：
  1) PSGallery：`Install-Module Microsoft.WinGet.CommandNotFound -Scope CurrentUser -Force -AllowClobber`（NuGet/Trusted 前置同上）
  2) 直接下载 https://www.powershellgallery.com/api/v2/package/Microsoft.WinGet.CommandNotFound 的 nupkg 解压到 `$HOME\Documents\PowerShell\Modules\Microsoft.WinGet.CommandNotFound`
  3) `winget install --id Microsoft.WinGet.Client -e --source winget --accept-package-agreements --accept-source-agreements --silent`（该客户端附带 CommandNotFound 模块）
  4) 手动指引：在 PowerShell 7 里运行 `Install-Module Microsoft.WinGet.CommandNotFound -Scope CurrentUser`

■ 步骤 5：部署 profile.ps1
- 目标路径：`$HOME\Documents\PowerShell\Microsoft.PowerShell_profile.ps1`（PowerShell 7 的 $PROFILE.CurrentUserCurrentHost）。目录不存在就创建。
- 若目标文件已存在，先备份为 `.bak-yyyyMMdd-HHmmss`。
- 把【3】中的全部内容**逐字**写入目标文件（UTF-8、无多余空行）。特别注意：两行 `#f45873b3-b655-43a6-b217-97c00aa0db58` GUID 标记必须原样保留，PowerToys 靠它识别「已注入」，删了会被重复注入。
- 不要往 profile 里塞别的自定义内容，保持与基线一致。

■ 步骤 6：写入执行策略配置
- 目标路径：`$HOME\Documents\PowerShell\powershell.config.json`。
- 若文件已存在且是合法 JSON：读取原有所有键，合并后把 `Microsoft.PowerShell:ExecutionPolicy` 设为 `RemoteSigned`（覆盖该键，其余原样保留）；若无法解析则只写新键。
- 若不存在：写入 `{"Microsoft.PowerShell:ExecutionPolicy":"RemoteSigned"}`。
- UTF-8 编码，覆盖前先备份。

■ 步骤 7：Nerd Font（推荐，可跳过）
- `winget install --id JetBrains.JetBrainsMonoNF -e --accept-package-agreements --accept-source-agreements --silent`，然后在 Windows Terminal 各 profile 的「字体」设置里选用 JetBrains Mono Nerd Font；主题图标依赖 Nerd Font，不装会显示方框。

【3. profile.ps1 完整内容（逐字写入）】

<#
    pwsh-profile - 个人 PowerShell 7 配置
    版本: 1.3.0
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

【4. 验收（全部做完后逐条执行并报告结果）】
1. 新开一个 PowerShell 7 终端，确认没有红色报错；依赖缺失时 profile 会静默跳过，属正常。
2. `pwsh -NoLogo -NoProfile -Command '$PSVersionTable.PSVersion.ToString()'` 能输出版本号。
3. `oh-my-posh --version` 能输出版本号；提示符出现 neko 主题（若图标是方框，说明缺 Nerd Font）。
4. `Get-Module -ListAvailable Terminal-Icons, Microsoft.WinGet.CommandNotFound | Select-Object Name, Version` 两个模块都在。
5. `Get-Content $PROFILE -Raw` 与【3】一致，GUID 标记完好。
6. `Get-Content "$HOME\Documents\PowerShell\powershell.config.json" -Raw` 含 RemoteSigned，且原有键未丢失。
7. `echo $env:POSH_THEMES_PATH` 指向主题目录；上下方向键能搜索历史命令。
8. 列出备份文件清单（.bak-时间戳）和所有「自动方案失败、需人工处理」的项目；若无需人工处理，明确说明「全部自动完成」。

【5. 补充约束】
- 以上每步的下载都允许失败回退；网络受限时优先国内镜像（兰州大学镜像）通道。
- 改动 PATH 后要提示我「重新打开终端才会生效」。
- 不要因为单个依赖失败就停止后续步骤。
- 全部完成后，用简短清单汇报：已安装项 / 已跳过项（含原因）/ 需人工处理项 / 备份文件位置。
```

---

## 附：另一种更省事的方式（如果源文件夹也在手边）

如果另一台电脑能拿到本工作区的 `pwsh-profile` 文件夹，直接把它整个拷过去，双击 `启动配置.cmd`（或运行 `powershell -ExecutionPolicy Bypass -File .\install.ps1`）即可，脚本自带 TUI 勾选、多通道回退、备份和进度条。参数：`-DryRun` 预览、`-Theme <名称>` 换主题、`-SkipPwshPrompt` 跳过更新询问、`-NoTui` 脚本化全选、`-Elevate` 需要提权时自动申请。

上面的提示词适用于**只有文字、没有源文件夹**的场景，两者最终配置一致。
