<div align="center">

# pwsh-profile

**把本机 PowerShell 7 的使用习惯打包成可移植配置，在新主机上一条命令完成部署。**

[![Author](https://img.shields.io/badge/Author-GitHub_Quiet--zh-ff69b4?style=for-the-badge&logo=github&logoColor=white)](https://github.com/Quiet-zh)
[![Version](https://img.shields.io/badge/Version-1.4.2-2ea44f?style=for-the-badge)](https://github.com/Quiet-zh/pwsh-profile)
[![PowerShell](https://img.shields.io/badge/PowerShell-7-5391FE?style=for-the-badge&logo=powershell&logoColor=white)](https://github.com/PowerShell/PowerShell)

</div>

## 目录

1. [运行效果预览](#运行效果预览)
2. [包含什么](#包含什么)
3. [一键安装（推荐）](#一键安装推荐)
4. [冗余与失败处理](#冗余与失败处理)
5. [上传到仓库](#上传到仓库)
6. [文件说明](#文件说明)
7. [作者](#作者)

## 运行效果预览

![pwsh 运行效果](assets/pwsh-preview.png)

本机 PowerShell 7 + oh-my-posh 33.4.2 + `neko.omp.json` 主题的实际终端效果：橙色猫猫提示符、右对齐的路径 / git 分支 / 时间，以及带文件图标的 `Get-ChildItem` 列表。

> 图中文件图标用 emoji 示意；Terminal-Icons 的真实图标需要 Nerd Font（见下方「其他说明」）。

## 包含什么

| 项目 | 说明 |
| --- | --- |
| oh-my-posh | 提示符主题，默认 `neko.omp.json` |
| Terminal-Icons | 文件/文件夹图标 |
| PSReadLine | 上下方向键搜索历史命令 |
| Microsoft.WinGet.CommandNotFound | 命令输错时的 Winget 安装提示（保留 PowerToys 注入标记） |
| ExecutionPolicy | 通过 `powershell.config.json` 设为 `RemoteSigned`，保留已有键 |

`profile.ps1` 是幂等的：依赖缺失时自动跳过对应功能，不会让终端启动时刷红字。

## 一键安装（推荐）

把整个文件夹拷到新主机，**双击 `启动配置.cmd`** 即可：它会弹出一个终端窗口，以 UTF-8 编码运行配置脚本，进入 TUI 勾选界面。

### TUI 交互界面

启动后会列出全部可安装项，每项右侧显示当前状态（已安装版本 / 未安装），界面顶部显示作者 **GitHub Quiet-zh**。键盘操作：

| 按键 | 功能 |
| --- | --- |
| `↑` / `↓` | 在选项间移动光标（首尾循环） |
| `空格` | 切换动作：未装项「跳过↔安装」；已装项「跳过→安装(重装)→卸载→跳过」 |
| `A` | 一键全选（全部设为安装/重装） |
| `N` | 取消全选（全部设为跳过） |
| `Enter` | 确认，按各项动作执行 |
| `Esc` | 退出，不做任何改动 |

**默认状态**：未安装的项默认「安装」，已安装的项默认「跳过」——不会动你已有的东西。界面底部显示「安装/重装 N 项，卸载 M 项」。已安装的依赖可以用空格切到「重装」或「卸载」，真正实现三态管理。

### 进度条

安装/更新过程中会显示进度反馈：

- **下载任务**（PowerShell 7 安装包、oh-my-posh、模块 nupkg 等）：显示**真实字节百分比进度条**，例如 `████████████------------  50%  下载 oh-my-posh  1.2/2.4 MB`。
- **静默命令**（winget / msiexec）：这类命令内部进度不可感知，执行前显示不确定进度条 + 「正在执行，请稍候」，完成后显示 100%，不会让你以为卡死。
- **整体流程**：每个阶段开头显示 `[i/N]` 和总进度条，全部完成时显示 100%。

进度条用回车符原地刷新（不刷屏）。在输出被重定向的非交互终端（如 CI、管道）会自动降级为普通文本行，不污染日志。

### 命令行方式

也可以直接用 **Windows PowerShell 5.1 或 PowerShell 7** 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

```powershell
pwsh -File ./install.ps1
```

非交互终端（如 CI、管道）中 TUI 会自动跳过，使用默认选择：未装项安装、已装项跳过。

### 参数

| 参数 | 作用 |
| --- | --- |
| `-Theme <名称>` | 指定 oh-my-posh 主题，默认 `neko.omp.json` |
| `-DryRun` | 只预览操作，不安装、不写文件、不改 PATH；跳过 TUI，未装项默认安装、已装项默认跳过 |
| `-SkipPwshPrompt` | 跳过 PowerShell 7 安装/更新询问 |
| `-NoTui` | 不使用 TUI，使用默认选择（适合脚本化调用） |
| `-Elevate` | 需要时自动通过 UAC 申请管理员权限并重新运行（在 TUI 前完成，不丢失勾选） |
| `-ForceAdmin` | 内部参数：提权后标记，避免重复提权 |

脚本启动时会先输出「权限预检」报告（管理员状态、执行策略、目录可写性、winget 可用性），再进入 TUI。

示例：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Theme jandedobbeleer.omp.json
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Elevate
```

## 冗余与失败处理

脚本不会「一个渠道失败就全盘结束」。每个依赖都配置了多条通道，前一条失败会自动尝试下一条：

| 依赖 | 尝试顺序 |
| --- | --- |
| PowerShell 7 安装 | winget → 兰州大学镜像 ZIP → GitHub 官方 ZIP 直链 → 手动指引 |
| PowerShell 7 更新 | 自动检测安装方式；MSIX（商店版）winget 无法升级 → **询问**是否下载安装包、自动还是手动；MSI/可管理版走 winget upgrade → 镜像 ZIP 覆盖 |
| oh-my-posh | winget → 官方 install.ps1 → GitHub Release（单文件 exe）→ 手动指引 |
| Terminal-Icons | PSGallery `Install-Module` → 直接下载 nupkg 解压 → GitHub 源码解压 → 手动指引 |
| WinGet.CommandNotFound | PSGallery `Install-Module` → nupkg 解压 → winget 安装 WinGet 客户端 → 手动指引 |

### 关于 PowerShell 7 更新（重要）

1. 微软从 7.6.0 起 winget 默认装 **MSIX**，从 7.7.0 起**取消 MSI 包**。MSIX 商店版无法通过 winget 升级（会出现退出码 `-1978335189` = "No applicable update found"）。
2. 脚本会检测安装方式（MSI/MSIX/ZIP/dotnet），MSIX 时明确提示并**询问**是否下载安装包更新，可选**自动安装**或**手动下载**（给出官网/GitHub/兰州大学镜像链接）。
3. 下载走国内镜像优先，绕过 GitHub API 限流（不用 API，直接拼 releases 直链）。

### 运行前权限预检

脚本在 TUI 之前会先做一次权限预检，一次性检查并报告：管理员状态、执行策略、关键目录（临时目录/用户文档/PowerShell 配置/本地程序目录）可写性、winget 可用性。这样避免运行到一半才因权限不足中断。不可写目录会明确列出并给出处理建议。

### 管理员权限

- 默认使用用户级安装（CurrentUser / 便携版），**无需管理员**。
- 需要系统级操作时加 `-Elevate` 自动申请 UAC 提权，或手动以管理员身份运行；显式 `-Elevate` 会在 TUI 前先提权，不丢失你的勾选。
- winget 若返回「需要管理员」（退出码 `0x8A150019`），会给出明确提示而非静默失败。
- 所有文件写入（profile / 配置）都有异常保护：权限不足时记录问题并继续，不中断整个流程；结尾汇总「权限问题」清单。

### 安装后的环境配置

以下操作均会**询问用户**确认：

- 是否将 PowerShell 7 加入**用户 PATH**（确保命令行可直接 `pwsh`）。
- 是否设为 **Windows Terminal 默认终端**（影响 Win+X 菜单 / 开始菜单里打开的终端）。修改前自动备份 `settings.json`。
- 是否在**开始菜单**创建/更新「PowerShell 7」快捷方式。

### 其他说明

- 安装前会备份已有的 `Microsoft.PowerShell_profile.ps1`（带时间戳后缀）。
- 写 `powershell.config.json` 时会保留文件里已有的其他配置项。
- 变更 PATH / 默认终端后，脚本会提示「请重新打开终端」。
- 终端字体需要 Nerd Font（主题图标依赖它），推荐 `JetBrains.JetBrainsMonoNF`，可自行用 winget 安装并在终端设置里选用。

## 上传到仓库

这个文件夹是自包含的，可以直接作为独立仓库上传：

```powershell
cd .\pwsh-profile
git init
git add .
git commit -m "Initial commit: portable pwsh profile bootstrap"
git remote add origin <你的仓库地址>
git push -u origin main
```

或者在 GitHub 网页上新建仓库后，把本文件夹内容拖进去。

上传前建议检查 `install.ps1 -DryRun` 的输出，确认脚本能正常解析。

## 文件说明

| 文件 | 说明 |
| --- | --- |
| `启动配置.cmd` | 双击启动入口（弹窗终端 + UTF-8 + TUI） |
| `install.ps1` | 一键安装入口（TUI 勾选、依赖检测、多通道回退、备份、写配置） |
| `profile.ps1` | 实际的 PowerShell 7 profile 源文件 |
| `pwsh配置-AI提示词.md` | 自包含提示词：把正文整段发给另一台电脑的 AI Agent，即可在没有源文件夹的情况下复刻同一套配置（含逐字 profile、安装通道、验收清单） |
| `assets/pwsh-preview.png` | 运行效果预览图（README 顶部引用） |
| `README.md` | 本文档 |
| `CHANGELOG.md` | 版本记录 |

## 作者

| 项目 | 信息 |
| --- | --- |
| 作者 | **Quiet-zh** |
| GitHub | [@Quiet-zh](https://github.com/Quiet-zh) |
| 仓库 | [Quiet-zh/pwsh-profile](https://github.com/Quiet-zh/pwsh-profile) |
| 问题反馈 | [Issues](https://github.com/Quiet-zh/pwsh-profile/issues) |

- 运行 `install.ps1` 时，TUI 顶部横幅与结束页都会显示作者 **GitHub Quiet-zh**，界面顶部同时显示版本号。
- 如果这个配置帮到了你，欢迎去仓库点个 ⭐ Star 支持一下。
