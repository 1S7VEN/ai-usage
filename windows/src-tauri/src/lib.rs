mod antigravity;
mod codex;
mod models;
mod remote;
mod vault;
mod watcher;

use antigravity::AddAccountSession;
use chrono::Utc;
use models::*;
use notify::RecommendedWatcher;
use std::collections::HashSet;
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, State};

#[derive(Default)]
struct SharedState {
    settings: AppSettings,
    ledger: AntigravityLedger,
    codex_history: Vec<CodexHistoryEntry>,
    active_codex: Option<CodexHistoryEntry>,
    remote_providers: Vec<serde_json::Value>,
    status_message: Option<String>,
    last_observed_file_email: Option<String>,
    last_signout_refreshed_email: Option<String>,
    departed_in_flight: HashSet<String>,
    is_refreshing_all: bool,
    add_session: Option<AddAccountSession>,
    add_buf: Option<Arc<Mutex<String>>>,
    _watcher: Option<RecommendedWatcher>,
}

struct AppState(Arc<Mutex<SharedState>>);

fn build_snapshot(state: &SharedState) -> DashboardSnapshot {
    let agy_available = antigravity::resolve_agy_path(&state.settings.agy_path).is_some();
    let codex_available = codex::resolve_codex_path(&state.settings.codex_path).is_some();
    let codex_views = codex_entries_to_views(&state.codex_history);
    let active_codex_view = state
        .active_codex
        .as_ref()
        .map(|e| codex_entries_to_views(&[e.clone()]).remove(0));
    DashboardSnapshot {
        mode: state.settings.mode.clone(),
        updated_at: now_iso(),
        antigravity_ledger: state.ledger.clone(),
        vaulted_emails: vault::list_vaulted_emails(),
        active_codex: active_codex_view,
        codex_history: codex_views,
        remote_providers: state.remote_providers.clone(),
        status_message: state.status_message.clone(),
        agy_available,
        codex_available,
    }
}

fn update_tray_tooltip(app: &AppHandle, state: &SharedState) {
    let now = Utc::now();
    let active_email = state
        .ledger
        .active_email
        .as_deref()
        .map(|s| s.to_lowercase());
    let ag_text = state
        .ledger
        .entries
        .iter()
        .find(|e| Some(e.email.to_lowercase()) == active_email)
        .or_else(|| state.ledger.entries.first())
        .and_then(|e| {
            let s = e.session_remaining(now).map(|v| format!("{}%", v.round() as i32));
            let w = e.weekly_remaining(now).map(|v| format!("{}%", v.round() as i32));
            match (s, w) {
                (Some(s), Some(w)) => Some(format!("AG 会话 {s} · 周 {w}")),
                (Some(s), None) => Some(format!("AG {s}")),
                (None, Some(w)) => Some(format!("AG 周 {w}")),
                _ => None,
            }
        });
    let tooltip = match ag_text {
        Some(t) => format!("AI用量 — {t}"),
        None => "AI用量".to_string(),
    };
    if let Some(tray) = app.tray_by_id("main-tray") {
        let _ = tray.set_tooltip(Some(&tooltip));
    }
}

fn emit_snapshot(app: &AppHandle, shared: &Arc<Mutex<SharedState>>) {
    if let Ok(guard) = shared.lock() {
        let snap = build_snapshot(&guard);
        update_tray_tooltip(app, &guard);
        let _ = app.emit("snapshot-updated", snap);
    }
}

fn toggle_main_window(app: &AppHandle, click_pos: Option<PhysicalPosition<f64>>) {
    let Some(win) = app.get_webview_window("main") else {
        return;
    };
    if win.is_visible().unwrap_or(false) {
        let _ = win.hide();
        return;
    }
    if let Some(pos) = click_pos {
        let size = win.outer_size().unwrap_or(tauri::PhysicalSize::new(396, 600));
        let mut x = (pos.x as i32) - (size.width as i32 / 2);
        let mut y = (pos.y as i32) - (size.height as i32) - 12;
        if let Ok(Some(monitor)) = win.current_monitor() {
            let mpos = monitor.position();
            let msize = monitor.size();
            let max_x = mpos.x + msize.width as i32 - size.width as i32 - 8;
            let min_x = mpos.x + 8;
            x = x.clamp(min_x, max_x.max(min_x));
            if y < mpos.y + 8 {
                y = (pos.y as i32) + 12;
            }
        }
        let _ = win.set_position(PhysicalPosition::new(x, y));
    }
    let _ = win.show();
    let _ = win.set_focus();
}

#[cfg(windows)]
fn set_windows_autostart(enabled: bool) -> Result<(), String> {
    use winreg::enums::{HKEY_CURRENT_USER, KEY_READ, KEY_WRITE};
    use winreg::RegKey;
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let key = hkcu
        .open_subkey_with_flags(r"Software\Microsoft\Windows\CurrentVersion\Run", KEY_READ | KEY_WRITE)
        .map_err(|e| format!("打开开机自启注册表失败: {e}"))?;
    let name = "AIUsageWindows";
    if enabled {
        let exe = std::env::current_exe().map_err(|e| format!("获取程序路径失败: {e}"))?;
        key.set_value(name, &format!("\"{}\"", exe.display()))
            .map_err(|e| format!("写入开机自启失败: {e}"))?;
    } else {
        let _ = key.delete_value(name);
    }
    Ok(())
}

#[cfg(not(windows))]
fn set_windows_autostart(_enabled: bool) -> Result<(), String> {
    Ok(())
}

fn open_url_in_browser(url: &str) -> Result<(), String> {
    let trimmed = url.trim();
    if !(trimmed.starts_with("https://") || trimmed.starts_with("http://")) {
        return Err("仅允许打开 http/https 链接".to_string());
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        Command::new("cmd")
            .args(["/C", "start", "", trimmed])
            .creation_flags(0x0800_0000)
            .spawn()
            .map_err(|e| format!("打开浏览器失败: {e}"))?;
    }
    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg(trimmed)
            .spawn()
            .map_err(|e| format!("打开浏览器失败: {e}"))?;
    }
    #[cfg(all(not(windows), not(target_os = "macos")))]
    {
        Command::new("xdg-open")
            .arg(trimmed)
            .spawn()
            .map_err(|e| format!("打开浏览器失败: {e}"))?;
    }
    Ok(())
}

fn trigger_departed_refresh(app: AppHandle, shared: Arc<Mutex<SharedState>>, email: String) {
    let key = email.trim().to_lowercase();
    let agy_path = {
        let Ok(mut g) = shared.lock() else { return };
        if g.settings.mode != "local"
            || g.is_refreshing_all
            || g.add_session.is_some()
            || g.departed_in_flight.contains(&key)
        {
            return;
        }
        if vault::read_vault_credential(&key).is_none() {
            return;
        }
        let Some(p) = antigravity::resolve_agy_path(&g.settings.agy_path) else {
            return;
        };
        g.departed_in_flight.insert(key.clone());
        p
    };

    tauri::async_runtime::spawn_blocking(move || {
        let res = antigravity::fetch_vaulted_usage(&agy_path, &key);
        if let Ok(mut g) = shared.lock() {
            g.departed_in_flight.remove(&key);
            match res {
                Ok((badge, quotas)) => {
                    update_ledger_entry(&mut g.ledger, &email, badge, quotas, "官方 CLI", false);
                    let _ = save_antigravity_ledger(&g.ledger);
                    g.status_message = Some(format!("已自动更新刚退出的账号 {email}"));
                }
                Err(_) => {
                    g.status_message = Some(format!("检测到 {email} 已退出，原凭据已失效，保留退出前记录"));
                }
            }
        }
        emit_snapshot(&app, &shared);
    });
}

fn handle_auth_dir_change(app: AppHandle, shared: Arc<Mutex<SharedState>>) {
    let (prev, curr, agy_path) = {
        let Ok(mut g) = shared.lock() else { return };
        if g.settings.mode != "local" {
            return;
        }
        let curr = vault::read_active_token_file_email();
        let prev = g
            .last_observed_file_email
            .clone()
            .or_else(|| g.ledger.active_email.clone());
        let pk = prev.as_deref().map(|s| s.to_lowercase());
        let ck = curr.as_deref().map(|s| s.to_lowercase());
        if pk == ck {
            return;
        }
        g.last_observed_file_email = curr.clone();
        let is_signout = ck.is_none();
        let departed = departed_email_to_refresh(
            prev.as_deref(),
            curr.as_deref(),
            is_signout,
            if is_signout {
                g.last_signout_refreshed_email.as_deref()
            } else {
                None
            },
        );
        if let Some(ref d) = departed {
            if is_signout {
                g.last_signout_refreshed_email = Some(d.to_lowercase());
            } else {
                g.last_signout_refreshed_email = None;
            }
        } else if !is_signout {
            g.last_signout_refreshed_email = None;
        }
        let p = antigravity::resolve_agy_path(&g.settings.agy_path);
        (departed, curr, p)
    };

    if let Some(email) = prev {
        trigger_departed_refresh(app.clone(), Arc::clone(&shared), email);
    }
    if curr.is_some() {
        if let Some(p) = agy_path {
            let app2 = app.clone();
            let shared2 = Arc::clone(&shared);
            tauri::async_runtime::spawn_blocking(move || {
                if let Ok((Some(email), badge, quotas)) = antigravity::fetch_active_usage(&p) {
                    let _ = vault::capture_active_to_vault(Some(&email));
                    if let Ok(mut g) = shared2.lock() {
                        update_ledger_entry(&mut g.ledger, &email, badge, quotas, "官方 CLI", true);
                        let _ = save_antigravity_ledger(&g.ledger);
                    }
                    emit_snapshot(&app2, &shared2);
                }
            });
        }
    }
}

#[tauri::command]
fn get_snapshot(state: State<'_, AppState>) -> DashboardSnapshot {
    let guard = state.0.lock().unwrap();
    build_snapshot(&guard)
}

#[tauri::command]
fn get_settings(state: State<'_, AppState>) -> AppSettings {
    state.0.lock().unwrap().settings.clone()
}

#[tauri::command]
fn update_settings(
    app: AppHandle,
    state: State<'_, AppState>,
    settings: AppSettings,
) -> Result<DashboardSnapshot, String> {
    if settings.auto_start {
        let _ = set_windows_autostart(true);
    } else {
        let _ = set_windows_autostart(false);
    }
    save_settings(&settings)?;
    let snap = {
        let mut g = state.0.lock().unwrap();
        g.settings = settings;
        build_snapshot(&g)
    };
    emit_snapshot(&app, &state.0);
    Ok(snap)
}

#[tauri::command]
async fn refresh_active(app: AppHandle, state: State<'_, AppState>) -> Result<DashboardSnapshot, String> {
    let shared = Arc::clone(&state.0);
    let settings = { shared.lock().unwrap().settings.clone() };

    if settings.mode == "remote" {
        let payload = remote::fetch_remote_ledger(&settings.remote_url).await?;
        let snap = {
            let mut g = shared.lock().unwrap();
            g.ledger = payload.antigravity_ledger;
            g.remote_providers = payload.providers;
            g.status_message = Some(format!(
                "已从远端 LocalAPI 同步（{}）",
                payload.updated_at.unwrap_or_else(now_iso)
            ));
            // Also mirror codex history view into active list for read-only display
            g.codex_history = payload
                .codex_history
                .into_iter()
                .map(|c| CodexHistoryEntry {
                    id: c.id,
                    login: c.login,
                    email: c.email,
                    plan: c.plan,
                    date: parse_iso_datetime(&c.date)
                        .map(|d| d.timestamp() as f64 - APPLE_EPOCH_OFFSET)
                        .unwrap_or_else(now_apple_epoch),
                    windows: c
                        .windows
                        .into_iter()
                        .map(|w| CodexWindow {
                            label: w.label,
                            remaining: w.remaining,
                            reset: w
                                .reset
                                .as_deref()
                                .and_then(parse_iso_datetime)
                                .map(|d| d.timestamp() as f64 - APPLE_EPOCH_OFFSET),
                        })
                        .collect(),
                })
                .collect();
            build_snapshot(&g)
        };
        emit_snapshot(&app, &shared);
        return Ok(snap);
    }

    // Local mode: refresh active agy and active codex (zero multi-account background scanning)
    let mut msgs = Vec::new();
    if let Some(agy_path) = antigravity::resolve_agy_path(&settings.agy_path) {
        let ag_res = tauri::async_runtime::spawn_blocking(move || antigravity::fetch_active_usage(&agy_path))
            .await
            .map_err(|e| e.to_string())?;
        match ag_res {
            Ok((email_opt, badge, quotas)) => {
                if let Some(email) = email_opt {
                    let _ = vault::capture_active_to_vault(Some(&email));
                    let mut g = shared.lock().unwrap();
                    let prev = g.ledger.active_email.clone();
                    update_ledger_entry(&mut g.ledger, &email, badge, quotas, "官方 CLI", true);
                    let _ = save_antigravity_ledger(&g.ledger);
                    g.last_observed_file_email = Some(email.clone());
                    if let Some(dep) = departed_email_to_refresh(prev.as_deref(), Some(&email), false, None) {
                        drop(g);
                        trigger_departed_refresh(app.clone(), Arc::clone(&shared), dep);
                    }
                    msgs.push("Antigravity 已刷新");
                } else {
                    msgs.push("Antigravity 已刷新（未读到邮箱）");
                }
            }
            Err(e) => msgs.push(if e.to_lowercase().contains("sign in") {
                "Antigravity 未登录"
            } else {
                "Antigravity 刷新失败"
            }),
        }
    }

    if let Some(codex_path) = codex::resolve_codex_path(&settings.codex_path) {
        let cx_res = tauri::async_runtime::spawn_blocking(move || codex::fetch_codex_usage(&codex_path))
            .await
            .map_err(|e| e.to_string())?;
        if let Ok(entry) = cx_res {
            let mut g = shared.lock().unwrap();
            g.active_codex = Some(entry.clone());
            g.codex_history.retain(|x| x.id != entry.id);
            g.codex_history.insert(0, entry);
            let _ = save_codex_history(&g.codex_history);
            msgs.push("Codex 已刷新");
        }
    }

    let snap = {
        let mut g = shared.lock().unwrap();
        g.status_message = if msgs.is_empty() {
            Some("未找到本机 agy / codex CLI，请在设置中配置路径或切换到远程看板模式".to_string())
        } else {
            Some(msgs.join(" · "))
        };
        build_snapshot(&g)
    };
    emit_snapshot(&app, &shared);
    Ok(snap)
}

#[tauri::command]
async fn refresh_single_account(
    app: AppHandle,
    state: State<'_, AppState>,
    email: String,
) -> Result<DashboardSnapshot, String> {
    let shared = Arc::clone(&state.0);
    let agy_path = {
        let g = shared.lock().unwrap();
        if g.settings.mode != "local" {
            return Err("远程看板模式下请在主机端刷新".to_string());
        }
        antigravity::resolve_agy_path(&g.settings.agy_path)
            .ok_or_else(|| "未找到 agy CLI，请先在设置中配置路径".to_string())?
    };

    let email_clone = email.clone();
    let res = tauri::async_runtime::spawn_blocking(move || antigravity::fetch_vaulted_usage(&agy_path, &email_clone))
        .await
        .map_err(|e| e.to_string())?;

    let snap = {
        let mut g = shared.lock().unwrap();
        match res {
            Ok((badge, quotas)) => {
                update_ledger_entry(&mut g.ledger, &email, badge, quotas, "官方 CLI", false);
                let _ = save_antigravity_ledger(&g.ledger);
                g.status_message = Some(format!("已通过官方 CLI 刷新 {email}"));
            }
            Err(e) => {
                g.status_message = Some(format!("刷新 {email} 失败：{e}"));
            }
        }
        build_snapshot(&g)
    };
    emit_snapshot(&app, &shared);
    Ok(snap)
}

#[tauri::command]
async fn refresh_all_vaulted(app: AppHandle, state: State<'_, AppState>) -> Result<DashboardSnapshot, String> {
    let shared = Arc::clone(&state.0);
    let (agy_path, emails) = {
        let mut g = shared.lock().unwrap();
        if g.settings.mode != "local" {
            return Err("远程看板模式下请在主机端刷新".to_string());
        }
        if g.is_refreshing_all || g.add_session.is_some() {
            return Ok(build_snapshot(&g));
        }
        let p = antigravity::resolve_agy_path(&g.settings.agy_path)
            .ok_or_else(|| "未找到 agy CLI，请先在设置中配置路径".to_string())?;
        let _ = vault::capture_active_to_vault(None);
        let list = vault::list_vaulted_emails();
        g.is_refreshing_all = true;
        (p, list)
    };

    let mut updated = 0usize;
    let total = emails.len();
    for (idx, email) in emails.iter().enumerate() {
        if idx > 0 {
            tokio::time::sleep(Duration::from_millis(1500)).await;
        }
        {
            let mut g = shared.lock().unwrap();
            g.status_message = Some(format!("正在通过官方 CLI 串行刷新 ({}/{total})…", idx + 1));
        }
        emit_snapshot(&app, &shared);
        let p = agy_path.clone();
        let em = email.clone();
        if let Ok(Ok((badge, quotas))) =
            tauri::async_runtime::spawn_blocking(move || antigravity::fetch_vaulted_usage(&p, &em)).await
        {
            let mut g = shared.lock().unwrap();
            update_ledger_entry(&mut g.ledger, email, badge, quotas, "官方 CLI", false);
            let _ = save_antigravity_ledger(&g.ledger);
            updated += 1;
        }
    }

    let snap = {
        let mut g = shared.lock().unwrap();
        g.is_refreshing_all = false;
        g.status_message = Some(if total == 0 {
            "保险箱暂无已绑定账号".to_string()
        } else {
            format!("已通过官方 CLI 串行同步 {updated}/{total} 个账号")
        });
        build_snapshot(&g)
    };
    emit_snapshot(&app, &shared);
    Ok(snap)
}

#[tauri::command]
fn set_account_nickname(
    app: AppHandle,
    state: State<'_, AppState>,
    email: String,
    nickname: String,
) -> Result<DashboardSnapshot, String> {
    let key = email.trim().to_lowercase();
    let snap = {
        let mut g = state.0.lock().unwrap();
        if let Some(entry) = g.ledger.entries.iter_mut().find(|e| e.email.to_lowercase() == key) {
            entry.nickname = nickname.trim().to_string();
            let _ = save_antigravity_ledger(&g.ledger);
        }
        build_snapshot(&g)
    };
    emit_snapshot(&app, &state.0);
    Ok(snap)
}

#[tauri::command]
fn move_account(
    app: AppHandle,
    state: State<'_, AppState>,
    email: String,
    delta: i32,
) -> Result<DashboardSnapshot, String> {
    let key = email.trim().to_lowercase();
    let snap = {
        let mut g = state.0.lock().unwrap();
        if let Some(pos) = g.ledger.entries.iter().position(|e| e.email.to_lowercase() == key) {
            let new_pos = (pos as i32 + delta).clamp(0, g.ledger.entries.len().saturating_sub(1) as i32) as usize;
            if new_pos != pos {
                let item = g.ledger.entries.remove(pos);
                g.ledger.entries.insert(new_pos, item);
                let _ = save_antigravity_ledger(&g.ledger);
            }
        }
        build_snapshot(&g)
    };
    emit_snapshot(&app, &state.0);
    Ok(snap)
}

#[tauri::command]
fn remove_account(
    app: AppHandle,
    state: State<'_, AppState>,
    email: String,
) -> Result<DashboardSnapshot, String> {
    let key = email.trim().to_lowercase();
    vault::delete_vault_credential(&key);
    let snap = {
        let mut g = state.0.lock().unwrap();
        g.ledger.entries.retain(|e| e.email.to_lowercase() != key);
        if g.ledger.active_email.as_deref().map(|s| s.to_lowercase()) == Some(key) {
            g.ledger.active_email = g.ledger.entries.first().map(|e| e.email.clone());
        }
        let _ = save_antigravity_ledger(&g.ledger);
        build_snapshot(&g)
    };
    emit_snapshot(&app, &state.0);
    Ok(snap)
}

#[tauri::command]
fn delete_codex_history(
    app: AppHandle,
    state: State<'_, AppState>,
    id: String,
) -> Result<DashboardSnapshot, String> {
    let snap = {
        let mut g = state.0.lock().unwrap();
        g.codex_history.retain(|e| e.id != id);
        let _ = save_codex_history(&g.codex_history);
        build_snapshot(&g)
    };
    emit_snapshot(&app, &state.0);
    Ok(snap)
}

#[tauri::command]
async fn start_add_account(app: AppHandle, state: State<'_, AppState>) -> Result<AddAccountState, String> {
    let shared = Arc::clone(&state.0);
    let agy_path = {
        let mut g = shared.lock().unwrap();
        if let Some(mut old) = g.add_session.take() {
            old.cleanup();
        }
        g.add_buf = None;
        antigravity::resolve_agy_path(&g.settings.agy_path)
            .ok_or_else(|| "未找到 agy CLI，请先安装或在设置中指定路径".to_string())?
    };

    let (session, buf) = tauri::async_runtime::spawn_blocking(move || AddAccountSession::start(&agy_path))
        .await
        .map_err(|e| e.to_string())??;

    let out = AddAccountState {
        is_adding: true,
        pending_auth_url: session.pending_auth_url.clone(),
        is_submitting_code: false,
        error: session.error.clone(),
        status_message: session.status_message.clone(),
    };
    {
        let mut g = shared.lock().unwrap();
        g.add_session = Some(session);
        g.add_buf = Some(buf);
    }

    // Background polling for captured OAuth URL and completion token
    let shared_poll = Arc::clone(&shared);
    let app_poll = app.clone();
    tauri::async_runtime::spawn(async move {
        for _ in 0..300 {
            tokio::time::sleep(Duration::from_millis(400)).await;
            let captured = {
                let mut g = shared_poll.lock().unwrap();
                let buf_opt = g.add_buf.clone();
                if let (Some(sess), Some(buf)) = (g.add_session.as_mut(), buf_opt.as_ref()) {
                    sess.poll_url(buf);
                    let state_evt = AddAccountState {
                        is_adding: sess.is_adding,
                        pending_auth_url: sess.pending_auth_url.clone(),
                        is_submitting_code: sess.is_submitting_code,
                        error: sess.error.clone(),
                        status_message: sess.status_message.clone(),
                    };
                    let _ = app_poll.emit("add-account-state", state_evt);
                    sess.try_read_captured_credential()
                } else {
                    return;
                }
            };
            if let Some((email, raw)) = captured {
                let _ = vault::save_vault_credential(&email, &raw);
                let agy_p = {
                    let mut g = shared_poll.lock().unwrap();
                    if let Some(mut sess) = g.add_session.take() {
                        sess.cleanup();
                    }
                    g.add_buf = None;
                    antigravity::resolve_agy_path(&g.settings.agy_path)
                };
                if let Some(p) = agy_p {
                    let em = email.clone();
                    if let Ok(Ok((badge, quotas))) =
                        tauri::async_runtime::spawn_blocking(move || antigravity::fetch_vaulted_usage(&p, &em)).await
                    {
                        let mut g = shared_poll.lock().unwrap();
                        update_ledger_entry(&mut g.ledger, &email, badge, quotas, "官方 CLI", false);
                        let _ = save_antigravity_ledger(&g.ledger);
                        g.status_message = Some(format!("已绑定 {email}"));
                    }
                }
                let _ = app_poll.emit(
                    "add-account-state",
                    AddAccountState {
                        is_adding: false,
                        pending_auth_url: None,
                        is_submitting_code: false,
                        error: None,
                        status_message: Some(format!("已绑定 {email}")),
                    },
                );
                emit_snapshot(&app_poll, &shared_poll);
                return;
            }
        }
        let mut g = shared_poll.lock().unwrap();
        if let Some(mut sess) = g.add_session.take() {
            sess.cleanup();
        }
        g.add_buf = None;
        g.status_message = Some("添加账号超时，原账号未受影响".to_string());
        let _ = app_poll.emit(
            "add-account-state",
            AddAccountState {
                is_adding: false,
                pending_auth_url: None,
                is_submitting_code: false,
                error: Some("超时".to_string()),
                status_message: Some("添加账号超时，原账号未受影响".to_string()),
            },
        );
    });

    Ok(out)
}

#[tauri::command]
fn submit_add_account_code(state: State<'_, AppState>, code: String) -> Result<AddAccountState, String> {
    let mut g = state.0.lock().unwrap();
    let sess = g
        .add_session
        .as_mut()
        .ok_or_else(|| "当前授权会话已结束，请重新点击「添加账号」".to_string())?;
    sess.submit_code(&code)?;
    Ok(AddAccountState {
        is_adding: sess.is_adding,
        pending_auth_url: sess.pending_auth_url.clone(),
        is_submitting_code: sess.is_submitting_code,
        error: sess.error.clone(),
        status_message: sess.status_message.clone(),
    })
}

#[tauri::command]
fn cancel_add_account(state: State<'_, AppState>) -> AddAccountState {
    let mut g = state.0.lock().unwrap();
    if let Some(mut sess) = g.add_session.take() {
        sess.cleanup();
    }
    g.add_buf = None;
    g.status_message = Some("已取消添加，原账号未受影响".to_string());
    AddAccountState {
        is_adding: false,
        pending_auth_url: None,
        is_submitting_code: false,
        error: None,
        status_message: g.status_message.clone(),
    }
}

#[tauri::command]
fn open_external_url(url: String) -> Result<(), String> {
    open_url_in_browser(&url)
}


#[derive(Debug, Clone, serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct ReleaseCheckResult {
    current_version: String,
    latest_version: Option<String>,
    has_update: bool,
    title: Option<String>,
    notes: Option<String>,
    html_url: String,
    error: Option<String>,
}

fn is_newer_version(candidate: &str, current: &str) -> bool {
    let parse = |s: &str| -> Vec<u64> {
        s.trim()
            .trim_start_matches(['v', 'V'])
            .split('.')
            .map(|seg| {
                seg.chars()
                    .take_while(|c| c.is_ascii_digit())
                    .collect::<String>()
                    .parse::<u64>()
                    .unwrap_or(0)
            })
            .collect()
    };
    let a = parse(candidate);
    let b = parse(current);
    for i in 0..a.len().max(b.len()) {
        let av = *a.get(i).unwrap_or(&0);
        let bv = *b.get(i).unwrap_or(&0);
        if av != bv {
            return av > bv;
        }
    }
    false
}

#[tauri::command]
async fn check_latest_release() -> ReleaseCheckResult {
    let current = env!("CARGO_PKG_VERSION").to_string();
    let fallback_url = "https://github.com/1S7VEN/ai-usage/releases".to_string();
    let client = match reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .user_agent(format!("AI-Usage-Windows/{current}"))
        .build()
    {
        Ok(c) => c,
        Err(e) => {
            return ReleaseCheckResult {
                current_version: current,
                latest_version: None,
                has_update: false,
                title: None,
                notes: None,
                html_url: fallback_url,
                error: Some(e.to_string()),
            };
        }
    };

    match client
        .get("https://api.github.com/repos/1S7VEN/ai-usage/releases/latest")
        .header("Accept", "application/vnd.github+json")
        .send()
        .await
    {
        Ok(resp) if resp.status().is_success() => {
            let v: serde_json::Value = match resp.json().await {
                Ok(j) => j,
                Err(e) => {
                    return ReleaseCheckResult {
                        current_version: current,
                        latest_version: None,
                        has_update: false,
                        title: None,
                        notes: None,
                        html_url: fallback_url,
                        error: Some(e.to_string()),
                    };
                }
            };
            let tag = v.get("tag_name").and_then(|x| x.as_str()).unwrap_or("").trim();
            let clean = tag.trim_start_matches(['v', 'V']).to_string();
            let has_update = !clean.is_empty() && is_newer_version(&clean, &current);
            ReleaseCheckResult {
                current_version: current,
                latest_version: if clean.is_empty() { None } else { Some(clean) },
                has_update,
                title: v.get("name").and_then(|x| x.as_str()).map(|s| s.to_string()),
                notes: v.get("body").and_then(|x| x.as_str()).map(|s| s.to_string()),
                html_url: v
                    .get("html_url")
                    .and_then(|x| x.as_str())
                    .unwrap_or(&fallback_url)
                    .to_string(),
                error: None,
            }
        }
        Ok(resp) => ReleaseCheckResult {
            current_version: current,
            latest_version: None,
            has_update: false,
            title: None,
            notes: None,
            html_url: fallback_url,
            error: Some(format!("HTTP {}", resp.status())),
        },
        Err(e) => ReleaseCheckResult {
            current_version: current,
            latest_version: None,
            has_update: false,
            title: None,
            notes: None,
            html_url: fallback_url,
            error: Some(e.to_string()),
        },
    }
}

#[tauri::command]
fn hide_window(app: AppHandle) {
    if let Some(win) = app.get_webview_window("main") {
        let _ = win.hide();
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let initial_settings = load_settings();
    let initial_ledger = load_antigravity_ledger();
    let initial_codex = load_codex_history();
    let initial_email = vault::read_active_token_file_email()
        .or_else(|| initial_ledger.active_email.clone());

    let shared = Arc::new(Mutex::new(SharedState {
        settings: initial_settings,
        ledger: initial_ledger,
        codex_history: initial_codex,
        last_observed_file_email: initial_email,
        ..SharedState::default()
    }));

    let shared_for_setup = Arc::clone(&shared);
    tauri::Builder::default()
        .manage(AppState(Arc::clone(&shared)))
        .setup(move |app| {
            let show_item = MenuItem::with_id(app, "show", "打开 / 隐藏面板", true, None::<&str>)?;
            let sep = PredefinedMenuItem::separator(app)?;
            let quit_item = MenuItem::with_id(app, "quit", "退出 AI用量", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show_item, &sep, &quit_item])?;

            let icon = app.default_window_icon().cloned().expect("default icon missing");
            let _tray = TrayIconBuilder::with_id("main-tray")
                .icon(icon)
                .tooltip("AI用量")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .on_menu_event(|app, event| match event.id().as_ref() {
                    "show" => toggle_main_window(app, None),
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        position,
                        ..
                    } = event
                    {
                        toggle_main_window(tray.app_handle(), Some(position));
                    }
                })
                .build(app)?;

            // Start zero-polling auth directory watcher
            let app_handle = app.handle().clone();
            let shared_watch = Arc::clone(&shared_for_setup);
            let w = watcher::start_agy_auth_watcher(move || {
                handle_auth_dir_change(app_handle.clone(), Arc::clone(&shared_watch));
            });
            if let Ok(mut g) = shared_for_setup.lock() {
                g._watcher = w;
                update_tray_tooltip(app.handle(), &g);
            }

            // Hide window when it loses focus (tray popover UX)
            if let Some(win) = app.get_webview_window("main") {
                let win_clone = win.clone();
                win.on_window_event(move |event| {
                    if let tauri::WindowEvent::Focused(false) = event {
                        let _ = win_clone.hide();
                    }
                });
            }

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_snapshot,
            get_settings,
            update_settings,
            refresh_active,
            refresh_single_account,
            refresh_all_vaulted,
            set_account_nickname,
            move_account,
            remove_account,
            delete_codex_history,
            start_add_account,
            submit_add_account_code,
            cancel_add_account,
            open_external_url,
            check_latest_release,
            hide_window,
        ])
        .run(tauri::generate_context!())
        .expect("运行 AI用量 Windows 版失败");
}
