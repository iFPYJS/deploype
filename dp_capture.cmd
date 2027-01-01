@echo off
rem Helper: run a diskpart script and capture output to a file.
rem %1 = diskpart script path, %2 = output file path
diskpart /s "%~1" > "%~2" 2>&1
exit /b %errorlevel%
