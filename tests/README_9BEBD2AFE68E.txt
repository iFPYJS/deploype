DeployPE 选盘逻辑回归用例 —— 使用说明

一、怎么跑
  AhkKit\AutoHotkeyU64.exe tests\选盘回归.ahk
  结果为 tests\选盘回归_结果.txt；末行 "结果: 失败 N 项"，N=0 即全通过。
  （脚本用 ExitApp 返回失败数，也可用批处理判断 errorlevel。）

二、覆盖什么
  1. 层判定：NVMe(17/0)=SSD、SATA SSD(11/0)=SSD、HDD(11/1)=HDD、探测失败=HDD 层
  2. SATA/NVMe 三分支：SATA 小→SATA；SATA 大→NVMe；容量相同→NVMe
  3. 同层取小：双 NVMe / 双 SATA SSD 都取容量小者
  4. 旧行为回归：纯 HDD 取大；未知与 HDD 同层取大
  5. 边界：单盘、同容量双 NVMe（稳定取首个）
  6. 防漂移：与 ..\DeployPE_GUI_v4.*.ahk（取最新修改的一份）比对 6 条特征串

三、为什么 DiskProbe 是假的
  用例把 DiskProbe 换成固定表（0=NVMe/1=SATA SSD/2=HDD/3=失败），
  所以任何机器都能跑，不依赖真实硬盘，也不会因为换机器结果漂移。
  真实探测（CreateFile+\DeviceIoControl）只在人工实机验证时看。

四、改了生产逻辑之后怎么办
  1. 先跑本用例；若规则没变应保持 15/15 PASS
  2. 若规则按需求变了：
     - 改本文件里 DiskTier / DiskBetter 的副本（必须与生产一致）
     - 改对应期望值
     - 更新 Sig() 里的特征串（SOURCE-SIG）
  3. 生产源码新增/改名函数时，同步更新 Sig() 与第三节说明

五、已知限制
  - 只验证“选择算法”，不验证“真实盘被识别成 SSD/HDD”
  - 不覆盖 RAID/虚拟盘探测失败后的实际表现（属实机验证项）
  - 不覆盖部署执行（分区/格式化）本身

六、历史
  2026-12-14 建立（v4.18）：15 条用例 + 6 条特征串校验。
