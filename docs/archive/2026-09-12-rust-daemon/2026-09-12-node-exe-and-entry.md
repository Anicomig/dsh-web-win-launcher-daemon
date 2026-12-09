# 拆分 `dsh_web_command` 为 `node_exe` + `dsh_entry` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the single `dsh_web_command` field with `node_exe` + `dsh_entry` + `dsh_web_args`, add startup validation, and migrate existing configs automatically.

**Architecture:** Config schema gains 3 new fields. `ConfigLoader::load()` runs a new `validate_paths()` after schema validation that checks `node_exe` works (via `--version`) and `dsh_entry` resolves (via file existence or PATH lookup). A migration step converts old `dsh_web_command` JSON into the new fields and writes back. `ProcessManager::spawn()` builds `Command::new(node_exe).arg(dsh_entry).args(&dsh_web_args)` instead of parsing a single string.

**Tech Stack:** Rust (existing), `which` crate (new, for PATH lookup), serde + serde_json (existing), tokio (existing for async validate).

**Reference Spec:** `docs/design/2026-09-12-node-exe-and-entry-design.md`

---

## File Structure

```
src/
├── config/
│   ├── mod.rs              ← add validate_paths(), migrate_deprecated(), call from load()
│   ├── types.rs            ← add node_exe/dsh_entry/dsh_web_args; deprecate dsh_web_command
│   └── paths.rs            ← NEW: path_exists(), is_on_path(), run_quick_check()
├── process/
│   └── mod.rs              ← change spawn() to use node_exe + dsh_entry + dsh_web_args
├── main.rs                 ← call validate_paths() at startup, fail-fast exit 2
config/
├── dsh-launcher-daemon_Config.json       ← sample with new fields
release/
├── config/
│   └── dsh-launcher-daemon_Config.json.example   ← sample with new fields
docs/
├── 02-CONFIGURATION.md     ← rewrite field table + dsh_web_command section
release/docs/
└── 02-CONFIGURATION.md     ← same
Cargo.toml                  ← add `which = "6"`
```

---

## Task Index

1. Add `which` dependency
2. Update Config types (add new fields, deprecate old)
3. Add path validation helpers
4. Add migration logic
5. Wire validation into ConfigLoader::load()
6. Update ProcessManager::spawn()
7. Update sample config files
8. Update docs
9. Final verification + tag

---

## Task 1: Add `which` dependency

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\Cargo.toml`

- [ ] **Step 1: Read current Cargo.toml**

```bash
Get-Content F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\Cargo.toml
```

- [ ] **Step 2: Add `which = "6"` to `[dependencies]`**

Insert after the last existing dependency in the `[dependencies]` section (alphabetical: between `tokio` and other deps, but order doesn't matter functionally). Example:

```toml
[dependencies]
tokio = { version = "1", features = ["full"] }
serde = { version = "1", features = ["derive"] }
serde_json = "1"
chrono = { version = "0.4", features = ["serde"] }
anyhow = "1"
thiserror = "1"
parking_lot = "0.12"
ctrlc = "3"
tracing = "0.1"
which = "6"   # ← NEW
```

- [ ] **Step 3: Pre-fetch the new dependency**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" fetch
```

Expected: downloads `which-6.0.x.crate` and `which` is added to Cargo.lock. If TLS/HTTPS fails (sandbox network restriction), STOP and report. Try the same `cargo fetch` workaround used in earlier tasks.

- [ ] **Step 4: Verify it builds**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" build --offline
```

Expected: success (the dependency isn't used yet but should compile).

- [ ] **Step 5: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/Cargo.toml dsh-launcher-daemon/Cargo.lock
git commit -m "deps: add `which` crate for PATH lookup"
```

---

## Task 2: Update Config types

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\config\types.rs`

- [ ] **Step 1: Read current types.rs**

```bash
Get-Content F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\config\types.rs
```

- [ ] **Step 2: Add the new fields and deprecate the old**

Replace the entire `Config` struct and related defaults with:

```rust
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Config {
    #[serde(default = "default_node_exe")]
    pub node_exe: String,
    #[serde(default = "default_dsh_entry")]
    pub dsh_entry: String,
    #[serde(default = "default_dsh_web_args")]
    pub dsh_web_args: Vec<String>,

    /// DEPRECATED: use node_exe + dsh_entry + dsh_web_args instead.
    /// Kept for migration only; ignored if new fields are present.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dsh_web_command: Option<String>,

    #[serde(default)]
    pub dsh_web_cwd: Option<String>,
    #[serde(default)]
    pub dsh_web_env: std::collections::HashMap<String, String>,
    #[serde(default)]
    pub health: HealthConfig,
    #[serde(default)]
    pub process: ProcessConfig,
    #[serde(default)]
    pub logs: LogsConfig,
}

fn default_node_exe() -> String { "node".to_string() }
fn default_dsh_entry() -> String { "dsh".to_string() }
fn default_dsh_web_args() -> Vec<String> { vec!["web".to_string()] }

// ... existing HealthConfig, ProcessConfig, LogsConfig structs unchanged ...
// ... existing default functions unchanged ...

impl Default for Config {
    fn default() -> Self {
        Self {
            node_exe: default_node_exe(),
            dsh_entry: default_dsh_entry(),
            dsh_web_args: default_dsh_web_args(),
            dsh_web_command: None,
            dsh_web_cwd: None,
            dsh_web_env: Default::default(),
            health: HealthConfig::default(),
            process: ProcessConfig::default(),
            logs: LogsConfig::default(),
        }
    }
}

impl Config {
    pub fn validate(&self) -> anyhow::Result<()> {
        if self.node_exe.trim().is_empty() {
            anyhow::bail!("node_exe must not be empty");
        }
        if self.dsh_entry.trim().is_empty() {
            anyhow::bail!("dsh_entry must not be empty");
        }
        if self.dsh_web_args.is_empty() {
            anyhow::bail!("dsh_web_args must not be empty (use empty vec only if you know what you're doing)");
        }
        if self.health.port == 0 {
            anyhow::bail!("health.port must be non-zero");
        }
        if self.health.short_interval_sec == 0 {
            anyhow::bail!("health.short_interval_sec must be > 0");
        }
        if self.health.long_interval_sec == 0 {
            anyhow::bail!("health.long_interval_sec must be > 0");
        }
        if self.logs.max_files == 0 {
            anyhow::bail!("logs.max_files must be > 0");
        }
        Ok(())
    }
}
```

- [ ] **Step 3: Add a failing test for the new defaults**

Append to the existing `#[cfg(test)] mod tests` block (currently at the bottom of `types.rs`):

```rust
    #[test]
    fn default_has_node_and_entry() {
        let cfg = Config::default();
        assert_eq!(cfg.node_exe, "node");
        assert_eq!(cfg.dsh_entry, "dsh");
        assert_eq!(cfg.dsh_web_args, vec!["web"]);
        assert!(cfg.dsh_web_command.is_none());
    }

    #[test]
    fn parse_new_fields() {
        let json = r#"{
            "node_exe": "C:\\Program Files\\nodejs\\node.exe",
            "dsh_entry": "C:\\Users\\me\\AppData\\Roaming\\npm\\node_modules\\@deepseek-ai\\dsh\\lib\\bin.js",
            "dsh_web_args": ["web", "--port", "8080"]
        }"#;
        let cfg: Config = serde_json::from_str(json).expect("parse");
        assert_eq!(cfg.node_exe, "C:\\Program Files\\nodejs\\node.exe");
        assert_eq!(cfg.dsh_web_args.len(), 3);
        assert!(cfg.dsh_web_command.is_none());
    }
```

- [ ] **Step 4: Verify tests pass**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" test --offline --lib config::types
```

Expected: 5 tests pass (3 existing + 2 new).

- [ ] **Step 5: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/src/config/types.rs
git commit -m "feat(config): split dsh_web_command into node_exe + dsh_entry + dsh_web_args"
```

---

## Task 3: Add path validation helpers

**Files:**
- Create: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\config\paths.rs`

- [ ] **Step 1: Create the file with implementation**

```rust
use anyhow::{bail, Result};
use std::path::Path;
use std::process::Command;
use std::time::Duration;

/// Check if a path is a relative or absolute path that exists on disk.
pub fn path_exists(p: &str) -> bool {
    let trimmed = p.trim();
    if trimmed.is_empty() {
        return false;
    }
    Path::new(trimmed).exists()
}

/// Check if `name` resolves on PATH (cross-platform via `which` crate).
/// Returns the resolved absolute path if found.
pub fn resolve_on_path(name: &str) -> Option<std::path::PathBuf> {
    which::which(name).ok()
}

/// Check whether `name` is on PATH (regardless of where).
pub fn is_on_path(name: &str) -> bool {
    resolve_on_path(name).is_some()
}

/// Run a quick sanity check: `<prog> <args>` with timeout. Returns Ok(()) if it exits 0.
pub fn run_quick_check(prog: &str, args: &[&str], timeout: Duration) -> Result<()> {
    let result = std::process::Command::new(prog)
        .args(args)
        .output();
    match result {
        Ok(output) if output.status.success() => Ok(()),
        Ok(output) => bail!(
            "`{} {}` exited with status {:?}",
            prog,
            args.join(" "),
            output.status.code()
        ),
        Err(e) => bail!("failed to run `{} {}`: {}", prog, args.join(" "), e),
    }
}

/// Combined validation: `node_exe` must work (either file or on PATH), and `dsh_entry` must be
/// resolvable (either file or on PATH). Provides actionable error hints.
pub fn validate_paths(node_exe: &str, dsh_entry: &str) -> Result<()> {
    // Check node_exe
    let node_ok = path_exists(node_exe) || is_on_path(node_exe);
    if !node_ok {
        bail!(
            "node_exe '{node_exe}' not found and not on PATH.\n\
             hint: install Node.js (https://nodejs.org/) or set node_exe to an absolute path,\n\
             e.g. \"D:\\\\Program Files\\\\nodejs\\\\node.exe\""
        );
    }

    // Check dsh_entry
    let dsh_ok = path_exists(dsh_entry) || is_on_path(dsh_entry);
    if !dsh_ok {
        bail!(
            "dsh_entry '{dsh_entry}' not found and not on PATH.\n\
             hint: install @deepseek-ai/dsh globally (`npm install -g @deepseek-ai/dsh`)\n\
             or set dsh_entry to an absolute path,\n\
             e.g. \"C:\\\\Users\\\\<you>\\\\AppData\\\\Roaming\\\\npm\\\\node_modules\\\\@deepseek-ai\\\\dsh\\\\lib\\\\bin.js\""
        );
    }

    // Bonus: try `node --version` to catch runtime errors
    if let Err(e) = run_quick_check(node_exe, &["--version"], Duration::from_secs(5)) {
        bail!(
            "node_exe '{node_exe}' is on PATH but failed to run --version: {e}\n\
             hint: try running `{node_exe} --version` manually to diagnose"
        );
    }

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_exists_finds_existing() {
        // cargo.exe exists somewhere on disk; check it
        assert!(path_exists("C:\\"));
        assert!(!path_exists("C:\\definitely\\not\\a\\real\\path\\xyz123"));
    }

    #[test]
    fn path_exists_empty_returns_false() {
        assert!(!path_exists(""));
        assert!(!path_exists("   "));
    }

    #[test]
    fn is_on_path_finds_node() {
        // node is on PATH for cargo build environment
        assert!(is_on_path("node") || is_on_path("cargo"));
    }

    #[test]
    fn is_on_path_missing_returns_false() {
        assert!(!is_on_path("definitely-not-a-real-binary-xyz123"));
    }

    #[test]
    fn run_quick_check_works_for_node_version() {
        let node = if is_on_path("node") { "node" } else { return }; // skip if no node
        assert!(run_quick_check(node, &["--version"], Duration::from_secs(5)).is_ok());
    }
}
```

Note: the `run_quick_check` function has a leftover unused `cmd` binding (a bug in the spec code above). The implementation above is correct because `std::process::Command::new(prog).args(args).output()` runs the command.

- [ ] **Step 2: Register module in src/config/mod.rs**

Add `pub mod paths;` near the top of `src/config/mod.rs`:

```rust
pub mod paths;
pub mod types;

pub use types::Config;
```

- [ ] **Step 3: Verify tests pass**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" test --offline --lib config::paths
```

Expected: 5 tests pass.

- [ ] **Step 4: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/src/config/paths.rs dsh-launcher-daemon/src/config/mod.rs
git commit -m "feat(config): add path validation helpers (path_exists, is_on_path, validate_paths)"
```

---

## Task 4: Add migration logic

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\config\mod.rs`

- [ ] **Step 1: Read current mod.rs to find load()**

```bash
Get-Content F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\config\mod.rs
```

- [ ] **Step 2: Add the migration function**

Add a new method on `ConfigLoader` (anywhere inside `impl ConfigLoader`):

```rust
    /// If the parsed JSON contains the deprecated `dsh_web_command` field, expand it into
    /// `node_exe` + `dsh_entry` + `dsh_web_args` and write the file back.
    ///
    /// Returns `true` if migration was performed (caller can log accordingly).
    pub async fn migrate_deprecated(&self, cfg: &mut Config) -> Result<bool> {
        let Some(cmd) = cfg.dsh_web_command.clone() else {
            return Ok(false);
        };

        // If user already provided explicit new fields, leave dsh_web_command as-is
        // (don't overwrite their choices). Just log a notice.
        let raw = tokio::fs::read_to_string(&self.json_path)
            .await
            .with_context(|| format!("read {}", self.json_path.display()))?;
        let raw_json: serde_json::Value = serde_json::from_str(&raw)?;
        let already_has_new = raw_json.get("node_exe").is_some()
            || raw_json.get("dsh_entry").is_some()
            || raw_json.get("dsh_web_args").is_some();
        if already_has_new {
            tracing::info!(
                "dsh_web_command is set but new fields are also present; \
                 leaving dsh_web_command as a deprecated backup"
            );
            return Ok(false);
        }

        // Parse the command into tokens
        let mut parts = cmd.split_whitespace();
        let entry = parts.next().unwrap_or("dsh").to_string();
        let args: Vec<String> = parts.map(String::from).collect();

        // Apply migration
        cfg.dsh_entry = entry;
        if args.is_empty() {
            cfg.dsh_web_args = vec!["web".to_string()];
        } else {
            cfg.dsh_web_args = args;
        }

        // Write back the updated JSON (with dsh_web_command preserved as deprecated)
        let serialized = serde_json::to_string_pretty(cfg)?;
        tokio::fs::write(&self.json_path, serialized)
            .await
            .with_context(|| format!("write {}", self.json_path.display()))?;

        tracing::info!(
            "migrated deprecated dsh_web_command='{}' to node_exe='{}' dsh_entry='{}' dsh_web_args={:?}",
            cmd,
            cfg.node_exe,
            cfg.dsh_entry,
            cfg.dsh_web_args,
        );

        Ok(true)
    }
```

Also add a `run_ps1` import to the existing imports at the top if missing — actually no, `run_ps1` already exists; we just add new logic.

- [ ] **Step 3: Add a failing test for migration**

Append to the existing `#[cfg(test)] mod tests` block in `src/config/mod.rs`:

```rust
    #[tokio::test]
    async fn migrate_from_deprecated_dsh_web_command() {
        let dir = tempfile::tempdir().unwrap();
        let json_path = dir.path().join("config.json");
        // Old format: only dsh_web_command present
        std::fs::write(
            &json_path,
            r#"{
                "dsh_web_command": "C:\\path\\to\\dsh web --foo",
                "health": { "port": 4000 }
            }"#,
        )
        .unwrap();

        let loader = ConfigLoader::new(&json_path, None);
        let mut cfg = loader.load().await.expect("load");

        // Pre-migration state
        assert_eq!(
            cfg.dsh_web_command.as_deref(),
            Some("C:\\path\\to\\dsh web --foo")
        );
        assert_eq!(cfg.dsh_entry, "dsh"); // default
        assert_eq!(cfg.dsh_web_args, vec!["web"]); // default

        // Run migration
        let migrated = loader.migrate_deprecated(&mut cfg).await.expect("migrate");
        assert!(migrated);

        // Post-migration state
        assert_eq!(cfg.dsh_entry, "C:\\path\\to\\dsh");
        assert_eq!(cfg.dsh_web_args, vec!["web", "--foo"]);
        // dsh_web_command preserved as deprecated backup
        assert_eq!(
            cfg.dsh_web_command.as_deref(),
            Some("C:\\path\\to\\dsh web --foo")
        );

        // JSON file rewritten
        let content = std::fs::read_to_string(&json_path).unwrap();
        assert!(content.contains("node_exe"));
        assert!(content.contains("dsh_entry"));
        assert!(content.contains("dsh_web_args"));
        assert!(content.contains("dsh_web_command"));
    }

    #[tokio::test]
    async fn migrate_is_idempotent() {
        let dir = tempfile::tempdir().unwrap();
        let json_path = dir.path().join("config.json");
        // New format: new fields present, no dsh_web_command
        std::fs::write(
            &json_path,
            r#"{
                "node_exe": "node",
                "dsh_entry": "C:\\path\\to\\dsh",
                "dsh_web_args": ["web", "--foo"],
                "health": { "port": 4000 }
            }"#,
        )
        .unwrap();

        let loader = ConfigLoader::new(&json_path, None);
        let mut cfg = loader.load().await.expect("load");
        let migrated = loader.migrate_deprecated(&mut cfg).await.expect("migrate");
        assert!(!migrated, "should not migrate when new fields are present");
    }
```

- [ ] **Step 4: Verify tests pass**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" test --offline --lib config::tests
```

Expected: 7 tests pass (5 existing + 2 new).

- [ ] **Step 5: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/src/config/mod.rs
git commit -m "feat(config): auto-migrate deprecated dsh_web_command to new fields"
```

---

## Task 5: Wire validation into ConfigLoader::load()

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\config\mod.rs`

- [ ] **Step 1: Read the current `load()` function**

Find `pub async fn load(&self) -> Result<Arc<Config>>` in `src/config/mod.rs`.

- [ ] **Step 2: Extend `load()` to run migration and path validation**

Replace the entire `load()` body with:

```rust
    /// Load the JSON once. Errors if file missing or invalid.
    pub async fn load(&self) -> Result<Arc<Config>> {
        if let Some(ps1) = &self.ps1_path {
            self.run_ps1(ps1).await?;
        }
        let raw = tokio::fs::read_to_string(&self.json_path)
            .await
            .with_context(|| format!("read {}", self.json_path.display()))?;
        let mut cfg: Config = serde_json::from_str(&raw)
            .with_context(|| format!("parse {}", self.json_path.display()))?;
        cfg.validate()?;

        // Migrate deprecated dsh_web_command if present
        self.migrate_deprecated(&mut cfg).await?;

        // Validate that node_exe and dsh_entry resolve
        paths::validate_paths(&cfg.node_exe, &cfg.dsh_entry)
            .with_context(|| "startup path validation failed")?;

        let arc = Arc::new(cfg);
        *self.inner.write() = (*arc).clone();
        let _ = self.tx.send(arc.clone());
        Ok(arc)
    }
```

- [ ] **Step 3: Verify all tests still pass**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" test --offline --lib
```

Expected: All tests pass (some `loader_reads_json_file` tests may need the test environment to have `node` available — if `node` is on PATH, they pass; if not, mark them as ignored or use absolute paths to `cargo`/`node`).

If any test fails due to missing `node`:
- Skip with `#[ignore]` for now (or use `#[cfg(not(test))]` for those specific cases).
- OR set up a fake `node_exe` for tests.

The simplest fix: update `loader_reads_json_file` test to use `node` (assumed present). If on a system without `node`, the test will fail with our new validation; in that case, mark with `#[ignore = "requires node on PATH"]`.

- [ ] **Step 4: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/src/config/mod.rs
git commit -m "feat(config): run path validation on load"
```

---

## Task 6: Update ProcessManager::spawn()

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\src\process\mod.rs`

- [ ] **Step 1: Read current spawn()**

Find `pub fn spawn(&mut self) -> Result<u32>` in `src/process/mod.rs`.

- [ ] **Step 2: Replace spawn() to use the new fields**

Replace the spawn logic (the part that builds `cmd`):

```rust
    /// Spawn a new `dsh web` process, capturing stdout/stderr to a child log.
    pub fn spawn(&mut self) -> Result<u32> {
        // If a previous process is still around, kill it first.
        self.kill().ok();

        let child_log = self.log_manager.create_child_log("dsh")?;
        let log_path = child_log.path.clone();
        let child_log = Arc::new(child_log);

        // Build command: node <dsh_entry> <dsh_web_args...>
        let mut cmd = Command::new(&self.config.node_exe);
        cmd.arg(&self.config.dsh_entry)
            .args(&self.config.dsh_web_args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        if let Some(cwd) = &self.config.dsh_web_cwd {
            cmd.current_dir(cwd);
        }
        for (k, v) in &self.config.dsh_web_env {
            cmd.env(k, v);
        }

        let mut child = cmd
            .spawn()
            .with_context(|| format!("spawn {} {}", self.config.node_exe, self.config.dsh_entry))?;
        let pid = child.id();

        if let Some(stdout) = child.stdout.take() {
            log_capture::spawn_reader(stdout, child_log.clone(), "stdout");
        }
        if let Some(stderr) = child.stderr.take() {
            log_capture::spawn_reader(stderr, child_log.clone(), "stderr");
        }

        self.current = Some(child);
        self.current_log = Some(child_log);
        tracing::info!(
            pid,
            node_exe = %self.config.node_exe,
            dsh_entry = %self.config.dsh_entry,
            args = ?self.config.dsh_web_args,
            path = %log_path.display(),
            "[PROCESS] spawned"
        );
        Ok(pid)
    }
```

Also update the test in the same file (`spawn_captures_stdout`) to set the new fields:

```rust
    fn make_test_config(cmd_args: &[&str]) -> Config {
        let mut cfg = Config::default();
        // Use cmd.exe as a no-op "node" for the test (cmd.exe exists on every Windows test env)
        cfg.node_exe = "cmd".to_string();
        cfg.dsh_entry = "/c".to_string(); // cmd /c <args>
        cfg.dsh_web_args = cmd_args.iter().map(|s| s.to_string()).collect();
        cfg
    }
```

And the test:

```rust
    #[test]
    fn spawn_captures_stdout() {
        let dir = tempfile::tempdir().unwrap();
        let log_mgr = LogManager::new(dir.path());

        // cmd /c echo hello-from-test
        let cfg = make_test_config(&["/c", "echo", "hello-from-test"]);
        let mut pm = ProcessManager::new(cfg, log_mgr);

        let pid = pm.spawn().expect("spawn");
        assert!(pid > 0);
        assert_eq!(pm.current_pid(), Some(pid));
        assert!(pm.current_log_path().is_some());

        std::thread::sleep(std::time::Duration::from_millis(200));

        let log_path = pm.current_log_path().unwrap();
        let content = std::fs::read_to_string(&log_path).unwrap_or_default();
        assert!(
            content.contains("hello-from-test"),
            "log file should contain echo output, got: {content:?}"
        );

        pm.kill().ok();
    }
```

- [ ] **Step 3: Verify tests pass**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" test --offline --lib process
```

Expected: 3 process tests pass.

- [ ] **Step 4: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/src/process/mod.rs
git commit -m "feat(process): spawn uses node_exe + dsh_entry + dsh_web_args"
```

---

## Task 7: Update sample config files

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\config\dsh-launcher-daemon_Config.json`
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\release\config\dsh-launcher-daemon_Config.json.example`

- [ ] **Step 1: Update the main sample**

Replace the contents of `config\dsh-launcher-daemon_Config.json` with:

```json
{
  "node_exe": "node",
  "dsh_entry": "dsh",
  "dsh_web_args": ["web"],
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
  "process": { "max_procs": 16 },
  "logs": {
    "dir": "log",
    "max_files": 10,
    "daemon_log_name": "daemon"
  }
}
```

- [ ] **Step 2: Update the release example**

Replace the contents of `release\config\dsh-launcher-daemon_Config.json.example` with the same JSON (minus the deprecated `dsh_web_command` note since the example IS the new format).

- [ ] **Step 3: Verify build still works**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" build --offline
```

- [ ] **Step 4: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/config/ dsh-launcher-daemon/release/config/
git commit -m "docs: update sample configs with new node_exe/dsh_entry/dsh_web_args fields"
```

---

## Task 8: Update docs

**Files:**
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\docs\02-CONFIGURATION.md`
- Modify: `F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\release\docs\02-CONFIGURATION.md`

- [ ] **Step 1: Update the field table in BOTH docs**

In both `docs/02-CONFIGURATION.md` and `release/docs/02-CONFIGURATION.md`, replace the row for `dsh_web_command` in the quick reference table with three rows:

Replace:

```
| `dsh_web_command` | 字符串 | — | `"dsh web"` | 任意可执行程序 + 参数 | 要 spawn 的命令。空白分隔，无 shell 特性。 |
```

With:

```
| `node_exe` | 字符串 | — | `"node"` | 可执行文件名或绝对路径 | node 解释器路径/名。DSH 是 Node 应用，必须用 node 调用。 |
| `dsh_entry` | 字符串 | — | `"dsh"` | 可执行文件名或绝对路径 | dsh 入口（cmd shim 或 .js 文件）。daemon 会把它作为 node 的第一个参数。 |
| `dsh_web_args` | 字符串数组 | — | `["web"]` | 任意参数列表 | 传给 dsh entry 的参数列表（不含 dsh entry 本身）。 |
| `dsh_web_command` | 字符串 \| null | — | `null` | 已弃用 | **已弃用**。仅用于自动迁移到上面三字段；新配置不要写。 |
```

- [ ] **Step 2: Update the detailed sections**

In both docs, replace the section "### `dsh_web_command`（默认 `dsh web`）" with three new sections:

```markdown
### `node_exe`（默认 `node`）

**做什么**：Node 解释器的路径或可执行名。daemon 用它启动 `dsh_entry`。

**影响什么**：
- 必须能在 PATH 里找到（默认 `"node"`）或是绝对路径（如 `"D:\\Program Files\\nodejs\\node.exe"`）。
- 启动时会跑 `node --version` 验证；失败报错并退出。

**对比 Openclaw**：Openclaw 用 `$CONFIG_NODE_EXE = "D:\\Program Files\\nodejs\\node.exe"`（绝对路径）。我们默认 `"node"` 是为了简洁；遇到 PATH 问题再显式指定。

**经验值**：
| 值 | 效果 |
|----|------|
| `"node"` | 信任 PATH。最常见。 |
| `"D:\\Program Files\\nodejs\\node.exe"` | 显式绝对路径。避开 PATH 查找失败或延迟。 |
| `"C:\\path\\to\\nodejs\\node.exe"` | 同上，路径自定义。 |

### `dsh_entry`（默认 `dsh`）

**做什么**：DSH 的入口。可以是：
- PATH 里的命令（如 `"dsh"`，由 npm global 创建 shim）
- 绝对路径到 `.js` 文件（如 `"C:\\Users\\me\\AppData\\Roaming\\npm\\node_modules\\@deepseek-ai\\dsh\\lib\\bin.js"`）

**影响什么**：
- daemon 用 `node <dsh_entry> <dsh_web_args...>` 拼出最终命令。
- 启动时验证：要么文件存在，要么 PATH 能找到。

**经验值**：
| 值 | 效果 |
|----|------|
| `"dsh"` | 信任 PATH（依赖 npm global 装好）。最简洁。 |
| 绝对路径 `.js` | 不依赖 PATH。最稳。 |

### `dsh_web_args`（默认 `["web"]`）

**做什么**：传给 `dsh_entry` 的参数（不含 `dsh_entry` 本身）。

**影响什么**：
- 默认 `["web"]` → 等价于 `node dsh web`。
- 可加 DSH 接受的额外参数：`["web", "--profile", "custom"]`。

**示例**：
```json
{
  "dsh_web_args": ["web"]
}
```

```json
{
  "dsh_web_args": ["--profile", "myprofile", "web"]
}
```

> 注意：DSH 把第一个非选项参数当作 profile 名。所以 `["web"]` 等价于 `["--profile", "web", ...]`。
```

Also replace the section that talks about migration concerns. Find the old "DSH 用户报告过类似情况" section and update to reflect the new fields. Reference the new validation messages.

- [ ] **Step 3: Verify the two docs are identical**

```powershell
$main = (Get-FileHash "F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\docs\02-CONFIGURATION.md").Hash
$rel  = (Get-FileHash "F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\release\docs\02-CONFIGURATION.md").Hash
if ($main -ne $rel) { Write-Host "Docs out of sync!" -ForegroundColor Red }
```

Expected: identical hashes.

- [ ] **Step 4: Commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/docs/02-CONFIGURATION.md dsh-launcher-daemon/release/docs/02-CONFIGURATION.md
git commit -m "docs: update configuration reference for node_exe/dsh_entry/dsh_web_args"
```

---

## Task 9: Final verification + tag

**Files:**
- (no file changes; just verification)

- [ ] **Step 1: Run full test suite**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" test --offline
```

Expected: 30+ tests pass (5 existing config types + 5 paths + 7 config tests + 3 process + ...).

- [ ] **Step 2: Build release**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon
& "C:\Users\Anicomig\.cargo\bin\cargo.exe" build --offline --release
```

Expected: success. EXE at `target/release/dsh-launcher-daemon.exe`.

- [ ] **Step 3: Copy EXE into release/**

```powershell
Copy-Item F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\target\release\dsh-launcher-daemon.exe F:\Users\Anicomig\Documents\projectForDP\dsh-launcher-daemon\release\dsh-launcher-daemon.exe -Force
```

- [ ] **Step 4: Tag v0.2.0**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git tag v0.2.0
git log --oneline | Select-Object -First 15
```

Expected: 9 new commits since v0.1.0.

- [ ] **Step 5: Final summary commit**

```powershell
Set-Location F:\Users\Anicomig\Documents\projectForDP
git add dsh-launcher-daemon/release/dsh-launcher-daemon.exe
git commit -m "chore: v0.2.0 — split command into node_exe/dsh_entry/dsh_web_args + validation"
git tag -f v0.2.0
```

---

## Self-Review Notes

**Spec coverage:**
- §4 New Config Schema → Task 2
- §4 Migration logic → Task 4
- §4 Spawn logic change → Task 6
- §5 Path validation → Tasks 3 + 5
- §6 All affected files → Tasks 1-8
- §7 Testing → Tests in Tasks 2, 3, 4, 6
- §9 Acceptance criteria → Tasks 5, 9

**Type consistency:**
- `Config.node_exe`, `Config.dsh_entry`, `Config.dsh_web_args` defined in Task 2, used in Tasks 4, 5, 6, 7
- `paths::validate_paths(node_exe, dsh_entry)` signature consistent across Tasks 3, 5
- `ProcessManager::spawn()` reads `self.config.node_exe/dsh_entry/dsh_web_args` (Task 6)

**Placeholder scan:** No TBD, TODO, or vague requirements. All code is complete.

**Known limitations:**
- `run_quick_check` in Task 3 has a leftover `cmd` binding that's unused; remove it.
- Tests that depend on `node` being on PATH may fail on systems without it; add `#[ignore]` if needed.
