use crate::vault;
use notify::{Event, RecommendedWatcher, RecursiveMode, Watcher};
use std::sync::mpsc;
use std::time::Duration;

pub fn start_agy_auth_watcher(
    on_change: impl Fn() + Send + 'static,
) -> Option<RecommendedWatcher> {
    let dir = vault::agy_cli_dir();
    if !dir.is_dir() {
        return None;
    }
    let (tx, rx) = mpsc::channel::<notify::Result<Event>>();
    let mut watcher = notify::recommended_watcher(move |res| {
        let _ = tx.send(res);
    })
    .ok()?;
    watcher.watch(&dir, RecursiveMode::NonRecursive).ok()?;

    std::thread::spawn(move || {
        while rx.recv().is_ok() {
            // Debounce burst file system events for 1.2s
            while rx.recv_timeout(Duration::from_millis(1200)).is_ok() {}
            on_change();
        }
    });
    Some(watcher)
}
