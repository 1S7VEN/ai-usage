use crate::models::{now_apple_epoch, APPLE_EPOCH_OFFSET, CodexHistoryEntry, CodexWindow};
use serde_json::{json, Value};
use std::env;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

pub fn resolve_codex_path(configured: &str) -> Option<PathBuf> {
    let trimmed = configured.trim();
    if !trimmed.is_empty() {
        let p = PathBuf::from(trimmed);
        if p.is_file() {
            return Some(p);
        }
    }
    if let Ok(path_var) = env::var("PATH") {
        let sep = if cfg!(windows) { ';' } else { ':' };
        let names: &[&str] = if cfg!(windows) {
            &["codex.exe", "codex.cmd", "codex"]
        } else {
            &["codex"]
        };
        for dir in path_var.split(sep) {
            for name in names {
                let p = PathBuf::from(dir).join(name);
                if p.is_file() {
                    return Some(p);
                }
            }
        }
    }
    None
}

fn unix_to_apple_epoch(unix_secs: f64) -> f64 {
    unix_secs - APPLE_EPOCH_OFFSET
}

pub fn parse_codex_rpc_responses(rate_resp: &Value, account_resp: Option<&Value>) -> Result<CodexHistoryEntry, String> {
    let rl = rate_resp
        .get("result")
        .and_then(|r| r.get("rateLimits"))
        .ok_or_else(|| "Codex RPC 返回中缺少 rateLimits".to_string())?;

    let mut windows = Vec::new();
    for (slot_key, default_label) in [("primary", "5 小时"), ("secondary", "每周")] {
        let Some(obj) = rl.get(slot_key).and_then(|v| v.as_object()) else {
            continue;
        };
        let used = obj.get("usedPercent").and_then(|v| v.as_f64()).unwrap_or(0.0);
        let remaining = (100.0 - used).clamp(0.0, 100.0);
        let mins = obj.get("windowDurationMins").and_then(|v| v.as_f64());
        let label = match mins {
            Some(m) if m >= 7.0 * 24.0 * 60.0 - 1.0 => "每周",
            Some(m) if m <= 6.0 * 60.0 => "5 小时",
            _ => default_label,
        };
        let reset = obj
            .get("resetsAt")
            .and_then(|v| v.as_f64())
            .filter(|s| *s > 0.0)
            .map(unix_to_apple_epoch);
        windows.push(CodexWindow {
            label: label.to_string(),
            remaining,
            reset,
        });
    }
    if windows.is_empty() {
        return Err("Codex 未返回有效额度窗口".to_string());
    }

    let email = account_resp
        .and_then(|a| a.get("result"))
        .and_then(|r| r.get("account"))
        .and_then(|acc| acc.get("email"))
        .and_then(|v| v.as_str())
        .or_else(|| {
            account_resp
                .and_then(|a| a.get("result"))
                .and_then(|r| r.get("email"))
                .and_then(|v| v.as_str())
        })
        .unwrap_or("codex-local")
        .trim()
        .to_string();

    let plan = rl
        .get("planType")
        .and_then(|v| v.as_str())
        .map(|s| s.trim().to_uppercase())
        .filter(|s| !s.is_empty());

    Ok(CodexHistoryEntry {
        id: format!("codex|{}", email.to_lowercase()),
        login: "codex".to_string(),
        email,
        plan,
        date: now_apple_epoch(),
        windows,
    })
}

pub fn fetch_codex_usage(codex_path: &Path) -> Result<CodexHistoryEntry, String> {
    let mut cmd = Command::new(codex_path);
    cmd.args(["-s", "read-only", "-a", "never", "app-server"])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let mut child = cmd.spawn().map_err(|e| format!("启动 codex app-server 失败: {e}"))?;
    let mut stdin = child.stdin.take().ok_or_else(|| "无法打开 codex stdin".to_string())?;
    let stdout = child.stdout.take().ok_or_else(|| "无法打开 codex stdout".to_string())?;
    let mut reader = BufReader::new(stdout);

    let send = |w: &mut std::process::ChildStdin, msg: Value| -> Result<(), String> {
        let line = serde_json::to_string(&msg).map_err(|e| e.to_string())?;
        w.write_all(format!("{line}\n").as_bytes())
            .and_then(|_| w.flush())
            .map_err(|e| format!("写入 codex RPC 失败: {e}"))
    };

    let read_id = |r: &mut BufReader<std::process::ChildStdout>, target_id: i64| -> Result<Value, String> {
        let mut line = String::new();
        for _ in 0..80 {
            line.clear();
            let n = r.read_line(&mut line).map_err(|e| format!("读取 codex RPC 失败: {e}"))?;
            if n == 0 {
                break;
            }
            if let Ok(v) = serde_json::from_str::<Value>(line.trim()) {
                if v.get("id").and_then(|i| i.as_i64()) == Some(target_id) {
                    return Ok(v);
                }
            }
        }
        Err(format!("等待 codex RPC 响应 id={target_id} 超时"))
    };

    let result = (|| {
        send(
            &mut stdin,
            json!({
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": { "clientInfo": { "name": "ai-usage-windows", "version": "1.4.0" } }
            }),
        )?;
        let _ = read_id(&mut reader, 1)?;
        send(&mut stdin, json!({ "jsonrpc": "2.0", "method": "initialized" }))?;
        send(&mut stdin, json!({ "jsonrpc": "2.0", "id": 2, "method": "account/rateLimits/read" }))?;
        let rate_resp = read_id(&mut reader, 2)?;
        send(
            &mut stdin,
            json!({ "jsonrpc": "2.0", "id": 3, "method": "account/read", "params": { "refreshToken": false } }),
        )?;
        let account_resp = read_id(&mut reader, 3).ok();
        parse_codex_rpc_responses(&rate_resp, account_resp.as_ref())
    })();

    drop(stdin);
    let _ = child.kill();
    let _ = child.wait();
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_codex_rate_limits_and_account() {
        let rate = json!({
            "id": 2,
            "result": {
                "rateLimits": {
                    "planType": "plus",
                    "primary": { "usedPercent": 15.0, "windowDurationMins": 300, "resetsAt": 1798868000 },
                    "secondary": { "usedPercent": 7.0, "windowDurationMins": 10080, "resetsAt": 1799400000 }
                }
            }
        });
        let acc = json!({
            "id": 3,
            "result": { "account": { "email": "dev@example.com" } }
        });
        let entry = parse_codex_rpc_responses(&rate, Some(&acc)).unwrap();
        assert_eq!(entry.email, "dev@example.com");
        assert_eq!(entry.plan.as_deref(), Some("PLUS"));
        assert_eq!(entry.windows.len(), 2);
        assert_eq!(entry.windows[0].remaining, 85.0);
        assert_eq!(entry.windows[1].remaining, 93.0);
    }
}
