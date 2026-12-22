//! One restore per compositor session, then private, periodic checkpoints.
mod ipc;
mod layout;
#[cfg(test)]
mod tests;

use ipc::{launcher, session_id};
use layout::{Desktop, Slot, assign, reconcile, title_key, validate};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use std::{env, thread};
use terminal_bridge::{WmKind, output};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const USAGE: &str = "Usage: wm-session save | restore [--dry-run] [--no-launch] | auto";

#[derive(Debug, Serialize, Deserialize)]
struct Snapshot {
    version: u32,
    session: String,
    windows: Vec<Slot>,
}

#[derive(Deserialize)]
struct LegacyWindow {
    app_id: Option<String>,
    title: Option<String>,
    workspace_idx: Option<u64>,
    column: u64,
    row: u64,
    is_focused: bool,
}

fn load(path: &Path, legacy: Option<&Path>) -> Result<Option<Snapshot>> {
    let mut saved: Snapshot = if path.try_exists()? {
        serde_json::from_slice(&fs::read(path)?)?
    } else if let Some(old) = legacy
        && old.try_exists()?
    {
        let entries: Vec<LegacyWindow> = serde_json::from_slice(&fs::read(old)?)?;
        let windows = entries
            .into_iter()
            .enumerate()
            .filter_map(|(i, w)| {
                // The previous script used 999 for floating windows.
                if w.column == 999 {
                    return None;
                }
                Some(Slot {
                    id: i.to_string(),
                    app: w.app_id?.to_ascii_lowercase(),
                    title_key: title_key(&w.title.unwrap_or_default()),
                    workspace: w.workspace_idx?,
                    column: w.column,
                    row: w.row.max(1),
                    focused: w.is_focused,
                })
            })
            .collect();
        Snapshot {
            version: 1,
            session: String::new(),
            windows,
        }
    } else {
        return Ok(None);
    };
    if saved.version != 1 {
        return Err("unsupported snapshot version".into());
    }
    validate(&mut saved.windows)?;
    Ok((!saved.windows.is_empty()).then_some(saved))
}

fn write(path: &Path, value: &impl Serialize) -> Result<()> {
    let tmp = path.with_extension("tmp");
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(&tmp)?;
    serde_json::to_writer(&mut file, value)?;
    file.sync_all()?;
    fs::rename(tmp, path)?;
    Ok(())
}

fn counts(windows: &[Slot]) -> BTreeMap<&str, usize> {
    let mut counts = BTreeMap::new();
    for w in windows {
        *counts.entry(w.app.as_str()).or_default() += 1;
    }
    counts
}

// Wait for each app, not the total window count. Never retry an outstanding
// launch just because the app is slow; require a new window before the next.
fn settle(wm: WmKind, saved: &[Slot], mut live: Vec<Slot>, dry: bool) -> Result<Vec<Slot>> {
    let wanted = counts(saved);
    let mut requested = BTreeMap::new();
    let start = Instant::now();
    let mut changed = start;
    let grace = Duration::from_secs(if wm == WmKind::Omniwm { 6 } else { 1 });
    loop {
        let current = counts(&live);
        let mut missing = false;
        for (&app, &needed) in &wanted {
            let n = current.get(app).copied().unwrap_or(0);
            if n >= needed {
                continue;
            }
            missing = true;
            if !dry && start.elapsed() < grace {
                continue;
            }
            if requested.get(app).is_some_and(|last| n <= *last) {
                continue;
            }
            if let Some(argv) = launcher(wm, app, n) {
                println!(
                    "{} {app} ({n}/{needed} present)",
                    if dry { "Would open" } else { "Opening" }
                );
                requested.insert(app, n);
                if !dry && let Err(e) = output(argv[0], &argv[1..]) {
                    eprintln!("{app}: {e}");
                }
            }
        }
        if dry
            || start.elapsed() >= Duration::from_secs(30)
            || (!missing && changed.elapsed() >= Duration::from_secs(1))
        {
            return Ok(live);
        }
        thread::sleep(Duration::from_millis(400));
        let next = wm.read()?;
        if next != live {
            changed = Instant::now();
        }
        live = next;
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Auto,
    Save,
    Restore { dry: bool, no_launch: bool },
}

fn ready(wm: WmKind, mode: Mode) -> Result<(String, Vec<Slot>)> {
    // The launch agent and OmniWM start independently at login.
    let start = Instant::now();
    loop {
        let query = session_id(wm).and_then(|id| Ok((id, wm.read()?)));
        if query.is_ok() || mode != Mode::Auto || start.elapsed() >= Duration::from_secs(12) {
            return query;
        }
        thread::sleep(Duration::from_millis(500));
    }
}

fn needs_restore(saved: &Snapshot, session: &str, marker: &Path) -> Result<bool> {
    Ok(saved.session != session
        && (!marker.try_exists()?
            || serde_json::from_slice::<String>(&fs::read(marker)?)? != session))
}

fn execute(wm: WmKind, mode: Mode, root: &Path, legacy: Option<&Path>) -> Result<()> {
    let path = root.join("session.json");
    let marker = root.join("restored.json");
    let (session, live) = ready(wm, mode)?;
    let saved = if mode == Mode::Save {
        None
    } else {
        load(&path, legacy)?
    };
    let (dry, no_launch) = match (mode, &saved) {
        (Mode::Restore { dry, no_launch }, _) => (dry, no_launch),
        (Mode::Auto, Some(snapshot)) if needs_restore(snapshot, &session, &marker)? => {
            // Preserve the last good layout through slow or partial logins.
            write(&root.join("before-restore.json"), snapshot)?;
            (false, false)
        }
        _ => {
            // An empty desktop during logout must not erase the last layout.
            if live.is_empty() {
                return if mode == Mode::Auto {
                    Ok(())
                } else {
                    Err("no tiled windows; retained previous snapshot".into())
                };
            }
            if mode == Mode::Save {
                println!("Saving {} windows to {}", live.len(), path.display());
            }
            return write(
                &path,
                &Snapshot {
                    version: 1,
                    session,
                    windows: live,
                },
            );
        }
    };
    let saved = saved.ok_or("no saved session")?;
    let live = if no_launch {
        live
    } else {
        settle(wm, &saved.windows, live, dry)?
    };
    if session_id(wm)? != session {
        return Err("compositor restarted during restore".into());
    }
    let pairs = assign(&saved.windows, &live, saved.session == session);
    println!(
        "Matched {}/{} saved windows; {} extra",
        pairs.len(),
        saved.windows.len(),
        live.len() - pairs.len()
    );
    let present = counts(&live);
    for (app, n) in counts(&saved.windows) {
        let missing = n.saturating_sub(*present.get(app).unwrap_or(&0));
        if missing > 0 {
            eprintln!("Missing {missing} × {app}");
        }
    }
    let result = reconcile(&wm, &pairs, live, dry);
    // Do not keep launching missing applications on every timer tick.
    if !dry {
        write(&marker, &session)?;
    }
    result?;
    if !dry && mode != Mode::Auto && pairs.len() != saved.windows.len() {
        return Err("incomplete session".into());
    }
    Ok(())
}

fn xdg(var: &str, fallback: &str) -> Result<PathBuf> {
    if let Some(root) = env::var_os(var).filter(|s| !s.is_empty()) {
        return Ok(root.into());
    }
    Ok(PathBuf::from(env::var_os("HOME").ok_or("missing HOME")?).join(fallback))
}

fn run() -> Result<()> {
    let args: Vec<_> = env::args().skip(1).collect();
    let args: Vec<_> = args.iter().map(String::as_str).collect();
    let mode = match args.as_slice() {
        ["-h" | "--help"] => {
            println!("{USAGE}");
            return Ok(());
        }
        ["auto"] => Mode::Auto,
        ["save"] => Mode::Save,
        ["restore", flags @ ..]
            if flags
                .iter()
                .all(|s| matches!(*s, "--dry-run" | "--no-launch")) =>
        {
            Mode::Restore {
                dry: flags.contains(&"--dry-run"),
                no_launch: flags.contains(&"--no-launch"),
            }
        }
        _ => return Err(USAGE.into()),
    };
    let (wm, name) = if cfg!(target_os = "macos") {
        (WmKind::Omniwm, "omniwm")
    } else {
        (WmKind::Niri, "niri")
    };
    let root = xdg("XDG_STATE_HOME", ".local/state")?
        .join("wm-session")
        .join(name);
    let legacy = xdg("XDG_DATA_HOME", ".local/share")?.join("niri-session/session.json");
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&root)?;
    let lock = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(root.join("lock"))?;
    lock.try_lock()?;
    execute(
        wm,
        mode,
        &root,
        (wm == WmKind::Niri).then_some(legacy.as_path()),
    )
}

fn main() {
    if let Err(error) = run() {
        eprintln!("wm-session: {error}");
        std::process::exit(1);
    }
}
