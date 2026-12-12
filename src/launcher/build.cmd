@echo off
setlocal
set CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe
rem %~dp0 ends with backslash, so strip it for cleaner joins
set ROOT=%~dp0
if "%ROOT:~-1%"=="\" set ROOT=%ROOT:~0,-1%
rem this script lives in <repo>\src\launcher, so two levels up is the repo root
set REPO=%ROOT%\..\..
set ICO=%REPO%\assets\DshLauncher.ico
set ICO_LIGHT=%REPO%\assets\DshLauncher_light.ico
set PROJDIR=%ROOT%

rem Output directory: default <repo>\dist\dev-install\launcher.
rem Optional override: build.cmd -Out <dir>
set OUT=%REPO%\dist\dev-install\launcher
if /i "%~1"=="-Out" if not "%~2"=="" set OUT=%~2

rem --- pre-flight ---
if not exist "%ICO%" (
  echo ERROR: tray icon not found at "%ICO%" 1>&2
  exit /b 2
)
if not exist "%ICO_LIGHT%" (
  echo ERROR: light icon not found at "%ICO_LIGHT%" 1>&2
  exit /b 2
)
if not exist "%CSC%" (
  echo FAIL %CSC% not found 1>&2
  exit /b 3
)

if not exist "%OUT%" mkdir "%OUT%"

rem --- version ---
rem Single source of truth is build\version.json (NOT a literal in this file).
rem Same reading pattern as src\confighost\build.cmd so all three components
rem agree by construction rather than by discipline.
rem Two levels up is the repo root (this file lives in <repo>\src\launcher).
set MANIFEST=%ROOT%\..\..\build\version.json
set VERSION=
for /f "usebackq delims=" %%v in (`powershell -NoProfile -Command "(Get-Content -Raw '%MANIFEST%' | ConvertFrom-Json).version"`) do set VERSION=%%v
if "%VERSION%"=="" (
  echo BUILD FAILED - cannot read version from "%MANIFEST%" 1>&2
  exit /b 1
)
rem csc's version resource needs four numeric parts; pad a short version with .0
set VERSION4=%VERSION%
for /f "tokens=1-4 delims=." %%a in ("%VERSION%.0.0.0") do set VERSION4=%%a.%%b.%%c.%%d
rem Split into the four numeric parts csc's /win32res-adjacent attributes need.
for /f "tokens=1-4 delims=." %%a in ("%VERSION4%") do (
  set V_MAJOR=%%a
  set V_MINOR=%%b
  set V_BUILD=%%c
  set V_REV=%%d
)

rem Generate the version resource. csc has no /version flag for a winexe, so the
rem assembly attributes go in a generated source file instead - the same thing
rem AssemblyInfo.cs would do, without adding a file the build has to keep in sync.
> "%OUT%\VersionInfo.cs" (
  echo using System.Reflection;
  echo [assembly: AssemblyTitle^("DSH Web Launcher Daemon Tray"^)]
  echo [assembly: AssemblyDescription^("Tray for the DSH Web Launcher Daemon"^)]
  echo [assembly: AssemblyProduct^("DshLauncher"^)]
  echo [assembly: AssemblyCompany^(""^)]
  echo [assembly: AssemblyVersion^("%VERSION4%"^)]
  echo [assembly: AssemblyFileVersion^("%VERSION4%"^)]
  echo [assembly: AssemblyInformationalVersion^("%VERSION4%"^)]
)

rem --- compile ---
rem Two icon resources are embedded: the dark-taskbar variant (white glyph) and
rem the light-taskbar variant (black glyph). The app picks one at startup from
rem HKCU\...\Themes\Personalize\SystemUsesLightTheme, so the tray icon stays
rem visible whichever theme the user runs.
"%CSC%" /nologo /target:winexe /platform:anycpu /optimize+ ^
  /reference:System.dll ^
  /reference:System.Drawing.dll ^
  /reference:System.Windows.Forms.dll ^
  /reference:System.Management.dll ^
  /define:TRACE ^
  /out:"%OUT%\DshLauncher.exe" ^
  "%PROJDIR%\Program.cs" ^
  "%PROJDIR%\Tray\NotifyIconHost.cs" ^
  "%PROJDIR%\Tray\ExitSignal.cs" ^
  "%PROJDIR%\..\shared\ExitSignalName.cs" ^
  "%PROJDIR%\Tray\ContextMenuBuilder.cs" ^
  "%PROJDIR%\Tray\ConfigPageLauncher.cs" ^
  "%PROJDIR%\Tray\DaemonController.cs" ^
  "%PROJDIR%\Tray\DarkMenuRenderer.cs" ^
  "%PROJDIR%\Tray\DshWebLauncher.cs" ^
  "%PROJDIR%\Tray\TrayConfig.cs" ^
  "%PROJDIR%\Tray\TrayClickArbiter.cs" ^
  "%PROJDIR%\Tray\ShortcutSelfHeal.cs" ^
  "%PROJDIR%\..\shared\PathResolver.cs" ^
  "%PROJDIR%\Tray\DshWebScope.cs" ^
  "%PROJDIR%\Tray\TcpListenerProbe.cs" ^
  "%PROJDIR%\Tray\WebTokenReader.cs" ^
  "%PROJDIR%\Tray\BridgeClient.cs" ^
  "%PROJDIR%\Properties\Resources.Designer.cs" ^
  "%OUT%\VersionInfo.cs" ^
  /win32icon:"%ICO%" ^
  /resource:"%ICO%",DshLauncher.Properties.Resources.dshLauncherIcon ^
  /resource:"%ICO_LIGHT%",DshLauncher.Properties.Resources.dshLauncherIconLight

if errorlevel 1 (
  echo BUILD FAILED - see csc errors above 1>&2
  exit /b 1
)

rem --- mandatory integrity label ---
rem Files created by a low-integrity process inherit a LOW mandatory label, and
rem Windows then runs the resulting EXE at low integrity. A low-integrity process
rem cannot register a tray icon: Shell_NotifyIcon returns FALSE with
rem ERROR_ACCESS_DENIED (5), because UIPI blocks the cross-integrity message to
rem Explorer's tray window. .NET's NotifyIcon.Visible=true swallows that failure,
rem so the app appears healthy while never showing an icon.
rem Setting the label to Medium restores normal behaviour. Without this step the
rem tray icon silently disappears whenever the build ran from a sandboxed shell.
icacls "%OUT%\DshLauncher.exe" /setintegritylevel Medium >nul 2>&1

rem --- stage the autostart VBS into the dev tree ---
rem LaunchDshLauncherDaemon.vbs is a SOURCE file, unlike the two .lnk files which are
rem generated by Install.ps1 at install time (they cannot be staged here). Install.ps1
rem builds launcher\LaunchDshLauncherDaemon.lnk pointing AT this VBS, and the install
rem integrity check FAILs when the VBS is missing. The dev tree has to be isomorphic to
rem the release layout (it is a real install root), so copy the VBS next to the exe.
copy /y "%PROJDIR%\LaunchDshLauncherDaemon.vbs" "%OUT%\LaunchDshLauncherDaemon.vbs" >nul
if not exist "%OUT%\LaunchDshLauncherDaemon.vbs" (
  echo BUILD FAILED - autostart VBS not staged into "%OUT%" 1>&2
  exit /b 1
)

echo Built %OUT%\DshLauncher.exe
endlocal
