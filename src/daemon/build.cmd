@echo off
setlocal
set ROOT=%~dp0
if "%ROOT:~-1%"=="\" set ROOT=%ROOT:~0,-1%
set OUT=%ROOT%\..\..\dist\dev-install\daemon
set SRC=%ROOT%\DshLauncherDaemon.ps1
set EXE=%OUT%\DshLauncherDaemon.exe
rem Single source of truth is build\version.json (NOT a literal in this file).
rem Two levels up is the repo root (this file lives in <repo>\src\daemon).
set MANIFEST=%ROOT%\..\..\build\version.json
set VERSION=
for /f "usebackq delims=" %%v in (`powershell -NoProfile -Command "(Get-Content -Raw '%MANIFEST%' | ConvertFrom-Json).version"`) do set VERSION=%%v
if "%VERSION%"=="" (
  echo BUILD FAILED - cannot read version from "%MANIFEST%" 1>&2
  exit /b 1
)

rem Optional override: build.cmd -Out <dir>
if /i "%~1"=="-Out" if not "%~2"=="" set OUT=%~2
set EXE=%OUT%\DshLauncherDaemon.exe

if not exist "%SRC%" (
  echo BUILD FAILED - source not found: "%SRC%" 1>&2
  exit /b 1
)
if not exist "%OUT%" mkdir "%OUT%"

rem Delete the old product first: PS2EXE reports compile errors via Write-Error
rem with -ErrorAction Continue, so the powershell process still exits 0 and
rem "if errorlevel 1" never fires. Without this delete, the existence check
rem below would happily pass against a stale exe.
if exist "%EXE%" del /q "%EXE%"

rem -noError is mandatory: the windowless host turns unhandled errors into a
rem MessageBox, which would hang the boot-time autostart behind an invisible
rem dialog.
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; Import-Module ps2exe -ErrorAction Stop; Invoke-PS2EXE -inputFile '%SRC%' -outputFile '%EXE%' -noConsole -noError -version %VERSION%"

rem PS2EXE compile failures do NOT make powershell return non-zero, so the only
rem trustworthy signal is the product itself.
if not exist "%EXE%" (
  echo BUILD FAILED - no output exe produced 1>&2
  exit /b 1
)

rem Files created by a low-integrity process inherit a LOW mandatory label; a
rem low-integrity process cannot register a tray icon. Force Medium.
icacls "%EXE%" /setintegritylevel Medium >nul 2>&1
echo Built %EXE%
endlocal
