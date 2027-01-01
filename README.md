# DeployPE

面向 WinPE 环境的 Windows 全自动安装工具（当前发布线：**v4.19**）。插上 U 盘进 PE 后，自动完成镜像定位、安全选盘、分区格式化、镜像释放、无人值守应答注入、引导修复、防重装标记和一次性固件启动项切换，重启后直接全自动进新系统。

- **作者主页**：[与雨（withrain）](https://withrain.com/)
- **完整图文教程**：[自动安装系统工具：U盘进PE，装好Win10或Win11（DeployPE）](https://withrain.com/posts/deploype-auto-install/)
- **进桌面后的自动化接管**：[FirstBootKit（GitHub）](https://github.com/iFPYJS/firstbootkit) / [FirstBootKit 使用教程](https://withrain.com/posts/auto-deploy-windows-image/)

## 一、全自动进系统完整流程

DeployPE 把「进 PE 装系统」到「首次进桌面免手动点下一步」串成一条自动流水线：

1. **环境初始化与防多开**：清理残留变量，读取 `config.ini` 与 `DP_*` 环境变量，并创建 `DeployPE.lock` 单实例锁（超过 120 秒视为陈旧锁自动清理）。
2. **镜像与工具定位**：自动扫描 `\FirPE\`、`wimlib-imagex.exe` 与 `Win10*.wim` / `Win11*.wim`，并检测 `winload.efi` 自动判断当前是 UEFI 还是 BIOS 模式。
3. **多重安全过滤选盘**：排除 PE 启动盘、USB 设备、WIM 所在盘、脚本所在盘、`X:` RAM 盘以及小于 32GB 的小盘。**如果启动盘识别失败，直接停下报错（fail-closed），绝不盲格磁盘。**
4. **自动分区与格式化**：通过 `diskpart` 按固定规则建立分区并临时分配盘符（`Y`=ESP、`Z`=Windows、`V`=数据盘 1、`U`=数据盘 2），盘符冲突时按卷标回退识别。
5. **释放系统镜像**：调用 `wimlib-imagex apply` 释放索引 1（失败最多自动重试 3 次，间隔 2 秒）。
6. **免手动 OOBE 全自动进系统**：写入 3 份 `unattend.xml` 无人值守应答文件；离线挂载系统 `SOFTWARE` 注册表单元，写入 `SkipMachineOOBE`、`SkipUserOOBE`、`HideEULAPage=1` 跳过繁琐向导；离线挂载 `Default\NTUSER.DAT` 默认开启桌面「此电脑」图标。如果镜像内已烤入 [FirstBootKit](https://github.com/iFPYJS/firstbootkit)，首次进桌面后会自动接管装驱动、烤机和清理。
7. **引导修复与兜底**：调用 `bcdboot` 重建引导；UEFI 模式下同步复制 `\EFI\Boot\bootx64.efi`，防止部分主板 NVRAM 丢失后找不到引导。
8. **写入防重装标记 + 切换一次性固件启动项**：先写 `DeployDone.flag`（步骤 8.6，故意放在改固件项之前，防止部分主板调用 `bcdedit` 卡死导致标记丢失），再调用 `bcdedit {fwbootmgr} bootsequence` 把下一次启动指向新系统硬盘，然后输出日志并自动倒计时重启。

## 二、项目界面展示

| 主界面：Win10/Win11 一键切换 | 自动扫描硬盘并排除 PE 启动盘 |
|---|---|
| ![DeployPE 主界面](https://img.withrain.com/i/2026/09/07/vq2p51-0.webp) | ![DeployPE 自动扫描部署目标盘](https://img.withrain.com/i/2026/09/07/vxctpz-0.webp) |

| 确认目标硬盘与数据清空警告 | 部署进行中（实时步骤与解压进度） |
|---|---|
| ![DeployPE 确认目标硬盘弹窗](https://img.withrain.com/i/2026/09/07/vq3omi-0.webp) | ![DeployPE 部署进行中](https://img.withrain.com/i/2026/09/07/vxct42-0.webp) |

| 系统解压完成（100%） | 部署完成并倒计时自动重启 |
|---|---|
| ![DeployPE 部署进度 100%](https://img.withrain.com/i/2026/09/07/vxcxau-0.webp) | ![DeployPE 部署完成倒计时自动重启](https://img.withrain.com/i/2026/09/07/vq45kk-0.webp) |

## 三、进 PE 防重装与二次确认机制

如果装完系统重启时忘拔 U 盘，或者同一天不小心又进了 PE，DeployPE 会主动拦下来，避免把刚装好的系统再格一遍：

- **双处落盘标记**：部署完成时同时在 **ESP 分区根目录**和 **Windows 分区根目录**写入 `DeployDone.flag`（内容为当天日期 `YYYY-MM-DD`，兼容美式日期反转格式）。
- **全盘扫描判定**（`GetDeployFlagState()`）：启动时扫描 `C:` 到 `Z:` 盘符根目录，满足以下任一条件即判为「今日已装（`today`）」：
  - 标记日期等于当天；
  - 文件修改时间距当前不足 12 小时（`43200` 秒）；
  - 标记内容格式异常（保守按今日已装处理，防止误覆盖）。
  - 合法的旧日期判为 `old`，隔天再进 PE 会正常走自动部署。
- **两层弹窗二次确认**：
  - **第一层弹窗（带倒计时）**：提示今日已部署完成。选「否」或倒计时结束，直接走 `RebootToHdd` 切回硬盘重启进新系统；
  - **第二层二次确认弹窗**：只有第一层点「是」时，才会弹出「是否仍要重装?」，再次点击「是」才真正放行重装流程。

## 四、设置固件启动项（`bcdedit` 逻辑）

UEFI 模式下，`:set_fwbootnext` 与 `RebootToHdd` 的逻辑一致，核心原则是**只改下一次启动，不破坏用户原本的持久启动顺序**：

- 执行 `bcdedit /store <ESP_BCD> /enum {bootmgr}`，提取新系统 `{bootmgr}` 的绝对 GUID；
- 调用 `bcdedit /set {fwbootmgr} bootsequence <HDD_GUID>` 设置**一次性**下次启动项（不永久改写 `bootorder`）；
- 如果读不到绝对 GUID，回退为 `{bootmgr}`；
- BIOS 模式自动跳过固件项步骤；
- 重启优先调用 `wpeutil.exe reboot`，失败时回退 `shutdown.exe /r /t 0`。

## 五、选盘策略与分区参数

### 选盘优先级（GUI 与 CMD 兜底同规则）

- **SSD 探测**：GUI 端直接调用 `CreateFileW` + `DeviceIoControl(0x2D1400)` 探测 `BusType=17`（NVMe）和 `IncursSeekPenalty=0`（SSD）；CMD 端通过 `dp_perf_probe.ps1` 打分判定（`score >= 2` 视为 SSD）。
- **排序规则**：SSD 优先于 HDD；SSD 同层内优先选小容量盘，容量相同时优先选 NVMe；HDD 或未知介质同层内优先选大容量盘。

### UEFI 分区参数（固定 `ESP_MB=300`、`MSR_MB=16`）

| 目标硬盘容量 | 分区方案 |
|---|---|
| ≤ 256GB | 单系统分区（不拆数据盘） |
| 256GB ~ 512GB | 系统盘 `204,808 MB` + 1 个数据盘 |
| 512GB ~ 1TB | 系统盘 `307,208 MB` + 1 个数据盘 |
| > 1TB | 系统盘 `307,208 MB` + 2 个等分数据盘 |

## 六、GUI 与 CMD 双通道

- **GUI 通道（主入口）**：AutoHotkey 界面负责选盘展示、防重装双层确认与倒计时，并通过 `DP_GUI`、`DP_OS`、`DP_DISK_INDEX`、`DP_AUTO_REBOOT`、`DP_COMPUTERNAME`、`DP_USB_DRIVE`、`DP_LOG`、`DP_APPLY_LOG`、`DP_EXITCODE_FILE` 等环境变量把参数传给底层脚本。
- **CMD 兜底通道**：无 GUI 直接调用 `DeployPE.cmd` 时，会读取 `config.ini` 并进入 `:safety_gate` 倒计时确认门禁，同样执行与 GUI 一致的选盘与防重装安全规则。

## 七、仓库目录与版本沿革

本仓库**仅包含当前发布版源码、配置模板、测试与文档**，不包含编译后的 `.exe` / `.dll`、历史备份目录或 Windows 系统镜像。

| 文件 / 目录 | 说明 |
|---|---|
| `DeployPE_GUI_v4.19.ahk` | 当前发布版 GUI 主源码（AutoHotkey） |
| `DeployPE.cmd` | 命令行兜底、分区格式化、镜像释放与引导修复主脚本 |
| `DeployPE.ps1` | PowerShell 辅助脚本 |
| `unattend.template.xml` | 无人值守应答文件模板 |
| `config.ini` | 默认配置文件 |
| `FirPE_Startup_Launcher.cmd` | PE 启动入口脚本 |
| `dp_capture.cmd` / `dp_iso_probe.cmd` / `dp_perf_probe.ps1` | 诊断与硬盘性能探测辅助脚本 |
| `pe_probe.ahk` | PE 环境探测脚本 |
| `tests/` | `选盘回归.ahk`（15 条用例 + 6 项特征校验）与回归说明 |
| `DeployPE_镜像准备说明.md` | 镜像准备与目录结构说明 |

### 主要版本节点

- **v4.13a**：长期只读回退基线
- **v4.16**：UEFI 的 `MSR_MB` 从 300 调整为标准 `16`
- **v4.17**：GUI 新增 SSD / NVMe 底层探测与 `DiskBetter` 选盘排序
- **v4.18**：未知介质盘 tier 从 1 调整为 0、增加空集合护栏、去除全局 `dt`、新增 `tests/选盘回归.ahk`
- **v4.19**：CMD 兜底选盘逻辑与 GUI 完全对齐

## 编码与使用提示

- `.cmd` 文件请保持 **GBK 无 BOM + CRLF** 行尾，裸 LF 在 Windows CMD 中可能直接闪退。
- AutoHotkey 源码编译建议直接使用 `Ahk2Exe`。
- **磁盘操作有不可逆风险**：修改分区或选盘规则后请先跑 `tests/选盘回归.ahk`，并在虚拟机或备用盘上验证通过后再用于真实机器。

## 更多内容与交流

更多自托管、Windows 装机、远程唤醒与自动化折腾记录，见主站 **[https://withrain.com](https://withrain.com/)**，反馈与交流欢迎访问 [留言板](https://withrain.com/guestbook/)。

## 许可

本项目源码采用 MIT 许可证发布，见 `LICENSE`。
