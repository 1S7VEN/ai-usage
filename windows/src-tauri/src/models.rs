use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

pub const MINIMUM_USABLE_PERCENT: f64 = 3.0;
/// Seconds between Unix epoch (1970-01-01) and Apple reference epoch (2001-01-01).
pub const APPLE_EPOCH_OFFSET: f64 = 978_307_200.0;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AntigravityLedgerQuota {
    pub id: String,
    pub title: String,
    pub percent_remaining: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub resets_at: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reset_text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub window_duration: Option<f64>,
}

impl AntigravityLedgerQuota {
    pub fn has_reset(&self, now: DateTime<Utc>) -> bool {
        self.resets_at
            .as_deref()
            .and_then(parse_iso_datetime)
            .map(|dt| now >= dt)
            .unwrap_or(false)
    }

    pub fn effective_percent_remaining(&self, now: DateTime<Utc>) -> f64 {
        if self.has_reset(now) {
            100.0
        } else {
            self.percent_remaining
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AntigravityLedgerEntry {
    pub email: String,
    #[serde(default)]
    pub nickname: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub plan_badge: Option<String>,
    #[serde(default)]
    pub quotas: Vec<AntigravityLedgerQuota>,
    pub captured_at: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub source_label: Option<String>,
}

impl AntigravityLedgerEntry {
    pub fn weekly_remaining(&self, now: DateTime<Utc>) -> Option<f64> {
        self.quotas
            .iter()
            .find(|q| q.id == "weekly")
            .map(|q| q.effective_percent_remaining(now))
    }

    pub fn session_remaining(&self, now: DateTime<Utc>) -> Option<f64> {
        self.quotas
            .iter()
            .find(|q| q.id == "session")
            .map(|q| q.effective_percent_remaining(now))
    }

    pub fn is_available(&self, now: DateTime<Utc>) -> bool {
        let weekly = self.weekly_remaining(now);
        let session = self.session_remaining(now);
        if weekly.is_some() || session.is_some() {
            return weekly.unwrap_or(100.0) >= MINIMUM_USABLE_PERCENT
                && session.unwrap_or(100.0) >= MINIMUM_USABLE_PERCENT;
        }
        self.quotas
            .iter()
            .any(|q| q.effective_percent_remaining(now) >= MINIMUM_USABLE_PERCENT)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct AntigravityLedger {
    #[serde(default)]
    pub active_email: Option<String>,
    #[serde(default)]
    pub entries: Vec<AntigravityLedgerEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CodexWindow {
    pub label: String,
    pub remaining: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reset: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CodexHistoryEntry {
    pub id: String,
    pub login: String,
    pub email: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub plan: Option<String>,
    pub date: f64,
    pub windows: Vec<CodexWindow>,
}

/// JSON-friendly Codex history entry with ISO 8601 dates for frontend / remote compatibility.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexWindowView {
    pub label: String,
    pub remaining: f64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reset: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CodexHistoryView {
    pub id: String,
    pub login: String,
    pub email: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub plan: Option<String>,
    pub date: String,
    pub windows: Vec<CodexWindowView>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppSettings {
    #[serde(default = "default_language")]
    pub language: String, // "system" | "zh" | "en"
    #[serde(default = "default_mode")]
    pub mode: String, // "local" | "remote"
    #[serde(default = "default_remote_url")]
    pub remote_url: String,
    #[serde(default)]
    pub agy_path: String,
    #[serde(default)]
    pub codex_path: String,
    #[serde(default = "default_refresh_interval_mins")]
    pub refresh_interval_mins: u64,
    #[serde(default)]
    pub auto_start: bool,
    #[serde(default = "default_sort")]
    pub ledger_sort: String, // "weeklyFirst" | "sessionFirst" | "manual"
    #[serde(default = "default_filter")]
    pub ledger_filter: String, // "all" | "available" | "depleted"
}

fn default_language() -> String {
    "system".to_string()
}
fn default_mode() -> String {
    "local".to_string()
}
fn default_remote_url() -> String {
    "http://127.0.0.1:19848".to_string()
}
fn default_refresh_interval_mins() -> u64 {
    5
}
fn default_sort() -> String {
    "weeklyFirst".to_string()
}
fn default_filter() -> String {
    "all".to_string()
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            language: default_language(),
            mode: default_mode(),
            remote_url: default_remote_url(),
            agy_path: String::new(),
            codex_path: String::new(),
            refresh_interval_mins: default_refresh_interval_mins(),
            auto_start: false,
            ledger_sort: default_sort(),
            ledger_filter: default_filter(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DashboardSnapshot {
    pub mode: String,
    pub updated_at: String,
    pub antigravity_ledger: AntigravityLedger,
    pub vaulted_emails: Vec<String>,
    pub active_codex: Option<CodexHistoryView>,
    pub codex_history: Vec<CodexHistoryView>,
    pub remote_providers: Vec<serde_json::Value>,
    pub status_message: Option<String>,
    pub agy_available: bool,
    pub codex_available: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AddAccountState {
    pub is_adding: bool,
    pub pending_auth_url: Option<String>,
    pub is_submitting_code: bool,
    pub error: Option<String>,
    pub status_message: Option<String>,
}

pub fn claudebar_dir() -> PathBuf {
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".claudebar")
}

pub fn antigravity_ledger_path() -> PathBuf {
    claudebar_dir().join("antigravity-ledger.json")
}

pub fn codex_history_path() -> PathBuf {
    claudebar_dir().join("codex-history.json")
}

pub fn win_settings_path() -> PathBuf {
    claudebar_dir().join("windows-settings.json")
}

pub fn parse_iso_datetime(raw: &str) -> Option<DateTime<Utc>> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let dt = DateTime::parse_from_rfc3339(trimmed).ok()?.with_timezone(&Utc);
    if dt.timestamp() <= 0 {
        None
    } else {
        Some(dt)
    }
}

pub fn apple_epoch_to_iso(seconds: f64) -> String {
    let unix = (seconds + APPLE_EPOCH_OFFSET) as i64;
    DateTime::<Utc>::from_timestamp(unix, 0)
        .unwrap_or_else(Utc::now)
        .to_rfc3339_opts(chrono::SecondsFormat::Secs, true)
}

pub fn now_iso() -> String {
    Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true)
}

pub fn now_apple_epoch() -> f64 {
    Utc::now().timestamp() as f64 - APPLE_EPOCH_OFFSET
}

pub fn atomic_write_json<T: Serialize>(path: &Path, value: &T) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("无法创建目录: {e}"))?;
    }
    let data = serde_json::to_vec_pretty(value).map_err(|e| format!("JSON 编码失败: {e}"))?;
    let tmp = path.with_extension(format!("tmp-{}", uuid::Uuid::new_v4()));
    fs::write(&tmp, data).map_err(|e| format!("写入临时文件失败: {e}"))?;
    // On Windows rename fails if destination exists; remove destination right before rename.
    #[cfg(windows)]
    if path.exists() {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("替换目标文件失败: {e}")
    })
}

pub fn load_antigravity_ledger() -> AntigravityLedger {
    let path = antigravity_ledger_path();
    let Ok(bytes) = fs::read(&path) else {
        return AntigravityLedger::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_default()
}

pub fn save_antigravity_ledger(ledger: &AntigravityLedger) -> Result<(), String> {
    atomic_write_json(&antigravity_ledger_path(), ledger)
}

pub fn load_codex_history() -> Vec<CodexHistoryEntry> {
    let path = codex_history_path();
    let Ok(bytes) = fs::read(&path) else {
        return Vec::new();
    };
    // Tolerate ISO strings if written by a web tool, otherwise Apple reference epoch numbers.
    serde_json::from_slice(&bytes).unwrap_or_default()
}

pub fn save_codex_history(entries: &[CodexHistoryEntry]) -> Result<(), String> {
    atomic_write_json(&codex_history_path(), &entries)
}

pub fn codex_entries_to_views(entries: &[CodexHistoryEntry]) -> Vec<CodexHistoryView> {
    entries
        .iter()
        .map(|e| CodexHistoryView {
            id: e.id.clone(),
            login: e.login.clone(),
            email: e.email.clone(),
            plan: e.plan.clone(),
            date: apple_epoch_to_iso(e.date),
            windows: e
                .windows
                .iter()
                .map(|w| CodexWindowView {
                    label: w.label.clone(),
                    remaining: w.remaining,
                    reset: w.reset.map(apple_epoch_to_iso),
                })
                .collect(),
        })
        .collect()
}

pub fn load_settings() -> AppSettings {
    let path = win_settings_path();
    let Ok(bytes) = fs::read(&path) else {
        return AppSettings::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_default()
}

pub fn save_settings(settings: &AppSettings) -> Result<(), String> {
    atomic_write_json(&win_settings_path(), settings)
}

pub fn update_ledger_entry(
    ledger: &mut AntigravityLedger,
    email: &str,
    plan_badge: Option<String>,
    quotas: Vec<AntigravityLedgerQuota>,
    source_label: &str,
    set_active: bool,
) {
    let trimmed = email.trim();
    let key = trimmed.to_lowercase();
    if key.is_empty() || key == "cli-active" {
        return;
    }
    if set_active {
        ledger.active_email = Some(trimmed.to_string());
    } else if ledger.active_email.is_none() {
        ledger.active_email = Some(trimmed.to_string());
    }
    let captured_at = now_iso();
    if let Some(existing) = ledger
        .entries
        .iter_mut()
        .find(|e| e.email.to_lowercase() == key)
    {
        existing.email = trimmed.to_string();
        if let Some(badge) = plan_badge {
            if !badge.trim().is_empty() {
                existing.plan_badge = Some(badge);
            }
        }
        existing.quotas = quotas;
        existing.captured_at = captured_at;
        existing.source_label = Some(source_label.to_string());
    } else {
        ledger.entries.push(AntigravityLedgerEntry {
            email: trimmed.to_string(),
            nickname: String::new(),
            plan_badge,
            quotas,
            captured_at,
            source_label: Some(source_label.to_string()),
        });
    }
}

pub fn filtered_and_sorted(
    entries: &[AntigravityLedgerEntry],
    filter: &str,
    sort: &str,
    now: DateTime<Utc>,
) -> Vec<AntigravityLedgerEntry> {
    let mut list: Vec<AntigravityLedgerEntry> = entries
        .iter()
        .filter(|e| match filter {
            "available" => e.is_available(now),
            "depleted" => !e.is_available(now),
            _ => true,
        })
        .cloned()
        .collect();

    if sort == "weeklyFirst" || sort == "sessionFirst" {
        let weekly_primary = sort == "weeklyFirst";
        list.sort_by(|a, b| {
            let av = if a.is_available(now) { 0 } else { 1 };
            let bv = if b.is_available(now) { 0 } else { 1 };
            if av != bv {
                return av.cmp(&bv);
            }
            let (ap, bp, as_, bs) = if weekly_primary {
                (
                    a.weekly_remaining(now).unwrap_or(-1.0),
                    b.weekly_remaining(now).unwrap_or(-1.0),
                    a.session_remaining(now).unwrap_or(-1.0),
                    b.session_remaining(now).unwrap_or(-1.0),
                )
            } else {
                (
                    a.session_remaining(now).unwrap_or(-1.0),
                    b.session_remaining(now).unwrap_or(-1.0),
                    a.weekly_remaining(now).unwrap_or(-1.0),
                    b.weekly_remaining(now).unwrap_or(-1.0),
                )
            };
            bp.partial_cmp(&ap)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| bs.partial_cmp(&as_).unwrap_or(std::cmp::Ordering::Equal))
        });
    }
    list
}

/// Decides whether a previously active account should be refreshed once after sign-out or switch.
pub fn departed_email_to_refresh(
    previous_email: Option<&str>,
    new_email: Option<&str>,
    is_sign_out_error: bool,
    already_refreshed_email: Option<&str>,
) -> Option<String> {
    fn norm(raw: Option<&str>) -> Option<String> {
        let s = raw?.trim();
        if s.is_empty() || s.eq_ignore_ascii_case("cli-active") {
            return None;
        }
        Some(s.to_string())
    }
    let prev = norm(previous_email)?;
    let prev_key = prev.to_lowercase();

    if let Some(next) = norm(new_email) {
        return if next.to_lowercase() != prev_key {
            Some(prev)
        } else {
            None
        };
    }

    if is_sign_out_error {
        if let Some(refreshed) = norm(already_refreshed_email) {
            if refreshed.to_lowercase() == prev_key {
                return None;
            }
        }
        return Some(prev);
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mk(email: &str, weekly: f64, weekly_reset: Option<&str>, session: f64) -> AntigravityLedgerEntry {
        AntigravityLedgerEntry {
            email: email.to_string(),
            nickname: String::new(),
            plan_badge: Some("GOOGLE AI PRO".to_string()),
            quotas: vec![
                AntigravityLedgerQuota {
                    id: "session".to_string(),
                    title: "会话".to_string(),
                    percent_remaining: session,
                    resets_at: None,
                    reset_text: None,
                    window_duration: Some(18000.0),
                },
                AntigravityLedgerQuota {
                    id: "weekly".to_string(),
                    title: "每周".to_string(),
                    percent_remaining: weekly,
                    resets_at: weekly_reset.map(|s| s.to_string()),
                    reset_text: None,
                    window_duration: Some(604800.0),
                },
            ],
            captured_at: "2027-01-01T00:00:00Z".to_string(),
            source_label: Some("官方 CLI".to_string()),
        }
    }

    #[test]
    fn sorts_weekly_first_and_marks_below_3_percent_unavailable() {
        let now = parse_iso_datetime("2027-01-02T00:00:00Z").unwrap();
        let entries = vec![
            mk("a@example.com", 50.0, None, 10.0),
            mk("b@example.com", 50.0, None, 80.0),
            mk("c@example.com", 0.0, Some("2027-01-01T23:00:00Z"), 100.0),
            mk("d@example.com", 80.0, None, 2.9),
            mk("e@example.com", 2.5, None, 100.0),
            mk("f@example.com", 3.0, None, 3.0),
        ];

        let sorted = filtered_and_sorted(&entries, "all", "weeklyFirst", now);
        let emails: Vec<&str> = sorted.iter().map(|e| e.email.as_str()).collect();
        assert_eq!(
            emails,
            vec![
                "c@example.com",
                "b@example.com",
                "a@example.com",
                "f@example.com",
                "d@example.com",
                "e@example.com"
            ]
        );

        let unavail = filtered_and_sorted(&entries, "depleted", "weeklyFirst", now);
        let unavail_emails: Vec<&str> = unavail.iter().map(|e| e.email.as_str()).collect();
        assert_eq!(unavail_emails, vec!["d@example.com", "e@example.com"]);
    }

    #[test]
    fn detects_departed_account_with_dedup() {
        assert_eq!(
            departed_email_to_refresh(Some("Alice@example.com"), Some("bob@example.com"), false, None),
            Some("Alice@example.com".to_string())
        );
        assert_eq!(
            departed_email_to_refresh(Some("Alice@example.com"), Some("alice@example.com"), false, None),
            None
        );
        assert_eq!(
            departed_email_to_refresh(Some("Alice@example.com"), None, true, None),
            Some("Alice@example.com".to_string())
        );
        assert_eq!(
            departed_email_to_refresh(Some("Alice@example.com"), None, true, Some("alice@example.com")),
            None
        );
        assert_eq!(
            departed_email_to_refresh(Some("cli-active"), Some("bob@example.com"), false, None),
            None
        );
    }

    #[test]
    fn preserves_plan_badge_on_cli_update_without_tier() {
        let mut ledger = AntigravityLedger::default();
        update_ledger_entry(&mut ledger, "u@example.com", Some("GOOGLE AI PRO".into()), vec![], "官方 CLI", true);
        update_ledger_entry(&mut ledger, "u@example.com", None, vec![], "CLI", true);
        assert_eq!(ledger.entries[0].plan_badge.as_deref(), Some("GOOGLE AI PRO"));
    }
}
