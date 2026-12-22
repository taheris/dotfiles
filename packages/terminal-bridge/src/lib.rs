//! The window model and IPC shared by terminal-bridge and wm-session.

use serde_json::Value;
use std::process::Command;

pub type Result<T> = std::result::Result<T, String>;
pub const OMNI_CTL: &str = "/Applications/OmniWM.app/Contents/MacOS/omniwmctl";

pub fn output(program: &str, args: &[&str]) -> Result<String> {
    let result = Command::new(program)
        .args(args)
        .output()
        .map_err(|e| format!("{program}: {e}"))?;
    if !result.status.success() {
        return Err(format!(
            "{program}: {}",
            String::from_utf8_lossy(&result.stderr).trim()
        ));
    }
    String::from_utf8(result.stdout)
        .map(|s| s.trim_end_matches('\n').to_owned())
        .map_err(|e| e.to_string())
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Window {
    pub id: String,
    pub pid: Option<u32>,
    pub app: String,
    pub title: String,
    pub workspace: Option<String>,
    pub workspace_number: Option<u64>,
    pub column: Option<u64>,
    pub row: Option<u64>,
    pub focused: bool,
    pub fullscreen: bool,
}

impl Window {
    pub fn terminal(&self) -> bool {
        matches!(
            self.app.as_str(),
            "Alacritty" | "alacritty" | "org.alacritty"
        )
    }
}

fn scalar(value: &Value) -> Option<String> {
    value
        .as_str()
        .map(str::to_owned)
        .or_else(|| value.as_u64().map(|v| v.to_string()))
}

pub fn parse_windows(json: &str, kind: WmKind) -> Result<Vec<Window>> {
    let raw: Value = serde_json::from_str(json).map_err(|e| e.to_string())?;
    let list = match kind {
        WmKind::Niri => raw.as_array(),
        WmKind::Omniwm => raw["result"]["payload"]["windows"].as_array(),
    }
    .ok_or("invalid window query response")?;
    list.iter()
        .map(|w| {
            let mut window = Window {
                id: scalar(&w["id"]).ok_or("window has no ID")?,
                pid: w["pid"].as_u64().and_then(|n| n.try_into().ok()),
                title: w["title"].as_str().unwrap_or_default().to_owned(),
                ..Window::default()
            };
            match kind {
                WmKind::Niri => {
                    window.app = w["app_id"].as_str().unwrap_or_default().to_owned();
                    window.workspace = scalar(&w["workspace_id"]);
                    if w["is_floating"] != true {
                        let pos = &w["layout"]["pos_in_scrolling_layout"];
                        window.column = pos[0].as_u64();
                        window.row = pos[1].as_u64();
                    }
                    window.focused = w["is_focused"] == true;
                    window.fullscreen = w["is_fullscreen"] == true;
                }
                WmKind::Omniwm => {
                    window.app = w["app"]["bundleId"].as_str().unwrap_or_default().to_owned();
                    window.workspace = scalar(&w["workspace"]["id"]);
                    // Display names can be emoji and UUIDs change across restarts.
                    window.workspace_number = w["workspace"]["rawName"]
                        .as_str()
                        .and_then(|s| s.parse().ok());
                    if w["mode"] != "floating" && w["isScratchpad"] != true {
                        window.column = w["columnIndex"].as_u64();
                    }
                    window.focused = w["isFocused"] == true;
                    window.fullscreen = w["isFullscreen"] == true;
                }
            }
            Ok(window)
        })
        .collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WmKind {
    Niri,
    Omniwm,
}

impl WmKind {
    pub fn windows(self) -> Result<Vec<Window>> {
        let json = match self {
            Self::Niri => output("niri", &["msg", "-j", "windows"]),
            Self::Omniwm => output(OMNI_CTL, &["query", "windows", "--format", "json"]),
        }?;
        parse_windows(&json, self)
    }

    pub fn focus(self, id: &str) -> Result<()> {
        match self {
            Self::Niri => output("niri", &["msg", "action", "focus-window", "--id", id]),
            Self::Omniwm => output(OMNI_CTL, &["window", "focus", id]),
        }
        .map(|_| ())
    }
}
