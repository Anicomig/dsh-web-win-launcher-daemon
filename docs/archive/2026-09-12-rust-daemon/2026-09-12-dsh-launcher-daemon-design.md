# dsh-launcher-daemon — Design Spec

**Date:** 2026-09-12
**Author:** Brainstorming session (Claude + user)
**Status:** Draft (awaiting user review)
**Project location:** `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\`

---

## 1. Background and Motivation

The user already maintains `F:\Users\Anicomig\Instructions\openclaw_launcher` — a self-built, single-purpose supervisor for the OpenClaw Gateway. It works: it has run stable since 2026-05-08 with a state machine (`WAITING`/`ACTIVE`), automatic crash recovery, time-stamped stdout capture, and PowerShell-driven hot-reloadable config.

DeepSeek Harness (DSH) is structurally the same kind of long-running process on the user's Windows desktop: `dsh web` boots the web profile and serves on `http://127.0.0.1:3080`. The user wants the same operational guarantees for DSH: persistent, self-healing, with crash dumps preserved.

There is no DSH-native equivalent. `pnpm run dev:web` is a developer-only command that needs the source repo checked out and rebuilt; the user-facing runtime is `dsh web` (or `dsh --profile web`), installed as an npm CLI.

**Goal:** A single Windows EXE that supervises `dsh web` with the same operational characteristics as OpenclawLauncher, with one quality-of-life improvement: a system tray icon for status + manual control.

**Non-goals:** Cross-platform support, multi-process supervision, web UI control panel, auto-install to startup, automatic config derivation. All of these are explicitly deferred.

---

## 2. Scope

### In scope (MVP)
- A single Windows EXE (`dsh-launcher-daemon.exe`, Rust) that supervises the `dsh web` process.
- State machine with three states: `WAITING`, `ACTIVE`, `CRASH`.
- Health probe using TCP connect (short interval) and HTTP body check for `__DSH_BOOT__` (long interval).
- Automatic restart on crash, with stdout/stderr captured to a time-stamped log file on each spawn.
- Hot-reloadable config: a PowerShell entry file loads a JSON parameter pool; both files' `mtime` is watched.
- System tray icon with status colors (green = ACTIVE, orange = WAITING, red = CRASH) and right-click menu (`Open DSH Web`, `Restart DSH`, `Open Log Folder`, `Exit Daemon`).
- Graceful exit: when daemon exits, the supervised `dsh web` process is also terminated (SIGTERM, then SIGKILL after 5s).
- Log rotation: keep the last N log files (configurable, default 10).

### Out of scope (deferred to follow-up iterations)
- Crash circuit breaker (designed but not implemented in MVP).
- Web UI control panel (DSH itself is a web framework — could be self-hosted).
- Cross-platform support (Linux/macOS).
- Auto-installation to `shell:startup` (explicitly avoided for privacy/intent respect).
- Multi-process supervision (single command is enough for MVP).

---

## 3. Decisions Locked During Brainstorming

| Dimension | Decision | Rationale |
|-----------|----------|-----------|
| Guard target | `dsh web` (single command) | Matches user-facing DSH runtime |
| Platform | Windows only | User's runtime; matches OpenclawLauncher scope |
| Implementation | Rust single EXE | ~2-4 MB result, no runtime deps, matches OpenclawDaemon's small footprint |
| Config format | PowerShell `.ps1` (entry) + JSON (parameter pool) | PS1 for logic/comments, JSON for easy validation |
| Health signal | TCP connect (2s) + HTTP `__DSH_BOOT__` body check (30s) | More reliable than TCP-only; uses DSH's runtime injection |
| Auto-start | `.bat` launcher only, **never** auto-register | Respect user intent |
| Crash dump | Time-stamped files + rotate keep-N (default 10) | Proven OpenclawLauncher pattern |
| Advanced features (MVP) | State machine logging only | YAGNI |
| Project location | `F:\Users\Anicomig\Documents\projectForDP\` (this repo) | Workspace already a clean git repo; project subfolder to be added in §8 |
| Project name | `dsh-launcher-daemon` | Pairs with `OpenclawLauncherDaemon` |
| Config hot-reload | Required | OpenclawLauncher signature feature |
| Stop semantics | Killing daemon kills `dsh web` | Atomic supervision |

---

## 4. Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                   dsh-launcher-daemon.exe                   │
│                     (Rust single EXE, ~2-4 MB)              │
│                                                             │
│  ┌─────────────────┐   ┌─────────────────┐                  │
│  │  Config Loader  │   │  Tray UI        │  ← system tray    │
│  │  (.ps1 + .json) │   │  (Shell_Notify) │                  │
│  └────────┬────────┘   └────────┬────────┘                  │
│           │ mtime watch          │ state events              │
│           ▼                      ▼                          │
│  ┌─────────────────────────────────────────┐                │
│  │       State Machine (Tokio runtime)     │                │
│  │  ┌─────────┐    ┌─────────┐    ┌──────┐ │                │
│  │  │ WAITING │◄──►│ ACTIVE  │◄──►│ CRASH │ │                │
│  │  └────┬────┘    └────┬────┘    └──┬───┘ │                │
│  └───────┼──────────────┼─────────────┼─────┘                │
│          │              │             │                      │
│          ▼              ▼             ▼                      │
│  ┌─────────────┐ ┌─────────────┐ ┌──────────────┐           │
│  │ Process Mgr │ │ Health Prob │ │ Log Manager  │           │
│  │ (spawn dsh) │ │ (TCP+HTTP)  │ │ (timestamp)  │           │
│  └──────┬──────┘ └──────┬──────┘ └──────┬───────┘           │
│         │               │               │                   │
└─────────┼───────────────┼───────────────┼───────────────────┘
          │               │               │
          ▼               ▼               ▼
   ┌────────────┐  ┌──────────────┐  ┌──────────────┐
   │ dsh web    │  │ :3080 HTTP   │  │ log/         │
   │ subprocess │  │ __DSH_BOOT__ │  │ daemon + dsh │
   └────────────┘  └──────────────┘  └──────────────┘
```

### 4.1 Component breakdown

#### Config Loader
- **Files:** `dsh-launcher-daemon_Config.ps1` (entry, contains logic/comments), `dsh-launcher-daemon_Config.json` (parameter pool).
- **Behavior:** On daemon start, execute the `.ps1` (PowerShell must be present on the user's Windows system; verified at startup) to materialize config values into a well-known location the daemon can read, then parse the JSON. A background thread polls `mtime` every 5s; on change, re-parse and atomically swap the in-memory config.
- **PS1 role:** Load JSON, expose variables, allow conditional logic if user wants e.g. per-CWD overrides. The daemon treats the PS1 as a black-box side effect: it must produce a JSON file the daemon reads.
- **JSON schema:**
  ```json
  {
    "dsh_web_command": "dsh web",
    "dsh_web_cwd": null,
    "dsh_web_env": {},
    "health": {
      "host": "127.0.0.1",
      "port": 3080,
      "short_interval_sec": 2,
      "long_interval_sec": 30,
      "startup_grace_sec": 30,
      "boot_marker": "__DSH_BOOT__"
    },
    "process": {
      "max_procs": 16
    },
    "logs": {
      "dir": "log",
      "max_files": 10,
      "daemon_log_name": "daemon"
    }
  }
  ```

#### State Machine
Three states, transitions:
```
WAITING ─(port up + __DSH_BOOT__ verified)─► ACTIVE
ACTIVE ─(port down 3 short probes)─► CRASH
CRASH ─(spawn new dsh web)─► WAITING
WAITING ─(process not running + grace expired)─► CRASH (auto-restart)
```
- All transitions write to daemon log with timestamp.
- `CRASH` state can transition to a `CIRCUIT_BREAKER_OPEN` terminal state if restart rate exceeds threshold (designed but not enforced in MVP — log a warning only).

#### Process Manager
- Spawn via `std::process::Command::new("dsh").args(["web"])`.
- Inherit environment plus `dsh_web_env` from config.
- `Stdio::piped()` for stdout and stderr; spawn two reader threads that block on `read_to_end` and write to `log/dsh_<timestamp>.log`.
- On process exit: close file handles, increment restart counter, check circuit breaker.
- Graceful kill: send SIGTERM (Windows: `GenerateConsoleCtrlEvent` or `TerminateProcess` with `exit_code=0`-ish; use `child.kill()` as the simplest cross-compatible path, with a 5s wait then `child.wait()` for reap).
- Track `Child` handle by PID; periodic `try_wait()` checks liveness.

#### Health Prober
- **Short loop (default 2s):** `std::net::TcpStream::connect_timeout("127.0.0.1:3080", 500ms)`. Success → port up.
- **Long loop (default 30s):** HTTP GET `http://127.0.0.1:3080/`, read first 8 KiB, check for `__DSH_BOOT__` substring. Success → strongly up.
- **Startup grace (default 30s):** After spawning, suppress CRASH transitions for grace period.
- **Failure threshold:** 3 consecutive short probe failures during ACTIVE → CRASH. Prevents flapping on transient hiccups.
- **State events:** Emit `StateEvent::PortUp`, `StateEvent::PortDown`, `StateEvent::BootMarkerVerified`, `StateEvent::BootMarkerMissing`.

#### Tray UI
- Use Windows `Shell_NotifyIconA` via `winapi` or `windows` crate.
- Single icon, dynamic color overlay:
  - Green overlay = ACTIVE
  - Orange overlay = WAITING
  - Red overlay = CRASH
- Right-click menu (built with `CreatePopupMenu` + `AppendMenuW`):
  - `Open DSH Web` → `ShellExecuteW` on `http://127.0.0.1:3080`
  - `Restart DSH` → send `Command::RestartDsh` on internal channel (kills current dsh web, spawns new; daemon stays up)
  - `Open Log Folder` → `ShellExecuteW` on `explorer.exe log/`
  - `Exit Daemon` → send `Command::Exit` (triggers graceful shutdown)
- Left-click → `Open DSH Web` (same as menu item).
- Tray events delivered via window message pump on a dedicated thread; convert `WM_COMMAND` IDs to `Command` enum and send over `mpsc::Sender<Command>`.
- If tray init fails (e.g. session without interactive desktop), log warning and continue in headless mode (daemon still supervises, just no UI).

#### Log Manager
- Daemon log: `log/daemon_<timestamp>.log` — created on each daemon start, appended-only.
- Child stdout/stderr log: `log/dsh_<timestamp>.log` — created on each spawn, closed on each exit.
- Rotation: on each new file creation, delete files exceeding `max_files` count (oldest first by `mtime`).
- Thread-safe via `Arc<Mutex<File>>` or `parking_lot::Mutex<File>`.

#### Signal handler
- `ctrlc::set_handler` for Ctrl-C.
- Also listen for `WM_CLOSE` from the tray event loop's hidden window.
- Both trigger `Command::Exit` → graceful shutdown path.

---

## 5. Data Flow

### 5.1 Startup
```
User runs scripts/start.bat
   │
   ▼
dsh-launcher-daemon.exe starts
   │
   ├──► Config Loader: load .ps1 → materialize JSON → parse → in-memory config
   │
   ├──► Tray UI: create hidden window + Shell_NotifyIcon (initial: orange icon = WAITING)
   │
   ├──► Spawn background threads:
   │     - mtime watcher (5s interval)
   │     - Health prober (short loop + long loop)
   │     - stdout reader thread
   │     - stderr reader thread
   │
   └──► Main loop:
         State = WAITING
         Process Manager: spawn("dsh web") → returns Child + new stdout/stderr file
         emit StateEvent::Spawned
         wait for next state event
```

### 5.2 Crash recovery
```
ACTIVE state
   │
   ▼  3 consecutive short probes fail
State = CRASH
   │
   ├──► Log: "[STATE: ACTIVE -> CRASH at <ts>]"
   ├──► Close stdout/stderr file (data flushed)
   ├──► Process Manager: kill current Child
   ├──► Check restart counter: ≤ 5 in last 60s? (MVP: log warning, do not block)
   ├──► sleep 5s (avoid hot loop)
   ├──► Process Manager: spawn new dsh web
   └──► State = WAITING
         │
         ▼  (continues normal flow)
```

### 5.3 Hot config reload
```
mtime watcher thread (5s loop)
   │
   ▼  file mtime changed
Log: "[CONFIG] reload triggered"
   │
   ├──► Re-execute .ps1 (re-materializes JSON)
   ├──► Re-parse JSON
   ├──► Validate schema (port range, intervals > 0, etc.)
   │
   ├──► If valid: atomically swap config (Arc swap)
   │     Health prober picks up new intervals next tick
   │     Process Manager picks up new command on next spawn
   │
   └──► If invalid: log error, keep old config (do not crash daemon)
```

---

## 6. Error Handling

| Failure | Detection | Response |
|---------|-----------|----------|
| Config file missing/invalid | Startup parse | Error dialog + exit code 2 |
| `dsh` command not in PATH | Spawn fails | Log ERROR + State = CRASH + retry (circuit breaker eventually stops) |
| Port occupied by another process | Probes persistently fail | State = CRASH, log warning, retry |
| `dsh web` exits within 5s of spawn | `try_wait` returns `Some(_)` | Log ERROR + stdout content + immediate respawn |
| Config file mtime damaged/corrupt | Parse error | Log WARN + keep old config |
| Tray init fails (non-interactive session) | `Shell_NotifyIcon` returns error | Log WARN + continue headless |
| Disk full | `write_all` returns error | Close file handle, attempt reopen next log write |
| Ctrl-C / SIGTERM | OS signal | Graceful exit (kill dsh web, flush logs, exit 0) |
| Task Manager end | OS terminates daemon | dsh web survives as orphan — acceptable MVP behavior (document in README) |
| Config reload mid-spawn | mtime watch | Apply on next spawn; running process keeps old config until restart |

---

## 7. Testing Strategy

### Unit tests (Rust, `cargo test`)
- `config::types::deserialize` round-trip with sample JSON.
- `state::machine::transitions` table-driven test: feed events, assert state transitions.
- `health::probe::tcp_connect` with mock socket (loopback listener on ephemeral port).
- `log::rotate::keep_last_n` with temp directory.

### Integration tests
- Spawn a dummy HTTP server in a test thread that responds with `__DSH_BOOT__` to GET `/`.
- Point daemon at this dummy via env-overridden config.
- Verify: ACTIVE state reached within grace, CRASH triggered when dummy stops responding, restart loop works.
- Tray UI tests skipped (no automated harness for Shell_NotifyIcon; manual QA only).

### Manual acceptance checklist
1. Start daemon → verify tray icon appears, orange initially.
2. Verify dsh web starts and port 3080 is reachable.
3. Verify tray turns green within ~30s (grace + boot marker check).
4. Kill dsh web manually → verify daemon restarts it within ~5s, tray flashes orange → green.
5. Edit `Config.json` (change short_interval_sec from 2 to 1) → verify daemon picks up new value within 5s (log shows reload).
6. Right-click tray → `Restart DSH` → verify dsh web restarts, daemon stays up.
7. Right-click tray → `Open DSH Web` → verify browser opens to localhost:3080.
8. Right-click tray → `Exit Daemon` → verify both daemon and dsh web exit cleanly.
9. Edit `Config.json` to invalid value (port = "abc") → verify daemon logs error but stays up.
10. With `dsh` not in PATH → verify daemon logs ERROR but stays alive (doesn't crash).

---

## 8. Project Layout

```
F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\
├── Cargo.toml
├── README.md
├── src/
│   ├── main.rs                 # entry point, wires components
│   ├── config/
│   │   ├── mod.rs              # ConfigLoader + mtime watcher
│   │   └── types.rs            # serde structs
│   ├── state/
│   │   ├── mod.rs              # State enum + transitions
│   │   └── events.rs           # StateEvent enum
│   ├── process/
│   │   ├── mod.rs              # ProcessManager (spawn/kill)
│   │   └── log_capture.rs      # stdout/stderr piped readers
│   ├── health/
│   │   ├── mod.rs              # HealthProber (short + long loops)
│   │   └── probe.rs            # TCP + HTTP implementations
│   ├── tray/
│   │   ├── mod.rs              # tray event loop + command channel
│   │   └── icon.rs             # dynamic color icon generation
│   ├── log/
│   │   ├── mod.rs              # LogManager (daemon + child logs)
│   │   └── rotate.rs           # keep-N rotation
│   └── signal.rs               # ctrlc handler
├── config/
│   ├── dsh-launcher-daemon_Config.ps1    # entry, loads JSON, exports variables
│   └── dsh-launcher-daemon_Config.json   # parameter pool
├── scripts/
│   └── start.bat                            # `start "" dsh-launcher-daemon.exe`
├── log/                                     # created at runtime
└── tests/
    ├── state_machine.rs
    ├── config_loader.rs
    └── integration.rs
```

---

## 9. Build and Release

```bash
# Dev
cargo run

# Release Windows EXE
cargo build --release
# Output: target/release/dsh-launcher-daemon.exe (~2-4 MB)
# Optional: UPX compress to ~1 MB
```

No installer. The user copies the EXE + `config/` + `scripts/` to a stable location and creates a shortcut (or adds `start.bat` to startup folder manually — no auto-install).

---

## 10. Open Questions / Future Work

(Recorded for awareness, not blocking MVP.)

1. **Circuit breaker enforcement** — designed but only logs in MVP. Could enable in a 0.2 release.
2. **Web UI control panel** — DSH itself can host a status page; would close the loop nicely.
3. **Cross-platform** — Linux daemon exists, macOS needs `NSStatusItem`. Significant work.
4. **Multi-command supervision** — user could one day want to supervise `dsh web` + a custom MCP server. Out of MVP scope.
5. **Orphan cleanup on hard kill** — if daemon is force-killed, dsh web survives. A PID file + startup-time orphan check could clean this up.
6. **Structured logging** — current design uses free-form text logs. Could move to JSON Lines for better tooling later.

---

## 11. Acceptance Criteria (Definition of Done for MVP)

- [ ] `dsh-launcher-daemon.exe` builds on Windows with `cargo build --release`.
- [ ] `start.bat` launches the daemon detached from console.
- [ ] Config files in `config/` are loaded at startup and hot-reloaded on change.
- [ ] Tray icon appears with correct color reflecting state (green/orange/red).
- [ ] Right-click menu items all work (Open DSH Web, Restart DSH, Open Log Folder, Exit Daemon).
- [ ] `dsh web` is spawned and supervised automatically.
- [ ] When `dsh web` crashes, daemon restarts it within 10s, stdout preserved in time-stamped log.
- [ ] Health probe uses both TCP and `__DSH_BOOT__` verification.
- [ ] Graceful exit kills both daemon and `dsh web`.
- [ ] All error scenarios in §6 are handled without daemon crash.
- [ ] README documents installation, configuration, troubleshooting.
- [ ] `cargo test` passes all unit + integration tests.
