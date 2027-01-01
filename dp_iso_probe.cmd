@echo off
chcp 936 >nul
setlocal EnableExtensions EnableDelayedExpansion
set "RPT=%~dp0dp_iso_probe_report.txt"

> "%RPT%" echo ===== DeployPE ISO 能力探针 =====
>>"%RPT%" echo 时间    : %date% %time%
>>"%RPT%" echo 脚本目录: %~dp0
>>"%RPT%" echo 系统盘  : %SystemDrive%
>>"%RPT%" echo 计算机名: %COMPUTERNAME%

echo.
echo ===== DeployPE ISO 能力探针 =====
echo 运行中, 约 10-60 秒, 请勿关闭...
echo 报告文件: %RPT%
echo.

rem ---------- 1) PowerShell 与原生 ISO 挂载 ----------
>>"%RPT%" echo.
>>"%RPT%" echo [1] PowerShell
>>"%RPT%" echo ---- where powershell ----
where powershell >> "%RPT%" 2>&1
>>"%RPT%" echo ---- 版本 ----
powershell -NoProfile -Command "$PSVersionTable.PSVersion.ToString()" >> "%RPT%" 2>&1
>>"%RPT%" echo ---- Mount-DiskImage ----
powershell -NoProfile -Command "if (Get-Command Mount-DiskImage -ErrorAction SilentlyContinue) {'MOUNT-DISKIMAGE = YES'} else {'MOUNT-DISKIMAGE = NO'}" >> "%RPT%" 2>&1
>>"%RPT%" echo ---- Get-DiskImage ----
powershell -NoProfile -Command "if (Get-Command Get-DiskImage -ErrorAction SilentlyContinue) {'GET-DISKIMAGE = YES'} else {'GET-DISKIMAGE = NO'}" >> "%RPT%" 2>&1

rem ---------- 2) 搜 7z 系 ----------
>>"%RPT%" echo.
>>"%RPT%" echo [2] 7z 系列搜索  (7zr.exe 不支持 ISO, 只有 7z/7za 有用)
>>"%RPT%" echo ---- X: 全盘 (PE 系统盘, 内存盘, 很快) ----
dir /b /s "X:\7z.exe" "X:\7za.exe" "X:\7zr.exe" "X:\7zG.exe" "X:\7-Zip\7z.exe" 2>nul >> "%RPT%"
>>"%RPT%" echo ---- PATH 查找 ----
where 7z.exe >> "%RPT%" 2>&1
where 7za.exe >> "%RPT%" 2>&1
where 7zr.exe >> "%RPT%" 2>&1
>>"%RPT%" echo ---- 各盘根目录 / FirPE 下 ----
for %%D in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
  if exist "%%D:\7z.exe"   >>"%RPT%" echo   YES %%D:\7z.exe
  if exist "%%D:\7za.exe"  >>"%RPT%" echo   YES %%D:\7za.exe
  if exist "%%D:\FirPE\7z.exe"  >>"%RPT%" echo   YES %%D:\FirPE\7z.exe
  if exist "%%D:\7z\7z.exe"     >>"%RPT%" echo   YES %%D:\7z\7z.exe
)

rem ---------- 3) 搜 imdisk ----------
>>"%RPT%" echo.
>>"%RPT%" echo [3] ImDisk 搜索
>>"%RPT%" echo ---- X: 全盘 ----
dir /b /s "X:\imdisk.exe" "X:\ImDisk.exe" 2>nul >> "%RPT%"
>>"%RPT%" echo ---- PATH / 根目录 ----
where imdisk.exe >> "%RPT%" 2>&1
for %%D in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
  if exist "%%D:\imdisk.exe" >>"%RPT%" echo   YES %%D:\imdisk.exe
)
>>"%RPT%" echo ---- FirPE 目录列表 (只看一层, 便于判断工具放哪) ----
for %%D in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
  if exist "%%D:\FirPE\" dir /b "%%D:\FirPE" >> "%RPT%" 2>&1
)

rem ---------- 4) 常见工具目录是否存在 ----------
>>"%RPT%" echo.
>>"%RPT%" echo [4] 常见工具目录
for %%P in ("X:\Tools" "X:\PETOOLS" "X:\Program Files\7-Zip" "X:\Program Files (x86)\7-Zip" "X:\Windows\System32\7-Zip" "X:\Program Files\WinRAR") do (
  if exist %%P ( >>"%RPT%" echo   YES  %%P ) else ( >>"%RPT%" echo   NO   %%P )
)

rem ---------- 5) 其他工具 ----------
>>"%RPT%" echo.
>>"%RPT%" echo [5] 其他工具 (where)
for %%T in (dism.exe wimlib-imagex.exe 7zG.exe WinRAR.exe rar.exe) do (
  >>"%RPT%" echo   ---- %%T ----
  where %%T >> "%RPT%" 2>&1
)

rem ---------- 6) 磁盘与空间 ----------
>>"%RPT%" echo.
>>"%RPT%" echo [6] 卷 (盘符 / 文件系统 / 剩余 / 总大小)
powershell -NoProfile -Command "Get-Volume | ForEach-Object { $l = if ($_.DriveLetter) { $_.DriveLetter } else { '-' }; '{0}  {1}  剩余 {2:N1} GB / 共 {3:N1} GB' -f $l, $_.FileSystemType, ($_.SizeRemaining/1GB), ($_.Size/1GB) }" >> "%RPT%" 2>&1
>>"%RPT%" echo ---- 物理盘 ----
powershell -NoProfile -Command "Get-Disk | ForEach-Object { 'Disk {0}  {1}  {2:N0} GB' -f $_.Number, $_.FriendlyName, ($_.Size/1GB) }" >> "%RPT%" 2>&1

>>"%RPT%" echo.
>>"%RPT%" echo ===== 探测结束 =====

echo.
echo ============================================================
echo  探测结束
echo  报告文件: %RPT%
echo  请把这个 txt 发回 (或直接截图)
echo ============================================================
echo.
pause
