use crate::models::{AntigravityLedger, CodexHistoryView};
use serde::Deserialize;
use std::time::Duration;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteLedgerPayload {
    pub updated_at: Option<String>,
    #[serde(default)]
    pub providers: Vec<serde_json::Value>,
    #[serde(default)]
    pub antigravity_ledger: AntigravityLedger,
    #[serde(default)]
    pub codex_history: Vec<CodexHistoryView>,
}

pub async fn fetch_remote_ledger(base_url: &str) -> Result<RemoteLedgerPayload, String> {
    let base = base_url.trim().trim_end_matches('/');
    if base.is_empty() {
        return Err("请先在设置中填写远端 LocalAPI 地址".to_string());
    }
    let url = format!("{base}/ledger");
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .build()
        .map_err(|e| format!("初始化 HTTP 客户端失败: {e}"))?;
    let resp = client
        .get(&url)
        .send()
        .await
        .map_err(|e| format!("连接远端看板失败（{url}）：{e}"))?;
    if !resp.status().is_success() {
        return Err(format!("远端看板返回 HTTP {}", resp.status()));
    }
    resp.json::<RemoteLedgerPayload>()
        .await
        .map_err(|e| format!("解析远端 /ledger 失败: {e}"))
}
