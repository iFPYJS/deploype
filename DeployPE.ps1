# DeployPE.ps1 - FirPE 启动后自动部署系统(分区 + 释放WIM + 修引导 + 重启)
# 约定: .ps1 = UTF-8 BOM; 依赖 wimlib-imagex.exe(同目录或配置指定) 与 diskpart/bcdboot(PE 内置)
param(
    [string]$ConfigFile = ""
)

$ErrorActionPreference = 'Stop'

# 日志(尽量开, 失败也不阻断)
try {
    $log = Join-Path $env:TEMP ("DeployPE_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + ".log")
    Start-Transcript -Path $log -Append | Out-Null
} catch { $log = $null }

function Log($m) { Write-Host $m }

# ---- 读取 config.ini ----
if ([string]::IsNullOrEmpty($ConfigFile)) { $ConfigFile = Join-Path $PSScriptRoot "config.ini" }
$cfg = @{}
if (Test-Path $ConfigFile) {
    foreach ($line in (Get-Content $ConfigFile)) {
        $line = $line.Trim()
        if ($line -eq '' -or $line.StartsWith(';') -or $line.StartsWith('#')) { continue }
        if ($line -match '^(?<k>[^=]+)=(?<v>.*)$') {
            $cfg[$matches['k'].Trim()] = $matches['v'].Trim()
        }
    }
}

$OS           = if ($cfg.ContainsKey('OS')) { $cfg['OS'] } else { 'win10' }
$AUTO_REBOOT  = if ($cfg.ContainsKey('AUTO_REBOOT')) { $cfg['AUTO_REBOOT'] -eq '1' } else { $true }
$REBOOT_DELAY = if ($cfg.ContainsKey('REBOOT_DELAY')) { [int]$cfg['REBOOT_DELAY'] } else { 10 }
$DISK_INDEX   = if ($cfg.ContainsKey('DISK_INDEX') -and $cfg['DISK_INDEX'] -ne '') { $cfg['DISK_INDEX'] } else { '' }
$WIM_PATH     = if ($cfg.ContainsKey('WIM_PATH')) { $cfg['WIM_PATH'] } else { '' }
$WIMLIB       = if ($cfg.ContainsKey('WIMLIB')) { $cfg['WIMLIB'] } else { Join-Path $PSScriptRoot 'wimlib-imagex.exe' }
$SYSTEM_SIZE  = if ($cfg.ContainsKey('SYSTEM_SIZE') -and $cfg['SYSTEM_SIZE'] -ne '') { [int]$cfg['SYSTEM_SIZE'] } else { 0 }
$APPLY_CMD    = if ($cfg.ContainsKey('APPLY_CMD')) { $cfg['APPLY_CMD'] } else { '' }
$WIM_KEYWORD  = if ($cfg.ContainsKey('WIM_KEYWORD')) { $cfg['WIM_KEYWORD'] } else { '' }
$CONFIRM_SECONDS = if ($cfg.ContainsKey('CONFIRM_SECONDS')) { [int]$cfg['CONFIRM_SECONDS'] } else { 10 }

Log "==== DeployPE 启动 ==== OS=$OS DISK_INDEX='$DISK_INDEX' SYSTEM_SIZE=$SYSTEM_SIZE APPLY_CMD='$APPLY_CMD' WIM_KEYWORD='$WIM_KEYWORD' CONFIRM_SECONDS=$CONFIRM_SECONDS"

# ---- 执行 diskpart 脚本 ----
function Run-Diskpart($scriptText) {
    $tmp = Join-Path $env:TEMP ("dp_" + [guid]::NewGuid().ToString('N') + ".txt")
    Set-Content -Path $tmp -Value $scriptText -Encoding ASCII
    $out = & diskpart.exe /s $tmp 2>&1 | Out-String
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    return $out
}

# ---- 定位部署镜像 ----
function Find-Wim($os) {
    if ($WIM_PATH -and (Test-Path $WIM_PATH)) { return $WIM_PATH }
    $pat = if ($WIM_KEYWORD -ne '') { $WIM_KEYWORD } elseif ($os -eq 'win11') { 'Win11*自动化部署*.wim' } else { 'Win10*自动化部署*.wim' }
    $letters = @('C','D','E','F','G','H','I','J','K','L','M','N','O','P','Q','R','S','T','U','V','W','X','Y','Z')
    foreach ($d in $letters) {
        $root = "$d" + ':\'
        if (Test-Path $root) {
            $f = Get-ChildItem -Path $root -Recurse -Depth 2 -Filter $pat -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($f) { return $f.FullName }
        }
    }
    return $null
}

# ---- 选目标磁盘(排除 USB / 可移动 / PE 启动盘) ----
function Get-TargetDisk {
    if ($DISK_INDEX -ne '') {
        Log "DiskIndex forced by config: Disk $DISK_INDEX"
        return [int]$DISK_INDEX
    }
    $disks = $null
    try { $disks = Get-CimInstance Win32_DiskDrive -ErrorAction Stop }
    catch { try { $disks = Get-WmiObject Win32_DiskDrive } catch { $disks = $null } }
    if (-not $disks) { throw '无法枚举物理磁盘(WMI 不可用), 请在 config.ini 指定 DISK_INDEX' }
    # 尝试排除 PE 启动盘(含 ESP 系统分区的磁盘); Get-Disk 不可用时跳过这层防护
    $bootExclude = @()
    try {
        $ds = Get-Disk -ErrorAction Stop
        foreach ($d in $ds) {
            if ($d.IsSystem -or $d.IsBoot) { $bootExclude += $d.Number }
        }
    } catch { $bootExclude = @() }
    $cands = @()
    foreach ($d in $disks) {
        $usb = ($d.InterfaceType -eq 'USB')
        $removable = ($d.MediaType -eq 'Removable Media') -or ($d.MediaType -like '*Removable*')
        $isBoot = ($bootExclude -contains $d.Index)
        $sizeGB = [math]::Round([long]$d.Size / 1GB, 1)
        $reason = ''
        if ($usb) { $reason = 'USB' }
        elseif ($removable) { $reason = 'Removable' }
        elseif ($isBoot) { $reason = 'PE boot disk' }
        if ($reason) {
            Log ("  Disk $($d.Index): ${sizeGB}GB  $($d.Model)  [$($d.InterfaceType)]  -> EXCLUDED ($reason)")
        } else {
            Log ("  Disk $($d.Index): ${sizeGB}GB  $($d.Model)  [$($d.InterfaceType)]  -> candidate")
            $cands += $d
        }
    }
    if ($cands.Count -eq 0) { throw '未找到内置固定磁盘(已排除 USB/可移动/PE启动盘), 请检查或指定 DISK_INDEX' }
    $sel = $cands | Sort-Object -Property @{Expression={[long]$_.Size}} -Descending | Select-Object -First 1
    return [int]$sel.Index
}

# ---- 磁盘是否有数据(存在分区) ----
function Test-DiskHasData($idx) {
    $out = Run-Diskpart ("select disk $idx`nlist partition`n")
    return ($out -match 'Partition ###')
}

# ---- 从 list volume 解析指定 Label 的盘符 ----
function Get-VolumeLetter($volOut, $label) {
    foreach ($line in ($volOut -split "`n")) {
        if ($line -match ('^\s*Volume\s+\d+\s+([A-Z])\s+' + [regex]::Escape($label) + '\b')) {
            return $matches[1]
        }
    }
    return $null
}

# ---- 取磁盘字节数(容量判断 + 数据盘平分) ----
function Get-DiskBytes($idx) {
    try { $dd = Get-CimInstance Win32_DiskDrive -ErrorAction Stop | Where-Object { $_.Index -eq $idx } }
    catch { try { $dd = Get-WmiObject Win32_DiskDrive | Where-Object { $_.Index -eq $idx } } catch { $dd = $null } }
    if (-not $dd) { return $null }
    return [long]$dd.Size
}

# ---- 格式化前确认弹窗(硬盘详情 + 倒计时; 超时自动继续, 可取消) ----
function Show-PreFormatConfirm($idx) {
    # 收集磁盘信息
    $dd = $null
    try { $dd = Get-CimInstance Win32_DiskDrive -ErrorAction Stop | Where-Object { $_.Index -eq $idx } }
    catch { try { $dd = Get-WmiObject Win32_DiskDrive | Where-Object { $_.Index -eq $idx } } catch { $dd = $null } }
    $model = if ($dd -and $dd.Model) { $dd.Model } else { '(未知型号)' }
    $sizeGB = if ($dd) { [math]::Round([long]$dd.Size / 1GB, 1) } else { 0 }
    $iface = if ($dd -and $dd.InterfaceType) { $dd.InterfaceType } else { '(未知接口)' }
    $hasData = Test-DiskHasData $idx
    $dataText = if ($hasData) { '是（已存在分区/数据, 继续将清空整盘!）' } else { '否（空盘）' }

    # CONFIRM_SECONDS<=0 时跳过弹窗直接继续(无人值守场景)
    if ($CONFIRM_SECONDS -le 0) {
        Log "Pre-format confirm skipped (CONFIRM_SECONDS=0). Disk $idx : ${sizeGB}GB $model [$iface] data=$hasData"
        return $true
    }

    # 尝试 WinForms 弹窗; 不可用时回退控制台确认
    try {
        Add-Type -AssemblyName System.Windows.Forms | Out-Null
        Add-Type -AssemblyName System.Drawing | Out-Null

        $script:_pfForm = New-Object System.Windows.Forms.Form
        $f = $script:_pfForm
        $f.Text = "确认安装系统 - 即将格式化硬盘"
        $f.Size = New-Object System.Drawing.Size(480, 330)
        $f.StartPosition = 'CenterScreen'
        $f.TopMost = $true
        $f.FormBorderStyle = 'FixedDialog'
        $f.MaximizeBox = $false
        $f.MinimizeBox = $false

        $t = New-Object System.Windows.Forms.Label
        $t.Text = "即将对以下硬盘分区并安装系统, 操作不可逆!"
        $t.Font = New-Object System.Drawing.Font("Microsoft YaHei", 11, [System.Drawing.FontStyle]::Bold)
        $t.ForeColor = [System.Drawing.Color]::Red
        $t.Location = New-Object System.Drawing.Point(20, 15)
        $t.Size = New-Object System.Drawing.Size(440, 30)
        $f.Controls.Add($t)

        $sb = New-Object System.Text.StringBuilder
        [void]$sb.AppendLine("硬盘序号 : Disk $idx")
        [void]$sb.AppendLine("型号     : $model")
        [void]$sb.AppendLine("容量     : $sizeGB GB")
        [void]$sb.AppendLine("接口     : $iface")
        [void]$sb.AppendLine("已有数据 : $dataText")
        $info = New-Object System.Windows.Forms.Label
        $info.Text = $sb.ToString()
        $info.Font = New-Object System.Drawing.Font("Microsoft YaHei", 10)
        $info.Location = New-Object System.Drawing.Point(20, 55)
        $info.Size = New-Object System.Drawing.Size(440, 140)
        $f.Controls.Add($info)

        $script:_pfLbl = New-Object System.Windows.Forms.Label
        $script:_pfLbl.Font = New-Object System.Drawing.Font("Microsoft YaHei", 10)
        $script:_pfLbl.Location = New-Object System.Drawing.Point(20, 200)
        $script:_pfLbl.Size = New-Object System.Drawing.Size(440, 25)
        $f.Controls.Add($script:_pfLbl)

        $ok = New-Object System.Windows.Forms.Button
        $ok.Text = "确认继续"
        $ok.Font = New-Object System.Drawing.Font("Microsoft YaHei", 10)
        $ok.Location = New-Object System.Drawing.Point(130, 240)
        $ok.Size = New-Object System.Drawing.Size(100, 35)
        $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $f.Controls.Add($ok)

        $cancel = New-Object System.Windows.Forms.Button
        $cancel.Text = "取消部署"
        $cancel.Font = New-Object System.Drawing.Font("Microsoft YaHei", 10)
        $cancel.Location = New-Object System.Drawing.Point(250, 240)
        $cancel.Size = New-Object System.Drawing.Size(100, 35)
        $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
        $f.Controls.Add($cancel)

        $f.AcceptButton = $ok
        $f.CancelButton = $cancel

        $script:_pfTimer = New-Object System.Windows.Forms.Timer
        $script:_pfRemain = $CONFIRM_SECONDS
        $script:_pfTimer.Interval = 1000
        $script:_pfTimer.Add_Tick({
            $script:_pfRemain--
            if ($script:_pfRemain -le 0) {
                $script:_pfTimer.Stop()
                $script:_pfForm.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $script:_pfForm.Close()
            } else {
                $script:_pfLbl.Text = "$($script:_pfRemain) 秒后自动继续...（点 [取消部署] 按钮可中断）"
            }
        })
        $script:_pfLbl.Text = "$($script:_pfRemain) 秒后自动继续...（点 [取消部署] 按钮可中断）"
        $script:_pfTimer.Start()

        $dr = $f.ShowDialog()
        $script:_pfTimer.Stop()
        $f.Dispose()
        return ($dr -eq [System.Windows.Forms.DialogResult]::OK)
    }
    catch {
        # 回退: 控制台 Y 确认
        Write-Host ''
        Write-Host "即将格式化 Disk $idx : ${sizeGB}GB $model [$iface]" -ForegroundColor Yellow
        if ($hasData) { Write-Host "WARNING: 该盘已有分区/数据, 继续将清空整盘!" -ForegroundColor Red }
        Write-Host "   Type Y to continue, any other key to cancel: " -ForegroundColor Yellow -NoNewline
        $k = Read-Host
        return ($k -match '^[Yy]$')
    }
}

# ===== 主流程 =====
try {
    # 1. 选盘
    $diskIndex = Get-TargetDisk
    Log "目标磁盘: Disk $diskIndex"

    # 2. 格式化前确认弹窗(硬盘详情 + 倒计时; 超时自动继续, 可取消)
    if (-not (Show-PreFormatConfirm $diskIndex)) {
        Log 'User cancelled at pre-format confirm'
        exit 1
    }
    Log "Pre-format confirmed for Disk $diskIndex, proceeding."

    # 3. 定位镜像
    $wim = Find-Wim $OS
    if (-not $wim) { throw "Cannot find $OS deploy image (set WIM_PATH in config.ini or put image on PE media)" }
    Log "Deploy image: $wim"

    if ($APPLY_CMD -eq '' -and -not (Test-Path $WIMLIB)) { throw "Missing wimlib-imagex.exe: $WIMLIB (place beside script, set WIMLIB, or set APPLY_CMD)" }
    if (-not (Test-Path (Join-Path $env:SystemRoot 'System32\bcdboot.exe'))) { throw 'bcdboot.exe not found in PE' }

    # 4. 分区 UEFI + GPT (按容量自动选方案; SYSTEM_SIZE 手动覆盖)
    Log "Partitioning (UEFI+GPT)..."
    $diskBytes = Get-DiskBytes $diskIndex
    $diskGB = if ($diskBytes) { [math]::Round($diskBytes / 1GB, 1) } else { 0 }

    # 决定系统盘大小(GB)与数据盘数量
    if ($SYSTEM_SIZE -gt 0) {
        $sysSize = $SYSTEM_SIZE; $dataCount = 1; $autoRule = "manual SYSTEM_SIZE"
    } else {
        if ($diskGB -le 0) { throw ("Cannot read disk size for Disk $diskIndex; set SYSTEM_SIZE manually or specify DISK_INDEX") }
        if ($diskGB -le 256)      { $sysSize = 0;   $dataCount = 0; $autoRule = "<=256G single" }
        elseif ($diskGB -le 512)  { $sysSize = 200; $dataCount = 1; $autoRule = "256-512G sys200" }
        elseif ($diskGB -le 1024) { $sysSize = 300; $dataCount = 1; $autoRule = "512-1024G sys300" }
        else                      { $sysSize = 300; $dataCount = 2; $autoRule = ">1024G sys300+2data" }
    }
    Log "Disk ${diskGB}GB, rule=$autoRule, sysSize=${sysSize}G, dataCount=$dataCount"

    # 校验系统盘不超容量
    if ($sysSize -gt 0 -and $diskGB -gt 0 -and ($sysSize + 1 -gt $diskGB)) {
        throw ("System partition $sysSize GB exceeds disk total $diskGB GB (Disk $diskIndex); reduce SYSTEM_SIZE or leave empty")
    }

    # 4K 对齐: diskpart 默认按 1MB(1024KB) 对齐分区起始偏移, 已满足 4K 对齐; EFI/MSR 由 diskpart 自动对齐(二者不支持 align 参数), 主键显式 align=1024 加固。所有分区大小均为 1MB 整数倍, 故全部分区天然 4K 对齐。
$espMB = 300   # ESP: 用户指定 300MB(覆盖官方 512e=200/4K原生=300 下限, 留足余量)
$msrMB = 300   # MSR: 用户指定 300MB(微软官方推荐仅 16MB, 此处按用户要求放大, 不影响引导)
$dp = @"
select disk $diskIndex
clean
convert gpt
create partition efi size=$espMB
format quick fs=fat32 label="System"
assign
create partition msr size=$msrMB
"@

    if ($sysSize -eq 0) {
        $dp += @"
create partition primary align=1024
format quick fs=ntfs label="Windows"
assign
"@
        Log "Layout: EFI ${espMB}M + MSR ${msrMB}M + Windows (all remaining)"
    } else {
        $sysMB = $sysSize * 1024
        $dp += @"
create partition primary size=$sysMB align=1024
format quick fs=ntfs label="Windows"
assign
"@
        if ($dataCount -eq 2 -and $diskBytes) {
            $totalMB = [math]::Floor($diskBytes / 1MB)
            $remainMB = $totalMB - $espMB - $msrMB - $sysMB
            if ($remainMB -gt 2048) {
                $halfMB = [math]::Floor($remainMB / 2)
                $dp += @"
create partition primary size=$halfMB align=1024
format quick fs=ntfs label="Data"
assign
create partition primary align=1024
format quick fs=ntfs label="Data2"
assign
"@
                Log "Layout: EFI ${espMB}M + MSR ${msrMB}M + Windows ${sysSize}G + Data ${halfMB}MB + Data2 (remaining)"
            } else {
                $dp += @"
create partition primary align=1024
format quick fs=ntfs label="Data"
assign
"@
                Log "Layout: EFI ${espMB}M + MSR ${msrMB}M + Windows ${sysSize}G + Data (remaining, small space)"
            }
        } elseif ($dataCount -ge 1) {
            $dp += @"
create partition primary align=1024
format quick fs=ntfs label="Data"
assign
"@
            Log "Layout: EFI ${espMB}M + MSR ${msrMB}M + Windows ${sysSize}G + Data (remaining)"
        }
    }
    $r = Run-Diskpart $dp
    Log $r

    # 5. 取盘符
    $vol = Run-Diskpart "list volume`n"
    $efiLtr = Get-VolumeLetter $vol 'System'
    $winLtr = Get-VolumeLetter $vol 'Windows'
    if (-not $efiLtr -or -not $winLtr) { throw ("Failed to resolve ESP/Windows letter (efi=$efiLtr win=$winLtr)`n$vol") }
    $dataLtr = Get-VolumeLetter $vol 'Data'
    $data2Ltr = Get-VolumeLetter $vol 'Data2'
    $line = "ESP=$efiLtr`:  Windows=$winLtr`:"
    if ($dataLtr) { $line += "  Data=$dataLtr`:" }
    if ($data2Ltr) { $line += "  Data2=$data2Ltr`:" }
    Log $line

    $winRoot = "$winLtr" + ':\'
    $efiRoot = "$efiLtr" + ':\'

    # 6. 释放镜像(可插拔工具: APPLY_CMD 或内置 wimlib)
    if ($APPLY_CMD -ne '') {
        $cmd = $APPLY_CMD `
            -replace '\{image\}', $wim `
            -replace '\{sys\}',   $winRoot `
            -replace '\{efi\}',   ("$efiLtr" + ':')
        Log "Applying image via APPLY_CMD: $cmd"
        Invoke-Expression "& $cmd"
        if ($LASTEXITCODE -ne 0) { throw ("APPLY_CMD failed (exit=$LASTEXITCODE)") }
        Log "Image applied via APPLY_CMD."
    } else {
        Log "Applying image to $winRoot ..."
        & "$WIMLIB" apply "$wim" 1 "$winRoot"
        if ($LASTEXITCODE -ne 0) { throw ("wimlib apply failed (exit=$LASTEXITCODE)") }
        Log "Image applied."
    }

    # 7. 修引导
    Log "Fixing UEFI boot..."
    $bcd = Join-Path ("$winLtr" + ':\') 'Windows\System32\bcdboot.exe'
    & "$bcd" ("$winLtr" + ':\Windows') "/s" ("$efiLtr" + ':') "/f" "UEFI" "/v"
    if ($LASTEXITCODE -ne 0) { throw ("bcdboot failed (exit=$LASTEXITCODE)") }
    Log "Boot fixed."

    Write-Host ''
    Write-Host "DEPLOY DONE! System written to Disk $diskIndex. After reboot it will auto-run first-boot (drivers/burn-in)." -ForegroundColor Green

    if ($AUTO_REBOOT) {
        Write-Host "Auto reboot in $REBOOT_DELAY seconds..." -ForegroundColor Cyan
        Start-Sleep -Seconds $REBOOT_DELAY
        & shutdown.exe /r /t 0
    } else {
        Write-Host "AUTO_REBOOT=0, please reboot manually." -ForegroundColor Cyan
    }
}
catch {
    Write-Host ''
    Write-Host ("DEPLOY FAILED: $_") -ForegroundColor Red
    if ($log) { Write-Host ("Log: $log") -ForegroundColor Gray }
    exit 1
}
finally {
    try { Stop-Transcript | Out-Null } catch {}
}
