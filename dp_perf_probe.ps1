# dp_perf_probe.ps1
# v3.1 Phase 2.1: 探测每块物理盘的接口代际, 输出 "diskIndex perfScore" 到 stdout (空格分隔, 每行一块盘)
# perfScore: 3=NVMe(最快)  2=SATA SSD(型号含 SSD)  1=其他(HDD/USB/未知, 最慢)
#   v4.23: 供 DeployPE 选系统盘 —— 优选 NVMe > SATA SSD > HDD, 同级 NVMe 取容量小者。
#   限制: WinPE 通常无 storagewmi(MSFT_PhysicalDisk.MediaType), SSD/HDD 只能靠型号关键字判断,
#         少数不规则型号(如 WDC WDS500G2B0A)会落到 1 分, 与机械盘同级。
# 容错: PE 缺 CIM/WMI 时静默输出空, 调用方退化为纯容量优先选盘(不影响现有流程)
$disks = $null
try {
    $disks = Get-CimInstance -ClassName Win32_DiskDrive -ErrorAction Stop
} catch {
    try { $disks = Get-WmiObject -Class Win32_DiskDrive -ErrorAction SilentlyContinue } catch { $disks = $null }
}
if (-not $disks) { exit 0 }
foreach ($d in $disks) {
    $idx = $d.Index
    $iface = [string]$d.InterfaceType
    $mn = [string]$d.Model
    $score = 1
    if ($iface -match 'NVMe' -or $mn -match 'NVMe') { $score = 3 }
    elseif ($mn -match 'SSD|Solid State') { $score = 2 }
    # v4.0 P1.2: 附带输出该盘首个盘符 (idx score letter)，供 cmd 反查 WIM 源盘接口
    $letter = ""
    try {
        $parts = Get-CimInstance -ClassName Win32_DiskDriveToDiskPartition -ErrorAction SilentlyContinue | Where-Object { $_.Antecedent -like "*Disk #$idx*" }
        foreach ($p in $parts) {
            $ld = Get-CimInstance -ClassName Win32_LogicalDiskToPartition -ErrorAction SilentlyContinue | Where-Object { $_.Antecedent -like "*$($p.Dependent)*" }
            if ($ld) { $letter = $ld.Dependent -replace ".*DeviceID=\\"([^\\"]+)\\".*", '$1'; break }
        }
    } catch {}
    if (-not $letter) { $letter = "" }
    "$idx $score $letter"
}
