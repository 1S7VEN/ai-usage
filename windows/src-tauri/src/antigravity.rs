use crate::models::{parse_iso_datetime, AntigravityLedgerQuota};
use crate::vault;
use serde_json::Value;
use std::collections::HashSet;
use std::env;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use url::Url;

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

pub fn resolve_agy_path(configured: &str) -> Option<PathBuf> {
    let trimmed = configured.trim();
    if !trimmed.is_empty() {
        let p = PathBuf::from(trimmed);
        if p.is_file() {
            return Some(p);
        }
    }
    let home = dirs::home_dir().unwrap_or_default();
    let candidates = [
        home.join(".local").join("bin").join(if cfg!(windows) { "agy.exe" } else { "agy" }),
        home.join(".gemini").join("bin").join(if cfg!(windows) { "agy.exe" } else { "agy" }),
    ];
    for c in &candidates {
        if c.is_file() {
            return Some(c.clone());
        }
    }
    if let Ok(path_var) = env::var("PATH") {
        let sep = if cfg!(windows) { ';' } else { ':' };
        let exe_names: &[&str] = if cfg!(windows) {
            &["agy.exe", "agy.cmd", "agy"]
        } else {
            &["agy"]
        };
        for dir in path_var.split(sep) {
            for name in exe_names {
                let p = PathBuf::from(dir).join(name);
                if p.is_file() {
                    return Some(p);
                }
            }
        }
    }
    None
}

#[cfg(windows)]
fn read_windows_system_proxy() -> Option<String> {
    use winreg::enums::HKEY_CURRENT_USER;
    use winreg::RegKey;
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let key = hkcu
        .open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Internet Settings")
        .ok()?;
    let enabled: u32 = key.get_value("ProxyEnable").unwrap_or(0);
    if enabled == 0 {
        return None;
    }
    let server: String = key.get_value("ProxyServer").ok()?;
    let server = server.trim();
    if server.is_empty() {
        return None;
    }
    // ProxyServer can be "127.0.0.1:7897" or "http=127.0.0.1:7897;https=127.0.0.1:7897"
    if server.contains('=') {
        for part in server.split(';') {
            if let Some(v) = part.strip_prefix("https=").or_else(|| part.strip_prefix("http=")) {
                let v = v.trim();
                if !v.is_empty() {
                    return Some(if v.contains("://") {
                        v.to_string()
                    } else {
                        format!("http://{v}")
                    });
                }
            }
        }
        None
    } else if server.contains("://") {
        Some(server.to_string())
    } else {
        Some(format!("http://{server}"))
    }
}

#[cfg(not(windows))]
fn read_windows_system_proxy() -> Option<String> {
    None
}

pub fn apply_cli_proxy_env(cmd: &mut Command) {
    let has_proxy = env::var_os("HTTPS_PROXY").is_some()
        || env::var_os("https_proxy").is_some()
        || env::var_os("HTTP_PROXY").is_some()
        || env::var_os("http_proxy").is_some()
        || env::var_os("ALL_PROXY").is_some()
        || env::var_os("all_proxy").is_some();
    if !has_proxy {
        if let Some(proxy) = read_windows_system_proxy() {
            cmd.env("HTTP_PROXY", &proxy)
                .env("HTTPS_PROXY", &proxy)
                .env("http_proxy", &proxy)
                .env("https_proxy", &proxy);
        }
    }
    cmd.env("GODEBUG", "http2client=0,tlsmlkem=0");
}

pub fn is_valid_oauth_url(raw: &str) -> bool {
    let Ok(url) = Url::parse(raw.trim()) else {
        return false;
    };
    if url.scheme() != "https"
        || url.host_str() != Some("accounts.google.com")
        || !url.path().starts_with("/o/oauth2/")
    {
        return false;
    }
    let mut seen = HashSet::new();
    for (k, _) in url.query_pairs() {
        if !seen.insert(k.to_string()) {
            return false;
        }
    }
    seen.contains("client_id")
        && seen.contains("scope")
        && seen.contains("state")
        && seen.contains("redirect_uri")
}

pub fn extract_oauth_url(text: &str) -> Option<String> {
    let prefix = "https://accounts.google.com/o/oauth2/auth?";
    let end_pos = text
        .find("Copy and paste")
        .or_else(|| text.find("Click here to authenticate"))?;
    let before = &text[..end_pos];
    let start_pos = before.rfind(prefix)?;
    let compact: String = before[start_pos..]
        .chars()
        .filter(|c| !c.is_whitespace())
        .collect();
    if is_valid_oauth_url(&compact) {
        Some(compact)
    } else {
        None
    }
}

pub fn parse_quota_summary(text: &str) -> Result<Vec<AntigravityLedgerQuota>, String> {
    let mut parsed: Option<Value> = None;
    for line in text.lines().rev() {
        let trimmed = line.trim();
        if !trimmed.starts_with('{') {
            continue;
        }
        if let Ok(v) = serde_json::from_str::<Value>(trimmed) {
            if v.is_object() {
                parsed = Some(v);
                break;
            }
        }
    }
    let Some(data) = parsed else {
        return Err("agy usage 未返回有效 JSON".to_string());
    };
    if let Some(status) = data.get("status").and_then(|v| v.as_str()) {
        if status.eq_ignore_ascii_case("ERROR") {
            let msg = data
                .get("error")
                .or_else(|| data.get("response"))
                .and_then(|v| v.as_str())
                .unwrap_or("agy CLI 返回错误");
            return Err(msg.to_string());
        }
    }
    let groups = data
        .get("command")
        .and_then(|c| c.get("data"))
        .and_then(|d| d.get("groups"))
        .or_else(|| data.get("response").and_then(|r| r.get("groups")))
        .or_else(|| data.get("summary").and_then(|s| s.get("groups")))
        .or_else(|| data.get("groups"))
        .and_then(|g| g.as_array())
        .ok_or_else(|| "agy usage JSON 中缺少 groups 字段".to_string())?;

    let mut quotas: Vec<AntigravityLedgerQuota> = Vec::new();
    for g in groups {
        let group_name = g
            .get("displayName")
            .or_else(|| g.get("name"))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase();
        let Some(buckets) = g.get("buckets").and_then(|b| b.as_array()) else {
            continue;
        };
        for b in buckets {
            if b.get("disabled").and_then(|v| v.as_bool()) == Some(true) {
                continue;
            }
            let id = b
                .get("bucketId")
                .or_else(|| b.get("id"))
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_lowercase();
            if id.contains("image") {
                continue;
            }
            let reset_raw = b
                .get("resetTime")
                .or_else(|| b.get("reset_time"))
                .and_then(|v| v.as_str());
            let valid_reset = reset_raw
                .and_then(parse_iso_datetime)
                .map(|dt| dt.to_rfc3339_opts(chrono::SecondsFormat::Secs, true));
            let remaining_fraction = b
                .get("remainingFraction")
                .or_else(|| b.get("remaining_fraction"))
                .and_then(|v| v.as_f64())
                .or_else(|| {
                    if valid_reset.is_some() {
                        Some(0.0)
                    } else {
                        None
                    }
                });
            let Some(frac) = remaining_fraction else {
                continue;
            };
            let percent = (frac * 100.0).clamp(0.0, 100.0);
            let window = b
                .get("window")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_lowercase();
            let is_5h = window == "5h" || id.contains("5h");
            let is_weekly = window == "weekly" || id.contains("weekly") || id.contains("7d");
            let is_3p = id.contains("3p") || group_name.contains("claude") || group_name.contains("gpt");

            let (qid, title, dur) = if is_3p && is_5h {
                ("model:Claude 5h", "Claude 5H", 18000.0)
            } else if is_3p && is_weekly {
                ("model:Claude 7d", "Claude 7D", 604800.0)
            } else if is_5h {
                ("session", "会话", 18000.0)
            } else if is_weekly {
                ("weekly", "每周", 604800.0)
            } else {
                continue;
            };
            if quotas.iter().any(|q| q.id == qid) {
                continue;
            }
            quotas.push(AntigravityLedgerQuota {
                id: qid.to_string(),
                title: title.to_string(),
                percent_remaining: percent,
                resets_at: valid_reset,
                reset_text: None,
                window_duration: Some(dur),
            });
        }
    }
    if quotas.is_empty() {
        return Err("未解析到可用配额项".to_string());
    }
    Ok(quotas)
}

fn configure_no_window(cmd: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }
    let _ = cmd;
}

/// Runs `agy usage --json` directly against the user's current login.
pub fn fetch_active_usage(agy_path: &Path) -> Result<(Option<String>, Option<String>, Vec<AntigravityLedgerQuota>), String> {
    let mut cmd = Command::new(agy_path);
    cmd.args(["usage", "--json"])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    apply_cli_proxy_env(&mut cmd);
    configure_no_window(&mut cmd);

    let output = cmd.output().map_err(|e| format!("启动 agy 失败: {e}"))?;
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    let combined = format!("{stdout}\n{stderr}");
    let quotas = parse_quota_summary(&combined)?;

    let raw_active = vault::read_active_token_file_raw();
    let email = raw_active.as_deref().and_then(vault::extract_email);
    let plan_badge = raw_active.as_deref().and_then(vault::extract_plan_badge);
    Ok((email, plan_badge, quotas))
}

/// Runs `agy usage --json` inside an isolated temporary HOME/USERPROFILE directory
/// seeded only with the vaulted credential for `email`.
pub fn fetch_vaulted_usage(
    agy_path: &Path,
    email: &str,
) -> Result<(Option<String>, Vec<AntigravityLedgerQuota>), String> {
    let raw = vault::read_vault_credential(email)
        .ok_or_else(|| format!("未找到 {email} 的保险箱凭据"))?;
    let json = vault::unwrap_to_json_string(&raw).unwrap_or_else(|| raw.clone());
    let plan_badge = vault::extract_plan_badge(&raw);

    let temp_home = env::temp_dir().join(format!("ai-usage-agy-iso-{}", uuid::Uuid::new_v4()));
    let cli_dir = temp_home.join(".gemini").join("antigravity-cli");
    fs::create_dir_all(&cli_dir).map_err(|e| format!("创建隔离目录失败: {e}"))?;
    let token_path = cli_dir.join("antigravity-oauth-token");
    if let Err(e) = fs::write(&token_path, json.as_bytes()) {
        let _ = fs::remove_dir_all(&temp_home);
        return Err(format!("写入隔离凭据失败: {e}"));
    }

    let mut cmd = Command::new(agy_path);
    cmd.args(["usage", "--json"])
        .current_dir(&temp_home)
        .env("HOME", &temp_home)
        .env("USERPROFILE", &temp_home)
        .env("XDG_CONFIG_HOME", temp_home.join(".config"))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    apply_cli_proxy_env(&mut cmd);
    configure_no_window(&mut cmd);

    let result = cmd.output().map_err(|e| format!("运行隔离 agy 失败: {e}"));
    let _ = fs::remove_dir_all(&temp_home);

    let output = result?;
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    let combined = format!("{stdout}\n{stderr}");
    let quotas = parse_quota_summary(&combined)?;
    Ok((plan_badge, quotas))
}

/// Manages an isolated interactive `agy` add-account session.
pub struct AddAccountSession {
    child: Option<Child>,
    stdin: Option<ChildStdin>,
    temp_home: PathBuf,
    pub is_adding: bool,
    pub pending_auth_url: Option<String>,
    pub is_submitting_code: bool,
    pub error: Option<String>,
    pub status_message: Option<String>,
}

impl AddAccountSession {
    pub fn start(agy_path: &Path) -> Result<(Self, Arc<Mutex<String>>), String> {
        let temp_home = env::temp_dir().join(format!("ai-usage-agy-add-{}", uuid::Uuid::new_v4()));
        let stub_dir = temp_home.join("bin");
        fs::create_dir_all(&stub_dir).map_err(|e| format!("创建隔离目录失败: {e}"))?;
        let captured_file = temp_home.join("captured-oauth-url.txt");

        // Create cross-platform browser-open interceptor to prevent auto-launching default browser
        // and capture the exact raw OAuth URL passed by `agy`.
        #[cfg(windows)]
        {
            let cmd_stub = stub_dir.join("open.cmd");
            let script = "@echo off\r\nsetlocal DisableDelayedExpansion\r\n>\"%USERPROFILE%\\captured-oauth-url.txt\" echo \"%~1\"\r\nexit /b 0\r\n";
            let _ = fs::write(&cmd_stub, script);
        }
        #[cfg(not(windows))]
        {
            let sh_stub = stub_dir.join("open");
            let script = "#!/bin/sh\nfor arg in \"$@\"; do\n  case \"$arg\" in\n    https://accounts.google.com/*) printf '%s' \"$arg\" > \"$HOME/captured-oauth-url.txt\" ;;\n  esac\ndone\nexit 0\n";
            let _ = fs::write(&sh_stub, script);
            #[cfg(unix)]
            {
                use std::os::unix::fs::PermissionsExt;
                let _ = fs::set_permissions(&sh_stub, fs::Permissions::from_mode(0o755));
            }
        }

        let existing_path = env::var("PATH").unwrap_or_default();
        let sep = if cfg!(windows) { ";" } else { ":" };
        let new_path = format!("{}{sep}{existing_path}", stub_dir.display());

        let mut cmd = Command::new(agy_path);
        cmd.current_dir(&temp_home)
            .env("HOME", &temp_home)
            .env("USERPROFILE", &temp_home)
            .env("XDG_CONFIG_HOME", temp_home.join(".config"))
            .env("PATH", new_path)
            .env("TERM", "xterm-256color")
            .env("BROWSER", if cfg!(windows) { stub_dir.join("open.cmd") } else { stub_dir.join("open") })
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        apply_cli_proxy_env(&mut cmd);
        configure_no_window(&mut cmd);

        let mut child = cmd.spawn().map_err(|e| {
            let _ = fs::remove_dir_all(&temp_home);
            format!("启动隔离授权进程失败: {e}")
        })?;

        let stdin = child.stdin.take();
        let captured_buf = Arc::new(Mutex::new(String::new()));
        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        for stream in [
            stdout.map(|s| Box::new(s) as Box<dyn std::io::Read + Send>),
            stderr.map(|s| Box::new(s) as Box<dyn std::io::Read + Send>),
        ]
        .into_iter()
        .flatten()
        {
            let buf_clone = Arc::clone(&captured_buf);
            std::thread::spawn(move || {
                use std::io::Read;
                let mut reader = stream;
                let mut chunk = [0u8; 2048];
                while let Ok(n) = reader.read(&mut chunk) {
                    if n == 0 {
                        break;
                    }
                    let text = String::from_utf8_lossy(&chunk[..n]);
                    if let Ok(mut guard) = buf_clone.lock() {
                        guard.push_str(&text);
                        if guard.len() > 24_000 {
                            let keep = guard.len() - 16_000;
                            *guard = guard[keep..].to_string();
                        }
                    }
                }
            });
        }

        // Wait briefly for `agy` to emit the auth URL (or write captured-oauth-url.txt)
        let deadline = Instant::now() + Duration::from_secs(12);
        let mut auth_url: Option<String> = None;
        while Instant::now() < deadline {
            if let Ok(raw) = fs::read_to_string(&captured_file) {
                let candidate = raw
                    .lines()
                    .flat_map(|l| l.split_whitespace())
                    .map(|s| s.trim_matches('"'))
                    .find(|s| s.starts_with("https://accounts.google.com/"))
                    .map(|s| s.to_string());
                if let Some(c) = candidate {
                    if is_valid_oauth_url(&c) {
                        auth_url = Some(c);
                        break;
                    }
                }
            }
            if let Ok(guard) = captured_buf.lock() {
                if let Some(u) = extract_oauth_url(&guard) {
                    auth_url = Some(u);
                    break;
                }
            }
            std::thread::sleep(Duration::from_millis(150));
        }

        let session = Self {
            child: Some(child),
            stdin,
            temp_home,
            is_adding: true,
            pending_auth_url: auth_url.clone(),
            is_submitting_code: false,
            error: None,
            status_message: Some(if auth_url.is_some() {
                "授权链接已就绪：点「复制链接」到任意浏览器登录，或点「打开网页」".to_string()
            } else {
                "正在生成 Google 授权链接…（如长时间未出现，请在 Windows 终端先运行 agy 登录）".to_string()
            }),
        };
        Ok((session, captured_buf))
    }

    pub fn poll_url(&mut self, buf: &Arc<Mutex<String>>) {
        if self.pending_auth_url.is_some() {
            return;
        }
        let captured_file = self.temp_home.join("captured-oauth-url.txt");
        if let Ok(raw) = fs::read_to_string(&captured_file) {
            if let Some(c) = raw
                .lines()
                .flat_map(|l| l.split_whitespace())
                .map(|s| s.trim_matches('"'))
                .find(|s| s.starts_with("https://accounts.google.com/"))
                .map(|s| s.to_string())
            {
                if is_valid_oauth_url(&c) {
                    self.pending_auth_url = Some(c);
                    self.status_message = Some(
                        "授权链接已就绪：点「复制链接」到任意浏览器登录，或点「打开网页」".to_string(),
                    );
                    return;
                }
            }
        }
        if let Ok(guard) = buf.lock() {
            if let Some(u) = extract_oauth_url(&guard) {
                self.pending_auth_url = Some(u);
                self.status_message = Some(
                    "授权链接已就绪：点「复制链接」到任意浏览器登录，或点「打开网页」".to_string(),
                );
            }
        }
    }

    pub fn submit_code(&mut self, code: &str) -> Result<(), String> {
        let trimmed = code.trim();
        if trimmed.is_empty() {
            return Err("请先粘贴浏览器里复制的授权码".to_string());
        }
        let stdin = self
            .stdin
            .as_mut()
            .ok_or_else(|| "当前授权会话已结束，请重新点击「添加账号」".to_string())?;
        stdin
            .write_all(format!("{trimmed}\r\n").as_bytes())
            .and_then(|_| stdin.flush())
            .map_err(|e| format!("提交授权码失败: {e}"))?;
        self.is_submitting_code = true;
        self.error = None;
        self.status_message = Some("正在提交授权码并验证…".to_string());
        Ok(())
    }

    pub fn try_read_captured_credential(&self) -> Option<(String, String)> {
        let token_path = self
            .temp_home
            .join(".gemini")
            .join("antigravity-cli")
            .join("antigravity-oauth-token");
        let raw = fs::read_to_string(token_path).ok()?;
        vault::extract_access_token(&raw)?;
        let email = vault::extract_email(&raw)?;
        Some((email, raw))
    }

    pub fn cleanup(&mut self) {
        self.stdin.take();
        if let Some(mut c) = self.child.take() {
            let _ = c.kill();
            let _ = c.wait();
        }
        let _ = fs::remove_dir_all(&self.temp_home);
        self.is_adding = false;
        self.is_submitting_code = false;
    }
}

impl Drop for AddAccountSession {
    fn drop(&mut self) {
        self.cleanup();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_agy_usage_json_with_leading_line_and_proto3_zero() {
        let raw = r#"Fetching usage...
{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.2895,"reset_time":"2027-01-10T03:00:00Z"},{"id":"gemini-5h","window":"5h","reset_time":"2027-01-02T12:00:00Z"}]},{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","window":"5h","disabled":true,"remaining_fraction":0}]}]}}}"#;
        let qs = parse_quota_summary(raw).unwrap();
        assert_eq!(qs.len(), 3);
        let w = qs.iter().find(|q| q.id == "weekly").unwrap();
        assert!((w.percent_remaining - 28.95).abs() < 0.01);
        assert!(w.resets_at.is_some());
        let s = qs.iter().find(|q| q.id == "session").unwrap();
        assert_eq!(s.percent_remaining, 0.0);
        let c = qs.iter().find(|q| q.id == "model:Claude 7d").unwrap();
        assert_eq!(c.percent_remaining, 100.0);
        assert!(c.resets_at.is_none());
    }

    #[test]
    fn rejects_error_status_and_duplicate_scope_oauth_urls() {
        assert!(parse_quota_summary(r#"{"status":"ERROR","error":"Please sign in"}"#).is_err());

        let dup = "https://accounts.google.com/o/oauth2/auth?client_id=abc&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&scope=a&scope=b&state=st";
        assert!(!is_valid_oauth_url(dup));

        let redrawn = "https://accounts.google.com/o/oauth2/auth?client_id=old&scope=a\nhttps://accounts.google.com/o/oauth2/auth?client_id=new&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&scope=a&state=st\nCopy and paste";
        let extracted = extract_oauth_url(redrawn).unwrap();
        assert!(extracted.contains("client_id=new"));
    }
}
