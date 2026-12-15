# DSH Web Launcher Daemon (Windows)

[中文](README.md) | [English](README.en.md)

A small Windows daemon + tray app that keeps
[DeepSeek Harness](https://github.com/deepseek-ai/dsh)'s `dsh web` GUI running.
**Per-user install, no administrator rights** — everything lives in the right-click
tray menu.

- **Daemon** (`daemon\DshLauncherDaemon.exe`, ~58 KB, PS2EXE-built) — silently
  supervises `node "<dsh>\lib\bin.js" web …`: restarts it on crash, captures
  the boot-marker log line, and runs with no console window at all.
- **Tray** (`launcher\DshLauncher.exe`, ~119 KB, csc-built) — WinForms system-tray
  icon with a dark rounded menu: open the web UI (default browser or installed Edge
  PWA), start/stop the daemon, start/restart/stop `dsh web`, open the log
  folder, launch the configuration window, exit.
- **Config host** (`confighost\DshConfigHost.exe`, self-contained single file,
  ~60 MB) — a WebView2-based local window for editing the daemon's `.ps1`
  config, switching the launch mode, and managing the two startup switches.

> **The install folder is movable.** Shortcuts store absolute paths, so the tray
> verifies and rebuilds all four `.lnk` files on every start — move or rename the
> folder, restart the tray once, done. No repair script required. You can also
> re-run `Install.exe` from the install root and pick "repair".

## Windows prerequisites

- **Windows 10 (1803 or later) or Windows 11.** Win11 ships everything you
  need; on Win10 you may have to install the two items below.
- **Microsoft Edge WebView2 Runtime.** Preinstalled on Win11 and most Win10
  1803+ systems. If the config window complains, install it from
  <https://developer.microsoft.com/microsoft-edge/webview2/> (Evergreen
  Standalone Installer, ~110 MB, per-user).
- **[Node.js](https://nodejs.org/) ≥ 18.** `dsh web` is a Node app. `node`
  must be on `PATH`, **or** point the config window's *Paths → Node
  executable* field at it.
- **[`dsh`](https://github.com/deepseek-ai/dsh) installed via npm** — this is
  the program being supervised:
  ```cmd
  npm install -g @deepseek-ai/dsh
  ```
  The installer's initialisation step auto-discovers
  `<npm-global-root>\node_modules\@deepseek-ai\dsh\lib\bin.js`.

> No administrator rights are requested at any point. Nothing is written to
> HKLM. No custom URL protocol is registered. The two startup shortcuts live in
> the **current user's** Startup folder only.

## Install & first run

1. **Run `Install.exe`** (the Inno Setup wizard). It installs to
   `%LOCALAPPDATA%\Programs\DshLauncher` by default — you can pick any folder —
   and **requires no administrator rights**.
2. **Pick the components** (three presets — standard / full / custom — or tick
   them one by one):

   | Component | What you get | Selected by default |
   |---|---|---|
   | Tray | `launcher\`: `DshLauncher.exe` + `LaunchDshLauncherDaemon.vbs` | yes |
   | Config window | `confighost\`: `DshConfigHost.exe` + 6 dlls + `wwwroot\` + `default-config.ps1` | yes |
   | Daemon | `daemon\`: `DshLauncherDaemon.exe` | yes |
   | DSH plugin | `plugins\dsh-get-token-url\` | no (only in "full") |

   Components you do not select **leave nothing at all** in the install root, and
   the tray / config window degrade gracefully ("component not installed") instead
   of failing repeatedly.
3. Installation then **runs initialisation automatically**: creates the user data
   from the default template, rebuilds the shortcuts, detects this machine's
   `node.exe` / `dsh` CLI / `~\.dsh` / `Documents\workspace`, and runs a full
   integrity report. On failure the installer reports a readable error and exits
   with a non-zero code.
4. **Double-click `DshLauncher.lnk`** in the install root (or use *Start menu →
   Start tray*) to start the tray. The icon appears in the notification area (it
   may be folded under the `^` overflow chevron); right-click it for the menu.
5. **Right-click the tray → "启动后台 Daemon"** (Start background daemon). The
   daemon starts silently; after a few seconds, **right-click → "打开网页
   (3080)"** opens the DSH web UI in your default browser.

> The first time you open the page it asks you to log in — that is `dsh web`'s
> own authentication, unrelated to this daemon. After that it remembers you.
>
> The install root also contains a copy of `Install.exe`: running it again means
> "repair / reinstall". It detects the existing installation and offers to repair
> it in place, do a fresh install, or uninstall first.

### What the install root looks like

```
<install root>\
├─ launcher\    DshLauncher.exe + LaunchDshLauncherDaemon.vbs
├─ confighost\  DshConfigHost.exe + 6 dlls + wwwroot\ + default-config.ps1
├─ daemon\      DshLauncherDaemon.exe (+ the source .ps1 copy)
├─ plugins\     dsh-get-token-url\        ← optional component
├─ log\         dsh_daemon_*.log / web_*.log
├─ DshLauncher.lnk          double-click to start the tray
├─ DshLauncherDaemon.lnk    double-click to start the daemon
├─ Install.exe              run again = repair / reinstall
└─ uninstall.exe            uninstall
```

There is **no** `scripts\` (the scripts are embedded in the installer and run from
a temp folder, then deleted), **no** `data\`, and **no** `_backup\` — all user
data lives in the data directory below.

### Where the logs live

`log\` holds the **current version's** logs; the daemon only writes there:

| File | What it is |
|---|---|
| `dsh_daemon_<timestamp>.log` | daemon state transitions, restart events, backoff and errors |
| `web_<timestamp>.log` | the standard output of dsh web (node) |
| `日志说明.txt` | a note explaining the naming above |

**Logs from older versions are archived into a subfolder** named
`log\Legacy_Logs_<version range>\` (e.g. `Legacy_Logs_0.1.0-0.3.0\`). Don't lay
them back out flat in `log\` — the tray recovers the running process's token by
scanning `web_*.log` for the `dsh web: http://...?token=...` line, and it lists
files with `Directory.GetFiles(logDir, "web_*.log")`, which does **not** recurse.
Flat, the tray would treat old logs as candidates and hand back a token that
has long expired (the token rotates on every dsh restart). In a subfolder it
cannot see them at all.

Deleting the whole `log\` directory breaks nothing; the daemon recreates it.

### Where user data lives

`%APPDATA%\DshLauncher\` (**not** in the install root):

| File | What it is |
|---|---|
| `DshLauncherDaemon_Config.ps1` | daemon runtime config (port, `NODE_EXE`, `DSH_HOME`, other machine-specific paths) |
| `DshLauncher.json` | tray config: `daemonExe` (relative to the install root), `webPort`, `openMode`, `edgeAppId` |
| `defaults.json` | machine-specific suggested values for the config window's "restore defaults" |
| `install.json` | install record: `installRoot` / `version` / `components` / `installedAt` |
| `_backup\` | backups taken before a full config reset |

The data directory does not follow the install folder, so **it survives an
uninstall by default** — the uninstaller's stage 3 asks whether to delete it
(see "Uninstall" below).

## Entry points: the installer, the uninstaller, and the source-tree scripts

A release install has exactly two entry points: `Install.exe` and `uninstall.exe`.

The four `.cmd` files in the source tree now live under `scripts\`. They are thin
wrappers for development / local verification (pure ASCII, because a batch file is
parsed with the console code page); the real logic is the `.ps1` next to them:

| Script | When to use it | Will it touch `DshLauncherDaemon_Config.ps1`? |
|---|---|---|
| **`scripts\Install.cmd`** | New machine, new user, or just to verify everything is in order (the same step the installer runs) | **No** (it only creates the file from the template if it is missing) |
| **`scripts\Initialization.cmd`** | You moved or renamed the installation folder (release installs self-heal instead, so this is rarely needed) | **No** |
| **`scripts\uninstall.cmd`** | Uninstalling from the source tree; use `uninstall.exe` for a release install | Stage 3 deletes it |
| **`scripts\Fixed.cmd`** | Repair corrupt data; the only script that can fully overwrite the config | **Yes** (and it backs up first) |

Changing the daemon config happens **only** by editing
`DshLauncherDaemon_Config.ps1` directly or through the ConfigHost window.
`Install` and `Initialization` never silently overwrite it.

> `uninstall.exe` embeds `scripts\Uninstall.ps1` + `_Common.ps1` byte for byte, so
> there is exactly one implementation of the uninstall logic — the scripts in the
> repository and the shipped uninstaller cannot drift apart.

## Launch mode: browser vs Edge PWA

The tray menu item comes in two flavours, controlled by the config window's
*Run parameters → Launch mode*:

| Tray menu item | Behaviour |
|---|---|
| `打开网页 (3080)` | Open `http://127.0.0.1:<port>/` in the system default browser |
| `打开网页应用 (3080)` | Open the installed Edge PWA in its own window (`msedge --app-id=<id>` — no address bar, looks like a desktop app) |

Switching is **immediate — there is no save button** — because the value lives
in `%APPDATA%\DshLauncher\DshLauncher.json`, not in the `.ps1` config. The tray
re-reads that file on every right-click, so the menu text updates without
restarting the tray.

When you pick the Edge PWA option, the config window reads Edge's session
store (**read-only**, shared-lock access; it never touches cookies, history,
logins or bookmarks) to find the matching `app-id`. Nothing found usually
means the app has never been *opened* — the window then walks you through:
open the URL → ⋮ menu → "Install this site as an app" → open it once → click
"re-detect".

### Copying / opening the authenticated URL

The bare `http://127.0.0.1:3080/` answers **401** on a machine whose browser
holds no session cookie; only the URL carrying a token gets straight in.
Hovering that tray entry expands a submenu:

| Mode | Parent row | Children |
|---|---|---|
| default browser | `打开网页 (3080)` | `复制 localhost/token`, `localhost:3080` |
| Edge PWA | `打开网页应用 (3080)` | `打开网页`, `复制 localhost/token`, `localhost:3080` |

- Clicking the parent keeps its original behaviour (browser / PWA window)
- `复制 localhost/token` puts the full authenticated URL on the clipboard
- `打开网页` appears only in PWA mode: a PWA window **cannot** be pointed at an
  arbitrary URL, so once its cookie expires the window opens blank — this entry
  goes through the browser and re-establishes the cookie
- **Token entries are hidden (not greyed out) when no valid token is available**

Where the token comes from is the next section.

## DSH plugin: dsh-get-token-url

`dsh web` mints its token with in-process `randomBytes`; it is **never written to
disk and never exported**, and it rotates on every restart. The tray learns the
current value from the plugin
[**dsh-get-token-url**](https://github.com/Anicomig/dsh-get-token-url), which runs
*inside* the DSH process and asks the host for a fresh URL on demand
through the `webserver/entry-url` event.

| Item | Value |
|---|---|
| Plugin list title | **Get Token URL** |
| Standalone repository | <https://github.com/Anicomig/dsh-get-token-url> |
| npm package | [`dsh-get-token-url`](https://www.npmjs.com/package/dsh-get-token-url) |
| Route | `GET /local-bridge/auth` (loopback only, needs the per-boot shared secret) |
| Ready-made clients | [`clients/`](https://github.com/Anicomig/dsh-get-token-url/tree/main/clients) — sh / Python / Node / PowerShell / C#, for other programs that need the token or the cookie |
| Required? | **Recommended.** Without it the tray falls back to reading the captured log, which can yield an expired token |
| DSH version | **0.3.0+** (`engines.dsh: ">=0.3.0-rc.1"`) |

### Installing

**Install from npm** — it is the published, packed artifact and does not
depend on the Git repository being reachable:

```bash
dsh plugin --profile web add dsh-get-token-url
```

Or paste this into Plugins → Add plugin:

```
dsh-get-token-url
```

To install an **unpublished development build** instead, use the GitHub source:

```bash
dsh plugin --profile web add github:Anicomig/dsh-get-token-url
```

Then **restart the DSH process fully** (not a config reload).

> No `#path:` suffix is needed: the plugin is a standalone repository whose root
> *is* the package. (It used to live in a subdirectory of this repository, which
> did need `#path:` — but that form has a trap: pnpm drops the suffix when it
> records the dependency, so the next dependency re-resolution installs the wrong
> directory. See [`plugins/README.md`](plugins/README.md).)

A local copy works too: if you ticked the "DSH plugin" component during
installation, the plugin files are at `<install root>\plugins\dsh-get-token-url\`:

```bash
dsh plugin --profile web add "<install root>/plugins/dsh-get-token-url"
```

Or in the GUI: **Plugins → Add plugin → pick a local directory**.
(If you did not tick that component there is no `plugins\` in the install root —
use the npm package name above instead.)

### Installing and building from source

The plugin has its own repository. To modify it or install offline:

```bash
git clone https://github.com/Anicomig/dsh-get-token-url.git
cd dsh-get-token-url
pnpm install        # only for the tests; the plugin has no runtime dependencies
pnpm test           # 36 pass / 2 POSIX permission assertions skipped on Windows
dsh plugin --profile web add "D:/path/to/dsh-get-token-url"
```

The plugin has **no build step** — it is plain JavaScript and `lib/index.js` is the
entry point.

`plugins/dsh-get-token-url/` in this repository is a **git submodule**. Clone this
repository with `git clone --recurse-submodules`, or that directory stays empty
(`build\Build-Release.ps1` skips the plugin with a WARN when the submodule is not
initialised, and the installer still builds).

> Known limitation: `$DSH_HOME/local-bridge.secret` is global, so with several
> instances running only the last one to start answers on the bridge; the others
> get 403 and fall back to the log. See the plugin's own README.

## Configuration window

`confighost\DshConfigHost.exe` is a dark single-window editor over
`%APPDATA%\DshLauncher\DshLauncherDaemon_Config.ps1`, grouped into five sections:

- **Run parameters** — port, host, profile, extra `dsh` args, launch mode
- **Paths** — `node.exe`, `dsh` CLI, DSH home directory, workspace root
- **Polling & timeouts** — five interval/timeout values
- **Startup** — two switches for daemon / tray autostart (badges show the
  **actual** state of the Startup folder, not a cached flag)
- **Environment** — read-only diagnostic info

Path fields validate on the fly (green check / red ×). "Save & restart"
writes the file **and** restarts the daemon in one step, because the config
is read only at process startup.

Full manual: [`docs/config-host.md`](docs/config-host.md) (Chinese).

## Start on boot

Two independent switches in the config window:

- **Background daemon** — copies `launcher\LaunchDshLauncherDaemon.lnk` into
  `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`. That shortcut
  points at `launcher\LaunchDshLauncherDaemon.vbs`, which launches
  `daemon\DshLauncherDaemon.exe` silently: no window, no console, no dialog on
  success *or* failure.
- **Tray program** — copies `launcher\LaunchDshLauncher.lnk` (pointing
  directly at `launcher\DshLauncher.exe`) into the same Startup folder.

Turning a switch off deletes the file, then re-reads the folder state.
Install / initialisation only overwrites Startup-folder copies **if they already
exist** — it never adds a startup item you didn't already have.

## Uninstall

Run **`uninstall.exe`** from the install root (or uninstall from
*Settings → Apps* / *Programs and Features*). It opens a **console window**
(not a GUI wizard) with three stages, each asks, all default to "no".

**It asks the running programs to quit; you do not have to close them first.**
The tray and the daemon each listen on a named event
(`Local\DshLauncher.<component>.Exit.<install-root hash>`); setting it makes them
exit on their own, with their logs written out properly instead of being killed.
Only if 10 seconds pass without a response does it fall back to
`Stop-Process -Force` (`-NoKillRunning` turns the fallback off). **`node.exe` is
never touched** — starting and stopping dsh web is a tray-menu decision, not the
uninstaller's.

1. **Install data** (written outside the folder): the WebView2 cache in
   `%LOCALAPPDATA%\DshConfigHost\` (regenerable, contains no configuration),
   the two Startup-folder `.lnk` files, **the Start Menu and desktop shortcuts
   whose target lies inside this install root** (matched by `TargetPath`; foreign
   icons in the same group are left alone), the *Programs and Features* entry that
   points at this install root, and any leftover
   `HKCU\Software\Classes\dshlauncher` key from a much older version.
2. **Installation folder** contents: clears this folder; requires typing a
   confirmation word. Once empty, **the install root itself is removed too**, so
   no hollow shell is left behind.
3. **User data**: the whole `%APPDATA%\DshLauncher\` directory (config, tray
   JSON, defaults, install.json, `_backup\`). **This stage is optional** — answer
   "no" and it stays exactly as it is, ready for the next install.

**If dsh web is still running, `log\` survives this pass.** The daemon launches
node with `-RedirectStandardOutput` into `<install root>\log\web_*.log`, so node
inherits the file handle and keeps it after the daemon exits. The uninstaller does
not kill node for you, so it tells you plainly: click "关闭 dsh web" in the tray
menu, then run the uninstaller once more.

The uninstaller copies itself to a temp folder before doing anything (otherwise it
could not delete itself while running) and cleans that temp folder up afterwards.

## Source layout

```
src\launcher\     tray C# (Program.cs, Tray\, Properties\, DshLauncher.csproj, build.cmd, tests\)
src\confighost\   config window C# (*.cs, ConfigHost.csproj, wwwroot\, default-config.ps1, tests\, build.cmd)
src\daemon\       daemon source DshLauncherDaemon.ps1 + build.cmd
src\shared\       PathResolver.cs (C# path resolution shared by the tray and the config window)
                  ExitSignalName.cs (graceful-exit event name, same algorithm as PowerShell)
src\tools\        pathprobe\ (path probe) + test-page-logic.mjs (headless page-logic tests)
src\uninstaller\  the C# carrier for uninstall.exe (.NET 8 single file, embeds two ps1 files)
scripts\          Install / Fixed / Initialization / Uninstall / Migrate / _Common.ps1
                  + the four .cmd wrappers + tests\ (Run-Tests.ps1 etc.)
build\            version.json (the version, single source of truth), components.json
                  (the component manifest), Build-Release.ps1, Bump-Version.ps1,
                  Check-Toolchain.ps1, installer\ (generated .iss + two hand-written fragments)
plugins\          dsh-get-token-url (git submodule)
assets\           tray icons (*.ico)
docs\             user documentation; docs\archive\ holds superseded designs
                  (not the current implementation)
dist\             build output (gitignored): dev-install\, release\, installer\Install.exe
tools\            third-party toolchain (gitignored), e.g. innosetup\
releases\         local archive of old release zips (gitignored)
```

Run the page-logic test suite (16 assertions, no build step):

```cmd
node --test src\tools\test-page-logic.mjs
```

## Rebuilding from source

Each component has its own `build.cmd`; every product lands in
`dist\dev-install\<component>\` (a dev tree isomorphic to the release layout):

| Artifact | Command | Needs |
|---|---|---|
| Tray (`DshLauncher.exe`) | `src\launcher\build.cmd` | nothing extra — uses the in-box `csc.exe`; icons come from `..\..\assets\` |
| Config host (`DshConfigHost.exe`) | `src\confighost\build.cmd` | .NET SDK (tested with 10.0.401) |
| Daemon (`DshLauncherDaemon.exe`) | `src\daemon\build.cmd` | the PS2EXE module (`Install-Module ps2exe`); the script runs `icacls … /setintegritylevel Medium` afterwards |

With the dev tree in place, **one command produces the installer**:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File build\Build-Release.ps1
```

It assembles the release tree (`dist\release\`) from `build\components.json`,
generates `build\installer\DshLauncher.iss`, calls `tools\innosetup\ISCC.exe`,
and writes **`dist\installer\Install.exe`**. The version comes from
`build\version.json`'s `version` (override temporarily with `-Version`).

Useful switches: `-Out <dir>`, `-Version <v>`, `-SkipPlugins`,
`-EmitIssOnly` (regenerate the `.iss` only), `-CheckIss` (verify the committed
`.iss` matches the generator byte for byte). Before building you can run
`build\Check-Toolchain.ps1`, which checks dotnet / csc / ps2exe / iscc / the
repository's integrity level / whether `uninstall.exe` is stale.

### Bumping the version

The version lives in exactly one place, `build\version.json`. Use the script
rather than editing files by hand:

```powershell
# edit version.json only, then print the commands to run
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0

# edit it and run all four build chains (three components + the installer)
powershell -NoProfile -ExecutionPolicy Bypass -File build\Bump-Version.ps1 -Version 0.5.0 -Build
```

It also updates the "current version" line in `AGENTS.md` and `README.md`, and
finally reads the **FileVersion back out of every artifact** and compares it.
That last step is not optional: the version is baked into the PE resources at
build time, so changing the JSON without rebuilding leaves the exes alone.

## Known Windows pitfalls (and why this project is shaped the way it is)

- **WebView2 Runtime** is the config window's only external dependency;
  `DshConfigHost.exe` itself is a ~60 MB self-contained single-file .NET app,
  so no .NET Runtime install is required.
- **`.ps1` files must be UTF-8 with BOM.** Windows PowerShell 5.1 decodes a
  BOM-less file with the system ANSI codepage, turning Chinese comments into
  mojibake and breaking here-string boundaries — with a misleading "missing
  terminator" error pointing at the wrong line. `scripts\README.md` and
  `docs\config-host.md` record the pitfalls this project actually got bitten by.
- **The tray EXE must run at Medium integrity.** If the build process is Low
  integrity, the produced EXE inherits that label and `Shell_NotifyIcon`
  fails **silently** — the process lives, the log is clean, and the icon
  *never* appears. `src\launcher\build.cmd` automatically runs
  `icacls dist\dev-install\launcher\DshLauncher.exe /setintegritylevel Medium`.
- **Tray icons must use the classic DIB format** (16/32/48 DIB + 256 PNG).
  `csc.exe` cannot read a PNG-only small-size icon entry. See
  `src\launcher\README.md`, section "三个必须知道的实现约束" (Chinese).

## Diagnostic switches

`confighost\DshConfigHost.exe` accepts non-interactive switches for
reproducible self-checks. None change persistent state
(`--page-test-write` restores every byte it touched before exiting):

```cmd
confighost\DshConfigHost.exe --selftest          :: 41 bridge-method checks
confighost\DshConfigHost.exe --page-test         :: 76 in-page assertions (no writes)
confighost\DshConfigHost.exe --page-test-write   :: 76 + real save round-trips + a real daemon restart (daemon must be running)
confighost\DshConfigHost.exe --print-env         :: dump resolved install root, version, paths
```

## Tests

```powershell
# PowerShell suite (884 assertions, includes a source-tree layout check)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\tests\Run-Tests.ps1

# per component
dotnet test src\launcher\tests\Tray.Tests.csproj         # 32
dotnet test src\confighost\tests\ConfigHost.Tests.csproj # 48
node --test src\tools\test-page-logic.mjs                # 16
```

`Run-Tests.ps1` accepts `-Filter <name>` to run only the matching test files.

## Version

Current release: **v0.4.1**, from `build\version.json`'s `version` — the single
source of truth. Use `build\Bump-Version.ps1` to change it (see
"Bumping the version" above).

| Component | Version | Where to look |
|---|---|---|
| Tray `DshLauncher.exe` | 0.4.1.0 | File properties → Details |
| Daemon `DshLauncherDaemon.exe` | 0.4.1 | File properties, or the `Version:` line in its startup log |
| Config host `DshConfigHost.exe` | 0.4.1.0 | File properties → Details |
| Plugin `dsh-get-token-url` | 0.3.1 | Plugin details page, or `package.json` |

The first three share **one product version**: they are installed, upgraded and
uninstalled together and share one config file, so there is no scenario where
only one of them is upgraded — separate version numbers would only create
confusion. The plugin is a separate repository
([dsh-get-token-url](https://github.com/Anicomig/dsh-get-token-url)) with its
own version line.

The daemon's version comes from **its own exe's PE resource** (written by
PS2EXE at build time), not from a literal in the script — so the file
properties and the log line can never disagree.

## License

This project is a thin supervisor for `dsh web` and contains no code from
DeepSeek Harness itself. The two external runtimes it depends on — Node.js
and WebView2 — are governed by their own licences.
