# pwsh-profile

把本机 PowerShell 7 的使用习惯打包成可移植配置，在新主机上一条命令完成部署。

**版本：1.0.1**

## 包含什么

| 项目 | 说明 |
| --- | --- |
| oh-my-posh | 提示符主题，默认 `neko.omp.json` |
| Terminal-Icons | 文件/文件夹图标 |
| PSReadLine | 上下方向键搜索历史命令 |
| Microsoft.WinGet.CommandNotFound | 命令输错时的 Winget 安装提示（保留 PowerToys 注入标记） |
| ExecutionPolicy | 通过 `powershell.config.json` 设为 `RemoteSigned`，保留已有键 |

`profile.ps1` 是幂等的：依赖缺失时自动跳过对应功能，不会让终端启动时刷红字。

## 一键安装

在新主机上把整个文件夹拷过去，然后用 **Windows PowerShell 5.1 或 PowerShell 7** 运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

或者已经装了 PowerShell 7 时：

```powershell
pwsh -File ./install.ps1
```

如果从 5.1 启动，脚本会自动切换到 PowerShell 7 执行，保证模块装到正确目录。

### 参数

| 参数 | 作用 |
| --- | --- |
| `-Theme <名称>` | 指定 oh-my-posh 主题，默认 `neko.omp.json` |
| `-DryRun` | 只预览操作，不安装、不写文件、不改 PATH |
| `-SkipPwshPrompt` | 跳过 PowerShell 7 安装/更新询问 |

示例：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Theme jandedobbeleer.omp.json
```

## 冗余与失败处理

脚本不会「一个渠道失败就全盘结束」。每个依赖都配置了多条通道，前一条失败会自动尝试下一条：

| 依赖 | 尝试顺序 |
| --- | --- |
| PowerShell 7 | winget → 官方 MSI（GitHub 最新版，按 CPU 架构选择） → 手动安装指引 |
| PowerShell 7 更新 | winget upgrade → 官方 MSI 覆盖安装 → winget install 重试 |
| oh-my-posh | winget → 官方 install.ps1 → GitHub Release 解压并写入用户 PATH → 手动指引 |
| Terminal-Icons | PSGallery `Install-Module` → 直接下载 nupkg 解压 → GitHub 源码解压 → 手动指引 |
| WinGet.CommandNotFound | PSGallery `Install-Module` → nupkg 解压 → winget 安装 WinGet 客户端 → 手动指引 |

所有自动方案都失败时，脚本会继续完成其余步骤，并在结尾列出需要手动处理的项目，不会静默跳过。

另外：
- 安装前会备份已有的 `Microsoft.PowerShell_profile.ps1`（带时间戳后缀）。
- 写 `powershell.config.json` 时会保留文件里已有的其他配置项。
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

- `install.ps1` — 一键安装入口（依赖检测、多通道回退、备份、写配置）
- `profile.ps1` — 实际的 PowerShell 7 profile 源文件
- `README.md` — 本文档
- `CHANGELOG.md` — 版本记录
