@echo off
rem conhost --headless: no console window (Windows 10 1809 or later). Older versions use -WindowStyle Hidden.
set "BLD=0"
for /f "tokens=3 delims=." %%b in ('ver') do set "BLD=%%b"
if %BLD% GEQ 17763 if exist "%SystemRoot%\System32\conhost.exe" goto headless
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0WW-ClientLink.ps1" %*
exit /b
:headless
start "" "%SystemRoot%\System32\conhost.exe" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0WW-ClientLink.ps1" %*
