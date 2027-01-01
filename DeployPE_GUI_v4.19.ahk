#NoEnv
#SingleInstance, force
SetWorkingDir, %A_ScriptDir%
SendMode, Input
SetBatchLines, -1
SetTitleMatchMode, 2

; --- Self-contained: extract bundled helper files to a runtime dir ---
; All companion files are embedded at compile time via FileInstall and
; unpacked next to each other at runtime, so DeployPE.cmd can locate
; wimlib / config.ini through its own %~dp0 logic.
; ★ 必须用 global 声明：AHK v1 里只有用 global 声明的顶层变量才是 super-global，
;   否则函数内部（ShowConfirm / 三个弹窗）取到的是空字符串，
;   头图路径会退化成 "\ui_head500.png" → 图片加载失败。
global runtimeDir := A_Temp . "\DeployPE_Runtime"
FileRemoveDir, %runtimeDir%, 1
FileCreateDir, %runtimeDir%
FileInstall, dp_capture.cmd, %runtimeDir%\dp_capture.cmd, 1
FileInstall, DeployPE.cmd, %runtimeDir%\DeployPE.cmd, 1
FileInstall, unattend.template.xml, %runtimeDir%\unattend.template.xml, 1
FileInstall, config.ini, %runtimeDir%\config.ini, 1
FileInstall, wimlib-imagex.exe, %runtimeDir%\wimlib-imagex.exe, 1
FileInstall, libwim-15.dll, %runtimeDir%\libwim-15.dll, 1
FileInstall, D.png, %runtimeDir%\D.png, 1
FileInstall, dp_perf_probe.ps1, %runtimeDir%\dp_perf_probe.ps1, 1
FileInstall, ui_head.png, %runtimeDir%\ui_head.png, 1
FileInstall, ui_head500.png, %runtimeDir%\ui_head500.png, 1
FileInstall, ui_head600.png, %runtimeDir%\ui_head600.png, 1
FileInstall, ui_head_dlg.png, %runtimeDir%\ui_head_dlg.png, 1
global ScriptDir := runtimeDir
global LogFile := A_Temp . "\DeployPE.log"
global CapCmd := ScriptDir . "\dp_capture.cmd"
global DeployExe := ScriptDir . "\DeployPE.cmd"
global BootDisk := ""
global BootDisks := ""
global RamDisk := ""
global SafeDisks := []
global BarVal := 0
global BarMin := 0
global BarMax := 5
global PhaseCur := "start"
global ApplyProgressMax := 0
global StageLog := ""
global LastApplyPct := -1
global LogText := ""
global LastOffset := 0
global ApplyLog := ""
global LastOffsetApply := 0
global RebootSeconds := 10
global MainSeconds := 15
global PromptCdSeconds := 10
global PromptCdLeft := 0
global PromptCdHwnd := 0
global ConfIdx, ConfOs, ConfReboot, ConfSeconds, ConfSize, ConfModel, ConfWimName, ConfLetters, DP_VERSION
global DP_VERSION := "v4.19"
global TargetOS := "win10"
global MainHwnd := 0
global LogoPath := runtimeDir . "\D.png"
global usbRoot := ProbeUsbRoot()
if (usbRoot = "")
usbRoot := SubStr(A_ScriptDir, 1, 3)
global usbLog := usbRoot . "DeployPE.log"
global ConfIdx, ConfOs, ConfReboot, ConfSeconds, ConfSize, ConfModel, ConfWimName, ConfLetters, DP_VERSION, RebootChk, DiskLV, SelLabel, SwitchBtn
global ConfCount, ConfBigNum, ConfOsText, ConfSwitchBtn, ManualBtn, Status, Bar, BarPct, LogEdit, TargetDisk, TargetOs, OsLabel, ConfHwnd
global hLogEdit
global ConfHwnd := 0
global CmdPID := 0
global StageListReady := 0
global StageNames := ["start","locatewimlib","locatewim","firmware","enum","select","partition","apply","write_unattend","fixboot","bootdone","fwbootnext"]
global StageLabels := ["启动部署脚本","定位释放工具(wimlib)","查找系统镜像(WIM)","检测固件类型(UEFI/BIOS)","枚举硬盘(diskpart)","选定目标硬盘","分区 / 格式化","释放系统镜像(WIM)","写入无人值守(OOBE)","修复引导(bcdboot)","引导修复完成","设置固件启动项"]
global StageState := [0,0,0,0,0,0,0,0,0,0,0,0]
global hStageLV
global IsComplete := 0
global LastTailRev := 0
ProbeUsbRoot() {
Loop, 26
{
letter := Chr(64 + A_Index)
exact := letter . ":\FirPE\Startup\DeployPE.exe"
if (FileExist(exact))
return letter . ":\"
pat := letter . ":\FirPE\Startup\DeployPE*.exe"
found := false
Loop, Files, %pat%, F
{
found := true
break
}
if (found)
return letter . ":\"
}
return ""
}
GetWimName(os)
{
global usbRoot
prefix := (os = "win11") ? "Win11" : "Win10"
patterns := [prefix . "*自动化部署*.wim"]
if (usbRoot != "")
{
for _, pat in patterns
{
Loop, Files, %usbRoot%%pat%, F
return A_LoopFileName
}
}
Loop, 26
{
letter := Chr(64 + A_Index)
root := letter . ":\"
if (!FileExist(root))
continue
for _, pat in patterns
{
Loop, Files, %root%%pat%, F
return A_LoopFileName
}
}
return "未找到镜像"
}
DiskOfVolume(letter)
{
global CapCmd
if (letter = "" || !RegExMatch(letter, "^[A-Za-z]$"))
return ""
script := A_Temp . "\dp_gui_vol_" . letter . ".txt"
out := A_Temp . "\dp_gui_vol_" . letter . "_out.txt"
FileDelete, %script%
FileAppend, select volume %letter%`ndetail volume`n, %script%
RunWaitTimeout(Quote(CapCmd) . " " . Quote(script) . " " . Quote(out), 15)
txt := ""
FileRead, txt, %out%
Loop, Parse, txt, `n, `r
{
l := Trim(A_LoopField)
if (RegExMatch(l, "(?:磁盘|Disk)\s+(\d+)", m))
return m1
}
return ""
}
FindBootDisks()
{
global CapCmd, usbRoot
candidates := ""
sd := SubStr(A_ScriptDir, 1, 1)
if (RegExMatch(sd, "^[A-Za-z]$"))
candidates .= sd . "|"
ur := SubStr(usbRoot, 1, 1)
if (RegExMatch(ur, "^[A-Za-z]$") && !InStr("|" . candidates . "|", "|" . ur . "|"))
candidates .= ur . "|"
Loop, 26
{
letter := Chr(64 + A_Index)
if (FileExist(letter . ":\Win10*.wim") || FileExist(letter . ":\Win11*.wim"))
{
if (!InStr("|" . candidates . "|", "|" . letter . "|"))
candidates .= letter . "|"
}
}
excluded := ""
diagFile := A_Temp . "\DeployPE_bootdiag.txt"
FileDelete, %diagFile%
FileAppend, candidates=%candidates%`n, %diagFile%
Loop, Parse, candidates, |
{
letter := A_LoopField
if (letter = "")
continue
disk := DiskOfVolume(letter)
FileAppend, probe_%letter%=%disk%`n, %diagFile%
if (disk != "" && !InStr("|" . excluded . "|", "|" . disk . "|"))
excluded .= disk . "|"
}
excluded := RTrim(excluded, "|")
FileAppend, excluded=%excluded%`n, %diagFile%
return excluded
}
FindRamDisk()
{
global CapCmd
candidates := "X|"
sd := SubStr(A_WinDir, 1, 1)
if (RegExMatch(sd, "^[A-Za-z]$") && !InStr("|" . candidates . "|", "|" . sd . "|"))
candidates .= sd . "|"
ramDisk := ""
Loop, Parse, candidates, |
{
letter := A_LoopField
if (letter = "")
continue
disk := DiskOfVolume(letter)
if (disk != "")
{
ramDisk := disk
break
}
}
return ramDisk
}
winTitle := WinMainTitle()
Gui, Main:New, +AlwaysOnTop, %winTitle%
Gui, Main:+LastFound
MainHwnd := WinExist()
Gui, Main:Color, F5F7FB
Gui, Main:Add, Picture, x0 y0 w540 h92, %runtimeDir%\ui_head.png
if (FileExist(LogoPath))
Gui, Main:Add, Picture, x18 y14 w64 h64 +BackgroundTrans, %LogoPath%
Gui, Main:Font, s15 bold cF2F6FF, Microsoft YaHei
Gui, Main:Add, Text, vMainHead x92 y22 w426 h26 +BackgroundTrans, % WinHeadText()
Gui, Main:Font, s9 c8FA3C4, Microsoft YaHei
Gui, Main:Add, Text, x92 y52 w426 h18 +BackgroundTrans, by 风平雨静时
Gui, Main:Font, s10 bold c2D7FF9, Microsoft YaHei
Gui, Main:Add, Text, x14 y106 w24 h20, //
Gui, Main:Font, s11 bold c0F172A, Microsoft YaHei
Gui, Main:Add, Text, x34 y104 w470 h20, 部署目标硬盘
Gui, Main:Font, s9 c64748B, Microsoft YaHei
Gui, Main:Add, Text, x34 y126 w480 h18, 已自动排除 PE 启动盘 / WinPE 内存盘 / 32GB 以下硬盘
Gui, Main:Font, s9 c0F172A, Microsoft YaHei
Gui, Main:Add, ListView, vDiskLV hwndhLV gDiskLVClick x14 y146 w512 h156 +Report, 盘号|型号|容量|类型|状态
OnMessage(0x4E, "WM_NOTIFY")
Gui, Main:Font, s10 bold c0F172A, Microsoft YaHei
Gui, Main:Add, Text, vSelLabel x14 y312 w512, 已选目标：未选择
Gui, Main:Font, s9 c64748B, Microsoft YaHei
Gui, Main:Add, Text, vOsLabel x14 y332 w512 h18, % "已选系统：" . TargetOS . "（镜像：" . GetWimName(TargetOS) . "）"
Gui, Main:Font, s10 bold c2D7FF9, Microsoft YaHei
Gui, Main:Add, Text, x14 y378 w24 h20, //
Gui, Main:Font, s11 bold c0F172A, Microsoft YaHei
Gui, Main:Add, Text, x34 y376 w470 h20, 部署选项与注意事项
Gui, Main:Font, s10 c0F172A, Microsoft YaHei
Gui, Main:Add, CheckBox, vRebootChk x34 y404 w470 Checked, 系统自动重启
Gui, Main:Font, s9 bold cDC2626, Microsoft YaHei
Gui, Main:Add, Text, x34 y428 w478 h40 +Wrap, 请查看可部署硬盘是否正常，如果识别错误，请点击“取消自动部署”按钮，自行手动安装，以免造成数据损失！！！
Gui, Main:Font, s16 bold c1D4ED8, Microsoft YaHei
Gui, Main:Add, Text, vMainCountdown x14 y476 w512 h30 center, 15 秒后自动弹出确认窗口…
Gui, Main:Font, s10 c0F172A, Microsoft YaHei
Gui, Main:Add, Button, gCancelAuto x14 y512 w246 h38, 取消自动部署
Gui, Main:Add, Button, gSwitchOS vSwitchBtn x280 y512 w246 h38, 切换WIN11部署
Gui, Main:Show, w540 h564, %winTitle%
searchDotN := 0
Gui, Main:Default
Gui, Main:Font, s16 bold c16A34A, Microsoft YaHei
GuiControl, Font, MainCountdown
GuiControl, , MainCountdown, 正在全局搜索可部署硬盘.
SetTimer, SearchDots, 500
Sleep, 3000
deployFlagState := GetDeployFlagState()
if (deployFlagState = "today")
{
AppendStageLog("检测到目标盘 DeployDone.flag 且为当天安装（系统刚装完），为避免重装死循环暂停自动部署")
Gui, Main:Hide
res := MsgBoxYesNo("系统部署已完成", "检测到这台电脑今天刚完成过系统部署。`n`n请拔出 U 盘后重启，即可正常进入新系统。`n`n若您确实要重新安装系统，请点「是」。`n`n点「否」电脑将自动重启（记得拔出 U 盘）", PromptCdSeconds)
if (res = 0)
{
AppendStageLog("用户选择「退出并重启电脑」（检测到当天安装标记，弹窗1直接选否）")
Gosub, RebootToHdd
ExitApp
}
AppendStageLog("用户在弹窗1选择仍要重装，进入二次确认")
res := MsgBoxYesNo("是否仍要重装?", "检测到今天已安装过系统。`n`n点「是」= 仍要重装系统`n点「否」= 退出本工具并自动重启（请先拔出 U 盘再点否）")
if (res = 0)
{
AppendStageLog("用户选择「退出并重启电脑」（弹窗2选否）")
Gosub, RebootToHdd
ExitApp
}
AppendStageLog("用户选择仍要重装，恢复主窗继续自动部署")
Gui, Main:Show
}
else if (deployFlagState = "old")
{
AppendStageLog("检测到 DeployDone.flag 但非当天安装（用户隔天重装），不弹窗直接自动部署")
}
enumRetry := 0
EnumAgain:
Gosub, DoEnumerate
if (BootDisks = "")
{
enumRetry++
if (enumRetry <= 3)
{
Sleep, 2000
goto EnumAgain
}
SetTimer, SearchDots, Off
Gui, Main:Destroy
MsgBoxWarn("安全警告", "未能识别 PE 启动盘所在的物理磁盘，为避免误格式化 U 盘，已暂停自动部署。`n`n已退出自动部署，请确认目标硬盘后自行手动安装。")
ExitApp
}
else if (SafeDisks.Length() > 0)
{
SetTimer, SearchDots, Off
MainSeconds := 15
Gui, Main:Default
Gui, Main:Font, s16 bold c1D4ED8, Microsoft YaHei
GuiControl, Font, MainCountdown
GuiControl, , MainCountdown, %MainSeconds% 秒后自动弹出确认窗口…
SetTimer, MainTick, 1000
}
else
{
enumRetry++
if (enumRetry <= 3)
{
Sleep, 2000
goto EnumAgain
}
SetTimer, SearchDots, Off
Gui, Main:Destroy
MsgBoxWarn("提示", "未找到可安全部署的硬盘（已排除 PE 启动盘 / WinPE 内存盘 / <32GB），请检查磁盘连接后重试。")
ExitApp
}
return
SearchDots:
searchDotN := Mod(searchDotN, 3) + 1
GuiControl, Main:, MainCountdown, % "正在全局搜索可部署硬盘" . SubStr("...", 1, searchDotN)
return
MainTick:
MainSeconds--
if (MainSeconds <= 0)
{
SetTimer, MainTick, Off
GuiControl, Main:, MainCountdown, 即将自动弹出确认窗口…
if (SafeDisks.Length() = 0)
return
best := SafeDisks[1]
for k, d in SafeDisks
{
if (DiskBetter(d, best))
best := d
}
ShowConfirm(best.idx, best.sizeStr, best.name, TargetOS, "1")
return
}
GuiControl, Main:, MainCountdown, %MainSeconds% 秒后自动弹出确认窗口…
return
DoEnumerate:
Gui, Main:Default
allDisks := EnumAllDisks()
Gui, Listview, DiskLV
LV_Delete()
SafeDisks := []
RowStatus := []
for k, d in allDisks
{
LV_Add("", d.idx, d.model, d.sizeStr, d.type, d.status)
RowStatus.Push(d.status)
if (d.safe)
{
SafeDisks.Push(SafeDiskRecord(d))
}
}
LV_ModifyCol(1, 40)
LV_ModifyCol(2, 176)
LV_ModifyCol(3, 80)
LV_ModifyCol(4, 60)
LV_ModifyCol(5, 152)
if (BootDisks = "")
{
GuiControl,, SelLabel, 已选目标：未能识别 PE 启动盘，请点击“取消自动部署”退出后手动安装
}
else if (SafeDisks.Length() = 0)
{
GuiControl,, SelLabel, 已选目标：未找到可安全部署的硬盘
}
else
{
best := SafeDisks[1]
for k, d in SafeDisks
if (DiskBetter(d, best)) best := d
bootInfo := "  |  已识别 PE 启动盘：磁盘 " . BootDisks
GuiControl,, SelLabel, % "已选目标：硬盘 " . best.idx . " （" . best.sizeStr . "）" . bootInfo
GuiControl,, OsLabel, % "已选系统：" . TargetOS . "（镜像：" . GetWimName(TargetOS) . "）"
}
return
GetDeployFlagState()
{
Loop, 24
{
L := SubStr("CDEFGHIJKLMNOPQRSTUVWXYZ", A_Index, 1)
if (!FileExist(L . ":\"))
continue
flagFile := L . ":\DeployDone.flag"
if (FileExist(flagFile))
{
FileRead, flagTxt, %flagFile%
flagTxt := Trim(flagTxt, " `t`r`n")
Y := SubStr(flagTxt, 1, 4)
M := SubStr(flagTxt, 6, 2)
D := SubStr(flagTxt, 9, 2)
if (RegExMatch(flagTxt, "^\d{4}-\d{2}-\d{2}$"))
{
if (M > 12 or D > 31)
return "today"
todayStr := A_YYYY "-" A_MM "-" A_DD
if (flagTxt = todayStr)
return "today"
FileGetTime, flagMTime, %flagFile%, M
if (flagMTime != "")
{
EnvSub, flagMTime, %A_Now%, Seconds
if (flagMTime > -43200)
return "today"
}
return "old"
}
return "today"
}
}
return "none"
}
RebootToHdd:
espBcd := ""
Loop, 24
{
L := SubStr("CDEFGHIJKLMNOPQRSTUVWXYZ", A_Index, 1)
if (FileExist(L . ":\EFI\Microsoft\Boot\BCD"))
{
espBcd := L . ":\EFI\Microsoft\Boot\BCD"
break
}
}
hddGuid := ""
if (espBcd != "")
{
bcdOut := A_Temp . "\dp_bcd_guid.txt"
FileDelete, %bcdOut%
RunWaitTimeout(Quote(A_ComSpec) . " /c bcdedit /store " . Quote(espBcd) . " /enum {bootmgr} > " . Quote(bcdOut) . " 2>nul", 15)
bcdTxt := ""
FileRead, bcdTxt, %bcdOut%
if (RegExMatch(bcdTxt, "i)identifier\s+(\{[0-9a-f-]+\})", m))
hddGuid := m1
}
if (hddGuid != "")
RunWaitTimeout(Quote(A_ComSpec) . " /c bcdedit /set {fwbootmgr} bootsequence " . hddGuid . " >nul 2>&1", 15)
else
RunWaitTimeout(Quote(A_ComSpec) . " /c bcdedit /set {fwbootmgr} bootsequence {bootmgr} >nul 2>&1", 15)
if (FileExist(A_WinDir . "\System32\wpeutil.exe"))
RunWait, %A_WinDir%\System32\wpeutil.exe reboot,, Hide
else
RunWait, shutdown.exe /r /t 0,, Hide
return
; v4.17 选盘优先级：只读探测介质/总线，供比较器使用（不写盘、不依赖 WMI/PS）
DiskProbe(idx)
{
h := DllCall("CreateFileW", "WStr", "\\.\PhysicalDrive" . idx, "UInt", 0
, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
if (h = -1 || h = 0 || h = "")
return ["", ""]
bus := "", seek := ""
VarSetCapacity(q, 12, 0)
NumPut(0, q, 0, "UInt")
VarSetCapacity(dd, 4096, 0)
ok := DllCall("DeviceIoControl", "Ptr", h, "UInt", 0x2D1400
, "Ptr", &q, "UInt", 12, "Ptr", &dd, "UInt", 4096, "UInt*", ret, "Ptr", 0, "Int")
if (ok && ret >= 36)
bus := NumGet(dd, 28, "UInt")
NumPut(7, q, 0, "UInt")
VarSetCapacity(sp, 12, 0)
ok2 := DllCall("DeviceIoControl", "Ptr", h, "UInt", 0x2D1400
, "Ptr", &q, "UInt", 12, "Ptr", &sp, "UInt", 12, "UInt*", ret2, "Ptr", 0, "Int")
if (ok2 && ret2 >= 12)
seek := NumGet(sp, 8, "UChar")
DllCall("CloseHandle", "Ptr", h)
return [bus, seek]
}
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
; 探测失败(seek 未知)与机械盘同层：不让"不确定"的盘抢优先级，回退到容量比较（等同旧行为）
return [0, 0]
}
SafeDiskRecord(d)
{
dt := DiskTier(d.idx)
return {idx: d.idx, sizeMB: d.sizeMB, sizeStr: d.sizeStr, name: d.model, tier: dt[1], nvme: dt[2]}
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
EnumAllDisks()
{
global BootDisk, BootDisks, RamDisk
BootDisks := FindBootDisks()
BootDisk := ""
if (BootDisks != "")
{
Loop, Parse, BootDisks, |
{
BootDisk := A_LoopField
break
}
}
RamDisk := FindRamDisk()
diagFile := A_Temp . "\DeployPE_bootdiag.txt"
FileAppend, ramDisk=%RamDisk%`n, %diagFile%
listScript := A_Temp . "\dp_gui_list.txt"
listOut := A_Temp . "\dp_gui_list_out.txt"
FileDelete, %listScript%
FileAppend, list disk`n, %listScript%
RunWaitTimeout(Quote(CapCmd) . " " . Quote(listScript) . " " . Quote(listOut), 20)
raw := ""
FileRead, raw, %listOut%
disks := []
Loop, Parse, raw, `n, `r
{
line := A_LoopField
t := StrSplit(Trim(line), A_Space)
if (t.MaxIndex() < 2)
continue
if ((t[1] = "磁盘" || t[1] = "Disk") && RegExMatch(t[2], "^\d+$"))
{
idx := t[2]
sizeMB := ParseSize(line)
detScript := A_Temp . "\dp_gui_det_" . idx . ".txt"
detOut := A_Temp . "\dp_gui_det_" . idx . "_out.txt"
FileDelete, %detScript%
FileAppend, select disk %idx%`n detail disk`n, %detScript%
RunWaitTimeout(Quote(CapCmd) . " " . Quote(detScript) . " " . Quote(detOut), 20)
dtxt := ""
FileRead, dtxt, %detOut%
model := "", dtype := "", locPath := ""
model := RegDiskModelByIndex(idx)
Loop, Parse, dtxt, `n, `r
{
l := Trim(A_LoopField)
if (model = "")
{
if (RegExMatch(l, "磁盘\s*\d+\s*的磁盘名[:：]\s*(.+)", m) || RegExMatch(l, "Disk\s*\d+\s*name[:：]\s*(.+)", m))
model := m1
else if (RegExMatch(l, "型号[:：]\s*(.+)", m) || RegExMatch(l, "Model[:：]\s*(.+)", m))
model := m1
else if (RegExMatch(l, "Friendly\s*Name[:：]\s*(.+)", m))
model := m1
}
if (RegExMatch(l, "类型[:：]\s*(.+)", m) || RegExMatch(l, "Type[:：]\s*(.+)", m))
dtype := m1
if (locPath = "")
{
if (RegExMatch(l, "位置路径[:：]\s*(.+)", m) || RegExMatch(l, "Location\s*Path[:：]\s*(.+)", m))
locPath := m1
}
}
if (model = "")
{
lineArr := []
Loop, Parse, dtxt, `n, `r
lineArr.Push(Trim(A_LoopField))
idPos := 0
for pos, txtLine in lineArr
{
if (RegExMatch(txtLine, "i)(磁盘\s*ID|Disk\s*ID)\s*[:：]"))
{
idPos := pos
break
}
}
if (idPos > 1)
{
scanPos := idPos - 1
while (scanPos >= 1)
{
cand := lineArr[scanPos]
if (cand != ""
&& !InStr(cand, ":") && !InStr(cand, "：")
&& !RegExMatch(cand, "i)^磁盘\s*\d+\s*现在是所选磁盘")
&& !RegExMatch(cand, "i)^Disk\s*\d+\s*is\s*now")
&& !RegExMatch(cand, "i)^Microsoft\s+DiskPart")
&& !RegExMatch(cand, "i)^DiskPart"))
{
model := cand
break
}
scanPos -= 1
}
}
}
if (model = "")
{
Loop, Parse, dtxt, `n, `r
{
l := Trim(A_LoopField)
if (RegExMatch(l, "磁盘\s*ID[:：]\s*(.+)", m) || RegExMatch(l, "Disk\s*ID[:：]\s*(.+)", m))
{
model := m1
break
}
}
}
if (model = "" || RegExMatch(model, "i)^\{?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\}?$"))
model := WmicDiskModel(idx)
isBoot := InStr("|" . BootDisks . "|", "|" . idx . "|")
if (model = "" || RegExMatch(model, "i)^\{?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\}?$"))
model := RegDiskMatch(isBoot)
dtype := GuessDiskType(model)
if (model = "")
model := "磁盘 " . idx
if (isBoot)
status := "已排除(PE启动盘)"
else if (idx = RamDisk)
status := "已排除(WinPE内存盘)"
else if (sizeMB < 32768)
status := "已排除(<32GB)"
else if (BootDisks = "")
status := "待手动确认（未识别PE启动盘）"
else
status := "安全可部署"
disks.Push({idx: idx, model: model, sizeMB: sizeMB, sizeStr: FormatSize(sizeMB), type: dtype, status: status, safe: (status = "安全可部署")})
}
}
return disks
}
DiskLVClick:
Gui, Main:Default
Gui, Listview, DiskLV
row := LV_GetNext(0, "Focused")
if (row = 0)
row := LV_GetNext(0, "Selected")
if (row = 0)
return
LV_GetText(idx, row, 1)
LV_GetText(status, row, 5)
LV_GetText(model, row, 2)
LV_GetText(sizeStr, row, 3)
if (InStr(status, "安全"))
{
GuiControl,, SelLabel, 已选目标：硬盘 %idx% （%sizeStr%） %model%
}
else
{
GuiControl,, SelLabel, 已选目标：该盘已排除（%status%），不可选
}
return
StartDeploy:
Gui, Main:Submit, NoHide
if (SafeDisks.Length() = 0)
{
MsgBox, 48, 提示, 没有可安全部署的硬盘，请检查磁盘连接后点“退出”重进。
return
}
best := ""
for k, d in SafeDisks
{
if (best = "" || DiskBetter(d, best))
best := d
}
chosenIdx := (best = "") ? -1 : best.idx
if (chosenIdx < 0)
{
MsgBox, 48, 提示, 没有可安全部署的硬盘，请检查磁盘连接后点“退出”重进。
return
}
sizeStr := "未知"
name := "未知"
for k, d in SafeDisks
{
if (d.idx = chosenIdx)
{
sizeStr := d.sizeStr
name := d.name
break
}
}
osPick := TargetOS
reboot := RebootChk ? "1" : "0"
ShowConfirm(chosenIdx, sizeStr, name, osPick, reboot)
return
ShowConfirm(idx, sizeStr, name, osPick, reboot)
{
global ConfIdx := idx
global ConfSize := sizeStr
global ConfModel := name
global ConfOs := osPick
osShow := (ConfOs = "win11") ? "Win11" : "Win10"
global ConfReboot := reboot
global ConfSeconds := 10
Gui, Main:Hide
winTitle := WinConfTitle()
Gui, Conf:New, +AlwaysOnTop, %winTitle%
Gui, Conf:+LastFound
ConfHwnd := WinExist()
Gui, Conf:Default
Gui, Conf:Color, F5F7FB
Gui, Conf:Add, Picture, x0 y0 w500 h72, %runtimeDir%\ui_head500.png
Gui, Conf:Font, s14 bold cF2F6FF, Microsoft YaHei
Gui, Conf:Add, Text, x20 y18 w460 h24 +BackgroundTrans, 确认部署
Gui, Conf:Font, s9 c8FA3C4, Microsoft YaHei
Gui, Conf:Add, Text, x20 y46 w460 h16 +BackgroundTrans, 请核对以下信息，确认无误后自动开始
Gui, Conf:Font, s9 c64748B, Microsoft YaHei
Gui, Conf:Add, Text, x24 y86 w452 h18, 即将对以下硬盘执行“清空并部署系统”：
Gui, Conf:Font, s10 bold c0F172A, Microsoft YaHei
Gui, Conf:Add, Text, x24 y110 w452 h18, 硬盘盘号：%idx%
Gui, Conf:Add, Text, x24 y134 w452 h18, 型号：%name%
Gui, Conf:Add, Text, vConfOsText x24 y158 w452 h18, 容量：%sizeStr%    系统：%osShow%
Gui, Conf:Font, s9 cDC2626, Microsoft YaHei
Gui, Conf:Add, Text, x26 y190 w446 h34 +Wrap, 警告：该硬盘（含已有系统/分区）将被完全清空并重新分区，数据不可恢复！
Gui, Conf:Font, s18 bold cDC2626, Microsoft YaHei
Gui, Conf:Add, Text, vConfBigNum x24 y234 w452 h28 Left cDC2626, 10秒后自动开始部署
Gui, Conf:Font, s9 c64748B, Microsoft YaHei
Gui, Conf:Add, Text, x24 y268 w452 h18, 如需自行操作，点击下方「手动部署」取消自动开始
Gui, Conf:Font, s10 bold c0F172A, Microsoft YaHei
Gui, Conf:Add, Button, vManualBtn gManualInstall x40 y294 w420 h36, 手动部署（取消自动，由我自行操作）
confSwitchLabel := (ConfOs = "win11") ? "切换回WIN10部署" : "切换WIN11部署"
Gui, Conf:Add, Button, gConfSwitchOS vConfSwitchBtn x40 y340 w420 h36, %confSwitchLabel%
Gui, Show, w500 h392, %winTitle%
SetTimer, ConfTick, 1000
return
}
ConfTick:
ConfSeconds--
if (ConfSeconds <= 0)
{
SetTimer, ConfTick, Off
Gosub, ConfYes
return
}
GuiControl, Conf:, ConfBigNum, %ConfSeconds%秒后自动开始部署
return
ConfYes:
SetTimer, ConfTick, Off
Gui, Conf:Destroy
Gosub, DoDeploy
return
DoDeploy:
if (CmdPID != 0)
{
MsgBox, 48, 提示, 部署已在运行中（cmd 进程已启动），请勿重复触发。
Gui, Main:Show
return
}
Gui, Main:Hide
if (!FileExist(DeployExe))
{
MsgBox, 16, 错误, 找不到 %DeployExe%
Gui, Main:Show
return
}
EnvSet, DP_GUI, 1
EnvSet, DP_DISK_INDEX, %ConfIdx%
EnvSet, DP_OS, %ConfOs%
EnvSet, SYSTEM_SIZE,
FileAppend, [%A_Now%] [GUI] HANDOFF: ConfOs=%ConfOs% ConfIdx=%ConfIdx% Reboot=%ConfReboot%`n, %LogFile%
EnvSet, DP_AUTO_REBOOT, %ConfReboot%
EnvSet, DP_LOG, %LogFile%
ApplyLog := LogFile . ".apply"
EnvSet, DP_APPLY_LOG, %ApplyLog%
LastOffsetApply := 0
EnvSet, DP_USB_DRIVE, %usbRoot%
EnvSet, DP_VERSION, %DP_VERSION%
EnvSet, DP_EXITCODE_FILE, %A_Temp%\DeployPE.exitcode
randALNUM := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
randName := "PC-DIY"
Loop, 6
{
Random, r, 1, 36
randName := randName . SubStr(randALNUM, r, 1)
}
EnvSet, DP_COMPUTERNAME, %randName%
winTitle := WinProgTitle()
Gui, Prog:New, +AlwaysOnTop, %winTitle%
Gui, Prog:Color, F5F7FB
Gui, Prog:Add, Picture, x0 y0 w600 h64, %runtimeDir%\ui_head600.png
Gui, Prog:Font, s14 bold cF2F6FF, Microsoft YaHei
Gui, Prog:Add, Text, x20 y14 w560 h24 +BackgroundTrans, 部署进行中
Gui, Prog:Font, s9 c8FA3C4, Microsoft YaHei
Gui, Prog:Add, Text, x20 y40 w560 h16 +BackgroundTrans, 请勿关闭窗口或拔出 U 盘
Gui, Prog:Font, s10 bold c0F172A, Microsoft YaHei
Gui, Prog:Add, Text, vStatus x14 y74 w572 h20, 正在启动部署脚本...
Gui, Prog:Add, Progress, vBar x14 y100 w512 h12 +hwndhBarVis, 0
if (FileExist(A_WinDir . "\System32\uxtheme.dll"))
{
DllCall("uxtheme\SetWindowTheme", "Ptr", hBarVis, "WStr", "", "WStr", "")
SendMessage, 0x409, 0, 0x00F97F2D, , ahk_id %hBarVis%
}
Gui, Prog:Font, s9 c64748B, Microsoft YaHei
Gui, Prog:Add, Text, vBarPct x534 y98 w52 h16 Right, 0`%
Gui, Prog:Add, Text, vTargetDisk x14 y124 w572 h18, 部署目标磁盘：未选择
Gui, Prog:Add, Text, vTargetOs x14 y144 w572 h18, 部署目标系统：未选择
Gui, Prog:Font, s9 c0F172A, Microsoft YaHei
Gui, Prog:Add, ListView, vStageList hwndhStageLV x14 y170 w214 h250 -Hdr, 阶段
Gui, Prog:Add, Edit, vLogEdit hwndhLogEdit x238 y170 w348 h250 ReadOnly,
StageState := [0,0,0,0,0,0,0,0,0,0,0,0]
Gui, Prog:Default
Gui, ListView, StageList
Loop, 12
LV_Add("", "· " . StageLabels[A_Index])
StageListReady := 1
Gui, Prog:Font, s10 c0F172A, Microsoft YaHei
Gui, Prog:Add, Button, gProgBtnHandler vProgBtn x180 y434 w240 h36, 停止部署
Gui, Show, w600 h486, %winTitle%
if (ConfModel = "")
ConfModel := "未知型号"
if (ConfSize = "")
ConfSize := "未知容量"
ConfWimName := "搜索中..."
ConfLetters := ""
targetDiskText := "部署目标磁盘：磁盘 " . ConfIdx . "（" . ConfModel . " " . ConfSize . "）"
targetOsText := "部署目标系统：搜索中..."
GuiControl, Prog:, TargetDisk, %targetDiskText%
GuiControl, Prog:, TargetOs, %targetOsText%
ApplyProgressMax := 0
LastApplyPct := -1
BarMin := 0
BarMax := 5
BarVal := 0
UpdateBarPct()
StageLog := ""
GuiControl, Prog:, LogEdit, %StageLog%
SetPhase("start", "部署脚本已启动，正在初始化...")
LastApplyPct := -1
LogText := ""
LastOffset := 0
LastOffsetApply := 0
LastLogTime := A_TickCount
CmdPID := 0
FileEncoding, CP936
FileCreateDir, %A_Temp%
LogFile := A_Temp . "\DeployPE.log"
f := FileOpen(LogFile, "a", "CP936")
if (f)
{
f.Write("`r`n========================================`r`n")
f.Write("[GUI] DeployPE_GUI start at " . A_Now . "; A_Temp=" . A_Temp . "`r`n")
f.Close()
}
else
{
MsgBox, 16, 致命错误, 日志文件完全无法写入！`n路径：" . LogFile . "`n请截图发我看。
Gosub, MarkComplete
return
}
EnvSet, DP_LOG, %LogFile%
ApplyLog := LogFile . ".apply"
EnvSet, DP_APPLY_LOG, %ApplyLog%
LastOffset := 0
LastOffsetApply := 0
FileGetSize, _sz, %LogFile%
LastOffset := _sz
if (FileExist(ApplyLog)) {
FileGetSize, _sz2, %ApplyLog%
LastOffsetApply := _sz2
}
LastLogTime := A_TickCount
SetTimer, TailLog, 1000
SetTimer, TailApply, 1000
SetTimer, BarTick, 200
SetTimer, Watchdog, 2000
FileDelete, %A_Temp%\DeployPE.exitcode
if (usbRoot != "")
FileDelete, %usbRoot%DeployPE.exitcode
cmdline := Quote(A_ComSpec) . " /c " . Quote(DeployExe)
Run, %cmdline%,, Hide, CmdPID
if (CmdPID = 0)
{
SetTimer, TailLog, Off
SetTimer, TailApply, Off
SetTimer, BarTick, Off
SetTimer, Watchdog, Off
FileAppend, [%A_Now%] [GUI] ERROR: Run returned CmdPID=0 (cmd failed to launch)`n, %LogFile%
GuiControl,, Status, 错误：部署脚本未能启动（CmdPID=0）。日志：%LogFile%
Gosub, MarkComplete
if (LogFile != usbLog)
FileCopy, %LogFile%, %usbLog%, 1
return
}
IsComplete := 0
GuiControl, Prog:, ProgBtn, 停止部署
Sleep, 500
SetTimer, CheckDone, 500
return
Watchdog:
if (CmdPID = 0)
return
Process, Exist, %CmdPID%
if (ErrorLevel = 0)
return
if (A_TickCount - LastLogTime > 20000)
{
if (PhaseCur != "apply")
AppendStageLog("▲ 脚本超过20秒无新输出，可能卡住（日志在本地TEMP，部署结束才落盘U盘）")
LastLogTime := A_TickCount
}
return
RebootConf:
global RebootSeconds
AppendStageLog("进入重启倒计时窗口，自动重启=" . ConfReboot)
if (ConfReboot != "1" && ConfReboot != 1)
{
AppendStageLog("RebootConf: auto-reboot disabled, skip countdown")
GuiControl, Prog:, Status, 【12/12】部署完成（成功）。系统自动重启已禁用，请手动重启。
return
}
winTitle := WinRebootTitle()
Gui, Reboot:New, +AlwaysOnTop, %winTitle%
Gui, Reboot:Color, F5F7FB
Gui, Reboot:Add, Picture, x0 y0 w540 h92, %runtimeDir%\ui_head.png
if (FileExist(LogoPath))
Gui, Reboot:Add, Picture, x18 y14 w64 h64 +BackgroundTrans, %LogoPath%
Gui, Reboot:Font, s15 bold cF2F6FF, Microsoft YaHei
Gui, Reboot:Add, Text, x92 y22 w426 h26 +BackgroundTrans, 系统部署完成
Gui, Reboot:Font, s9 c8FA3C4, Microsoft YaHei
Gui, Reboot:Add, Text, x92 y52 w426 h18 +BackgroundTrans, 部署已成功，准备进入新系统
Gui, Reboot:Font, s10 c0F172A, Microsoft YaHei
Gui, Reboot:Add, Text, x20 y106 w500 h20, 电脑将在倒计时结束后自动重启并进入新系统。
Gui, Reboot:Font, s11 bold c1D4ED8, Microsoft YaHei
Gui, Reboot:Add, Text, x20 y132 w500 h24, 建议先拔除 U 盘，再点击「立即重启」
Gui, Reboot:Font, s18 bold cDC2626, Microsoft YaHei
Gui, Reboot:Add, Text, vRebootMsg x20 y168 w500 h32 center, 10 秒后自动重启...
Gui, Reboot:Font, s10 c0F172A, Microsoft YaHei
Gui, Reboot:Add, Button, gRebootNow x40 y212 w220 h44, 立即重启
Gui, Reboot:Add, Button, gRebootCancel x280 y212 w220 h44, 暂不重启
Gui, Reboot:Font, s9 c64748B, Microsoft YaHei
Gui, Reboot:Add, Text, x20 y270 w500 h18 center, 点击「暂不重启」可停留在当前环境，手动操作后再重启。
Gui, Reboot:Show, w540 h304, %winTitle%
RebootSeconds := 10
SetTimer, RebootTick, 1000
return
RebootTick:
RebootSeconds--
if (RebootSeconds <= 0)
{
SetTimer, RebootTick, Off
Gosub, RebootNow
return
}
GuiControl, Reboot:, RebootMsg, %RebootSeconds% 秒后自动重启...
return
RebootNow:
SetTimer, RebootTick, Off
if (FileExist(A_WinDir . "\System32\wpeutil.exe"))
Run, %A_WinDir%\System32\wpeutil.exe reboot,, Hide
else
Run, shutdown.exe /r /t 0,, Hide
return
RebootCancel:
SetTimer, RebootTick, Off
Gui, Reboot:Destroy
GuiControl, Prog:, Status, 【12/12】部署完成（成功）。已取消自动重启，请手动重启。
Gosub, MarkComplete
res := AskRelaunch("部署已完成", "部署已成功，系统未自动重启。`n是否重新打开部署工具？`n[是] 完全退出当前工具后重新打开（推荐，确保所有残留清空）`n[否] 彻底关闭当前工具")
if (res)
{
Run, %A_ScriptFullPath%
Sleep, 200
}
ExitApp
return
RebootGuiClose:
Gosub, KillAllAndExit
return
KillAllAndExit:
if (LogFile != "" && usbLog != "" && LogFile != usbLog && FileExist(LogFile))
FileCopy, %LogFile%, %usbLog%, 1
SetTimer, TailLog, Off
SetTimer, TailApply, Off
SetTimer, BarTick, Off
SetTimer, Watchdog, Off
SetTimer, CheckDone, Off
SetTimer, ConfTick, Off
SetTimer, MainTick, Off
SetTimer, RebootTick, Off
if (CmdPID != 0)
{
RunWait, %comspec% /c taskkill /F /T /PID %CmdPID%,, Hide
Sleep, 300
Process, Exist, %CmdPID%
if (ErrorLevel != 0)
{
hProc := DllCall("OpenProcess", "UInt", 1, "Int", 0, "UInt", CmdPID, "Ptr")
if (hProc)
{
DllCall("TerminateProcess", "Ptr", hProc, "UInt", 0)
DllCall("CloseHandle", "Ptr", hProc)
}
}
CmdPID := 0
}
FileDelete, %A_Temp%\DeployPE.lock
Menu, Tray, NoIcon
ExitApp
return
MainGuiClose:
Gosub, KillAllAndExit
return
CheckDone:
if (CmdPID = 0)
return
Process, Exist, %CmdPID%
if (ErrorLevel != 0)
return
SetTimer, CheckDone, Off
SetTimer, TailLog, Off
SetTimer, TailApply, Off
SetTimer, BarTick, Off
SetTimer, Watchdog, Off
CmdPID := 0
FileDelete, %A_Temp%\DeployPE.lock
Gosub, TailLog
rc := 1
EnvGet, dpExitFile, DP_EXITCODE_FILE
if (dpExitFile = "")
dpExitFile := A_Temp . "\DeployPE.exitcode"
candidates := [dpExitFile, A_Temp . "\DeployPE.exitcode"]
if (usbRoot != "")
candidates.Push(usbRoot . "DeployPE.exitcode")
foundFile := ""
Loop, % candidates.MaxIndex()
{
cand := candidates[A_Index]
AppendStageLog("读取退出码文件：" . cand)
if (FileExist(cand))
{
foundFile := cand
break
}
}
if (foundFile != "")
{
FileEncoding, CP936
FileRead, rcStr, %foundFile%
rcStr := Trim(rcStr, " `t`r`n")
AppendStageLog("退出码文件内容=[" . rcStr . "]")
if (rcStr = "0")
rc := 0
}
else
{
AppendStageLog("退出码文件未找到，检查日志中的成功标志...")
FileEncoding, CP936
FileRead, _logTail, %LogFile%
if (InStr(_logTail, "Boot fixed and verified.") || StageState[11] >= 1)
{
AppendStageLog("检测到引导修复已完成，按成功处理（退出码文件缺失为 firmware bootnext 卡顿所致）")
rc := 0
}
else
{
AppendStageLog("退出码文件未找到，默认按失败处理（rc=1）")
}
}
Gosub, MarkComplete
if (LogFile != usbLog)
FileCopy, %LogFile%, %usbLog%, 1
if (rc = 0)
{
rebootText := (ConfReboot = "1" || ConfReboot = 1) ? "已启用" : "已禁用"
Gosub, MarkAllComplete
SetBar(100)
AppendStageLog("【12/12】部署完成（成功）。系统自动重启：" . rebootText . "")
AppendStageLog("CheckDone: rc=" . rc . ", ConfReboot=" . ConfReboot)
GuiControl, Prog:, Status, 【12/12】部署完成（成功）。系统自动重启：%rebootText%。日志：%usbLog%
Sleep, 500
AppendStageLog("【12/12】正在弹出 10 秒重启倒计时窗口...")
Gosub, RebootConf
}
else
{
GuiControl, Prog:, Status, 部署失败（退出码 %rc%）。日志：%usbLog%
AppendStageLog("部署失败（退出码 " . rc . "），请查看 U盘 DeployPE.log")
}
if (LogFile != usbLog)
FileCopy, %LogFile%, %usbLog%, 1
return
BarTick:
global PhaseCur
if (PhaseCur = "apply")
return
if (BarVal < BarMax) {
BarVal++
if (BarVal > BarMax)
BarVal := BarMax
}
UpdateBarPct()
return
TailLog:
if (LogFile = "" || CmdPID = 0)
return
chunk := ReadTail(LogFile, LastOffset)
if (chunk != "")
{
LastLogTime := A_TickCount
UpdateDeployProgress(chunk)
}
return
TailApply:
if (ApplyLog = "" || CmdPID = 0)
return
chunk := ReadTail(ApplyLog, LastOffsetApply)
if (chunk != "")
UpdateDeployProgress(chunk)
return
ReadTail(path, ByRef off)
{
if (!FileExist(path))
return ""
FileEncoding, CP936
f := FileOpen(path, "r", "CP936")
if (!f)
{
mir := A_Temp . "\DeployPE.mirror.log"
FileCopy, %path%, %mir%, 1
f := FileOpen(mir, "r", "CP936")
if (!f)
return ""
}
f.Seek(off)
try {
content := f.Read()
off := f.Pos
} catch {
content := ""
}
f.Close()
return content
}
UpdateDeployProgress(chunk)
{
global PhaseCur, ApplyProgressMax, BarVal, BarMin, BarMax, LastApplyPct, ConfWimName, ConfLetters, ConfIdx, ConfModel, ConfSize, ConfOs
Loop, parse, chunk, `n, `r
{
_ln := A_LoopField
if (_ln = "")
continue
if (InStr(_ln, "DeployPE start"))
SetPhase("start", "部署脚本已启动，正在初始化...")
else if (InStr(_ln, "WIMLIB:"))
SetPhase("locatewimlib", "已定位 wimlib 释放工具")
else if (InStr(_ln, "Searching WIM"))
SetPhase("locatewim", "正在查找系统镜像（WIM）...")
else if (InStr(_ln, "Detected firmware"))
SetPhase("firmware", "已检测固件类型，正在选盘...")
else if (InStr(_ln, "Disk enumeration"))
SetPhase("enum", "正在枚举硬盘（diskpart）...")
else if (InStr(_ln, "Target disk"))
SetPhase("select", "已选定目标硬盘，准备分区...")
else if (InStr(_ln, "Running diskpart"))
SetPhase("partition", "正在分区 / 格式化...")
else if (InStr(_ln, "Applying WIM"))
SetPhase("apply", "正在释放系统镜像")
else if (InStr(_ln, "Writing unattend.xml"))
SetPhase("write_unattend", "正在写入无人值守配置（跳过 OOBE）...")
else if (InStr(_ln, "Fixing boot"))
SetPhase("fixboot", "正在修复引导（bcdboot）...")
else if (InStr(_ln, "Boot fixed"))
SetPhase("bootdone", "引导修复完成，即将重启...")
else if (InStr(_ln, "Setting HDD Windows Boot Manager"))
SetPhase("fwbootnext", "已设置固件启动项，准备重启...")
else if (InStr(_ln, "aborted"))
SetPhase("aborted", "部署中断！请查看上方日志。")
}
if (RegExMatch(chunk, "TARGET_IMAGE_NAME=\s*([^\r\n]+)", m))
{
ConfWimName := Trim(m1)
SplitPath, ConfWimName, ConfWimNameOnly
if (ConfWimNameOnly = "")
ConfWimNameOnly := ConfWimName
osShow := (ConfOs = "win11") ? "Win11" : "Win10"
GuiControl, Prog:, TargetOs, % "部署目标系统：" . osShow . "（镜像：" . ConfWimNameOnly . "）"
return
}
if (RegExMatch(chunk, "TARGET_DISK_LETTERS=\s*([^\r\n]+)", m))
{
ConfLetters := Trim(m1)
if (ConfModel = "")
ConfModel := "未知型号"
if (ConfSize = "")
ConfSize := "未知容量"
GuiControl, Prog:, TargetDisk, % "部署目标磁盘：磁盘 " . ConfIdx . "（" . ConfModel . " " . ConfSize . "，Windows 盘符 " . ConfLetters . "）"
return
}
if (RegExMatch(chunk, "Extracting file data:\s*[\d.]+\s*GiB\s*of\s*[\d.]+\s*GiB\s*\((\d+)%\)", wimE))
{
p := wimE1 + 0
if (ApplyProgressMax = 0)
{
ApplyProgressMax := 1
SetPhase("apply", "正在释放系统镜像")
BarMin := 0
BarMax := 100
BarVal := 0
UpdateBarPct()
}
if (p > BarVal)
{
BarVal := p
UpdateBarPct()
}
GuiControl, Prog:, Status, % "【8/12】正在释放系统镜像"
if (LastApplyPct = -1 || (p // 10 > LastApplyPct // 10))
{
LastApplyPct := p
AppendStageLog("释放镜像进度：" . p . "%")
}
return
}
if (InStr(chunk, "Done applying WIM image"))
{
SetBar(100)
if (LastApplyPct != 100)
{
LastApplyPct := 100
AppendStageLog("释放镜像进度：100%（完成）")
}
return
}
if (RegExMatch(chunk, "Creating files:\s*(\d+)\s*of\s*(\d+)\s*\((\d+)%\)", wimC))
{
if (ApplyProgressMax = 0)
{
ApplyProgressMax := 1
SetPhase("apply", "正在释放系统镜像")
BarMin := 0
BarMax := 100
BarVal := 0
UpdateBarPct()
}
return
}
if (InStr(chunk, "aborted"))
{
SetPhase("aborted", "部署中断！请查看上方日志。")
return
}
if (InStr(chunk, "Boot fixed"))
{
SetPhase("bootdone", "引导修复完成，即将重启...")
return
}
if (InStr(chunk, "Fixing boot"))
{
SetPhase("fixboot", "正在修复引导（bcdboot）...")
return
}
if (InStr(chunk, "Applying WIM"))
{
SetPhase("apply", "正在释放系统镜像")
return
}
if (InStr(chunk, "Writing unattend.xml"))
{
SetPhase("write_unattend", "正在写入无人值守配置（跳过 OOBE）...")
return
}
if (InStr(chunk, "Setting HDD Windows Boot Manager as next boot"))
{
SetPhase("fwbootnext", "已设置固件启动项，准备重启...")
return
}
if (InStr(chunk, "Running diskpart"))
{
SetPhase("partition", "正在分区 / 格式化...")
return
}
if (InStr(chunk, "Disk enumeration"))
{
SetPhase("enum", "正在枚举硬盘（diskpart）...")
return
}
if (InStr(chunk, "Target disk"))
{
SetPhase("select", "已选定目标硬盘，准备分区...")
return
}
if (InStr(chunk, "Detected firmware"))
{
SetPhase("firmware", "已检测固件类型，正在选盘...")
return
}
if (InStr(chunk, "Searching WIM"))
{
SetPhase("locatewim", "正在查找系统镜像（WIM）...")
return
}
if (InStr(chunk, "WIMLIB:"))
{
SetPhase("locatewimlib", "已定位 wimlib 释放工具")
return
}
if (InStr(chunk, "DeployPE start"))
{
SetPhase("start", "部署脚本已启动，正在初始化...")
return
}
return
}
SetBar(val)
{
global BarVal, BarMax, BarMin
if (val > BarMax)
val := BarMax
if (val < BarMin)
val := BarMin
BarVal := val
UpdateBarPct()
}
SetPhase(name, desc)
{
global PhaseCur, BarVal, BarMin, BarMax, StageLog
lo := 0
hi := 100
GetPhaseBounds(name, lo, hi)
isNew := (name != PhaseCur)
if (isNew && PhaseCur != "")
{
pctPrev := BarVal
if (BarMax > BarMin)
pctPrev := Round((BarVal - BarMin) / (BarMax - BarMin) * 100)
if (pctPrev < 100)
{
BarVal := BarMax
UpdateBarPct()
Sleep, 120
}
}
BarMin := lo
BarMax := hi
if (isNew)
BarVal := lo
else
{
if (BarVal < lo)
BarVal := lo
if (BarVal > hi)
BarVal := hi
}
PhaseCur := name
step := "0"
if (name = "start")
step := "1"
else if (name = "locatewimlib")
step := "2"
else if (name = "locatewim")
step := "3"
else if (name = "firmware")
step := "4"
else if (name = "enum")
step := "5"
else if (name = "select")
step := "6"
else if (name = "partition")
step := "7"
else if (name = "apply")
step := "8"
else if (name = "write_unattend")
step := "9"
else if (name = "fixboot")
step := "10"
else if (name = "bootdone")
step := "11"
else if (name = "fwbootnext")
step := "12"
if (isNew && IsTailPhase(name))
{
global LastTailRev
if (LastTailRev && (A_TickCount - LastTailRev < 300))
Sleep, 300 - (A_TickCount - LastTailRev)
LastTailRev := A_TickCount
}
GuiControl, Prog:, Status, % "【" . step . "/12】" . desc
UpdateBarPct()
if (isNew)
AppendStageLog("【" . step . "/12】" . desc)
UpdateStageList(name)
}
IsTailPhase(n)
{
return (n = "write_unattend" || n = "fixboot" || n = "bootdone" || n = "fwbootnext")
}
UpdateStageList(name)
{
global StageListReady, StageNames, StageLabels, StageState, hStageLV
if (!StageListReady)
return
idx := 0
for i, n in StageNames
{
if (n = name)
{
idx := i
break
}
}
if (idx = 0)
return
Loop, 12
{
if (A_Index < idx)
StageState[A_Index] := 2
else if (A_Index = idx)
StageState[A_Index] := 1
else
StageState[A_Index] := 0
}
Gui, Prog:Default
Gui, ListView, StageList
Loop, 12
{
s := StageState[A_Index]
m := (s = 2) ? "√ " : (s = 1) ? "→ " : "· "
LV_Modify(A_Index, "", m . StageLabels[A_Index])
}
if (hStageLV)
GuiControl, Prog:, StageList, Redraw
}
UpdateBarPct()
{
global BarVal, BarMin, BarMax
pct := BarVal
if (BarMax > BarMin)
pct := Round((BarVal - BarMin) / (BarMax - BarMin) * 100)
GuiControl, Prog:, Bar, %pct%
GuiControl, Prog:, BarPct, %pct%`%
}
AppendStageLog(desc)
{
global StageLog, hLogEdit
StageLog := StageLog . "[" . A_Hour . ":" . A_Min . ":" . A_Sec . "] " . desc . "`r`n"
GuiControl, Prog:, LogEdit, %StageLog%
if (hLogEdit)
PostMessage, 0x0115, 7, 0, , ahk_id %hLogEdit%
}
GetPhaseBounds(name, ByRef lo, ByRef hi)
{
lo := 0
hi := 100
if (name = "start")
lo := 0, hi := 5
else if (name = "locatewimlib")
lo := 5, hi := 10
else if (name = "locatewim")
lo := 10, hi := 15
else if (name = "firmware")
lo := 15, hi := 18
else if (name = "enum")
lo := 18, hi := 25
else if (name = "select")
lo := 25, hi := 30
else if (name = "partition")
lo := 30, hi := 40
else if (name = "apply")
lo := 40, hi := 90
else if (name = "write_unattend")
lo := 90, hi := 93
else if (name = "fixboot")
lo := 93, hi := 97
else if (name = "bootdone")
lo := 97, hi := 99
else if (name = "fwbootnext")
lo := 99, hi := 100
}
PhaseStep(name)
{
if (name = "start")           return 1
if (name = "locatewimlib")    return 2
if (name = "locatewim")       return 3
if (name = "firmware")        return 4
if (name = "enum")            return 5
if (name = "select")          return 6
if (name = "partition")       return 7
if (name = "apply")           return 8
if (name = "write_unattend")  return 9
if (name = "fixboot")         return 10
if (name = "bootdone")        return 11
if (name = "fwbootnext")      return 12
return 0
}
StepPrefix()
{
global PhaseCur
return "【" . PhaseStep(PhaseCur) . "/12】"
}
ProgDone:
SetTimer, TailLog, Off
SetTimer, TailApply, Off
SetTimer, BarTick, Off
SetTimer, Watchdog, Off
SetTimer, CheckDone, Off
Gui, Prog:Destroy
Gui, Main:Show
MainSeconds := 15
GuiControl, Main:, MainCountdown, %MainSeconds% 秒后自动弹出确认窗口…
SetTimer, MainTick, 1000
return
ProgGuiClose:
Gosub, KillAllAndExit
return
ProgBtnHandler:
if (IsComplete)
{
res := AskRelaunch("部署已完成", "部署已成功完成。`n是否重新打开部署工具？`n[是] 完全退出当前工具后重新打开（推荐，确保所有残留清空）`n[否] 彻底关闭当前工具")
if (res)
{
Run, %A_ScriptFullPath%
Sleep, 200
}
Gosub, KillAllAndExit
}
else
Gosub, StopDeploy
return
global RelaunchResult := ""
AskRelaunch(title, body)
{
global RelaunchResult
RelaunchResult := ""
capTitle := WinStateTitle(title)
Gui, Relaunch:New, +AlwaysOnTop +ToolWindow +OwnerMain, %capTitle%
Gui, Relaunch:Default
Gui, Relaunch:Color, F5F7FB
Gui, Relaunch:Add, Picture, x0 y0 w540 h64, %runtimeDir%\ui_head_dlg.png
Gui, Font, s14 bold, Microsoft YaHei
Gui, Add, Text, x24 y20 w492 h26 +BackgroundTrans cF2F6FF, %title%
lines := StrSplit(body, "`n")
y := 78
Gui, Font, s11, Microsoft YaHei
for idx, line in lines
{
if (line = "")
{
y += 10
continue
}
if (SubStr(line, 1, 3) = "[是]")
{
Gui, Font, s11 bold c16A34A, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else if (SubStr(line, 1, 3) = "[否]")
{
Gui, Font, s11 bold cDC2626, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else
{
Gui, Font, s11, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
}
y += 24
}
btnY := y + 10
Gui, Font, s11 bold, Microsoft YaHei
Gui, Add, Button, gAskRelaunchYes x118 y%btnY% w140 h38, 是(&Y)
Gui, Add, Button, gAskRelaunchNo  x282 y%btnY% w140 h38, 否(&N)
winH := btnY + 58
Gui, Show, w540 h%winH%, %capTitle%
while (RelaunchResult = "")
Sleep 50
if (RelaunchResult = "")
RelaunchResult := 0
return RelaunchResult
}
AskRelaunchYes:
RelaunchResult := 1
Gui, Relaunch:Destroy
return
AskRelaunchNo:
RelaunchResult := 0
Gui, Relaunch:Destroy
return
PromptCdTick:
if (RelaunchResult != "")
{
SetTimer, PromptCdTick, Off
return
}
if (PromptCdHwnd && !DllCall("IsWindowVisible", "Ptr", PromptCdHwnd))
{
SetTimer, PromptCdTick, Off
Gosub, KillAllAndExit
return
}
if (!FileExist(A_WinDir . "\System32\boot\winload.efi"))
{
SetTimer, PromptCdTick, Off
Gui, Relaunch:Font, s13 bold cDC2626, Microsoft YaHei
GuiControl, Relaunch:Font, PromptCdMsg
GuiControl, Relaunch:, PromptCdMsg, Legacy/BIOS 启动，已取消自动重启，请手动选择
return
}
PromptCdLeft -= 1
if (PromptCdLeft <= 0)
{
SetTimer, PromptCdTick, Off
Gosub, AskRelaunchNo
return
}
GuiControl, Relaunch:, PromptCdMsg, %PromptCdLeft% 秒后自动重启并进入新系统...
return
MsgBoxYesNo(title, body, countdownSec := 0)
{
global RelaunchResult, PromptCdLeft, PromptCdMsg, PromptCdHwnd
RelaunchResult := ""
capTitle := WinStateTitle(title)
Gui, Relaunch:New, +AlwaysOnTop +ToolWindow +OwnerMain, %capTitle%
Gui, Relaunch:Default
Gui, Relaunch:Color, F5F7FB
Gui, Relaunch:Add, Picture, x0 y0 w540 h64, %runtimeDir%\ui_head_dlg.png
Gui, Font, s28 bold, Microsoft YaHei
Gui, Add, Text, x14 y10 w40 h36 +Center +BackgroundTrans cYellow, ▲
Gui, Font, s12 bold, Microsoft YaHei
Gui, Add, Text, x14 y28 w40 h18 +Center +BackgroundTrans cRed, !
Gui, Font, s14 bold, Microsoft YaHei
Gui, Add, Text, x62 y20 w460 h26 +BackgroundTrans cF2F6FF, %title%
y := 78
lines := StrSplit(body, "`n")
for idx, line in lines
{
if (line = "")
{
y += 10
continue
}
if (SubStr(line, 1, 4) = "点「否」")
{
Gui, Font, s11 bold c16A34A, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else if (SubStr(line, 1, 4) = "点「是」")
{
Gui, Font, s11 bold cDC2626, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else if (SubStr(line, 1, 3) = "检测到")
{
Gui, Font, s11 bold cDC2626, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else if (SubStr(line, 1, 5) = "若您确实要")
{
Gui, Font, s11 bold cDC2626, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else if (SubStr(line, 1, 3) = "请拔出")
{
Gui, Font, s11 bold c16A34A, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
Gui, Font, s11, Microsoft YaHei
}
else
{
Gui, Font, s11 c0F172A, Microsoft YaHei
Gui, Add, Text, x24 y%y% w492 h22, %line%
}
y += 24
}
if (countdownSec > 0)
{
PromptCdLeft := countdownSec
y += 12
Gui, Font, s13 bold c16A34A, Microsoft YaHei
Gui, Add, Text, vPromptCdMsg x24 y%y% w492 h24, %countdownSec% 秒后自动重启并进入新系统...
y += 34
Gui, Relaunch:+LastFound
PromptCdHwnd := WinExist()
}
btnY := y + 10
Gui, Font, s11 bold, Microsoft YaHei
Gui, Add, Button, gAskRelaunchYes x118 y%btnY% w140 h38, 是(&Y)
Gui, Add, Button, gAskRelaunchNo  x282 y%btnY% w140 h38, 否(&N)
winH := btnY + 58
Gui, Show, w540 h%winH%, %capTitle%
if (countdownSec > 0)
SetTimer, PromptCdTick, 1000
while (RelaunchResult = "")
Sleep 50
SetTimer, PromptCdTick, Off
if (RelaunchResult = "")
RelaunchResult := 0
return RelaunchResult
}
WrapText(s, maxHalf)
{
out := ""
rest := s
Loop
{
if (StrLen(rest) = 0)
break
w := 0
take := 0
Loop, Parse, rest
{
cw := (Asc(A_LoopField) > 127) ? 2 : 1
if (w + cw > maxHalf)
break
w += cw
take += 1
}
if (take >= StrLen(rest))
{
out .= rest
break
}
cut := 0
i := take
while (i > 0)
{
ch := SubStr(rest, i, 1)
if (ch = " " || ch = "/" || ch = "-" || ch = "、" || ch = "，"
|| ch = "。" || ch = "；" || ch = "：" || ch = "）" || ch = "！"
|| ch = "？" || ch = "·" || ch = "…" || ch = "”")
{
cut := i
break
}
i -= 1
}
if (cut < take * 0.35)
cut := take
out .= SubStr(rest, 1, cut) . "`n"
rest := SubStr(rest, cut + 1)
while (SubStr(rest, 1, 1) = " ")
rest := SubStr(rest, 2)
}
return out
}
WrapTextPx(s, maxPx)
{
out := ""
rest := s
Loop
{
n := StrLen(rest)
if (n = 0)
break
lo := 1
hi := n
best := 0
while (lo <= hi)
{
mid := (lo + hi) // 2
if (WarnTextW(SubStr(rest, 1, mid)) <= maxPx)
{
best := mid
lo := mid + 1
}
else
hi := mid - 1
}
if (best < 1)
best := 1
if (best >= n)
{
out .= rest
break
}
cut := 0
k := best
while (k > 0)
{
ch := SubStr(rest, k, 1)
if (ch = " " || ch = "/" || ch = "-" || ch = "、" || ch = "，"
|| ch = "。" || ch = "；" || ch = "：" || ch = "）" || ch = "！"
|| ch = "？" || ch = "·" || ch = "…" || ch = "”")
{
cut := k
break
}
k -= 1
}
if (cut * 100 < best * 35)
cut := best
out .= SubStr(rest, 1, cut) . "`n"
rest := SubStr(rest, cut + 1)
while (SubStr(rest, 1, 1) = " ")
rest := SubStr(rest, 2)
}
return out
}
WarnTextW(str)
{
global WarnHdc
if (WarnHdc = "" || WarnHdc = 0)
return StrLen(str) * 19
VarSetCapacity(szW, 8, 0)
DllCall("GetTextExtentPoint32W", "Ptr", WarnHdc, "WStr", str, "Int", StrLen(str), "Ptr", &szW)
return NumGet(szW, 0, "Int")
}
MsgBoxWarn(title, body)
{
global WarnResult
WarnResult := ""
capTitle := WinStateTitle(title)
Gui, Warn:New, +AlwaysOnTop +ToolWindow, %capTitle%
Gui, Warn:Default
Gui, Warn:Color, 0E1729
Gui, Warn:Add, Picture, x0 y0 w540 h64, %runtimeDir%\ui_head_dlg.png
Gui, Font, s28 bold, Microsoft YaHei
Gui, Add, Text, x14 y10 w40 h36 +Center +BackgroundTrans cYellow, ▲
Gui, Font, s12 bold, Microsoft YaHei
Gui, Add, Text, x14 y28 w40 h18 +Center +BackgroundTrans cRed, !
Gui, Font, s14 bold, Microsoft YaHei
Gui, Add, Text, x62 y20 w460 h26 +BackgroundTrans cF2F6FF, %title%
hdcS := DllCall("GetDC", "Ptr", 0, "Ptr")
hFntS := -DllCall("MulDiv", "Int", 11, "Int", A_ScreenDPI, "Int", 72)
hFont := DllCall("CreateFontW", "Int", hFntS, "Int", 0, "Int", 0, "Int", 0, "Int", 400
, "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0
, "UInt", 0, "UInt", 0, "UInt", 0, "WStr", "Microsoft YaHei", "Ptr")
hOldF := DllCall("SelectObject", "Ptr", hdcS, "Ptr", hFont, "Ptr")
global WarnHdc
WarnHdc := hdcS
y := 78
lines := StrSplit(body, "`n")
for idx, line in lines
{
if (line = "")
{
y += 10
continue
}
Gui, Font, s11 cYellow, Microsoft YaHei
budgetPx := 492 * A_ScreenDPI // 96 - 8
p1 := InStr(line, "（")
p2 := InStr(line, "）")
if (p1 && p2 && p2 > p1)
{
sp1 := SubStr(line, 1, p1 - 1)
sp2 := SubStr(line, p1, p2 - p1 + 1)
sp3 := SubStr(line, p2 + 1)
while (SubStr(sp3, 1, 1) = "，" || SubStr(sp3, 1, 1) = "。" || SubStr(sp3, 1, 1) = "；")
{
sp3 := SubStr(sp3, 2)
}
}
else
{
sp1 := line
sp2 := ""
sp3 := ""
}
segList := []
segList.Push({txt: sp1, col: "Y"})
segList.Push({txt: sp2, col: "R"})
segList.Push({txt: sp3, col: "Y"})
Loop, % segList.Length()
{
stxt := segList[A_Index].txt
scol := segList[A_Index].col
if (stxt = "")
continue
if (scol = "R")
Gui, Font, s11 cFF5252, Microsoft YaHei
else
Gui, Font, s11 cYellow, Microsoft YaHei
wrapped := WrapTextPx(stxt, budgetPx)
for wi, wl in StrSplit(wrapped, "`n")
{
Gui, Add, Text, x24 y%y% w492 h22, %wl%
y += 24
}
}
}
DllCall("SelectObject", "Ptr", hdcS, "Ptr", hOldF, "Ptr")
DllCall("DeleteObject", "Ptr", hFont)
DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdcS)
WarnHdc := 0
btnY := y + 18
Gui, Font, s11 bold, Microsoft YaHei
Gui, Add, Button, gWarnOk x210 y%btnY% w120 h36, 确定
winH := btnY + 52
Gui, Show, w540 h%winH% Center, %capTitle%
while (WarnResult = "")
Sleep 50
return
}
WarnOk:
WarnResult := 1
Gui, Warn:Destroy
return
MarkComplete:
IsComplete := 1
GuiControl, Prog:, ProgBtn, 完成
return
MarkAllComplete:
Loop, 12
StageState[A_Index] := 2
Gui, Prog:Default
Gui, ListView, StageList
Loop, 12
LV_Modify(A_Index, "", "√ " . StageLabels[A_Index])
if (hStageLV)
GuiControl, Prog:, StageList, Redraw
return
CancelAuto:
SetTimer, MainTick, Off
SetTimer, ConfTick, Off
SetTimer, RebootTick, Off
Gui, Conf:Destroy
Gui, Reboot:Destroy
ExitApp
Quit:
ExitApp
ManualInstall:
ExitApp
ConfGuiClose:
Gosub, KillAllAndExit
return
ConfSwitchOS:
SetTimer, ConfTick, Off
if (TargetOS = "win10")
{
TargetOS := "win11"
ConfOs := "win11"
GuiControl, Conf:, ConfSwitchBtn, 切换回WIN10部署
}
else
{
TargetOS := "win10"
ConfOs := "win10"
GuiControl, Conf:, ConfSwitchBtn, 切换WIN11部署
}
osShow := (ConfOs = "win11") ? "Win11" : "Win10"
GuiControl, Conf:, ConfOsText, 容量：%ConfSize%    系统：%osShow%
winTitle := WinConfTitle()
WinSetTitle, ahk_id %ConfHwnd%, , %winTitle%
SetTimer, ConfTick, 1000
return
StopDeploy:
GuiControl,, Status, 正在停止部署...
if (CmdPID != 0)
{
RunWait, %comspec% /c taskkill /F /T /PID %CmdPID%,, Hide
Sleep, 500
Process, Exist, %CmdPID%
if (ErrorLevel != 0)
{
hProc := DllCall("OpenProcess", "UInt", 1, "Int", 0, "UInt", CmdPID, "Ptr")
if (hProc)
{
DllCall("TerminateProcess", "Ptr", hProc, "UInt", 0)
DllCall("CloseHandle", "Ptr", hProc)
}
}
}
SetTimer, CheckDone, Off
SetTimer, TailLog, Off
SetTimer, TailApply, Off
SetTimer, BarTick, Off
SetTimer, Watchdog, Off
FileDelete, %A_Temp%\DeployPE.lock
if (LogFile != usbLog)
FileCopy, %LogFile%, %usbLog%, 1
AppendStageLog("已停止部署（用户中止）。日志：" . usbLog)
GuiControl, Prog:, Status, 已停止部署（用户中止）。日志：%usbLog%
BarVal := BarMax
UpdateBarPct()
GuiControl, Prog:, BarPct, 已停止
Gosub, MarkComplete
CmdPID := 0
Gui, Prog:Hide
res := AskRelaunch("部署已停止", "已停止部署（所有 cmd / wimlib / diskpart 进程树已杀）。`n是否重新打开部署工具？`n[是] 完全退出当前工具后重新打开（推荐，确保所有残留清空）`n[否] 彻底关闭当前工具")
if (res)
{
Run, %A_ScriptFullPath%
Sleep, 200
}
ExitApp
return
RunWaitTimeout(cmdline, maxSec)
{
Run, %cmdline%,, Hide, pid
t0 := A_TickCount
loop
{
Sleep, 200
Process, Exist, %pid%
if (ErrorLevel = 0)
return 0
if (A_TickCount - t0 > maxSec * 1000)
break
}
RunWait, %comspec% /c taskkill /F /T /PID %pid%,, Hide
return 1
}
Quote(v)
{
return """" . v . """"
}
ParseSize(line)
{
if (RegExMatch(line, "(\d+)\s*(GB|MB|TB|KB|B)", m))
{
n := m1
u := m2
if (u = "GB")
return n * 1024
if (u = "TB")
return n * 1048576
if (u = "MB")
return n
if (u = "KB")
return n // 1024
if (u = "B")
return n // 1048576
}
return 0
}
FormatSize(mb)
{
if (mb >= 1048576)
return Round(mb / 1048576, 2) . " TB"
if (mb >= 1024)
return Round(mb / 1024, 1) . " GB"
return mb . " MB"
}
GetVolumeDisk(letter)
{
if (letter = "")
return ""
script := A_Temp . "\dp_gui_vol_" . letter . ".txt"
out := A_Temp . "\dp_gui_vol_" . letter . "_out.txt"
FileDelete, %script%
FileAppend, select volume %letter%`n detail disk`n, %script%
RunWaitTimeout(Quote(CapCmd) . " " . Quote(script) . " " . Quote(out), 15)
txt := ""
FileRead, txt, %out%
Loop, Parse, txt, `n, `r
{
t := StrSplit(Trim(A_LoopField), A_Space)
if (t.MaxIndex() >= 2)
{
if ((t[1] = "磁盘" || t[1] = "Disk") && RegExMatch(t[2], "^\d+$"))
return t[2]
}
}
return ""
}
GetDiskName(idx)
{
if (idx = "")
return ""
script := A_Temp . "\dp_gui_name_" . idx . ".txt"
out := A_Temp . "\dp_gui_name_" . idx . "_out.txt"
FileDelete, %script%
FileAppend, select disk %idx%`n detail disk`n, %script%
RunWaitTimeout(Quote(CapCmd) . " " . Quote(script) . " " . Quote(out), 15)
txt := ""
FileRead, txt, %out%
name := ""
Loop, Parse, txt, `n, `r
{
line := Trim(A_LoopField)
if (RegExMatch(line, "型号[:：]\s*(.+)", m) || RegExMatch(line, "Model[:：]\s*(.+)", m))
{
name := m1
break
}
}
return name
}
WinBaseName()
{
global TargetOS
return TargetOS = "win11" ? "系统自动部署工具(WIN11)" : "系统自动部署工具(默认WIN10)"
}
WinPlainBaseName()
{
return "系统自动部署工具"
}
WinMainTitle()
{
global TargetOS, DP_VERSION
return WinBaseName() . " " . DP_VERSION . " by风平雨静时 - 部署准备"
}
WinHeadText()
{
global DP_VERSION, TargetOS
return WinBaseName() . " " . DP_VERSION
}
WinConfTitle()
{
global TargetOS, DP_VERSION
return WinBaseName() . " " . DP_VERSION . " by风平雨静时 - 确认部署"
}
WinStateTitle(state)
{
global DP_VERSION
return WinPlainBaseName() . " " . DP_VERSION . " by风平雨静时 - " . state
}
WinProgTitle()
{
global DP_VERSION
return WinPlainBaseName() . " " . DP_VERSION . " by风平雨静时 - 部署进行中"
}
WinRebootTitle()
{
global DP_VERSION
return WinPlainBaseName() . " " . DP_VERSION . " by风平雨静时 - 部署完成，即将重启"
}
SwitchOS:
if (TargetOS = "win10")
{
TargetOS := "win11"
GuiControl, Main:, SwitchBtn, 切换回WIN10部署
}
else
{
TargetOS := "win10"
GuiControl, Main:, SwitchBtn, 切换WIN11部署
}
winTitle := WinMainTitle()
WinSetTitle, ahk_id %MainHwnd%, , %winTitle%
headText := WinHeadText()
GuiControl, Main:, MainHead, %headText%
WinSet, Redraw, , ahk_id %MainHwnd%
GuiControl, Main:, OsLabel, % "已选系统：" . TargetOS . "（镜像：" . GetWimName(TargetOS) . "）"
return
WmicDiskModel(idx)
{
idxNum := idx + 0
cmd := "wmic path Win32_DiskDrive where Index=" . idxNum . " get Model /value"
tempOut := A_Temp . "\wmic_disk_" . idxNum . ".txt"
FileDelete, %tempOut%
RunWaitTimeout(Quote(A_ComSpec) . " /c " . cmd . " > " . Quote(tempOut) . " 2>nul", 10)
txt := ""
FileRead, txt, %tempOut%
FileDelete, %tempOut%
Loop, Parse, txt, `n, `r
{
line := Trim(A_LoopField)
if (RegExMatch(line, "^Model=(.+)$", m))
return Trim(m1)
}
return ""
}
RegDiskModelByIndex(idx)
{
idxNum := idx + 0
inst := ""
fn := ""
RegRead, inst, HKLM, SYSTEM\CurrentControlSet\Services\disk\Enum, %idxNum%
if (inst = "")
return ""
RegRead, fn, HKLM, SYSTEM\CurrentControlSet\Enum\%inst%, FriendlyName
if (fn = "")
return ""
fn := Trim(fn)
if (RegExMatch(fn, "i)^(磁盘驱动器?|磁盘|硬盘驱动器?|存储设备|磁盘设备|Disk\s*drive|Disk|Hard\s*disk\s*drive|HDD|Storage\s*device|Disk\s*Device)$"))
return ""
return fn
}
RegDiskMatch(isBoot)
{
usbName := ""
nonUsbName := ""
for _, p in ["SCSI", "IDE", "NVMe"]
{
subPath := "SYSTEM\CurrentControlSet\Enum\" . p
Loop, HKLM, %subPath%, 1
{
key := A_LoopRegName
if (RegExMatch(key, "i)^Disk&"))
{
fullPath := subPath . "\" . key
fn := RegDiskFriendlyName(fullPath)
if (fn = "")
continue
if (RegExMatch(fn, "i)SanDisk|Kingston|ADATA|闪迪|Toshiba.*USB|USB|Removable|Mass Storage"))
{
if (usbName = "")
usbName := fn
}
else if (nonUsbName = "")
{
nonUsbName := fn
}
}
}
}
if (isBoot)
return usbName
return nonUsbName
}
RegDiskModel(idx)
{
idxNum := idx + 0
disks := []
for _, p in ["SCSI", "IDE", "NVMe"]
{
subPath := "SYSTEM\CurrentControlSet\Enum\" . p
Loop, HKLM, %subPath%, 1
{
key := A_LoopRegName
if (RegExMatch(key, "i)^Disk&"))
{
fullPath := subPath . "\" . key
fn := RegDiskFriendlyName(fullPath)
if (fn != "")
disks.Push(fn)
}
}
}
if (idxNum + 1 > disks.MaxIndex())
return ""
return disks[idxNum + 1]
}
RegDiskBus(idx)
{
global RegDisks
if (!RegDisks || idx + 1 > RegDisks.MaxIndex())
return ""
return RegDisks[idx + 1].bus
}
GuessDiskType(model)
{
if (model = "")
return "硬盘"
if (RegExMatch(model, "i)SanDisk|Kingston|ADATA|闪迪|Toshiba.*USB|USB|Mass Storage|Removable"))
return "USB"
if (RegExMatch(model, "i)VMware.*NVMe|NVMe\b|Virtual NVMe"))
return "NVMe"
if (RegExMatch(model, "i)NVMe"))
return "NVMe"
if (RegExMatch(model, "i)SATA|ATA\b"))
return "SATA"
if (RegExMatch(model, "i)SSD|Solid State"))
return "SSD"
if (RegExMatch(model, "i)机械|HDD|机械硬盘"))
return "HDD"
return "硬盘"
}
RegDiskFriendlyName(diskKeyPath)
{
global dbg
RegRead, fn, HKLM, %diskKeyPath%, FriendlyName
if (fn != "")
return fn
FileAppend, % "  recursing into " . diskKeyPath . "`n", %dbg%
Loop, HKLM, %diskKeyPath%, 1
{
instKey := A_LoopRegName
instFull := diskKeyPath . "\" . instKey
FileAppend, % "    instance=" . instKey . " ", %dbg%
RegRead, dd, HKLM, %instFull%, DeviceDesc
FileAppend, % "DeviceDesc=[" . dd . "] ", %dbg%
RegRead, fn2, HKLM, %instFull%, FriendlyName
FileAppend, % "FriendlyName=[" . fn2 . "] ", %dbg%
if (fn2 != "")
return fn2
if (dd != "")
return dd
FileAppend, "`n", %dbg%
}
FileAppend, % "  recursing deeper`n", %dbg%
Loop, HKLM, %diskKeyPath%, 1
{
instKey := A_LoopRegName
instFull := diskKeyPath . "\" . instKey
Loop, HKLM, %instFull%, 1
{
deepKey := A_LoopRegName
deepFull := instFull . "\" . deepKey
RegRead, df, HKLM, %deepFull%, FriendlyName
FileAppend, % "    deep=" . deepKey . " FriendlyName=[" . df . "]`n", %dbg%
if (df != "")
return df
RegRead, dd2, HKLM, %deepFull%, DeviceDesc
FileAppend, % "    deep=" . deepKey . " DeviceDesc=[" . dd2 . "]`n", %dbg%
if (dd2 != "")
return dd2
}
}
return ""
}
WM_NOTIFY(wParam, lParam)
{
global hLV, RowStatus, hStageLV, StageState
static CDDS_PREPAINT := 0x1
static CDDS_ITEMPREPAINT := 0x10001
static CDRF_NOTIFYITEMDRAW := 0x20
static CDRF_NEWFONT := 0x2
static CDRF_DODEFAULT := 0x0
static LVIS_SELECTED := 0x2
static CLR_RED := 0x0000FF,  BK_RED := 0xC8C8FF
static CLR_GRN := 0x007A00,  BK_GRN := 0xC8FFC8
static CLR_AMB := 0x0080FF,  BK_AMB := 0xC8E8FF
static CLR_GREY := 0x808080, BK_GREY := 0xFFFFFF
if (A_PtrSize = 8)
{
off_code := 16
off_stage := 24
off_itemSpec := 56
off_itemState := 64
off_clrText := 80
off_clrTextBk := 84
}
else
{
off_code := 8
off_stage := 12
off_itemSpec := 36
off_itemState := 40
off_clrText := 48
off_clrTextBk := 52
}
if (hLV = "" && hStageLV = "")
return
hwndFrom := NumGet(lParam + 0, "Ptr")
code := NumGet(lParam + off_code, "Int")
if (code != -12)
return
dwDrawStage := NumGet(lParam + off_stage, "UInt")
if (hwndFrom = hStageLV)
{
if (dwDrawStage = CDDS_PREPAINT)
return CDRF_NOTIFYITEMDRAW
if (dwDrawStage = CDDS_ITEMPREPAINT)
{
itemSpec := NumGet(lParam + off_itemSpec, "UInt") + 1
if (itemSpec > StageState.Length())
return CDRF_NEWFONT
s := StageState[itemSpec]
if (s = 2)
{
clrText := CLR_GRN
clrBk := BK_GRN
}
else if (s = 1)
{
clrText := CLR_RED
clrBk := BK_RED
}
else
{
clrText := CLR_GREY
clrBk := BK_GREY
}
NumPut(clrText, lParam + off_clrText, "UInt")
NumPut(clrBk,   lParam + off_clrTextBk, "UInt")
return CDRF_NEWFONT
}
return
}
if (hwndFrom != hLV)
return
if (dwDrawStage = CDDS_PREPAINT)
return CDRF_NOTIFYITEMDRAW
if (dwDrawStage = CDDS_ITEMPREPAINT)
{
itemState := NumGet(lParam + off_itemState, "UInt")
if (itemState & LVIS_SELECTED)
return CDRF_DODEFAULT
itemSpec := NumGet(lParam + off_itemSpec, "UInt") + 1
if (itemSpec > RowStatus.Length())
return CDRF_NEWFONT
status := RowStatus[itemSpec]
if (status = "")
return CDRF_NEWFONT
if (InStr(status, "已排除"))
{
clrText := CLR_RED
clrBk := BK_RED
}
else if (InStr(status, "可部署"))
{
clrText := CLR_GRN
clrBk := BK_GRN
}
else
{
clrText := CLR_AMB
clrBk := BK_AMB
}
NumPut(clrText, lParam + off_clrText, "UInt")
NumPut(clrBk,   lParam + off_clrTextBk, "UInt")
return CDRF_NEWFONT
}
return
}
