# 更新日志

## [1.4.2] - 2026-12-19

- 整理 `README.md`：顶部居中标题 + 徽章（作者 / 版本 / PowerShell 7）、新增目录导航；「运行效果预览」提前为正文第一节；「文件说明」改为表格；冗余与权限说明拆分为三级小标题。
- 优化作者信息展示：顶部作者徽章链接 GitHub 主页，新增「作者」章节（作者、GitHub、仓库、Issues 链接及 TUI 中作者展示说明），全文署名统一为 `Quiet-zh`（TUI 内显示 `GitHub Quiet-zh`）。
- 版本声明同步至 1.4.2（本次仅文档与版本号变更，未改安装逻辑）。

## [1.4.1] - 2026-12-19

- 新增 `assets/pwsh-preview.png`：按本机 `neko.omp.json` 主题配色绘制的 PowerShell 7 终端运行效果图（含右对齐路径/git/时间、文件图标示意）。
- `README.md` 新增「运行效果预览」章节并引用该图片，方便上传仓库后在 GitHub 页面直接预览配置效果；文件说明补充 `assets/`。
- 本次仅新增图片与文档，未改动安装逻辑。

## [1.4.0] - 2026-12-19

- 新增运行前权限预检 `Invoke-PermissionPreflight`：在 TUI 之前一次性检查管理员状态、执行策略、关键目录（临时目录/用户文档/PowerShell 配置/本地程序目录）可写性、winget 可用性，避免中途因权限不足中断。
- 新增 `Invoke-SafeWrite`：profile 与 powershell.config.json 写入加异常保护，权限不足时记录问题并继续，不中断脚本；结尾汇总「权限问题」清单与处理建议。
- winget 权限退出码识别：`0x8A150019`（COMMAND_REQUIRES_ADMIN）给出明确提示，记录到权限问题列表。
- 显式 `-Elevate` 时在 TUI 之前先提权，避免重启后丢失交互选择。
- 验证：权限写入 7 用例、winget 权限退出码 3 用例通过；完整权限预检 DryRun 正常。

## [1.3.0] - 2026-12-19

- 新增 `pwsh配置-AI提示词.md`：自包含配置提示词，整段发给另一台电脑的 AI Agent 即可复刻整套环境（无需源文件夹）；内嵌 `profile.ps1` 与源文件逐字一致，含安装通道与验收清单。
- 修复 winget 更新失败误判：`-1978335189`（0x8A15002B，已是最新/无适用更新）视为成功。
- 新增 PowerShell 7 安装方式检测（MSI / MSIX / ZIP / dotnet）：
  - MSIX 商店版 winget 无法升级时，明确提示并询问是否下载安装包更新，可选自动安装或手动下载（给出官网/GitHub/兰州大学镜像链接）。
  - 下载改用国内镜像优先（兰州大学）+ GitHub 直链，不再调用 GitHub API（规避 403 限流）。
  - 7.7+ 无 MSI，改用 ZIP 便携版兜底（解压到用户目录，免管理员）。
- 修复 oh-my-posh GitHub 兜底：资产名从错误的 zip 改为 `posh-windows-*.exe` 单文件。
- 改进主题探测：多路径 + `oh-my-posh config path` 查询，并持久化 `POSH_THEMES_PATH`。
- 新增管理员权限处理：`-Elevate` 自动 UAC 提权，`-ForceAdmin` 避免重复提权；多数操作用用户级安装无需管理员。
- TUI 升级为三态管理：已安装依赖可用空格切换「跳过/安装(重装)/卸载」，新增 A 全选、N 取消全选；界面显示作者 GitHub Quiet-zh。
- 新增安装后环境配置（均询问用户）：配置用户 PATH、设为 Windows Terminal 默认终端（备份 settings.json）、创建开始菜单快捷方式；变更后提示重开终端。
- 验证：TUI 三态 8 用例、安装方式检测 5 用例、winget 退出码 5 用例全部通过。

## [1.2.0] - 2026-12-19

- 新增安装/更新进度反馈：
  - 下载任务改为流式读取，显示真实字节百分比进度条（含已下载/总大小）。
  - 静默命令（winget/msiexec）执行前显示不确定进度条与提示，完成后显示 100%。
  - 整体流程显示 `[i/N]` 阶段进度条，结束时显示总进度 100%。
- 进度条用回车符原地刷新，非交互终端自动降级为普通文本输出。
- 新增 `Invoke-DownloadWithProgress` 统一封装下载，替换原先 4 处 `Invoke-WebRequest -OutFile`。
- 通过真实下载测试（进度百分比递增、文件落盘）与全阶段 DryRun 验证。

## [1.1.0] - 2026-12-19

- 新增 TUI 多选框交互：列出全部 6 个可安装项并显示当前状态，支持 `↑`/`↓` 移动、`空格` 勾选、`A` 全选、`N` 取消全选、`Enter` 确认、`Esc` 退出；非交互终端自动跳过并默认全选。
- 新增 `启动配置.cmd`：双击弹出终端窗口，以 UTF-8 编码运行脚本进入 TUI。
- 新增 `-NoTui` 参数，便于脚本化调用时跳过 TUI。
- 安装流程改为按 TUI 勾选结果逐项执行，未勾选的依赖完全跳过。
- 通过 9 个模拟按键用例验证 TUI 的全选/取消全选/勾选/移动/环绕/确认/退出逻辑。

## [1.0.1] - 2026-12-19

- 修复模块安装回退方案中 `$Name` 变量为空的问题（scriptblock 加 `GetNewClosure` 固定变量）。
- 增强模块安装冗余：Terminal-Icons 增加 GitHub 源码解压通道；WinGet.CommandNotFound 增加 winget 安装 WinGet 客户端通道。
- 修正 `-DryRun`：预览模式不再执行任何安装动作，只列出可用回退方案。

## [1.0.0] - 2026-12-19

- 首次发布：从本机迁移 PowerShell 7 配置（oh-my-posh `neko.omp.json` 主题、Terminal-Icons、PSReadLine 历史搜索、Microsoft.WinGet.CommandNotFound、RemoteSigned 执行策略）。
- 新增 `install.ps1` 一键脚本：
  - 从 Windows PowerShell 5.1 启动时自动切换到 PowerShell 7 执行。
  - 安装/更新 PowerShell 7 时会询问用户。
  - 每个依赖提供多条安装通道，单渠道失败自动回退，全部失败时在结尾汇总。
  - 部署 profile 前自动备份已有文件，写 `powershell.config.json` 时保留已有键。
  - 支持 `-DryRun` 预览、`-Theme` 自定义主题、`-SkipPwshPrompt` 跳过询问。
- `profile.ps1` 采用幂等设计：依赖缺失时跳过对应功能，不影响终端启动。
