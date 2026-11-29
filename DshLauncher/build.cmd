@echo off
setlocal
set CSC=C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe
rem %~dp0 ends with backslash, so strip it for cleaner joins
set ROOT=%~dp0
if "%ROOT:~-1%"=="\" set ROOT=%ROOT:~0,-1%
rem one level up is the project root
set ICO=%ROOT%\..\assets\DshLauncher.ico
set ICO_LIGHT=%ROOT%\..\assets\DshLauncher_light.ico
set PROJDIR=%ROOT%\DshLauncher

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

if not exist "%ROOT%\dist" mkdir "%ROOT%\dist"

rem --- version ---
rem One place for the number, so file properties, the daemon banner and the
rem release tag cannot drift apart. Bump here together with the daemon script.
set VERSION=0.3.0.0
rem Split into the four numeric parts csc's /win32res-adjacent attributes need.
for /f "tokens=1-4 delims=." %%a in ("%VERSION%") do (
  set V_MAJOR=%%a
  set V_MINOR=%%b
  set V_BUILD=%%c
  set V_REV=%%d
)

rem Generate the version resource. csc has no /version flag for a winexe, so the
rem assembly attributes go in a generated source file instead - the same thing
rem AssemblyInfo.cs would do, without adding a file the build has to keep in sync.
> "%ROOT%\dist\VersionInfo.cs" (
  echo using System.Reflection;
  echo [assembly: AssemblyTitle^("DSH Web Launcher Daemon Tray"^)]
  echo [assembly: AssemblyDescription^("Tray for the DSH Web Launcher Daemon"^)]
  echo [assembly: AssemblyProduct^("DshLauncher"^)]
  echo [assembly: AssemblyCompany^(""^)]
  echo [assembly: AssemblyVersion^("%VERSION%"^)]
  echo [assembly: AssemblyFileVersion^("%VERSION%"^)]
  echo [assembly: AssemblyInformationalVersion^("%VERSION%"^)]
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
  /out:"%ROOT%\dist\DshLauncher.exe" ^
  "%PROJDIR%\Program.cs" ^
  "%PROJDIR%\Tray\NotifyIconHost.cs" ^
  "%PROJDIR%\Tray\ContextMenuBuilder.cs" ^
  "%PROJDIR%\Tray\ConfigPageLauncher.cs" ^
  "%PROJDIR%\Tray\DaemonController.cs" ^
  "%PROJDIR%\Tray\DarkMenuRenderer.cs" ^
  "%PROJDIR%\Tray\DshWebLauncher.cs" ^
  "%PROJDIR%\Tray\TrayConfig.cs" ^
  "%PROJDIR%\Tray\DshWebScope.cs" ^
  "%PROJDIR%\Tray\TcpListenerProbe.cs" ^
  "%PROJDIR%\Tray\WebTokenReader.cs" ^
  "%PROJDIR%\Tray\BridgeClient.cs" ^
  "%PROJDIR%\Properties\Resources.Designer.cs" ^
  "%ROOT%\dist\VersionInfo.cs" ^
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
icacls "%ROOT%\dist\DshLauncher.exe" /setintegritylevel Medium >nul 2>&1

echo Built %ROOT%\dist\DshLauncher.exe
endlocal
