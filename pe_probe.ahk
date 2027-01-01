#NoEnv
#SingleInstance, force
SetWorkingDir, %A_ScriptDir%
SetBatchLines, -1
; 注意: 不要用 FileEncoding, 它会连带影响 FileRead(ipconfig 输出是 GBK)。
; 日志文件改用 FileOpen 指定 UTF-8 无 BOM 写入。

global LOGF := A_ScriptDir . "\pe_net_probe.log"
global L := ""

Log(t) {
    global L
    L := L . t . "`r`n"
}

Hex2(n) {
    static hx := "0123456789abcdef"
    return SubStr(hx, (n >> 4) + 1, 1) . SubStr(hx, (n & 15) + 1, 1)
}

T2(s) {
    s := RegExReplace(s, "^\s+", "")
    return RegExReplace(s, "\s+$", "")
}

FormatTime, ts,, yyyy-MM-dd HH:mm:ss
Log("=== DeployPE / PE 网络能力探针 v1.1 ===  时间: " . ts)
Log("脚本目录 : " . A_ScriptDir)
Log("AHK 版本 : " . A_AhkVersion . "   Unicode=" . A_IsUnicode . "   x64=" . A_Is64bitOS)
Log("OS 版本  : " . A_OSVersion . "   WinDir=" . A_WinDir)
Log("临时目录 : " . A_Temp)

Log("")
Log("--- [0] 环境判定 ---")
RegRead, pev, HKLM, SYSTEM\CurrentControlSet\Control\MiniNT
if (ErrorLevel = 0)
    Log("  WinPE 判定 : 是 (MiniNT 键存在)")
else
    Log("  WinPE 判定 : 未检测到 MiniNT 键 —— 若不是 PE, 本探针结论对 PE 不适用")
RegRead, sp, HKLM, SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Wininet, SecureProtocols
if (ErrorLevel = 0)
    Log("  SecureProtocols = " . sp . "  (2688/0xA80 = TLS1.0+1.1+1.2)")
else
    Log("  SecureProtocols 未设置 -> WinINet 走系统默认协议")
Log("  处理器位宽(A_Is64bitOS) 与进程位数将决定 dll 来源; System32 下的 dll 按下面清单看")

Log("")
Log("--- [1] 关键 DLL 存在性 (System32) ---")
Loop, Parse, % "urlmon.dll,winhttp.dll,wininet.dll,bcrypt.dll,crypt32.dll,advapi32.dll,iphlpapi.dll,ws2_32.dll", `,
{
    p := A_WinDir . "\System32\" . A_LoopField
    Log("  " . A_LoopField . " : " . (FileExist(p) ? "存在" : "缺失"))
}

Log("")
Log("--- [2] LoadLibrary 实测 ---")
Loop, Parse, % "urlmon.dll,winhttp.dll,wininet.dll,bcrypt.dll", `,
{
    h := DllCall("LoadLibraryW", "WStr", A_LoopField, "Ptr")
    Log("  " . A_LoopField . " -> 句柄=" . h . (h ? "  OK" : "  !! 失败"))
    if (h)
        DllCall("FreeLibrary", "Ptr", h)
}

Log("")
Log("--- [3] bcrypt SHA256 实测 (在线更新校验要用) ---")
hAlg := 0
st := DllCall("bcrypt\BCryptOpenAlgorithmProvider", "Ptr*", hAlg, "Str", "SHA256", "Ptr", 0, "UInt", 0, "Int")
Log("  BCryptOpenAlgorithmProvider(SHA256) -> status=" . st . (st = 0 ? "  OK" : "  !! 失败"))
if (st = 0) {
    hHash := 0
    st2 := DllCall("bcrypt\BCryptCreateHash", "Ptr", hAlg, "Ptr*", hHash, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt", 0, "UInt", 0, "Int")
    if (st2 = 0) {
        VarSetCapacity(buf, 32, 0)
        st3 := DllCall("bcrypt\BCryptHashData", "Ptr", hHash, "AStr", "abc", "UInt", 3, "UInt", 0, "Int")
        st4 := DllCall("bcrypt\BCryptFinishHash", "Ptr", hHash, "Ptr", &buf, "UInt", 32, "UInt", 0, "Int")
        Log("  BCryptHashData status=" . st3 . "  BCryptFinishHash status=" . st4)
        got := ""
        raw := ""
        i := 0
        while (i < 32) {
            v := NumGet(buf, i, "UChar")
            got := got . Hex2(v)
            raw := raw . v . " "
            i := i + 1
        }
        want := "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        Log("  原始 32 字节 = " . raw)
        Log("  计算 SHA256('abc') = " . got)
        Log("  期望值             = " . want)
        Log("  结论: " . (got = want ? "★ 一致 -> bcrypt 可用" : "!! 不一致 -> 不可用"))
        DllCall("bcrypt\BCryptDestroyHash", "Ptr", hHash)
    } else {
        Log("  BCryptCreateHash 失败 status=" . st2)
    }
    DllCall("bcrypt\BCryptCloseAlgorithmProvider", "Ptr", hAlg, "UInt", 0)
}

Log("")
Log("--- [4] 网络适配器 (ipconfig 摘录) ---")
tmp := A_Temp . "\_ipcfg.txt"
FileDelete, %tmp%
RunWait, "%ComSpec%" /c ipconfig /all > "%tmp%" 2>&1,, Hide
if (FileExist(tmp)) {
    FileRead, cfg, %tmp%
    n := 0
    Loop, Parse, cfg, `n, `r
    {
        line := T2(A_LoopField)
        if (line = "")
            continue
        if (RegExMatch(line, "i)IPv4|网关|Gateway|DNS|适配器|Adapter|媒体|Media|描述|Description|DHCP"))
        {
            Log("  " . line)
            n++
        }
    }
    if (n = 0)
        Log("  (未摘到关键行 -- 可能无网卡, 或 ipconfig 输出异常)")
} else {
    Log("  !! ipconfig 输出文件未生成")
}

Log("")
Log("--- [5] 连通性 (ping 退出码判据) ---")
pingT := A_Temp . "\_ping.txt"
FileDelete, %pingT%
RunWait, "%ComSpec%" /c ping -n 1 -w 3000 www.baidu.com > "%pingT%" 2>&1,, Hide
rc := ErrorLevel
netOK := (rc = 0) ? 1 : 0
if (FileExist(pingT)) {
    FileRead, pr, %pingT%
    Loop, Parse, pr, `n, `r
    {
        line := T2(A_LoopField)
        if (line != "")
            Log("  | " . line)
    }
}
Log("  ping 退出码 = " . rc . "   => 外网连通: " . (netOK ? "是" : "否/未确认"))

Log("")
Log("--- [6] 实际下载测试 (决定方案可行性) ---")
if (!netOK)
    Log("  跳过: 上一步未确认外网连通, 不做下载测试(避免长时间卡住)")
else {
    urls := []
    urls.Push("http://www.baidu.com/robots.txt")
    urls.Push("https://www.baidu.com/robots.txt")
    names := ["HTTP ", "HTTPS"]
    i := 1
    for idx, u in urls
    {
        out := A_ScriptDir . "\_probe_dl_" . i . ".txt"
        FileDelete, %out%
        t0 := A_TickCount
        r := DllCall("urlmon\URLDownloadToFileW", "Ptr", 0, "WStr", u, "WStr", out, "UInt", 0, "Ptr", 0, "Int")
        dt := A_TickCount - t0
        sz := 0
        if (FileExist(out))
            FileGetSize, sz, %out%
        Log("  [" . names[i] . "] ret=" . r . "  耗时=" . dt . "ms  落地=" . (FileExist(out) ? "是" : "否") . "  大小=" . sz . " 字节")
        if (FileExist(out))
            FileDelete, %out%
        i++
    }
    Log("  判读: HTTP 成功 + HTTPS 失败 => PE 缺 TLS1.2, 需程序内启用后再试")
    Log("        HTTP 也失败            => urlmon/网络栈不可用, L1 需改走其它通道")
}

Log("")
Log("--- [7] 介质可写性 (在线更新要往这里落盘) ---")
wt := A_ScriptDir . "\_wtest.tmp"
FileDelete, %wt%
FileAppend, x, %wt%
if (FileExist(wt)) {
    Log("  " . A_ScriptDir . " : 可写  OK")
    FileDelete, %wt%
} else {
    Log("  " . A_ScriptDir . " : !! 不可写 (只读介质/权限不足)")
}

Log("")
Log("--- [8] PE 里现成的命令行工具 ---")
Loop, Parse, % "certutil.exe,curl.exe,ping.exe,ipconfig.exe,net.exe,nslookup.exe,reg.exe,tasklist.exe,findstr.exe", `,
{
    p := A_WinDir . "\System32\" . A_LoopField
    Log("  " . A_LoopField . " : " . (FileExist(p) ? "存在" : "缺失"))
}
psp := A_WinDir . "\System32\WindowsPowerShell\v1.0\powershell.exe"
Log("  powershell.exe : " . (FileExist(psp) ? "存在" : "缺失"))

Log("")
Log("=== 探针结束 ===")
FileDelete, %LOGF%
f := FileOpen(LOGF, "w", "UTF-8-RAW")
f.Write(L)
f.Close()
param1 = %1%
if (InStr(param1, "silent"))
    ExitApp
MsgBox, 64, PE 网络能力探针, 探针已完成。`n`n结果文件：`n%LOGF%`n`n请把该文件回传。
ExitApp
