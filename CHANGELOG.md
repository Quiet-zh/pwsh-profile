# 更新日志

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
