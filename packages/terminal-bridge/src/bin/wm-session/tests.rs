use super::*;
use layout::Action;
use serde_json::json;
use std::cell::RefCell;
use std::os::unix::fs::PermissionsExt;
use terminal_bridge::parse_windows;

fn slot(id: &str, app: &str, title: &str, workspace: u64, column: u64) -> Slot {
    Slot {
        id: id.into(),
        app: app.into(),
        title_key: title_key(title),
        workspace,
        column,
        row: 1,
        focused: false,
    }
}

#[test]
fn normalize_real_ipc_shapes_and_ignore_floating_and_scratchpad() {
    let windows = parse_windows(
        &json!([
            {"id":10,"app_id":"Alacritty","title":"Private","workspace_id":44,
             "layout":{"pos_in_scrolling_layout":[3,2]},"is_focused":true},
            {"id":11,"app_id":"Dialog","is_floating":true,"layout":{}}
        ])
        .to_string(),
        WmKind::Niri,
    )
    .unwrap();
    let spaces = r#"[{"id":44,"idx":2,"output":"DP-1"}]"#;
    assert!(ipc::slots(windows.clone(), Some("[]")).is_err());
    let niri = ipc::slots(windows, Some(spaces)).unwrap();
    assert_eq!(niri.len(), 1);
    assert_eq!(niri[0].position(), (2, 3, 2));
    assert_eq!(niri[0].app, "alacritty");
    assert!(niri[0].focused);
    assert!(!serde_json::to_string(&niri).unwrap().contains("Private"));

    let windows = parse_windows(&json!({"result":{"payload":{"windows":[
        {"id":"ow_live","app":{"bundleId":"com.apple.Safari"},"workspace":{"rawName":"6","displayName":"♥","id":"a-uuid"},"columnIndex":2,"mode":"tiling"},
        {"id":"ow_hidden","app":{"bundleId":"com.apple.Safari"},"columnIndex":1,"isScratchpad":true},
        {"id":"ow_dialog","app":{"bundleId":"com.apple.Safari"},"mode":"floating"}
    ]}}}).to_string(), WmKind::Omniwm).unwrap();
    assert_eq!(
        ipc::slots(windows, None).unwrap(),
        [slot("ow_live", "com.apple.safari", "", 6, 2)]
    );
}

#[test]
fn no_cross_app_title_matches_and_exact_matches_reserved_before_fallback() {
    let saved = [
        slot("a", "browser", "old", 1, 1),
        slot("b", "browser", "keep", 2, 1),
        slot("c", "email", "old", 3, 1),
    ];
    let live = [
        slot("a", "browser", "keep", 1, 1),
        slot("y", "browser", "changed", 1, 2),
        slot("z", "editor", "old", 2, 1),
    ];
    let pairs = assign(&saved, &live, false);
    assert_eq!(pairs, [(&saved[0], "y".into()), (&saved[1], "a".into())]);
    assert_eq!(assign(&saved, &live, true)[0].1, "a");
}

#[test]
fn indistinguishable_windows_keep_existing_slots_and_never_repeat_ids() {
    let saved: Vec<_> = (1..=5)
        .map(|n| slot(&format!("old{n}"), "term", "same", n, 1))
        .collect();
    let live = [
        slot("third", "term", "same", 3, 1),
        slot("first", "term", "same", 1, 1),
        slot("other", "term", "same", 1, 2),
    ];
    let pairs = assign(&saved, &live, false);
    assert_eq!(
        pairs,
        [
            (&saved[0], "first".into()),
            (&saved[1], "other".into()),
            (&saved[2], "third".into())
        ]
    );
}

#[test]
fn only_known_launchers_and_browsers_once() {
    assert!(launcher(WmKind::Niri, "untrusted --command", 0).is_none());
    assert!(launcher(WmKind::Omniwm, "com.apple.preview", 0).is_none());
    assert!(launcher(WmKind::Niri, "librewolf", 0).is_some());
    assert!(launcher(WmKind::Niri, "librewolf", 1).is_none());
    assert!(launcher(WmKind::Omniwm, "com.apple.safari", 1).is_none());
    assert!(launcher(WmKind::Omniwm, "org.alacritty", 4).is_some());
    assert_eq!(
        launcher(WmKind::Omniwm, "org.gnu.emacs", 1).unwrap()[0],
        "emacsclient"
    );
}

struct Fake(RefCell<Vec<Slot>>);
impl Desktop for Fake {
    fn read(&self) -> Result<Vec<Slot>> {
        Ok(self.0.borrow().clone())
    }
    fn apply(&self, action: &Action) -> Result<()> {
        let mut windows = self.0.borrow_mut();
        match action {
            Action::Workspace(id, ws) => {
                let moved = windows.iter().find(|w| w.id == *id).unwrap().clone();
                for w in windows
                    .iter_mut()
                    .filter(|w| w.workspace == moved.workspace && w.column > moved.column)
                {
                    w.column -= 1;
                }
                let column = 1 + windows.iter().filter(|w| w.workspace == *ws).count() as u64;
                let w = windows.iter_mut().find(|w| w.id == *id).unwrap();
                w.workspace = *ws;
                w.column = column;
            }
            Action::Column(id, column) => {
                let moved = windows.iter().find(|w| w.id == *id).unwrap().clone();
                for w in windows
                    .iter_mut()
                    .filter(|w| w.workspace == moved.workspace)
                {
                    if w.id == *id {
                        w.column = *column;
                    } else if (*column..moved.column).contains(&w.column) {
                        w.column += 1;
                    }
                }
            }
            Action::Focus(id) => {
                for w in windows.iter_mut() {
                    w.focused = w.id == *id;
                }
            }
        }
        Ok(())
    }
}

#[test]
fn restores_workspace_column_and_exact_focus_using_one_assignment() {
    let mut saved = [
        slot("1", "browser", "a", 1, 1),
        slot("2", "browser", "b", 1, 2),
        slot("3", "term", "", 2, 1),
    ];
    saved[1].focused = true;
    let live = vec![
        slot("b", "browser", "b", 1, 1),
        slot("t", "term", "", 1, 2),
        slot("a", "browser", "a", 2, 1),
    ];
    let wm = Fake(RefCell::new(live.clone()));
    let pairs = assign(&saved, &live, false);
    reconcile(&wm, &pairs, live.clone(), true).unwrap();
    assert_eq!(wm.read().unwrap(), live);
    reconcile(&wm, &pairs, live, false).unwrap();
    let after = wm.read().unwrap();
    assert_eq!(after[0].position(), (1, 2, 1));
    assert!(after[0].focused);
    assert_eq!(after[1].workspace, 2);
    assert_eq!(after[2].position(), (1, 1, 1));
}

#[test]
fn legacy_import_and_private_snapshot_roundtrip() {
    let root = env::temp_dir().join(format!("wm-session-test-{}", std::process::id()));
    fs::create_dir(&root).unwrap();
    let path = root.join("session.json");
    let legacy = root.join("legacy.json");
    fs::write(&legacy, r#"[{"app_id":"Emacs","title":"Document","workspace_idx":2,"column":1,"row":1,"is_focused":true}]"#).unwrap();
    let old = load(&path, Some(&legacy)).unwrap().unwrap();
    let marker = root.join("restored.json");
    assert!(needs_restore(&old, "new-instance", &marker).unwrap());
    write(&marker, &"new-instance").unwrap();
    assert!(!needs_restore(&old, "new-instance", &marker).unwrap());
    assert!(needs_restore(&old, "next-instance", &marker).unwrap());
    write(&path, &old).unwrap();
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(load(&path, None).unwrap().unwrap().windows, old.windows);
    assert!(!fs::read_to_string(&path).unwrap().contains("Document"));
    fs::write(&path, "invalid").unwrap();
    assert!(load(&path, Some(&legacy)).is_err());
    fs::remove_dir_all(root).unwrap();
}
