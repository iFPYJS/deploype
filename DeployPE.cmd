@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem --- forcibly clear SYSTEM_SIZE so a stale env var from a previous PE session
rem     (or from the WinPE shell) cannot force the manual "SYSTEM_SIZE=200"
rem     branch and cause "ERROR: disk too small for SYSTEM_SIZE=" on a small disk. ---
if defined SYSTEM_SIZE set "SYSTEM_SIZE="

rem --- version (passed by GUI; default if run standalone) ---
if not defined DP_VERSION set "DP_VERSION=v4.13a"

set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"

rem --- log file under TEMP (locale-independent, ASCII-only) ---
set "LOG_FILE=%TEMP%\DeployPE.log"
rem --- GUI passes an explicit log path so AHK and cmd watch the SAME file ---
if defined DP_LOG set "LOG_FILE=%DP_LOG%"
set "APPLY_LOG=%TEMP%\DeployPE.apply.log"
if defined DP_APPLY_LOG set "APPLY_LOG=%DP_APPLY_LOG%"
rem --- exitcode file: GUI passes an explicit path so AHK reads what cmd writes ---
set "EXITCODE_FILE=%TEMP%\DeployPE.exitcode"
if defined DP_EXITCODE_FILE (
    if not "!DP_EXITCODE_FILE!"=="" set "EXITCODE_FILE=!DP_EXITCODE_FILE!"
)
if "!EXITCODE_FILE!"=="" set "EXITCODE_FILE=%TEMP%\DeployPE.exitcode"
call :log "EXITCODE_FILE path: !EXITCODE_FILE! (DP_EXITCODE_FILE=!DP_EXITCODE_FILE!)"

call :log "==== DeployPE !DP_VERSION! start (build v2026.11.01-01) ===="
rem v4.0 P1.2: 记录部署总起始时间 (TOTAL_SEC = 结束时刻 - TOTAL_T0)
for /f %%t in ('powershell -NoProfile -Command "[int](Get-Date -UFormat '%%s')" 2^>nul') do set "TOTAL_T0=%%t"
echo. >nul
rem WORKAROUND: the echo above is REQUIRED. Several consecutive call :log lines at
rem the top of a script trigger a cmd.exe parser bug that re-executes the early body,
rem which would double-run the whole deployment (partition/apply/reboot twice). A
rem non-call statement between them breaks the chain. Do NOT remove it.
call :log "ScriptDir: %SCRIPT_DIR%"
echo. >nul
call :log "LogFile: %LOG_FILE%"
echo. >nul
call :log "ENV1: DP_GUI=%DP_GUI% DP_OS=%DP_OS% DP_DISK_INDEX=%DP_DISK_INDEX% DP_AUTO_REBOOT=%DP_AUTO_REBOOT%"
echo. >nul
call :log "ENV2: DP_USB_DRIVE=%DP_USB_DRIVE% DP_LOG=%DP_LOG% DP_COMPUTERNAME=%DP_COMPUTERNAME%"

rem ============================================================
rem 1) Read config.ini
rem ============================================================
set "OS=win10"
set "DISK_INDEX="
set "SYSTEM_SIZE="
set "CFG_SYSTEM_SIZE="
set "WIM_KEYWORD="
set "WIM_PATH="
set "WIMLIB="
set "AUTO_REBOOT=1"
set "REBOOT_DELAY=10"
set "CONFIRM_SECONDS=10"
call :read_config
rem --- single-instance lock, time-stamped so a STALE lock (left by a killed
rem     instance) does not permanently block the next run. Two concurrent
rem     DeployPE.cmd processes would interleave log writes AND race on
rem     diskpart/apply, so a fresh lock (<120s old) makes the second one exit.
rem     A lock older than 120s is assumed orphaned and removed. ---
set "LOCK_FILE=%TEMP%\DeployPE.lock"
set "_t=%TIME%"
set "_t=!_t: =0!"
for /f "tokens=1-3 delims=:." %%a in ("!_t!") do (
    set /a "_hh=1%%a-100"
    set /a "_mm=1%%b-100"
    set /a "_ss=1%%c-100"
)
set /a "_NOW_SEC=_hh*3600 + _mm*60 + _ss"
set "_LOCK_SEC=0"
if exist "%LOCK_FILE%" (
    set /p _LOCK_SEC=<"%LOCK_FILE%"
    if "!_LOCK_SEC!"=="" set "_LOCK_SEC=0"
    set /a "_AGE=_NOW_SEC - _LOCK_SEC"
    if !_AGE! lss 0 set /a "_AGE+=86400"
    if !_AGE! lss 120 (
        call :log "[DeployPE] Another instance is running (lock !_AGE!s old). Exiting."
        exit /b 0
    )
    del "%LOCK_FILE%" >nul 2>&1
    call :log "[DeployPE] Stale lock removed (age=!_AGE!s)."
)
> "%LOCK_FILE%" echo %_NOW_SEC%
rem --- GUI override (set by DeployPE_GUI.exe before launching) ---
if defined DP_OS           set "OS=!DP_OS!"
if /i "!OS!"=="win11" ( set "OS=win11" ) else ( set "OS=win10" )
rem --- GUI's OS choice must drive the WIM search keyword; discard any config.ini keyword/path that conflicts ---
if /i "!OS!"=="win11" (
    set "WIM_KEYWORD=Win11*.wim"
) else (
    set "WIM_KEYWORD=Win10*.wim"
)
set "WIM_PATH="
call :log "ENV3: DP_OS=!DP_OS! => OS=!OS! => WIM_KEYWORD=!WIM_KEYWORD! (config WIM_PATH/WIM_KEYWORD ignored when DP_OS is set)"
if defined DP_DISK_INDEX   set "DISK_INDEX=!DP_DISK_INDEX!"
if defined DP_AUTO_REBOOT  set "AUTO_REBOOT=!DP_AUTO_REBOOT!"
call :log "Config: OS=!OS! DISK_INDEX='!DISK_INDEX!' SYSTEM_SIZE=!CFG_SYSTEM_SIZE!"

rem --- locate the USB drive EARLY so the log can ALWAYS be dumped to it,
rem     even if the WIM is never found (log dump must not depend on it) ---
set "USB_DRIVE="
if defined DP_USB_DRIVE (
    if not "!DP_USB_DRIVE!"=="" (
        set "USB_DRIVE=!DP_USB_DRIVE!"
        call :log "USB drive from DP_USB_DRIVE: !USB_DRIVE!"
    ) else (
        call :log "WARN: DP_USB_DRIVE is empty"
    )
) else (
    call :log "WARN: DP_USB_DRIVE not defined (EnvSet may have failed)"
)
if not defined USB_DRIVE call :probe_usb_drive
if defined USB_DRIVE (
    call :log "USB/U-disk drive final: !USB_DRIVE!"
) else (
    call :log "WARN: USB_DRIVE still undefined after probe"
)
call :log "         WIM_KEYWORD='!WIM_KEYWORD!' WIM_PATH='!WIM_PATH!' WIMLIB='!WIMLIB!'"
echo. >nul
call :log "         AUTO_REBOOT=!AUTO_REBOOT! REBOOT_DELAY=!REBOOT_DELAY! CONFIRM_SECONDS=!CONFIRM_SECONDS!"

rem ============================================================
rem 2) Locate wimlib-imagex
rem ============================================================
call :locate_wimlib
if errorlevel 1 goto end_fail
call :log "WIMLIB: !WIMLIB!"

rem ============================================================
rem 3) Locate WIM
rem ============================================================
call :locate_wim
if errorlevel 1 goto end_fail
call :log "Using WIM: !WIM_PATH!"

rem ============================================================
rem 3.5) Detect firmware type (UEFI vs BIOS/Legacy)
rem ============================================================
call :detect_firmware

rem ============================================================
rem 4) Select target disk
rem ============================================================
call :select_disk
if errorlevel 1 goto end_fail
echo. >nul
call :log "Target disk: !DISK_INDEX! size=!DISK_SIZE_MB!MB !DISK_INFO!"
echo. >nul

rem ============================================================
rem 5) Safety gate (countdown + disk info)
rem ============================================================
call :safety_gate
if errorlevel 1 goto end_fail
echo. >nul

rem ============================================================
rem 6) Partition
rem ============================================================
call :partition
if errorlevel 1 goto end_fail
echo. >nul

rem ============================================================
rem 7) Apply WIM
rem ============================================================
call :apply_wim
if errorlevel 1 goto end_fail
echo. >nul

rem ============================================================
rem 7.5) Write unattend.xml so the deployed system skips OOBE and
rem      auto-logons as Administrator (no manual region/account clicks)
rem ============================================================
call :write_unattend
echo. >nul

rem ============================================================
rem 8) Fix boot (bcdboot)
rem ============================================================
call :fix_boot
if errorlevel 1 goto end_fail
echo. >nul

rem ============================================================
rem ============================================================
rem 8.6) Write DeployDone.flag IMMEDIATELY after boot is fixed, BEFORE
rem      set_fwbootnext / handing control back to the GUI.
rem      V4.13 fix: flag used to be written in :end_ok AFTER bcdedit
rem      {fwbootmgr} ops -- some UEFI firmwares hang/crash cmd around
rem      bcdedit so :end_ok (and the flag write) never ran; a re-entered
rem      PE then auto-reinstalled without the anti-loop popup.
rem ============================================================
call :write_deploy_done_flag
echo. >nul

rem 8.5) Ensure the reboot lands in the newly deployed Windows, not back
rem      into PE: firmware bootnext (bcdedit {fwbootmgr} bootsequence).
rem ============================================================
call :set_fwbootnext
echo. >nul

rem ============================================================
rem 9) Hand control back to the GUI for the 15-second reboot countdown
rem     instead of rebooting directly from the batch script. The GUI reads
rem     %EXITCODE_FILE% (DP_EXITCODE_FILE) and DP_AUTO_REBOOT to decide whether to
rem     show the countdown and which reboot method to use.
rem ============================================================
if /i "!AUTO_REBOOT!"=="1" (
    call :log "AUTO_REBOOT=1: handing control to GUI for 15-second countdown."
) else (
    call :log "AUTO_REBOOT=0: deploy done, manual reboot required."
)
echo. >nul
call :dump_log_to_usb
echo. >nul

:end_ok
call :log "==== DeployPE done (ok) ===="
rem V4.13: DeployDone.flag write moved to step 8.6 (right after fix_boot,
rem     before set_fwbootnext) so the anti-loop flag survives even if the
rem     cmd is cut short around the bcdedit/firmware steps.
call :log "Writing exit code 0 to !EXITCODE_FILE!"
echo 0 > "%EXITCODE_FILE%"
if defined USB_DRIVE (
    if exist "!USB_DRIVE!\" (
        echo 0 > "!USB_DRIVE!\DeployPE.exitcode"
        call :log "Fallback exit code 0 written to !USB_DRIVE!\DeployPE.exitcode"
    )
)
del "%LOCK_FILE%" >nul 2>&1
call :dump_log_to_usb
exit /b 0

:end_fail
call :log "==== DeployPE aborted ===="
echo. >nul
call :dump_log_to_usb
call :log "Writing exit code 1 to !EXITCODE_FILE!"
echo 1 > "%EXITCODE_FILE%"
if defined USB_DRIVE (
    if exist "!USB_DRIVE!\" (
        echo 1 > "!USB_DRIVE!\DeployPE.exitcode"
        call :log "Fallback exit code 1 written to !USB_DRIVE!\DeployPE.exitcode"
    )
)
del "%LOCK_FILE%" >nul 2>&1
if defined DP_GUI goto :eof
echo.
echo [DeployPE] Failed. Log: %LOG_FILE%
pause
exit /b 1

rem ============================================================
rem Subroutines
rem ============================================================

:log
echo [%date% %time:~0,-3%] %~1 >> "%LOG_FILE%"
exit /b 0

:read_config
if not exist "%SCRIPT_DIR%\config.ini" (
    call :log "WARN: config.ini not found, using defaults"
    goto :eof
)
for /f "usebackq tokens=1,* delims==" %%a in ("%SCRIPT_DIR%\config.ini") do (
    set "_K=%%a"
    set "_V=%%b"
    set "_K=!_K: =!"
    if not "!_K!"=="" if not "!_K:~0,1!"==";" (
        if /i "!_K!"=="OS"               set "OS=!_V!"
        if /i "!_K!"=="DISK_INDEX"       set "DISK_INDEX=!_V!"
        if /i "!_K!"=="SYSTEM_SIZE"      set "CFG_SYSTEM_SIZE=!_V!"
        if /i "!_K!"=="WIM_KEYWORD"      set "WIM_KEYWORD=!_V!"
        if /i "!_K!"=="WIM_PATH"         set "WIM_PATH=!_V!"
        if /i "!_K!"=="WIMLIB"           set "WIMLIB=!_V!"
        if /i "!_K!"=="AUTO_REBOOT"      set "AUTO_REBOOT=!_V!"
        if /i "!_K!"=="REBOOT_DELAY"     set "REBOOT_DELAY=!_V!"
        if /i "!_K!"=="CONFIRM_SECONDS"  set "CONFIRM_SECONDS=!_V!"
    )
)
goto :eof

:probe_usb_drive
rem --- The PE boot media carries a \FirPE\ folder; scan all drives for it.
rem     Works even when the WIM is not found, so the log can still be dumped. ---
set "USB_DRIVE="
for %%D in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
    if exist "%%D:\FirPE\" if not defined USB_DRIVE set "USB_DRIVE=%%D:"
)
if not defined USB_DRIVE call :log "WARN: no drive with \FirPE\ found (USB log dump unavailable)"
goto :eof

:locate_wimlib
if defined WIMLIB if exist "!WIMLIB!" goto :eof
if exist "%SCRIPT_DIR%\wimlib-imagex.exe" (
    set "WIMLIB=%SCRIPT_DIR%\wimlib-imagex.exe"
    goto :eof
)
call :log "ERROR: wimlib-imagex.exe not found"
echo. >nul
call :log "Place it beside this script or set WIMLIB= in config.ini"
exit /b 1
goto :eof

:locate_wim
if defined WIM_PATH if not "!WIM_PATH!"=="" if exist "!WIM_PATH!" (
    call :log "Using explicit WIM_PATH: !WIM_PATH!"
    for %%F in ("!WIM_PATH!") do set "WIM_NAME=%%~nxF"
    call :log "TARGET_IMAGE_NAME=!WIM_NAME!"
    goto :eof
)
set "_kw_ok=0"
if defined WIM_KEYWORD if not "!WIM_KEYWORD!"=="" set "_kw_ok=1"
if not "!_kw_ok!"=="1" (
    if /i "!OS!"=="win11" (
        set "WIM_KEYWORD=Win11*.wim"
    ) else (
        set "WIM_KEYWORD=Win10*.wim"
    )
)
call :log "Searching WIM: !WIM_KEYWORD!"
set "WIM_PATH="
rem Use dir /b to enumerate REAL files only; this avoids the batch wildcard trap
rem where a non-matching pattern is stored as a literal path.
for %%D in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
    if not defined WIM_PATH (
        for /f "delims=" %%F in ('dir /b /a:-d "%%D:\!WIM_KEYWORD!" 2^>nul') do (
            if not defined WIM_PATH set "WIM_PATH=%%D:\%%F"
        )
    )
)
if defined WIM_PATH (
    call :log "Found WIM at !WIM_PATH!"
    for %%F in ("!WIM_PATH!") do set "WIM_NAME=%%~nxF"
    call :log "TARGET_IMAGE_NAME=!WIM_NAME!"
)
if not defined WIM_PATH (
    call :log "ERROR: Cannot find WIM matching !WIM_KEYWORD!"
    echo. >nul
    call :log "Put the WIM in U-disk root or set WIM_PATH= in config.ini"
    exit /b 1
)
rem --- sanity check: chosen image should contain the expected OS keyword ---
if /i "!OS!"=="win11" (
    echo !WIM_NAME! | findstr /I /C:"Win11" >nul || call :log "WARN: OS=win11 but chosen WIM does not contain 'Win11': !WIM_NAME!"
) else (
    echo !WIM_NAME! | findstr /I /C:"Win10" >nul || call :log "WARN: OS=win10 but chosen WIM does not contain 'Win10': !WIM_NAME!"
)
rem --- derive USB/U-disk drive letter from WIM path (probing already done above) ---
if not defined USB_DRIVE set "USB_DRIVE=!WIM_PATH:~0,2!"
call :log "USB/U-disk drive: !USB_DRIVE!"
goto :eof

:detect_firmware
rem PE runs from either UEFI or Legacy/BIOS firmware. The target disk must be
rem partitioned to match the same firmware type, otherwise the machine will not
rem boot after deployment ("no bootable device").
rem   UEFI -> winload.efi exists under System32\boot
rem   BIOS -> only winload.exe exists (no winload.efi)
set "FIRMWARE=UEFI"
if not exist "%SystemRoot%\System32\boot\winload.efi" set "FIRMWARE=BIOS"
if /i "!FIRMWARE!"=="UEFI" (set "FIRMWARE_MODE=gpt") else (set "FIRMWARE_MODE=mbr")
call :log "Detected firmware type: !FIRMWARE! (partition table: !FIRMWARE_MODE!)"
goto :eof

:select_disk
rem --- enumerate disks first ---
> "%TEMP%\dp_input.txt" echo list disk
diskpart /s "%TEMP%\dp_input.txt" > "%TEMP%\dp_list.txt" 2>&1
call :log "Disk enumeration:"
type "%TEMP%\dp_list.txt"
type "%TEMP%\dp_list.txt" >> "%LOG_FILE%"

rem --- find the PE/boot/source disk (the disk that holds this script) and exclude it ---
call :get_boot_disk
echo. >nul
rem --- multi-source exclusion set (defense in depth; after the 128G-PE-wiped incident) ---
rem Exclude EVERY physical disk that hosts DeployPE.exe (SCRIPT_DIR), the WIM image
rem (WIM_PATH), or the USB boot media (USB_DRIVE). Each is resolved to its physical
rem disk number via diskpart; the UNION makes it nearly impossible for the running
rem PE disk to be picked as a target even if one source's lookup is wrong.
set "EXCLUDE_DISKS= "
call :exclude_add "!BOOT_DISK_IDX!"
echo. >nul
call :exclude_probe "!USB_DRIVE!"
echo. >nul
call :exclude_probe "!WIM_PATH:~0,2!"
echo. >nul
call :exclude_probe "!SCRIPT_DIR:~0,1!"
echo. >nul
call :log "EXCLUDE_DISKS=!EXCLUDE_DISKS!"
echo. >nul
if not defined BOOT_DISK_IDX (
    call :log "WARN: could not determine PE/boot disk; will NOT auto-pick (fail closed)."
    set "_NO_BOOT_EXCLUDE=1"
) else (
    set "_NO_BOOT_EXCLUDE="
)

rem --- also exclude the WinPE RAM virtual disk (usually X:) if it appears as a disk ---
call :get_ram_disk

set "_BEST_IDX="
set "_BEST_SIZE_MB=0"
set "DISK_INFO="
set "DISK_SIZE_MB=0"

if defined DISK_INDEX if not "!DISK_INDEX!"=="" (
    if "!DISK_INDEX!"=="!BOOT_DISK_IDX!" (
        call :log "ERROR: DISK_INDEX=!DISK_INDEX! is the PE/boot disk; refusing to wipe it."
        exit /b 1
    )
    if "!DISK_INDEX!"=="!RAM_DISK_IDX!" (
        call :log "ERROR: DISK_INDEX=!DISK_INDEX! is the WinPE RAM virtual disk; refusing."
        exit /b 1
    )
    call :lookup_disk "!DISK_INDEX!"
    if "!DISK_SIZE_MB!"=="0" (
        call :log "ERROR: DISK_INDEX=!DISK_INDEX! not found or not Online"
        exit /b 1
    )
    goto :eof
)

if defined _NO_BOOT_EXCLUDE (
    call :log "ERROR: auto-pick disabled because PE/boot disk could not be identified."
echo. >nul
    call :log "Set DISK_INDEX=<target disk number> in config.ini to proceed safely."
    exit /b 1
)

rem v3.1 P2.1: 探测每块盘性能(接口代际), 供同容量冲突决胜; PE 不支持时 dp_perf.txt 为空, 退化为纯容量优先
set "DP_PERF_FILE=%TEMP%\dp_perf.txt"
if exist "%SCRIPT_DIR%\dp_perf_probe.ps1" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%\dp_perf_probe.ps1" > "%DP_PERF_FILE%" 2>nul
)
rem --- auto-pick: prefer SSD (NVMe / SATA SSD) over HDD; among SSDs the SMALLER
rem capacity wins (tie -> NVMe); among HDD/unknown the LARGER wins (legacy).
rem Always excludes the PE/boot disk, the WinPE RAM disk, and disks < 32 GB.
rem Kept consistent with the GUI selector (DiskBetter in DeployPE_GUI).
for /f "tokens=1-8" %%a in ('findstr /r /c:"[0-9][0-9]* [A-Z]" "%TEMP%\dp_list.txt"') do (
    set "_idx=%%b"
    set "_size_num=%%d"
    set "_size_unit=%%e"
    set /a "_size_mb=0"
    if /i "!_size_unit!"=="GB" set /a "_size_mb=!_size_num!*1024"
    if /i "!_size_unit!"=="MB" set /a "_size_mb=!_size_num!"
    if /i "!_size_unit!"=="TB" set /a "_size_mb=!_size_num!*1048576"
    if /i "!_size_unit!"=="KB" set /a "_size_mb=!_size_num!/1024"
    if /i "!_size_unit!"=="B"  set /a "_size_mb=!_size_num!/1048576"
    if "!_idx!"=="!BOOT_DISK_IDX!" (
        echo   Disk !_idx!: skipped (PE/boot disk)
        echo [%date% %time:~0,-3%]   Disk !_idx!: skipped (PE/boot disk) >> "%LOG_FILE%"
    ) else if "!EXCLUDE_DISKS: !_idx! =!" neq "!EXCLUDE_DISKS!" (
        echo   Disk !_idx!: skipped (excluded: DeployPE/WIM/USB disk)
        echo [%date% %time:~0,-3%]   Disk !_idx!: skipped (excluded: DeployPE/WIM/USB disk) >> "%LOG_FILE%"
    ) else if "!_idx!"=="!RAM_DISK_IDX!" (
        echo   Disk !_idx!: skipped (WinPE RAM virtual disk)
        echo [%date% %time:~0,-3%]   Disk !_idx!: skipped (WinPE RAM virtual disk) >> "%LOG_FILE%"
    ) else if !_size_mb! lss 32768 (
        echo   Disk !_idx!: !_size_num! !_size_unit! skipped (^<32GB, likely PE boot partition / too small for Windows)
        echo [%date% %time:~0,-3%]   Disk !_idx!: !_size_num! !_size_unit! skipped (^<32GB) >> "%LOG_FILE%"
    ) else if not defined _BEST_IDX (
        set "_BEST_SIZE_MB=!_size_mb!"
        set "_BEST_IDX=!_idx!"
    ) else (
        call :perf_score "!_idx!" _cur
        call :perf_score "!_BEST_IDX!" _best
        set "_cur_tier=0"
        if !_cur! geq 2 set "_cur_tier=1"
        set "_best_tier=0"
        if !_best! geq 2 set "_best_tier=1"
        if !_cur_tier! gtr !_best_tier! (
            set "_BEST_SIZE_MB=!_size_mb!"
            set "_BEST_IDX=!_idx!"
        ) else if !_cur_tier! equ !_best_tier! (
            if !_cur_tier! equ 1 (
                if !_size_mb! lss !_BEST_SIZE_MB! (
                    set "_BEST_SIZE_MB=!_size_mb!"
                    set "_BEST_IDX=!_idx!"
                ) else if !_size_mb! equ !_BEST_SIZE_MB! (
                    if !_cur! gtr !_best! (
                        set "_BEST_SIZE_MB=!_size_mb!"
                        set "_BEST_IDX=!_idx!"
                    )
                )
            ) else (
                if !_size_mb! gtr !_BEST_SIZE_MB! (
                    set "_BEST_SIZE_MB=!_size_mb!"
                    set "_BEST_IDX=!_idx!"
                )
            )
        )
    )
)

if not defined _BEST_IDX (
    call :log "ERROR: No suitable target disk found (excluding PE/boot disk !BOOT_DISK_IDX!, RAM disk !RAM_DISK_IDX!, <10GB)"
echo. >nul
    call :log "Set DISK_INDEX= manually in config.ini, or check the target disk is Online and >=10GB."
    exit /b 1
)
set "DISK_INDEX=!_BEST_IDX!"
set "DISK_SIZE_MB=!_BEST_SIZE_MB!"
call :perf_score "!_BEST_IDX!" _BEST_PERF
set "DISK_PERF_SCORE=!_BEST_PERF!"
call :lookup_disk "!DISK_INDEX!"
goto :eof

:perf_score
rem %~1 = disk index, %~2 = 输出变量名; 从 DP_PERF_FILE 取性能分(默认 1)
set "_ps_idx=%~1"
set "%~2=1"
if not exist "%DP_PERF_FILE%" goto :eof
for /f "tokens=1,2" %%a in ('findstr /b /c:"%_ps_idx% " "%DP_PERF_FILE%"') do (
    if "%%a"=="%_ps_idx%" set "%~2=%%b"
)
goto :eof

:get_boot_disk
rem Determine the physical disk index that hosts this script (the PE/USB boot
rem media). We must never wipe the disk we are running from. The script lives on
rem the U-disk, so its drive letter maps back to the boot disk via diskpart.
set "BOOT_DISK_IDX="
set "_sd="
if defined USB_DRIVE set "_sd=%USB_DRIVE%"
if not defined _sd set "_sd=%SCRIPT_DIR%"
if not "!_sd!"=="" set "_sd=!_sd:~0,1!"
if "!_sd!"=="" (
    call :log "WARN: cannot determine script drive; boot-disk exclusion disabled"
    goto :eof
)
> "%TEMP%\dp_boot.txt" echo select volume !_sd!
>> "%TEMP%\dp_boot.txt" echo detail disk
diskpart /s "%TEMP%\dp_boot.txt" > "%TEMP%\dp_boot_out.txt" 2>&1
for /f "tokens=1-8" %%a in ('findstr /r /c:"[0-9][0-9]* [A-Z]" "%TEMP%\dp_boot_out.txt"') do (
    if not defined BOOT_DISK_IDX set "BOOT_DISK_IDX=%%b"
)
    call :log "PE/boot/source disk (script on !_sd!:): !BOOT_DISK_IDX!"
goto :eof

:exclude_add
rem %~1 = disk index; add to EXCLUDE_DISKS with space padding (dedup)
if "%~1"=="" goto :eof
if "!EXCLUDE_DISKS: %~1 =!" neq "!EXCLUDE_DISKS!" goto :eof
set "EXCLUDE_DISKS=!EXCLUDE_DISKS!%~1 "
goto :eof

:exclude_probe
rem %~1 = drive letter (with or without colon); resolve its physical disk and add to EXCLUDE_DISKS
set "_l=%~1"
if "!_l!"=="" goto :eof
if "!_l:~1,1!"==":" set "_l=!_l:~0,1!"
if "!_l!"=="" goto :eof
>"%TEMP%\dp_exc.txt" echo select volume !_l!
>>"%TEMP%\dp_exc.txt" echo detail disk
diskpart /s "%TEMP%\dp_exc.txt" > "%TEMP%\dp_exc_out.txt" 2>&1
for /f "tokens=1-8" %%a in ('findstr /r /c:"[0-9][0-9]* [A-Z]" "%TEMP%\dp_exc_out.txt"') do (
    call :log "exclude_probe(!_l!): disk=%%b"
    call :exclude_add "%%b"
)
goto :eof

:get_ram_disk
rem Exclude the WinPE RAM virtual disk (usually X:). On some PE builds it shows
rem up as a disk in diskpart and, being large, would otherwise be auto-picked as
rem the "largest" target. We map X: to its disk number the same way as the boot
rem disk. If X: is not backed by a disk, RAM_DISK_IDX stays empty (harmless).
set "RAM_DISK_IDX="
> "%TEMP%\dp_ram.txt" echo select volume X
>> "%TEMP%\dp_ram.txt" echo detail disk
diskpart /s "%TEMP%\dp_ram.txt" > "%TEMP%\dp_ram_out.txt" 2>&1
for /f "tokens=1-8" %%a in ('findstr /r /c:"[0-9][0-9]* [A-Z]" "%TEMP%\dp_ram_out.txt"') do (
    if not defined RAM_DISK_IDX set "RAM_DISK_IDX=%%b"
)
call :log "WinPE RAM virtual disk (X:): !RAM_DISK_IDX!"
goto :eof

:lookup_disk
rem %~1 = disk index, sets DISK_INFO and DISK_SIZE_MB
rem Use universal regex: size column always has "<digits> <unit>" form.
set "_d=%~1"
for /f "tokens=1-8" %%a in ('findstr /r /c:"[0-9][0-9]* [A-Z]" "%TEMP%\dp_list.txt"') do (
    set "_idx=%%b"
    set "_size_num=%%d"
    set "_size_unit=%%e"
    if "!_idx!"=="!_d!" (
        set "DISK_INFO=%%a %%b %%c %%d %%e"
        set /a "DISK_SIZE_MB=0"
        if /i "!_size_unit!"=="GB" set /a "DISK_SIZE_MB=!_size_num!*1024"
        if /i "!_size_unit!"=="MB" set /a "DISK_SIZE_MB=!_size_num!"
        if /i "!_size_unit!"=="TB" set /a "DISK_SIZE_MB=!_size_num!*1048576"
    )
)
goto :eof

:safety_gate
rem --- skip interactive gate when launched by the GUI (it confirms itself) ---
if defined DP_GUI if /i "!DP_GUI!"=="1" (
    call :log "Safety gate skipped (launched by GUI)"
    goto :eof
)
if !CONFIRM_SECONDS! leq 0 (
    call :log "Confirm skipped (CONFIRM_SECONDS=0)"
    goto :eof
)
echo.
echo ============================================================
echo  DISK LIST  (PE/boot disk = !BOOT_DISK_IDX!, will be SKIPPED)
echo ------------------------------------------------------------
type "%TEMP%\dp_list.txt"
echo ------------------------------------------------------------
echo  TARGET DISK SUMMARY  (THIS DISK WILL BE WIPED)
echo ------------------------------------------------------------
echo  Disk Index : !DISK_INDEX!
echo  Size (MB)  : !DISK_SIZE_MB!
echo  Info       : !DISK_INFO!
echo ------------------------------------------------------------
echo  WARNING: ALL DATA ON THIS DISK WILL BE WIPED.
echo  Ctrl+C in this window (or close it) to CANCEL.
echo  Otherwise will auto-continue in !CONFIRM_SECONDS! seconds.
echo ============================================================
echo.
set /a "_secs=!CONFIRM_SECONDS!"
:safety_loop
if !_secs! leq 0 goto :eof
echo  Auto-continuing in !_secs! second(s)... (Ctrl+C to abort)
ping -n 2 127.0.0.1 >nul
set /a "_secs-=1"
goto safety_loop

:partition
rem --- warn if disk already has partitions ---
> "%TEMP%\dp_input.txt" echo select disk !DISK_INDEX!
>>"%TEMP%\dp_input.txt" echo list partition
diskpart /s "%TEMP%\dp_input.txt" > "%TEMP%\dp_part.txt" 2>&1
findstr /r /c:"Partition [0-9]" "%TEMP%\dp_part.txt" >nul && (
    call :log "WARN: Disk !DISK_INDEX! already has partitions; they will be wiped."
)

rem --- decide partition layout by capacity ---
set "ESP_MB=300"
set "MSR_MB=16"
rem --- sanity: DISK_SIZE_MB must be a positive number. If it is empty/zero
rem     (can happen with a stale dp_list.txt left by an aborted earlier run,
rem     which makes lookup_disk find nothing), re-derive it from dp_list.txt
rem     BEFORE we pick a partition layout -- otherwise a large disk would be
rem     mis-laid-out (wrong System/Data sizes). Never proceed blind. ---
if not defined DISK_SIZE_MB set "DISK_SIZE_MB=0"
if !DISK_SIZE_MB! lss 1 (
    call :log "WARN: DISK_SIZE_MB empty/zero in :partition; re-deriving from dp_list.txt"
echo. >nul
    call :lookup_disk "!DISK_INDEX!"
)
if !DISK_SIZE_MB! lss 1 (
    call :log "ERROR: cannot determine target disk size; aborting to avoid wrong layout"
    exit /b 1
)
set "TOTAL_MB=!DISK_SIZE_MB!"
rem --- force TOTAL_MB to a pure number. In the trimmed WinPE cmd.exe the value
rem     inherited from DISK_SIZE_MB can carry trailing whitespace/CR; with that,
rem     `if !TOTAL_MB! leq 262144` falls back to STRING comparison and a 40GB disk
rem     (40960) ends up on the >1TB arm (SYS_MB=307208). set /a parses strictly
rem     and strips the junk so the numeric buckets below behave. ---
set /a "TOTAL_MB=!TOTAL_MB!"
call :log "Disk size: !TOTAL_MB! MB"

set "SYS_MB=0"
set "DATA_COUNT=0"

rem --- NOTE: manual SYSTEM_SIZE override (from config.ini or env) is INTENTIONALLY
rem     disabled. The user requires the auto rule (<=256G single, 256-512G 200G,
rem     512-1T 300G, >1T 300G+Data+Data2). Earlier branches honouring CFG_SYSTEM_SIZE
rem     were removed because (a) a stale SYSTEM_SIZE=200 env var from a previous
rem     WinPE session kept firing the manual branch on small disks, and (b) even
rem     after isolating it to config.ini, the value was silently getting into
rem     the runtime config from somewhere outside DeployPE's control, putting the
rem     40GB test disk on the 300G arm. Force auto unconditionally. ---

rem --- auto bucket: separate single-line `if` + goto (no nested else-if chain,
rem     which proved unreliable under the trimmed WinPE cmd) ---
set "SYS_MB=0"
set "DATA_COUNT=0"
if !TOTAL_MB! leq 262144 goto :auto_1
if !TOTAL_MB! leq 524288 goto :auto_2
if !TOTAL_MB! leq 1048576 goto :auto_3
goto :auto_4

:auto_1
set "SYS_MB=0"
set "DATA_COUNT=0"
goto :do_partition

:auto_2
rem 200 GiB + 8MB headroom so Windows shows a clean "200 GB" (not 199 GB)
set "SYS_MB=204808"
set "DATA_COUNT=1"
goto :do_partition

:auto_3
rem 300 GiB + 8MB headroom so Windows shows a clean "300 GB"
set "SYS_MB=307208"
set "DATA_COUNT=1"
goto :do_partition

:auto_4
set "SYS_MB=307208"
set "DATA_COUNT=2"
goto :do_partition

:do_partition
if /i "!FIRMWARE!"=="BIOS" (
    set /a "_remain=TOTAL_MB"
) else (
    set /a "_remain=TOTAL_MB-ESP_MB-MSR_MB"
)
if !SYS_MB! gtr 0 (
    set /a "_remain=!_remain!-SYS_MB"
    if !_remain! leq 0 (
        call :log "ERROR: disk too small (auto-rule bug? SYS_MB=!SYS_MB! _remain=!_remain! TOTAL_MB=!TOTAL_MB!)"
        exit /b 1
    )
)
if !DATA_COUNT!==2 (
    set /a "_half=!_remain!/2"
    if !_half! leq 1024 (
        call :log "WARN: not enough space for 2 data partitions, falling back to 1"
        set "DATA_COUNT=1"
    )
)

rem --- write diskpart script (with explicit letter assignments) ---
rem     Use letters Y/Z/V/U -- rarely taken by PE (X is PE's boot drive).
set "DP=%TEMP%\deploype_dp.txt"
>  "!DP!" echo select disk !DISK_INDEX!
rem --- Free the letters we are about to assign, in case a previous run left them mounted.
rem     CRITICAL: only emit 'select volume X' for letters that actually exist.
rem     'select volume Y' FAILS when Y: does not exist, and diskpart then stops
rem     processing the rest of the script (clean is never reached), leaving the
rem     target disk untouched with old partitions intact (which then makes
rem     resolve_letters fall back to the OLD Windows partition and apply_wim fail).
rem     Guarding with 'if exist "%%V:\"' keeps the script clean on fresh disks. ---
for %%V in (Y Z V U) do (
    if exist "%%V:\" (
        >> "!DP!" echo select volume %%V
        >> "!DP!" echo remove letter=%%V noerr
    )
)
>> "!DP!" echo select disk !DISK_INDEX!
>> "!DP!" echo clean
>> "!DP!" echo convert !FIRMWARE_MODE!
if /i "!FIRMWARE!"=="UEFI" (
    >> "!DP!" echo create partition efi size=!ESP_MB!
    >> "!DP!" echo format quick fs=fat32 label=System
    >> "!DP!" echo assign letter=Y
    >> "!DP!" echo create partition msr size=!MSR_MB!
)
if !SYS_MB! gtr 0 (
    >> "!DP!" echo create partition primary size=!SYS_MB!
) else (
    >> "!DP!" echo create partition primary
)
>> "!DP!" echo format quick fs=ntfs
if /i "!FIRMWARE!"=="BIOS" (
    >> "!DP!" echo active
)
>> "!DP!" echo assign letter=Z
if !DATA_COUNT!==1 (
    >> "!DP!" echo create partition primary
    >> "!DP!" echo format quick fs=ntfs
    >> "!DP!" echo assign letter=V
)
if !DATA_COUNT!==2 (
    set /a "_half=(_remain)/2"
    >> "!DP!" echo create partition primary size=!_half!
    >> "!DP!" echo format quick fs=ntfs
    >> "!DP!" echo assign letter=V
    >> "!DP!" echo create partition primary
    >> "!DP!" echo format quick fs=ntfs
    >> "!DP!" echo assign letter=U
)

call :log "Diskpart script:"
type "!DP!"
type "!DP!" >> "%LOG_FILE%"

for %%F in ("!DP!") do set "_DP_SIZE=%%~zF"
call :log "Diskpart script size: !_DP_SIZE! bytes"
if !_DP_SIZE! leq 4 (
    call :log "ERROR: diskpart script is empty"
    exit /b 1
)

call :log "Running diskpart..."
diskpart /s "!DP!" > "%TEMP%\dp_out.txt" 2>&1
type "%TEMP%\dp_out.txt"
type "%TEMP%\dp_out.txt" >> "%LOG_FILE%"
if errorlevel 1 (
    call :log "ERROR: diskpart failed (see output above)"
    exit /b 1
)
call :log "diskpart done."

call :resolve_letters
if not defined WIN_LTR (
    call :log "ERROR: cannot resolve Windows drive letter"
    exit /b 1
)
if /i not "!FIRMWARE!"=="BIOS" (
    if not defined ESP_LTR (
        call :log "ERROR: cannot resolve ESP drive letter"
        exit /b 1
    )
)
goto :eof

:resolve_letters
rem --- Letters are assigned explicitly in the diskpart script:
rem     Y = ESP,  Z = Windows,  V = Data,  U = Data2
rem     No parsing needed; just verify the drives are mounted.
if /i "!FIRMWARE!"=="BIOS" (set "ESP_LTR=") else (set "ESP_LTR=Y:")
set "WIN_LTR=Z:"
set "DATA1_LTR=V:"
set "DATA2_LTR=U:"
set "_MISSING="
if /i not "!FIRMWARE!"=="BIOS" (
    if not exist "!ESP_LTR!\" set "_MISSING=!_MISSING! ESP(!ESP_LTR!)"
)
if not exist "!WIN_LTR!\" set "_MISSING=!_MISSING! Win(!WIN_LTR!)"
if !DATA_COUNT! geq 1 (
    if not exist "!DATA1_LTR!\" set "_MISSING=!_MISSING! Data(!DATA1_LTR!)"
)
if !DATA_COUNT! geq 2 (
    if not exist "!DATA2_LTR!\" set "_MISSING=!_MISSING! Data2(!DATA2_LTR!)"
)
if defined _MISSING (
    call :log "ERROR: assigned drives not mounted:!_MISSING!"
echo. >nul
    call :log "       (diskpart may have used different letters if Y/Z/V/U were taken)"
    rem --- fallback: scan all drives and match by label (vol command works even in zh-CN PE) ---
    set "ESP_LTR="
    set "WIN_LTR="
    set "DATA1_LTR="
    set "DATA2_LTR="
    set "_matched_data2="
    for %%L in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
        if exist "%%L:\" (
            vol %%L: > "%TEMP%\vol_l.txt" 2>nul
            findstr /i "System" "%TEMP%\vol_l.txt" >nul 2>&1 && (
                if /i not "!FIRMWARE!"=="BIOS" (
                    if not defined ESP_LTR set "ESP_LTR=%%L:"
                )
            )
            findstr /i "Windows" "%TEMP%\vol_l.txt" >nul 2>&1 && (
                if not defined WIN_LTR set "WIN_LTR=%%L:"
            )
            findstr /i "Data2" "%TEMP%\vol_l.txt" >nul 2>&1 && (
                set "DATA2_LTR=%%L:"
                set "_matched_data2=1"
            )
            findstr /i "Data" "%TEMP%\vol_l.txt" >nul 2>&1 && (
                if not defined _matched_data2 (
                    if not defined DATA1_LTR set "DATA1_LTR=%%L:"
                )
            )
            set "_matched_data2="
        )
    )
    del "%TEMP%\vol_l.txt" >nul 2>&1
)
call :log "Letters: ESP=!ESP_LTR! Windows=!WIN_LTR! Data=!DATA1_LTR! Data2=!DATA2_LTR!"
call :log "TARGET_DISK_LETTERS=!WIN_LTR!"
goto :eof

:apply_wim
call :log "Applying WIM to !WIN_LTR!\ ..."
rem v3.1 P3: apply 计时(供性能统计日志)
for /f %%t in ('powershell -NoProfile -Command "[int](Get-Date -UFormat '%%s')" 2^>nul') do set "APPLY_T0=%%t"
rem CRITICAL: do NOT use "!WIN_LTR!\" (trailing backslash inside quotes).
rem Windows CommandLineToArgvW parses \" as an escaped quote, so wimlib would
rem receive 'Z:"' instead of 'Z:\' and fail with STATUS_OBJECT_NAME_INVALID
rem (c0000033). Use "!WIN_LTR!" without the trailing backslash -- wimlib apply
rem extracts to the root of the target directory either way.
rem V1.69: 头失原 2 ( 3 纬)U 潭取偶/瞬时 IO 约沙晒,
rem        路; 3 失懿 exit 1(全路斩)每志杉
set /a "APPLY_TRY=1"
:apply_retry
call :log "WIM apply attempt !APPLY_TRY!..."
"!WIMLIB!" apply "!WIM_PATH!" 1 "!WIN_LTR!" >> "%APPLY_LOG%" 2>&1
if not errorlevel 1 (
    call :log "WIM applied."
    for /f %%t in ('powershell -NoProfile -Command "[int](Get-Date -UFormat '%%s')" 2^>nul') do set "APPLY_T1=%%t"
    set /a "APPLY_SEC=APPLY_T1-APPLY_T0" 2>nul || set "APPLY_SEC=0"
    call :log "PERF_APPLY_SEC=!APPLY_SEC!"
    goto :eof
)
if !APPLY_TRY! geq 3 (
    call :log "ERROR: wimlib apply failed after 3 attempts (last exit=!errorlevel!)"
    exit /b 1
)
set /a "APPLY_TRY+=1"
call :log "WARN: wimlib apply attempt !APPLY_TRY! failed (exit=!errorlevel!), retrying in 2s..."
rem 莸却 U  IO 指
ping -n 3 127.0.0.1 >nul
goto apply_retry

:gen_computername
rem --- prefer name passed by the GUI (DP_COMPUTERNAME); fall back to local RNG ---
if defined DP_COMPUTERNAME if not "!DP_COMPUTERNAME!"=="" (
    set "COMPUTER_NAME=!DP_COMPUTERNAME!"
    goto :eof
)
rem --- fallback: generate "PC-DIY" + 6 chars (A-Z, 0-9) random name ---
set "ALNUM=ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
set "SUF="
set "_I=0"
:gen_loop
if !_I! GEQ 6 goto gen_end
set /a "_R=!RANDOM! %% 36"
call set "SUF=!SUF!%%ALNUM:~!_R!,1%%"
set /a "_I+=1"
goto gen_loop
:gen_end
set "COMPUTER_NAME=PC-DIY!SUF!"
goto :eof

:write_unattend
call :log "Writing unattend.xml (silent OOBE + auto-logon Administrator)..."
set "TPL=%SCRIPT_DIR%\unattend.template.xml"
if not exist "!TPL!" (
    call :log "WARN: unattend.template.xml missing at !TPL!; skip unattend"
    goto :eof
)
call :gen_computername
echo. >nul
call :log "Generated computer name: !COMPUTER_NAME!"
set "PANTHER=!WIN_LTR!\Windows\Panther\Unattend"
if not exist "!PANTHER!" mkdir "!PANTHER!"
if not exist "!PANTHER!" (
    call :log "ERROR: cannot create !PANTHER!; skip unattend"
    goto :eof
)
(
  for /f "usebackq delims=" %%L in ("!TPL!") do (
    set "LINE=%%L"
    setlocal enabledelayedexpansion
    set "LINE=!LINE:__COMPUTERNAME__=%COMPUTER_NAME%!"
    echo(!LINE!
    endlocal
  )
) > "!PANTHER!\unattend.xml"
if not exist "!PANTHER!\unattend.xml" (
    call :log "ERROR: failed to write unattend.xml; skip"
    goto :eof
)
rem --- also place copies at the alternate Panther location and C:\ root that Windows scans ---
copy /y "!PANTHER!\unattend.xml" "!WIN_LTR!\Windows\Panther\unattend.xml" >nul 2>&1
copy /y "!PANTHER!\unattend.xml" "!WIN_LTR!\unattend.xml" >nul 2>&1
rem --- diagnostics: confirm substitution + sizes so a missing-skip is traceable in the log ---
for %%F in ("!PANTHER!\unattend.xml" "!WIN_LTR!\Windows\Panther\unattend.xml" "!WIN_LTR!\unattend.xml") do (
    if exist %%F (
        set "_SZ=%%~zF"
        call :log "unattend copy OK: %%F (!_SZ! bytes)"
    ) else (
        call :log "WARN: unattend copy MISSING: %%F"
    )
)
findstr /c:"__COMPUTERNAME__" "!PANTHER!\unattend.xml" >nul 2>&1
if not errorlevel 1 (
    call :log "WARN: placeholder __COMPUTERNAME__ still present in unattend.xml -> substitution failed"
) else (
    call :log "unattend substitution OK (no placeholder left)"
)

rem --- Offline registry OOBE skip fallback (works even if unattend.xml is ignored) ---
rem Load the deployed system's SOFTWARE hive and force-skip OOBE.
call :log "Loading offline SOFTWARE hive for OOBE skip..."
reg load HKLM\DeploySOFT "!WIN_LTR!\Windows\System32\config\SOFTWARE" >nul 2>&1
if errorlevel 1 (
    call :log "WARN: failed to load offline SOFTWARE hive (may already be loaded or missing)"
) else (
    reg add HKLM\DeploySOFT\Microsoft\Windows\CurrentVersion\OOBE /v SkipMachineOOBE /t REG_DWORD /d 1 /f >nul 2>&1
    call :log "Offline registry: SkipMachineOOBE=1"
    reg add HKLM\DeploySOFT\Microsoft\Windows\CurrentVersion\OOBE /v SkipUserOOBE /t REG_DWORD /d 1 /f >nul 2>&1
    call :log "Offline registry: SkipUserOOBE=1"
    reg add HKLM\DeploySOFT\Microsoft\Windows\CurrentVersion\OOBE /v HideEULAPage /t REG_DWORD /d 1 /f >nul 2>&1
    call :log "Offline registry: HideEULAPage=1"
    reg unload HKLM\DeploySOFT >nul 2>&1
    call :log "Offline SOFTWARE hive unloaded"
)

rem --- Offline registry: show "This PC" desktop icon for the default user profile.
rem     Modifying the Default user NTUSER.DAT makes the setting inherited by
rem     every new account (including Administrator on first logon), which is
rem     more reliable than FirstLogonCommands alone.
if exist "!WIN_LTR!\Users\Default\NTUSER.DAT" (
    call :log "Loading Default user NTUSER.DAT for desktop icon settings..."
    reg load HKLM\DeployNTUSER "!WIN_LTR!\Users\Default\NTUSER.DAT" >nul 2>&1
    if errorlevel 1 (
        call :log "WARN: failed to load Default user NTUSER.DAT"
    ) else (
        reg add "HKLM\DeployNTUSER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel" /v "{20D04FE0-3AEA-1069-A2D8-08002B30309D}" /t REG_DWORD /d 0 /f >nul 2>&1
        reg add "HKLM\DeployNTUSER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu" /v "{20D04FE0-3AEA-1069-A2D8-08002B30309D}" /t REG_DWORD /d 0 /f >nul 2>&1
        reg unload HKLM\DeployNTUSER >nul 2>&1
        call :log "Offline registry: This PC icon enabled in Default user profile"
    )
) else (
    call :log "WARN: Default user NTUSER.DAT not found; This PC icon may not appear"
)

goto :eof

:fix_boot
if /i "!FIRMWARE!"=="BIOS" (
    call :log "Fixing boot via bcdboot (BIOS/MBR)..."
    bcdboot "!WIN_LTR!\Windows" /l zh-cn /f BIOS >> "%LOG_FILE%" 2>&1
    if exist "%SystemRoot%\System32\bootsect.exe" (
        call :log "Writing MBR boot code via bootsect..."
        bootsect /nt60 !WIN_LTR! /mbr >> "%LOG_FILE%" 2>&1
    ) else (
        call :log "bootsect.exe not present; relying on bcdboot for MBR boot code"
    )
) else (
    call :log "Fixing boot via bcdboot (UEFI/GPT)..."
    bcdboot "!WIN_LTR!\Windows" /s "!ESP_LTR!" /f UEFI /l zh-cn >> "%LOG_FILE%" 2>&1
)
if errorlevel 1 (
    call :log "ERROR: bcdboot failed (exit=!errorlevel!)"
    exit /b 1
)
rem --- UEFI fallback bootx64.efi: bcdboot registers a Windows Boot Manager
rem     entry in the firmware NVRAM but does NOT create \EFI\Boot\bootx64.efi.
rem     VMware's virtual UEFI (and many real boards) do not keep NVRAM entries,
rem     so after reboot the firmware finds no bootable loader ("No Media" /
rem     "No compatible bootloader"). Copying bootmgfw.efi to \EFI\Boot\bootx64.efi
rem     gives the ESP a firmware fallback path that always boots. ---
if /i "!FIRMWARE!"=="UEFI" (
    if not exist "!ESP_LTR!\EFI\"      mkdir "!ESP_LTR!\EFI\"
    if not exist "!ESP_LTR!\EFI\Boot\" mkdir "!ESP_LTR!\EFI\Boot\"
    copy /y "!WIN_LTR!\Windows\Boot\EFI\bootmgfw.efi" "!ESP_LTR!\EFI\Boot\bootx64.efi" >nul 2>&1
    if exist "!ESP_LTR!\EFI\Boot\bootx64.efi" (
        call :log "UEFI fallback bootx64.efi installed to !ESP_LTR!\EFI\Boot\bootx64.efi"
    ) else (
        call :log "WARN: failed to install UEFI fallback bootx64.efi (mkdir or copy failed)"
    )
)
rem --- verify the boot files actually exist, otherwise the machine won't boot ---
if /i "!FIRMWARE!"=="BIOS" (
    if not exist "!WIN_LTR!\bootmgr" (
        call :log "ERROR: bootmgr not found on !WIN_LTR! after bcdboot"
        exit /b 1
    )
) else (
    if not exist "!ESP_LTR!\EFI\Microsoft\Boot\bootmgfw.efi" (
        call :log "ERROR: bootmgfw.efi not found on !ESP_LTR! after bcdboot"
        exit /b 1
    )
)
call :log "Boot fixed and verified."
goto :eof

:write_deploy_done_flag
rem --- write DeployDone.flag so a re-entered PE detects today's install and
rem     refuses to auto-reinstall (anti-loop). V2.5: also write the Windows
rem     partition root as redundancy, because some PEs mount the ESP read-only
rem     and the ESP write silently fails. AHK scans C..Z roots. ---
set "FLAG_TARGET=!ESP_LTR!"
if not defined FLAG_TARGET (
    for %%L in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
        if not defined FLAG_TARGET (
            if exist "%%L:\EFI\Microsoft\Boot\BCD" set "FLAG_TARGET=%%L:"
        )
    )
)
for /f "tokens=1-3 delims=/- " %%a in ("%date%") do (
    set "F_YY=%%a" & set "F_MM=%%b" & set "F_DD=%%c"
)
if not defined F_YY set "F_YY=%date:~0,4%"
if not defined F_MM set "F_MM=%date:~5,2%"
if not defined F_DD set "F_DD=%date:~8,2%"
if !F_YY! lss 100 (
    set "TMP=!F_YY!" & set "F_YY=!F_DD!" & set "F_DD=!TMP!"
)
rem V4.12: 兼容美式 MM/DD/YYYY 日期格式——tokens 解析后 F_MM 实为"日"(>12),
rem         交换 F_MM/F_DD 使其恢复 YYYY-MM-DD, 否则 flag 日期写错 → AHK 判"old"不弹窗
if !F_MM! gtr 12 (
    set "TMP=!F_MM!" & set "F_MM=!F_DD!" & set "F_DD=!TMP!"
)
if defined FLAG_TARGET (
    if exist "!FLAG_TARGET!\" (
        echo !F_YY!-!F_MM!-!F_DD! > "!FLAG_TARGET!\DeployDone.flag" 2>nul
        if exist "!FLAG_TARGET!\DeployDone.flag" (
            call :log "DeployDone.flag written to ESP !FLAG_TARGET! (date !F_YY!-!F_MM!-!F_DD!)"
        ) else (
            call :log "WARN: DeployDone.flag write failed on ESP !FLAG_TARGET!"
        )
    ) else (
        call :log "WARN: ESP !FLAG_TARGET! not mounted, skip ESP flag"
    )
) else (
    call :log "WARN: could not locate ESP volume, skip ESP flag"
)
if defined WIN_LTR (
    if exist "!WIN_LTR!\" (
        echo !F_YY!-!F_MM!-!F_DD! > "!WIN_LTR!\DeployDone.flag" 2>nul
        if exist "!WIN_LTR!\DeployDone.flag" (
            call :log "DeployDone.flag also written to Windows !WIN_LTR! (redundant)"
        ) else (
            call :log "WARN: redundant DeployDone.flag write failed on Windows !WIN_LTR!"
        )
    )
)
goto :eof
:set_fwbootnext
rem --- Firmware bootnext so the reboot lands in the HDD Windows ---
rem     Uses bcdedit to set {fwbootmgr} bootsequence, making the firmware boot
rem     the HDD Windows Boot Manager on the NEXT boot only.
rem     V1.92 logic (restored): read the HDD bootmgr GUID from the ESP BCD and
rem     set bootsequence to that absolute GUID. Inside WinPE the plain {bootmgr}
rem     alias resolves to the PE's own boot manager, so we must use the HDD GUID
rem     (read from the deployed ESP), otherwise the machine reboots back into PE.
rem ---
call :log "Setting HDD Windows Boot Manager as next boot (firmware bootnext)..."
if /i "!FIRMWARE!"=="BIOS" (
    call :log "WARN: firmware is BIOS; bootnext not applicable, relying on HDD boot order"
    goto :eof
)
set "ESP_BCD=!ESP_LTR!\EFI\Microsoft\Boot\BCD"
set "HDD_BM_GUID="
for /f "tokens=1,2" %%a in ('bcdedit /store "!ESP_BCD!" /enum {bootmgr} 2^>nul ^| findstr /i /c:"identifier"') do (
    if /i "%%a"=="identifier" set "HDD_BM_GUID=%%b"
)
if not defined HDD_BM_GUID (
    call :log "WARN: could not read HDD bootmgr GUID from !ESP_BCD!; falling back to {bootmgr}"
    bcdedit /set {fwbootmgr} bootsequence {bootmgr}
) else (
    call :log "HDD bootmgr GUID: !HDD_BM_GUID!"
    bcdedit /set {fwbootmgr} bootsequence !HDD_BM_GUID!
)
goto :eof
:dump_log_to_usb
rem v3.1 P3: 部署性能统计日志(供长期瓶颈定位) + 动态推荐(轻量, 仅日志建议不切换 WIM)
for /f %%n in ('powershell -NoProfile -Command "(Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).NumberOfLogicalProcessors" 2^>nul') do set "CPU_CORES=%%n"
if not defined CPU_CORES set "CPU_CORES=unknown"
rem v4.0 P1.1: 真实压缩类型 — 用 wimlib-imagex info 解析 Compression 字段, 不再靠文件名推断
set "WIM_COMPRESSION=UNKNOWN"
for /f "tokens=2" %%c in ('"!WIMLIB!" info "!WIM_PATH!" 2^>nul ^| findstr /i /c:"Compression:"') do set "WIM_COMPRESSION=%%c"
if not defined WIM_COMPRESSION set "WIM_COMPRESSION=UNKNOWN"
rem v4.0 P1.2: WIM 大小 (GB, PowerShell 避免 32 位溢出)
set "WIM_SIZE_GB=0"
for /f %%s in ('powershell -NoProfile -Command "[math]::Round((Get-Item -LiteralPath '!WIM_PATH!' -ErrorAction SilentlyContinue).Length/1GB,1)" 2^>nul') do set "WIM_SIZE_GB=%%s"
if not defined WIM_SIZE_GB set "WIM_SIZE_GB=0"
rem v4.0 P1.2: 源盘类型 (WIM 所在盘) — 优先 USB 部署盘, 其次查 dp_perf.txt 盘符列
set "SOURCE_TYPE=UNKNOWN"
if defined USB_DRIVE if /i "!WIM_PATH:~0,2!"=="!USB_DRIVE!" set "SOURCE_TYPE=USB"
if "!SOURCE_TYPE!"=="UNKNOWN" if exist "%DP_PERF_FILE%" (
    for /f "tokens=1,2,3" %%a in ('type "%DP_PERF_FILE%" 2^>nul') do (
        if /i "%%c"=="!WIM_PATH:~1,1!" (
            if "%%b"=="3" set "SOURCE_TYPE=NVMe"
            if "%%b"=="2" set "SOURCE_TYPE=USB"
            if "%%b"=="1" set "SOURCE_TYPE=SATA"
        )
    )
)
if "!SOURCE_TYPE!"=="UNKNOWN" set "SOURCE_TYPE=OTHER"
rem v4.0 P1.2: 目标盘类型 (由性能分映射)
if not defined DISK_PERF_SCORE set "DISK_PERF_SCORE=unknown"
set "TARGET_TYPE=UNKNOWN"
if "!DISK_PERF_SCORE!"=="3" set "TARGET_TYPE=NVMe"
if "!DISK_PERF_SCORE!"=="2" set "TARGET_TYPE=USB"
if "!DISK_PERF_SCORE!"=="1" set "TARGET_TYPE=SATA"
if "!TARGET_TYPE!"=="UNKNOWN" set "TARGET_TYPE=OTHER"
rem v4.0 P1.2: 总耗时 (TOTAL_SEC)
set "TOTAL_SEC=0"
if defined TOTAL_T0 (
    for /f %%t in ('powershell -NoProfile -Command "[int](Get-Date -UFormat '%%s')" 2^>nul') do set "TOTAL_T1=%%t"
    set /a "TOTAL_SEC=TOTAL_T1-TOTAL_T0" 2>nul || set "TOTAL_SEC=0"
)
if not defined APPLY_SEC set "APPLY_SEC=0"
call :log "PERF: WIM=!WIM_PATH! | WIM_SIZE=!WIM_SIZE_GB!GB | COMPRESS=!WIM_COMPRESSION! | SOURCE=!SOURCE_TYPE! | TARGET=!TARGET_TYPE! | CPU_CORES=!CPU_CORES! | APPLY_SEC=!APPLY_SEC! | TOTAL_SEC=!TOTAL_SEC!"
if "!TARGET_TYPE!"=="NVMe" (
    call :log "PERF_HINT: NVMe target detected - LZMS decompress is fine (CPU-bound bottleneck low)"
) else if "!TARGET_TYPE!"=="SATA" (
    call :log "PERF_HINT: slow target (HDD/SSD-SATA) detected - a FAST-compressed WIM may apply faster (less CPU)"
)
rem --- copy the log to the U-disk root so it survives reboot and is easy to grab ---
if not defined USB_DRIVE (
    call :log "WARN: USB_DRIVE unknown, cannot dump log"
    goto :eof
)
if not exist "!USB_DRIVE!\" (
    call :log "WARN: USB drive !USB_DRIVE! not mounted, skip log dump"
    goto :eof
)
copy /y "%LOG_FILE%" "!USB_DRIVE!\DeployPE.log" >nul 2>&1
if exist "!USB_DRIVE!\DeployPE.log" (
    call :log "Log saved to !USB_DRIVE!\DeployPE.log"
) else (
    call :log "WARN: failed to copy log to !USB_DRIVE!"
)
goto :eof