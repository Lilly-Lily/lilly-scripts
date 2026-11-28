@echo off
setlocal
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" (
    echo csc.exe not found. .NET Framework 4.x is required.
    exit /b 1
)
"%CSC%" /nologo /target:winexe /optimize+ /platform:anycpu /out:"%~dp0ShareXClipCopy.exe" /r:System.Drawing.dll /r:System.Windows.Forms.dll "%~dp0ShareXClipCopy.cs"
if errorlevel 1 (
    echo Build failed.
    exit /b 1
)
echo Build complete: %~dp0ShareXClipCopy.exe
exit /b 0
