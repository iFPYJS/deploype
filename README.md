# DeployPE

面向 WinPE 环境的 Windows 自动安装工具（当前发布线：**v4.19**）。在 PE 中自动识别硬盘与镜像、按规则完成分区与镜像释放，并配合 FirstBootKit 接管首次进桌面后的自动化部署。

- **作者主页与完整教程**：[与雨（withrain）](https://withrain.com/)
- **配套使用文章**：[自动安装系统工具：U盘进PE，装好Win10或Win11（DeployPE）](https://withrain.com/posts/deploype-auto-install/)
- **装完后的自动化接管**：[FirstBootKit 自动部署工具教程](https://withrain.com/posts/auto-deploy-windows-image/)

## 核心功能

- 在 PE 下自动枚举硬盘与系统镜像，提供 GUI 与命令行兜底双通道
- 选盘逻辑保守安全：认盘有歧义时宁可停下来等待确认，避免误格数据盘
- `DeployDone.flag` 防重装标记：写入 ESP 根与 Windows 分区根，防止同日重复进 PE 误装
- 附带 `tests/选盘回归.ahk` 回归用例，修改选盘规则后可快速验证

## 仓库目录说明

本仓库**仅包含当前发布版核心源码、配置模板与文档**，不包含编译后的 `.exe` / `.dll`、历史备份目录或 Windows 系统镜像。

| 文件 / 目录 | 说明 |
|---|---|
| `DeployPE_GUI_v4.19.ahk` | 当前发布版 GUI 主源码（AutoHotkey） |
| `DeployPE.cmd` | 命令行兜底与分区/释放主脚本 |
| `DeployPE.ps1` | PowerShell 辅助脚本 |
| `unattend.template.xml` | 无人值守应答文件模板 |
| `config.ini` | 默认配置文件 |
| `FirPE_Startup_Launcher.cmd` | PE 启动入口脚本 |
| `dp_capture.cmd` / `dp_iso_probe.cmd` / `dp_perf_probe.ps1` | 诊断与探测辅助脚本 |
| `pe_probe.ahk` | PE 环境探测脚本 |
| `tests/` | 选盘规则回归测试脚本 |
| `DeployPE_镜像准备说明.md` | 镜像准备与目录结构说明 |

## 使用与编译提示

- `.cmd` 文件请保持 **GBK 无 BOM + CRLF** 行尾。
- AutoHotkey 源码编译建议直接使用 `Ahk2Exe`，使用前请先在虚拟机或备用盘上验证分区与引导逻辑，**操作磁盘前务必确认备份好重要数据**。
- 搭配 [FirstBootKit](https://withrain.com/posts/auto-deploy-windows-image/) 可实现「进 PE 自动装系统 + 首次进桌面自动装驱动与烤机」的完整流程。

## 更多内容与交流

更多自托管、Windows 装机、远程唤醒与自动化折腾记录，见主站 **[https://withrain.com](https://withrain.com/)**，反馈与交流欢迎访问 [留言板](https://withrain.com/guestbook/)。

## 许可

本项目源码采用 MIT 许可证发布，见 `LICENSE`。
