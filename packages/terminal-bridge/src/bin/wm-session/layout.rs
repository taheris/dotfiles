use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashSet};

use super::Result;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Slot {
    pub id: String,
    pub app: String,
    pub title_key: String,
    pub workspace: u64,
    pub column: u64,
    pub row: u64,
    pub focused: bool,
}

impl Slot {
    pub fn position(&self) -> (u64, u64, u64) {
        (self.workspace, self.column, self.row)
    }
}

// Matching needs equality, not a history of private document and browser titles.
pub fn title_key(title: &str) -> String {
    if title.is_empty() {
        String::new()
    } else {
        format!("{:x}", Sha256::digest(title))
    }
}

pub fn validate(slots: &mut [Slot]) -> Result<()> {
    let mut ids = HashSet::new();
    for w in slots.iter() {
        if w.id.is_empty()
            || !ids.insert(&w.id)
            || w.app.is_empty()
            || w.workspace == 0
            || w.column == 0
        {
            return Err("invalid or duplicate window in session".into());
        }
    }
    slots.sort_by(|a, b| (a.position(), &a.id).cmp(&(b.position(), &b.id)));
    Ok(())
}

// Match all strong identities before any fallback. Never use a persisted ID as
// an IPC target: every assignment holds an ID observed in this live session.
pub fn assign<'a>(saved: &'a [Slot], live: &[Slot], same_session: bool) -> Vec<(&'a Slot, String)> {
    let mut available: Vec<_> = live.iter().collect();
    let mut matches = vec![None; saved.len()];
    let mut reserve = |test: &dyn Fn(&Slot, &Slot) -> bool| {
        for (s, found) in saved.iter().zip(&mut matches) {
            if found.is_some() {
                continue;
            }
            if let Some((i, _)) = available
                .iter()
                .enumerate()
                .filter(|(_, w)| s.app == w.app && test(s, w))
                .min_by_key(|(_, w)| (s.position() != w.position(), s.workspace != w.workspace))
            {
                *found = Some(available.remove(i).id.clone());
            }
        }
    };
    if same_session {
        reserve(&|s, w| s.id == w.id);
    }
    let title = |s: &Slot, w: &Slot| !s.title_key.is_empty() && s.title_key == w.title_key;
    reserve(&|s, w| title(s, w) && s.position() == w.position());
    reserve(&title);
    reserve(&|s, w| s.position() == w.position());
    reserve(&|s, w| s.workspace == w.workspace);
    reserve(&|_, _| true);
    saved
        .iter()
        .zip(matches)
        .filter_map(|(s, id)| Some((s, id?)))
        .collect()
}

#[derive(Debug, PartialEq, Eq)]
pub enum Action {
    Workspace(String, u64),
    Column(String, u64),
    Focus(String),
}

pub trait Desktop {
    fn read(&self) -> Result<Vec<Slot>>;
    fn apply(&self, action: &Action) -> Result<()>;
}

fn find<'a>(live: &'a [Slot], id: &str) -> Option<&'a Slot> {
    live.iter().find(|w| w.id == id)
}

// Re-read after moves, without re-matching. Niri removes empty workspaces and
// renumbers the rest; both WMs shift other columns after an insertion.
pub fn reconcile(
    wm: &impl Desktop,
    pairs: &[(&Slot, String)],
    mut live: Vec<Slot>,
    dry: bool,
) -> Result<()> {
    let mut failed = false;
    let mut apply = |action: Action| {
        println!("{action:?}");
        if !dry && let Err(error) = wm.apply(&action) {
            eprintln!("{action:?}: {error}");
            failed = true;
        }
    };
    let focus = pairs
        .iter()
        .find(|(s, _)| s.focused)
        .map(|(_, id)| id.clone())
        .or_else(|| live.iter().find(|w| w.focused).map(|w| w.id.clone()));
    for _ in 0..3 {
        let mut moved = false;
        for (s, id) in pairs {
            if find(&live, id).is_some_and(|w| w.workspace != s.workspace) {
                apply(Action::Workspace(id.clone(), s.workspace));
                moved = true;
            }
        }
        if !moved || dry {
            break;
        }
        live = wm.read()?;
    }

    // Keep native stacks intact. Only reorder singleton columns, using the
    // positions of matched windows rather than displacing unrelated apps.
    let mut groups = BTreeMap::<u64, Vec<&String>>::new();
    let mut missing = false;
    for (slot, id) in pairs {
        let Some(w) = find(&live, id).filter(|w| w.workspace == slot.workspace) else {
            if !dry {
                eprintln!("{}: missing on workspace {}", slot.app, slot.workspace);
                missing = true;
            }
            continue;
        };
        if live
            .iter()
            .filter(|v| v.workspace == w.workspace && v.column == w.column)
            .count()
            == 1
        {
            groups.entry(w.workspace).or_default().push(id);
        }
    }
    for (workspace, ids) in groups {
        let mut positions: Vec<_> = ids
            .iter()
            .filter_map(|id| find(&live, id).map(|w| w.column))
            .collect();
        positions.sort_unstable();
        for (id, column) in ids.into_iter().zip(positions) {
            let Some(w) = find(&live, id).filter(|w| w.workspace == workspace) else {
                missing = true;
                break;
            };
            if w.column == column {
                continue;
            }
            apply(Action::Column(id.clone(), column));
            if !dry {
                // IPC may acknowledge a command before publishing the new layout.
                let placed = |windows: &[Slot]| {
                    find(windows, id)
                        .is_some_and(|w| w.workspace == workspace && w.column == column)
                };
                live = wm.read()?;
                for _ in 0..5 {
                    if placed(&live) {
                        break;
                    }
                    std::thread::sleep(std::time::Duration::from_millis(40));
                    live = wm.read()?;
                }
                if !placed(&live) {
                    eprintln!("Could not verify column {column} on workspace {workspace}");
                    missing = true;
                    break;
                }
            }
        }
    }
    if let Some(id) = focus
        && find(&live, &id).is_some_and(|w| !w.focused)
    {
        apply(Action::Focus(id));
    }
    if failed || missing {
        return Err("layout only partially restored".into());
    }
    Ok(())
}
