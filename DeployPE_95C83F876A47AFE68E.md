# DeployPE 镜像准备说明（ISO → WIM）

> 适用：想用 DeployPE 一键装机器，但手上只有 `.iso` 镜像的情况。
> 结论先说：**Windows 官方 ISO 不能直接给 DeployPE 用，必须先把里面的 `install.wim` 提出来。**

---

## 一、为什么必须转换

DeployPE 只认 **WIM 格式**的安装镜像，具体规则：

| 项 | 规则 |
|---|---|
| 搜索文件名 | **必须以 `Win10` 或 `Win11` 开头**、后缀 `.wim`（如 `Win10专业版22H2.wim`） |
| 搜索位置 | U 盘或任意盘的**根目录**（C:\ ~ Z:\） |
| 或者 | 编辑 `config.ini` 的 `WIM_PATH=` 写完整路径（仍需是 WIM 文件） |

官方 ISO 是 **UDF 容器**，不是 WIM。实测三种工具都读不了它：

| 工具 | 结果 |
|---|---|
| `wimlib-imagex info xx.iso` | ❌ `rc=43` — Invalid magic characters（wimlib 只认 WIM/ESD） |
| `7zr.exe xx.iso` | ❌ Cannot open the file as archive |
| Windows 自带 `tar.exe`（bsdtar） | ❌ 只能列出 `.` 和 `README.TXT`（ISO9660 兼容层是空的，真实内容在 UDF 里） |

---

## 二、转换步骤（3 步，一次性操作）

### 步骤 1｜从 ISO 里取出 install.wim

**方法 A（最简单，Windows 8/10/11 自带）**
1. 在**正常 Windows** 里右键 ISO 文件 → **装载**（或直接双击）
2. 资源管理器会多出一个虚拟光驱，进入其中的 `sources\` 文件夹
3. 把 `install.wim`（约 **4–5 GB**）复制到硬盘或 U 盘

**方法 B（装过 7-Zip）**
右键 ISO → 7-Zip → 解压到当前文件夹 → 取 `sources\install.wim`

> ⚠️ 如果你在 `sources\` 里看到的是 **`install.esd`**（部分来源/企业版镜像）：**直接把它改名成 `install.wim` 即可**。wimlib 按文件内容识别、不看扩展名，ESD（LZMS 压缩）同样支持。若仍报错，用 `wimlib-imagex export install.esd 1 out.wim --compress=LZX` 转一次。

### 步骤 2｜确认索引号（**这一步最容易被忽略，也最要命**）

DeployPE 释放镜像时**固定使用索引 1**（命令为 `wimlib-imagex apply <wim> 1 <目标盘>`）。

| 镜像来源 | 索引 1 是什么 | 能否直接用 |
|---|---|---|
| **烘焙成品 WIM**（`自动化部署vX.XX.wim`） | 专业版（已精简为单索引） | ✅ 直接用 |
| **微软原版 install.wim** | **家庭版** ⚠️ | ❌ 会装成家庭版 |

**想用原版镜像装专业版，先导出 Pro 索引：**

```cmd
:: 1) 先看有哪些索引，记下 Pro 的编号（Win10/Win11 消费者版通常是 4）
wimlib-imagex info install.wim

:: 2) 只导出 Pro 为单索引 WIM
wimlib-imagex export install.wim 4 Win10专业版22H2.wim --compress=LZX
```

> 或者直接用配套的 **`FirPE烘焙工具.exe`**，它能把原版 `install.wim` 自动精简成单 Pro 索引，并顺带烤入整套自动化组件（推荐，一次到位）。

### 步骤 3｜放到 U 盘并改名

1. 文件名**必须以 `Win10` 或 `Win11` 开头**：
   - Win10 镜像 → `Win10专业版22H2.wim`
   - Win11 镜像 → `Win11专业版25H2.wim`
2. 放到 **U 盘根目录**（如 `F:\Win10专业版22H2.wim`）
3. ⚠️ **U 盘必须是 NTFS 或 exFAT**：`install.wim` 常 **超过 4 GB**，FAT32 单文件上限 4 GB，**放不进去**（会提示"文件过大"）
4. 不想改名也行：编辑 `config.ini`，把 `WIM_PATH=` 写成完整路径

---

## 三、两种镜像装出来有什么区别（务必知情）

| | 我们的**烘焙成品 WIM** | 微软**原版 install.wim** |
|---|---|---|
| 装完的系统 | 专业版 + **全自动**：驱动总裁自动装驱动 → AIDA64 烤机 → VC++/DirectX 静默安装 → 桌面壁纸/任务栏整理 → 收尾清理痕迹 | **纯系统**，没有任何自动化 |
| 仍然具备的 | 自动分区 + 无人值守 OOBE + 自动重启 | 同左 |
| 索引 | 单索引 = 专业版 | 多索引，DeployPE 固定取索引 1 = **家庭版** |
| 体积 | 7.4 GB / 9.3 GB | 4–5 GB |

**一句话**：想要"装完就自动跑完全部测试和收尾"，必须用烘焙成品；用原版镜像只能得到自动分区 + 跳过 OOBE。

---

## 四、放好后怎么自检

启动 DeployPE 后看它的日志，出现下面这几行就是找对了：

```
Searching WIM: Win10*.wim
Found WIM at F:\Win10专业版22H2.wim
TARGET_IMAGE_NAME=Win10专业版22H2.wim
```

如果看到 `ERROR: Cannot find WIM matching Win10*.wim`，逐项检查：
1. 文件名是不是以 `Win10` / `Win11` 开头（大小写不敏感）？
2. 是不是放在某个盘的**根目录**（不能放在子文件夹里）？
3. 后缀是不是 `.wim`？
4. ISO 里的 `install.wim` 是否还在 ISO 里没取出来？

---

## 五、常见问题

**Q：能不能让 DeployPE 直接吃 ISO，省掉这一步？**
A：技术上可行（需要随工具附带一个支持 UDF 的解压器，进 PE 后自动提取 `install.wim`），正在计划中。当前版本请按上面的步骤先转换。

**Q：转换后原来的 ISO 还要留着吗？**
A：不用，`install.wim` 就是完整系统镜像，ISO 只是它的外壳。

**Q：U 盘里能同时放 Win10 和 Win11 两个 WIM 吗？**
A：可以。DeployPE 会按你选的系统（Win10/Win11）去找对应前缀的文件。
