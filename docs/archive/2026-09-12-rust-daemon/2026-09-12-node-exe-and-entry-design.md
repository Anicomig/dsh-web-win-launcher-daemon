# 拆分 `dsh_web_command` 为 `node_exe` + `dsh_entry` — Design Spec

**Date:** 2026-09-12
**Author:** Brainstorming session (Claude + user)
**Status:** Draft (awaiting user review)
**Project location:** `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\`

---

## 1. Background and Motivation

The current MVP uses a single config field:

```json
{
  "dsh_web_command": "dsh web"
}
```

The daemon does `Command::new("dsh").args(["web"])` and lets Windows PATH resolution find the `dsh` shim.

### Problem 1: PATH unreliability

DSH is installed as an npm global package (`@deepseek-ai/dsh`) which creates `dsh.cmd` and `dsh` shims in `C:\Users\Anicomig\AppData\Roaming\npm\`. **Whether `dsh` is on PATH depends on**:

- npm version (npm 7+ adds `npm bin -g` to PATH on install)
- Whether the user opened a new shell after install
- Whether a tool like `nvm-windows` rewrote PATH
- Whether the npm prefix is in PATH at all

Real-world symptoms reported by DSH users:
- [Discussion #4019](https://github.com/deepseek-ai/DeepSeek-Harness/discussions/4019): "DeepSeek Harness today after update, startup stuck"
- [Discussion #1424](https://github.com/deepseek-ai/DeepSeek-Harness/discussions/1424): "How long does it take to start Harness? I counted it takes 5 minutes"

The daemon's failure mode is **silent**: `Command::new("dsh")` returns `Err(program not found)`, the daemon logs `[ERROR] spawn failed: ...`, and the user sees an orange icon forever with no actionable diagnostic.

### Problem 2: No warmup control

DSH startup involves:
- Node interpreter JIT compilation of the `dsh` bin + dependencies (~2-30s first time)
- Module resolution + ESM loading (~5-60s first time)
- Plugin loading (LSP, MCP, hooks) (~10-120s)

If `dsh web` crashes after startup and the daemon restarts it, **every restart is a cold start**. OpenClaw mitigated this by:
- Explicit `node_exe` + `openclaw_entry` paths
- Letting OpenClaw itself manage a "warmup" step (config comment: "Node version check + compile cache + warmup")
- Caching compiled artifacts on disk (`.openclaw/canvas/`)

### Precedent: OpenclawLauncherDaemon

OpenclawLauncherDaemon split paths into two fields:

```powershell
$CONFIG_NODE_EXE        = "D:\Program Files\nodejs\node.exe"
$CONFIG_OPENCLAW_ENTRY = "C:\Users\Anicomig\AppData\Roaming\npm\node_modules\openclaw\openclaw.mjs"
```

Then spawns: `node.exe openclaw.mjs gateway --port 18789`.

**Result**: 5+ months of stable operation with no PATH-related failures.

---

## 2. Scope

### In scope (this change)

- Split `dsh_web_command` into two fields: `node_exe` and `dsh_entry`.
- Add `validate()` checks at startup: `node --version` works, `dsh_entry` file exists.
- Add automatic migration: if a JSON contains `dsh_web_command` but not the new fields, parse it, write the new fields, keep `dsh_web_command` as a deprecated comment for one cycle.
- Update `ProcessManager::spawn` to use the new fields.
- Update tests.
- Update docs (`docs/02-CONFIGURATION.md`, `release/docs/02-CONFIGURATION.md`).

### Out of scope (deferred)

- Active warmup (running dsh once before supervising it) — kept as documentation note.
- Caching compiled artifacts — DSH's responsibility.
- Pre-flight `dsh --version` — too slow to run on every spawn.
- Cross-platform path handling — Windows-only already.

---

## 3. Decisions Locked During Brainstorming

| Dimension | Decision |
|-----------|----------|
| Field naming | `node_exe` (path or name of node binary) + `dsh_entry` (path or name of dsh bin/entry) |
| Default values | `node_exe = "node"`, `dsh_entry = "dsh"` (both rely on PATH for the default) |
| Old `dsh_web_command` | Auto-migrate to new fields on first load, leave as deprecated key |
| Warmup | None (documented only) |
| Validation | Startup: `node --version` must succeed AND `dsh_entry` must exist as file or be on PATH |
| Failure semantics | Validation failure: log error, daemon refuses to start (exit code 2) |
| Backward compat | Yes for the migration transition; once migrated, `dsh_web_command` is ignored |

---

## 4. New Config Schema

```rust
pub struct Config {
    pub node_exe: String,           // NEW: default "node"
    pub dsh_entry: String,          // NEW: default "dsh"
    pub dsh_web_args: Vec<String>,  // NEW: default ["web"]
    // DEPRECATED (kept for migration only):
    pub dsh_web_command: Option<String>,

    pub dsh_web_cwd: Option<String>,
    pub dsh_web_env: HashMap<String, String>,
    pub health: HealthConfig,
    pub process: ProcessConfig,
    pub logs: LogsConfig,
}
```

### Default JSON

```json
{
  "node_exe": "node",
  "dsh_entry": "dsh",
  "dsh_web_args": ["web"],
  "dsh_web_cwd": null,
  "dsh_web_env": {},
  "health": { ... },
  "process": { ... },
  "logs": { ... }
}
```

### Migration

If loader sees `dsh_web_command` in JSON:
1. Parse it with `split_whitespace()` → first token = `dsh_entry`, rest = `dsh_web_args`
2. If `node_exe` missing → set to `"node"`
3. Write the new fields back to JSON
4. Mark `dsh_web_command` as deprecated (leave in JSON for one release)
5. Log: `[CONFIG] migrated from deprecated dsh_web_command to node_exe/dsh_entry/dsh_web_args`

### Spawn logic

```rust
// Before:
let mut parts = config.dsh_web_command.split_whitespace();
let prog = parts.next().unwrap();
let args: Vec<&str> = parts.collect();
Command::new(prog).args(&args)...

// After:
Command::new(&config.node_exe)
    .arg(&config.dsh_entry)
    .args(&config.dsh_web_args)
    ...
```

---

## 5. Startup Validation

New function `validate_paths()` called from `ConfigLoader::load()` after schema validation:

```rust
pub fn validate_paths(node_exe: &str, dsh_entry: &str) -> Result<()> {
    // 1. node_exe must either:
    //    a) be a valid path to an existing .exe, OR
    //    b) be "node" / resolve via `where node` / PATH lookup
    if !path_exists(node_exe) && !is_on_path(node_exe) {
        bail!("node_exe '{}' not found and not on PATH", node_exe);
    }

    // 2. dsh_entry must either:
    //    a) be a valid path to an existing file, OR
    //    b) resolve via PATH lookup
    if !path_exists(dsh_entry) && !is_on_path(dsh_entry) {
        bail!("dsh_entry '{}' not found and not on PATH", dsh_entry);
    }

    // 3. Bonus: try `node --version` to catch runtime errors early
    run_quick_check(node_exe, "--version")?;

    Ok(())
}
```

### Error messages

The user gets actionable errors like:

```
[CONFIG] startup validation failed: node_exe 'node' not found and not on PATH
hint: install Node.js or set node_exe to an absolute path like "D:\\Program Files\\nodejs\\node.exe"
```

```
[CONFIG] startup validation failed: dsh_entry 'dsh' not found and not on PATH
hint: install @deepseek-ai/dsh globally (`npm install -g @deepseek-ai/dsh`) or set dsh_entry to an absolute path
```

---

## 6. Affected Files

- `src/config/types.rs` — add `node_exe`, `dsh_entry`, `dsh_web_args`; deprecate `dsh_web_command` (keep as `Option<String>`)
- `src/config/mod.rs` — `validate_paths()`, `migrate_deprecated()`; integrate into `load()`
- `src/process/mod.rs` — change `spawn()` to use `node_exe + dsh_entry + dsh_web_args`
- `src/main.rs` — call `validate_paths()` at startup, fail fast with exit code 2 on error
- `config/dsh-launcher-daemon_Config.json` — update sample with new fields
- `release/config/dsh-launcher-daemon_Config.json.example` — update sample
- `docs/02-CONFIGURATION.md` — rewrite `dsh_web_command` section, add `node_exe/dsh_entry/dsh_web_args` rows
- `release/docs/02-CONFIGURATION.md` — same

---

## 7. Testing

- Unit: `Config::validate_paths()` with various path combinations (existing file, non-existent, on PATH, not on PATH).
- Unit: migration from `dsh_web_command` → new fields (parsing, writing back, deprecated key preserved).
- Unit: `ProcessManager::spawn()` constructs the right `Command` (assert on `cmd.get_program() == node_exe` etc.).
- Manual: load a JSON with only `dsh_web_command`, verify daemon logs migration message and spawns correctly.

---

## 8. Open Questions / Future Work

1. **Per-platform `where` implementation**: `where node` is Windows-specific. Use `which` crate (cross-platform) but ship Windows-only build for now.
2. **Warmup step**: future enhancement; run `node <dsh_entry> --version` once at startup to warm Node's module cache, log duration.
3. **Validation timing**: today, validation runs at startup only. After config reload, `node_exe` changes won't re-trigger validation. Could add to reload path if needed.

---

## 9. Acceptance Criteria

- [ ] Config schema has `node_exe`, `dsh_entry`, `dsh_web_args`; `dsh_web_command` is `Option<String>` (deprecated).
- [ ] `validate_paths()` exists and produces clear errors for missing files / PATH issues.
- [ ] Migration: JSON with `dsh_web_command` only is parsed, expanded to new fields, and written back.
- [ ] `ProcessManager::spawn()` uses the new fields and produces a Command of form `node <dsh_entry> <args...>`.
- [ ] `cargo test --offline` passes (all 26+ tests + new ones).
- [ ] `cargo build --offline --release` succeeds.
- [ ] Sample JSON files updated.
- [ ] Docs (both `docs/` and `release/docs/`) updated.
- [ ] Migration is idempotent: running twice doesn't break.
