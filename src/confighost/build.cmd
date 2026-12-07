@echo off
setlocal
cd /d "%~dp0"

rem Build DshConfigHost as a self-contained single-file exe, then stage the
rem runtime files into the dev-install tree.
rem Body is ASCII-only on purpose: a .cmd with Chinese needs GBK+CRLF, which is
rem easy to break. This file lives in <repo>\src\confighost, so it is its own
rem source directory; the dev tree is two levels up.

set ROOT=%~dp0
if "%ROOT:~-1%"=="\" set ROOT=%ROOT:~0,-1%

set PROJ=ConfigHost.csproj

rem Version has a single source of truth: build\components.json. Two levels up is
rem the repo root (this file lives in <repo>\src\confighost).
set MANIFEST=%ROOT%\..\..\build\components.json
set VERSION=
for /f "usebackq delims=" %%v in (`powershell -NoProfile -Command "(Get-Content -Raw '%MANIFEST%' | ConvertFrom-Json).version"`) do set VERSION=%%v
if "%VERSION%"=="" (
  echo BUILD FAILED - cannot read version from "%MANIFEST%" 1>&2
  exit /b 1
)

rem PUB  = publish intermediate directory. NOT the dev tree: dotnet publish -o
rem        would drop deps.json / runtimes\ there.
rem DEST = final staging directory (the dev tree). Keep the two separate, or the
rem        staging copies become "cannot be copied onto itself".
rem The csproj used to live in ConfigHost\src\, so this was "src\bin\...". The
rem project is now flat in src\confighost\, so the equivalent is "bin\...".
set PUB=bin\Release\publish
set DEST=%ROOT%\..\..\dist\dev-install\confighost

rem Optional override: build.cmd -Out <dir>
if /i "%~1"=="-Out" if not "%~2"=="" set DEST=%~2

echo [1/4] removing stale framework-dependent output ...
del /q "DshConfigHost.dll"                    2>nul
del /q "DshConfigHost.deps.json"              2>nul
del /q "DshConfigHost.runtimeconfig.json"     2>nul
del /q "Microsoft.Web.WebView2.Core.dll"      2>nul
del /q "Microsoft.Web.WebView2.WinForms.dll"  2>nul
del /q "Microsoft.Web.WebView2.Wpf.dll"       2>nul
del /q "*.xml"                                2>nul
rmdir /s /q "runtimes"                        2>nul

echo [2/4] dotnet publish (self-contained, single file, compressed) ...
echo       version: %VERSION%
call :publish
if errorlevel 1 goto :fail
if not exist "%PUB%\DshConfigHost.exe" goto :fail

rem `dotnet publish` is INCREMENTAL: if a runtime file has gone missing from %PUB%
rem (interrupted publish, manual cleanup, stale partial copy) MSBuild considers the
rem outputs up to date and does NOT put it back. build.cmd used to check only the exe
rem and wwwroot\index.html, so it printed "staged into ..." and exited 0 while the dev
rem tree silently lost all six native dlls ? DshConfigHost.exe then fails to start.
rem Verify every staged runtime file and, on the first miss, force one clean publish.
set MISSING=
for %%F in (WebView2Loader.dll D3DCompiler_47_cor3.dll PenImc_cor3.dll ^
            PresentationNative_cor3.dll vcruntime140_cor3.dll wpfgfx_cor3.dll) do (
  if not exist "%PUB%\%%F" set MISSING=%%F
)
if not "%MISSING%"=="" (
  echo       %MISSING% missing from publish output - forcing a clean publish ...
  rmdir /s /q "%PUB%" 2>nul
  call :publish
  if errorlevel 1 goto :fail
)

echo [3/4] staging into dev tree ...
if not exist "%DEST%" mkdir "%DEST%"
copy /y "%PUB%\DshConfigHost.exe"           "%DEST%\DshConfigHost.exe"           >nul
copy /y "%PUB%\WebView2Loader.dll"          "%DEST%\WebView2Loader.dll"          >nul
copy /y "%PUB%\D3DCompiler_47_cor3.dll"     "%DEST%\D3DCompiler_47_cor3.dll"     >nul
copy /y "%PUB%\PenImc_cor3.dll"             "%DEST%\PenImc_cor3.dll"             >nul
copy /y "%PUB%\PresentationNative_cor3.dll" "%DEST%\PresentationNative_cor3.dll" >nul
copy /y "%PUB%\vcruntime140_cor3.dll"       "%DEST%\vcruntime140_cor3.dll"       >nul
copy /y "%PUB%\wpfgfx_cor3.dll"             "%DEST%\wpfgfx_cor3.dll"             >nul
rem wwwroot and the config template are page/runtime sources, not publish output:
rem without them the window opens blank and no config can be generated.
xcopy /y /i /e "%ROOT%\wwwroot" "%DEST%\wwwroot" >nul
copy /y "%ROOT%\default-config.ps1" "%DEST%\default-config.ps1" >nul

rem The dev tree must be isomorphic to the release layout (it IS an install root),
rem so every one of these must be present ? not just the exe.
if not exist "%DEST%\DshConfigHost.exe" goto :fail
if not exist "%DEST%\wwwroot\index.html" goto :fail
if not exist "%DEST%\default-config.ps1" goto :fail
for %%F in (WebView2Loader.dll D3DCompiler_47_cor3.dll PenImc_cor3.dll ^
            PresentationNative_cor3.dll vcruntime140_cor3.dll wpfgfx_cor3.dll) do (
  if not exist "%DEST%\%%F" (
    echo BUILD FAILED - runtime dll not staged: "%DEST%\%%F" 1>&2
    exit /b 1
  )
)

echo [4/4] result
for %%F in ("%DEST%\DshConfigHost.exe") do echo       exe bytes: %%~zF
echo       staged into %DEST%
goto :eof

rem --- publish to %PUB% (shared by the normal and the clean-retry path) ---
:publish
dotnet publish "%PROJ%" -c Release -r win-x64 --self-contained true ^
  /p:PublishSingleFile=true /p:EnableCompressionInSingleFile=true ^
  /p:Version=%VERSION% ^
  /p:DebugType=none /p:DebugSymbols=false ^
  -o "%PUB%"
exit /b %ERRORLEVEL%

:fail
echo.
echo BUILD FAILED - see the messages above
exit /b 1
