@echo off
rem FirPE Startup launcher: prefer the GUI, fall back to the pure-cmd version.
for %%L in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
    if exist "%%L:\FirPE\DeployPE\DeployPE_GUI.exe" (
        start "" "%%L:\FirPE\DeployPE\DeployPE_GUI.exe"
        exit /b
    )
)
for %%L in (C D E F G H I J K L M N O P Q R S T U V W X Y Z) do (
    if exist "%%L:\FirPE\DeployPE\DeployPE.cmd" (
        call "%%L:\FirPE\DeployPE\DeployPE.cmd"
        exit /b
    )
)
echo [DeployPE] Cannot find DeployPE_GUI.exe or DeployPE.cmd. Check U disk layout.
pause
