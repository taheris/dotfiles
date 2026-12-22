use super::Result;
use super::layout::{Action, Desktop, Slot, title_key, validate};
use serde::Deserialize;
use std::{collections::HashSet, env, fs, os::unix::fs::MetadataExt};
use terminal_bridge::{OMNI_CTL, Window, WmKind, output};

pub fn session_id(wm: WmKind) -> Result<String> {
    Ok(match wm {
        WmKind::Niri => {
            let socket = env::var("NIRI_SOCKET")?;
            let info = fs::metadata(&socket)?;
            format!("{socket}:{}:{}", info.ino(), info.ctime())
        }
        WmKind::Omniwm => {
            let boot = output("/usr/sbin/sysctl", &["-n", "kern.bootsessionuuid"])?;
            let user = output("/usr/bin/id", &["-u"])?;
            let pid = output("/usr/bin/pgrep", &["-x", "-u", &user, "OmniWM"])?;
            format!("{boot}:{pid}")
        }
    })
}

#[derive(Deserialize)]
struct Workspace {
    id: u64,
    idx: u64,
    output: Option<String>,
}

pub fn slots(windows: Vec<Window>, niri_workspaces: Option<&str>) -> Result<Vec<Slot>> {
    let spaces: Vec<Workspace> = serde_json::from_str(niri_workspaces.unwrap_or("[]"))?;
    // On our single-output niri host idx is unique. Don't silently collapse two
    // outputs onto the same index if another monitor becomes active.
    if spaces
        .iter()
        .filter_map(|s| s.output.as_ref())
        .collect::<HashSet<_>>()
        .len()
        > 1
    {
        return Err("ambiguous niri workspace indices: multiple active outputs".into());
    }
    let mut slots = vec![];
    for w in windows {
        let Some(column) = w.column else {
            continue;
        };
        if w.app.is_empty() {
            continue;
        }
        let workspace = if niri_workspaces.is_some() {
            let id = w
                .workspace
                .as_deref()
                .ok_or("window between workspaces")?
                .parse::<u64>()?;
            spaces
                .iter()
                .find(|s| s.id == id)
                .ok_or("workspace changed during query")?
                .idx
        } else {
            w.workspace_number
                .ok_or("expected numeric OmniWM workspace rawName")?
        };
        slots.push(Slot {
            id: w.id,
            app: w.app.to_ascii_lowercase(),
            title_key: title_key(&w.title),
            workspace,
            column,
            row: w.row.unwrap_or(1),
            focused: w.focused,
        });
    }
    validate(&mut slots)?;
    Ok(slots)
}

impl Desktop for WmKind {
    fn read(&self) -> Result<Vec<Slot>> {
        let windows = self.windows()?;
        let workspaces = match self {
            Self::Niri => Some(output("niri", &["msg", "-j", "workspaces"])?),
            Self::Omniwm => None,
        };
        slots(windows, workspaces.as_deref())
    }

    fn apply(&self, action: &Action) -> Result<()> {
        match (self, action) {
            (_, Action::Focus(id)) => self.focus(id)?,
            (Self::Omniwm, Action::Workspace(id, ws)) => {
                output(
                    OMNI_CTL,
                    &["window", "move-to-workspace", id, &ws.to_string()],
                )?;
            }
            (Self::Omniwm, Action::Column(id, column)) => {
                output(
                    OMNI_CTL,
                    &["window", "move-column-to-index", id, &column.to_string()],
                )?;
            }
            (Self::Niri, Action::Workspace(id, ws)) => {
                output(
                    "niri",
                    &[
                        "msg",
                        "action",
                        "move-window-to-workspace",
                        "--window-id",
                        id,
                        "--focus",
                        "false",
                        &ws.to_string(),
                    ],
                )?;
            }
            (Self::Niri, Action::Column(id, column)) => {
                // Niri has no ID-targeted column move. Check focus before acting.
                self.focus(id)?;
                let raw = output("niri", &["msg", "-j", "focused-window"])?;
                let focused: serde_json::Value = serde_json::from_str(&raw)?;
                if focused["id"].as_u64() != Some(id.parse()?) {
                    return Err("focus changed before column move".into());
                }
                output(
                    "niri",
                    &["msg", "action", "move-column-to-index", &column.to_string()],
                )?;
            }
        }
        Ok(())
    }
}

// Only launch known applications. Neither app IDs nor titles are commands.
// Browser sessions belong to the browser; request at most one launch.
pub fn launcher(wm: WmKind, app: &str, existing: usize) -> Option<&'static [&'static str]> {
    use WmKind::*;
    match (wm, app) {
        (Niri, "alacritty") => Some(&[
            "niri",
            "msg",
            "action",
            "spawn",
            "--",
            "terminal-bridge",
            "launch",
        ]),
        (Niri, "emacs") => Some(&[
            "niri",
            "msg",
            "action",
            "spawn",
            "--",
            "emacsclient",
            "-n",
            "-c",
            "-a",
            "emacs",
        ]),
        (Omniwm, "org.alacritty") => Some(&["terminal-bridge", "launch"]),
        (Omniwm, "org.gnu.emacs") if existing > 0 => Some(&["emacsclient", "-n", "-c"]),
        _ if existing > 0 => None,
        (Omniwm, "org.gnu.emacs") => Some(&["/usr/bin/open", "-g", "-b", "org.gnu.Emacs"]),
        (Omniwm, "com.apple.safari") => Some(&["/usr/bin/open", "-g", "-b", "com.apple.Safari"]),
        (Omniwm, "com.apple.mail") => Some(&["/usr/bin/open", "-g", "-b", "com.apple.mail"]),
        (Omniwm, "com.tidal.desktop") => Some(&["/usr/bin/open", "-g", "-b", "com.tidal.desktop"]),
        (Omniwm, "org.mozilla.firefox") => {
            Some(&["/usr/bin/open", "-g", "-b", "org.mozilla.firefox"])
        }
        (Omniwm, "io.gitlab.librewolf-community") => {
            Some(&["/usr/bin/open", "-g", "-b", "io.gitlab.librewolf-community"])
        }
        (Omniwm, "org.chromium.chromium") => {
            Some(&["/usr/bin/open", "-g", "-b", "org.chromium.Chromium"])
        }
        (Niri, "librewolf") => Some(&["niri", "msg", "action", "spawn", "--", "librewolf"]),
        (Niri, "firefox") => Some(&["niri", "msg", "action", "spawn", "--", "firefox"]),
        (Niri, "chromium") => Some(&["niri", "msg", "action", "spawn", "--", "chromium"]),
        (Niri, "chrome" | "google-chrome") => {
            Some(&["niri", "msg", "action", "spawn", "--", "google-chrome"])
        }
        _ => None,
    }
}
