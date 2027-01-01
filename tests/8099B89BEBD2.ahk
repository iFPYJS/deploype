; ============================================================
; DeployPE 选盘逻辑回归用例
; 用法：AhkKit\AutoHotkeyU64.exe tests\选盘回归.ahk
;   结果写入 tests\选盘回归_结果.txt；退出码 = 失败数（0 = 全通过）
; 说明：DiskProbe 被替换成固定表，因此可在任意机器（无盘也行）复跑。
;       改生产选盘逻辑后先跑本用例；规则若变，同步更新期望值与 SOURCE-SIG。
; ============================================================
#NoEnv
#SingleInstance, force
SetWorkingDir, %A_ScriptDir%
Goto, TestMain

; ---------- 生产函数副本（必须与 DeployPE_GUI_v4.*.ahk 一致；SOURCE-SIG 会校验） ----------
DiskTier(idx)
{
pr := DiskProbe(idx)
bus := pr[1]
seek := pr[2]
nvme := (bus = 17) ? 1 : 0
if (nvme = 1)
return [2, 1]
if (seek = 0)
return [2, 0]
return [0, 0]
}
DiskBetter(a, b)
{
if (a.tier != b.tier)
return a.tier > b.tier
if (a.tier >= 2)
{
if (a.sizeMB != b.sizeMB)
return a.sizeMB < b.sizeMB
return (a.nvme = 1) && (b.nvme = 0)
}
return a.sizeMB > b.sizeMB
}

; ---------- 模拟探测表：0=NVMe 1=SATA SSD 2=HDD 3=探测失败 ----------
DiskProbe(idx)
{
if (idx = 0)
return [17, 0]
if (idx = 1)
return [11, 0]
if (idx = 2)
return [11, 1]
return ["", ""]
}

Fail := 0
OutFile := A_ScriptDir . "\选盘回归_结果.txt"
FileDelete, %OutFile%

Say(txt)
{
global OutFile
line := txt . "`r`n"
FileAppend, %line%, %OutFile%
}
Check(name, got, want)
{
global Fail
if (got = want)
Say("PASS  " . name)
else
{
Fail += 1
Say("FAIL  " . name . "   got=[" . got . "] want=[" . want . "]")
}
}
Rec(nm, tier, nvme, mb)
{
r := {}
r.nm := nm
r.tier := tier
r.nvme := nvme
r.sizeMB := mb
return r
}
Choose(recs)
{
best := recs[1]
Loop, % recs.MaxIndex()
if (DiskBetter(recs[A_Index], best))
best := recs[A_Index]
return best
}

TestMain:
Fail := 0
OutFile := A_ScriptDir . "\选盘回归_结果.txt"
FileDelete, %OutFile%
Say("DeployPE 选盘回归  " . A_Now)
Say("")
Say("== 层判定 ==")
t := DiskTier(0)
Check("NVMe(17/0) -> tier=2 nvme=1", t[1] . "/" . t[2], "2/1")
t := DiskTier(1)
Check("SATA SSD(11/0) -> tier=2 nvme=0", t[1] . "/" . t[2], "2/0")
t := DiskTier(2)
Check("HDD(11/1) -> tier=0 nvme=0", t[1] . "/" . t[2], "0/0")
t := DiskTier(3)
Check("探测失败 -> tier=0（并入 HDD 层）", t[1] . "/" . t[2], "0/0")

Say("")
Say("== SATA / NVMe 三分支 ==")
arr := [Rec("SATA512", 2, 0, 524288), Rec("NVMe1T", 2, 1, 1048576)]
r := Choose(arr)
Check("SATA 512 < NVMe 1T -> 选 SATA", r.nm, "SATA512")
arr := [Rec("SATA1T", 2, 0, 1048576), Rec("NVMe512", 2, 1, 524288)]
r := Choose(arr)
Check("SATA 1T > NVMe 512 -> 选 NVMe", r.nm, "NVMe512")
arr := [Rec("SATA512", 2, 0, 524288), Rec("NVMe512", 2, 1, 524288)]
r := Choose(arr)
Check("容量相等 -> 选 NVMe", r.nm, "NVMe512")

Say("")
Say("== 同层取小 / 旧行为回归 ==")
arr := [Rec("NVMe256", 2, 1, 262144), Rec("NVMe1T", 2, 1, 1048576)]
r := Choose(arr)
Check("双 NVMe -> 取小", r.nm, "NVMe256")
arr := [Rec("SATA256", 2, 0, 262144), Rec("SATA512", 2, 0, 524288)]
r := Choose(arr)
Check("双 SATA SSD -> 取小", r.nm, "SATA256")
arr := [Rec("SSD256", 2, 1, 262144), Rec("HDD4T", 0, 0, 4194304)]
r := Choose(arr)
Check("SSD 优先于 HDD", r.nm, "SSD256")
arr := [Rec("HDD2T", 0, 0, 2097152), Rec("HDD4T", 0, 0, 4194304)]
r := Choose(arr)
Check("纯 HDD -> 取大（旧行为不变）", r.nm, "HDD4T")
arr := [Rec("HDD4T", 0, 0, 4194304), Rec("未知2T", 0, 0, 2097152)]
r := Choose(arr)
Check("未知与 HDD 同层 -> 取大（本轮修复）", r.nm, "HDD4T")

Say("")
Say("== 边界 ==")
arr := [Rec("single", 2, 1, 524288)]
r := Choose(arr)
Check("单盘 -> 自身", r.nm, "single")
arr := [Rec("first", 2, 1, 524288), Rec("second", 2, 1, 524288)]
r := Choose(arr)
Check("同容量双 NVMe -> 稳定取首个", r.nm, "first")

Say("")
Say("== 与生产源码一致性（防漂移）==")
srcFile := NewestSource()
if (srcFile = "")
{
Fail += 1
Say("FAIL  未找到 ..\DeployPE_GUI_v4.*.ahk")
}
else
{
FileRead, src, %srcFile%
Say("      比对源: " . srcFile)
ok := 1
Loop, 6
{
need := Sig(A_Index)
if (need = "")
continue
if (!InStr(src, need) && !InStr(src, StrReplace(need, "`r`n", "`n")))
{
ok := 0
Fail += 1
Say("FAIL  生产源码缺少特征串#" . A_Index . " : " . StrReplace(need, "`r`n", " / "))
}
}
if (ok = 1)
Say("PASS  生产源码特征串齐全（6/6）")
}

Say("")
Say("结果: 失败 " . Fail . " 项")
ExitApp, %Fail%

Sig(n)
{
s1 := "if (nvme = 1)`r`nreturn [2, 1]"
s2 := "return [2, 0]"
s3 := "return (a.nvme = 1) && (b.nvme = 0)"
s4 := "return a.sizeMB < b.sizeMB"
s5 := "SafeDisks.Push(SafeDiskRecord(d))"
s6 := "if (SafeDisks.Length() = 0)`r`nreturn"
return s%n%
}

NewestSource()
{
base := A_ScriptDir . "\.."
best := "", bestT := ""
Loop, Files, %base%\DeployPE_GUI_v4.*.ahk, F
{
if (best = "" || A_LoopFileTimeModified > bestT)
{
best := A_LoopFileFullPath
bestT := A_LoopFileTimeModified
}
}
return best
}
