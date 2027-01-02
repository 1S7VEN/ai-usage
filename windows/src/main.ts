import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import "./styles.css";
import {
  formatAgoLocalized,
  formatCountdownLocalized,
  isEnglish,
  quotaLabel,
  t,
} from "./i18n";
import {
  avatarColor,
  effectivePercent,
  esc,
  filterAndSortEntries,
  isEntryAvailable,
  orderedQuotas,
  statusColor,
} from "./logic";
import type {
  AddAccountState,
  AppSettings,
  DashboardSnapshot,
  ReleaseCheckResult,
} from "./types";

type TabKey = "overview" | "codex" | "antigravity" | "settings";

let tab: TabKey = "overview";
let snapshot: DashboardSnapshot | null = null;
let settings: AppSettings = {
  language: "system",
  mode: "local",
  remoteUrl: "http://127.0.0.1:19848",
  agyPath: "",
  codexPath: "",
  refreshIntervalMins: 5,
  autoStart: false,
  ledgerSort: "weeklyFirst",
  ledgerFilter: "all",
};
let addState: AddAccountState = {
  isAdding: false,
  pendingAuthUrl: null,
  isSubmittingCode: false,
  error: null,
  statusMessage: null,
};
let releaseCheck: ReleaseCheckResult | null = null;
let isCheckingRelease = false;
let authCodeDraft = "";
let copiedUrl = false;
let isRefreshing = false;
let pendingCodexDelete: string | null = null;
let editingNicknameEmail: string | null = null;
let nicknameDraft = "";
let refreshTimer: number | null = null;

const tr = (zh: string, en: string) => t(settings.language, zh, en);
const en = () => isEnglish(settings.language);
const fmtCd = (iso?: string | null) => formatCountdownLocalized(iso, en());
const fmtAgo = (iso?: string | null) => formatAgoLocalized(iso, en());

function scheduleAutoRefresh() {
  if (refreshTimer !== null) {
    window.clearInterval(refreshTimer);
    refreshTimer = null;
  }
  const mins = Math.max(0, Number(settings.refreshIntervalMins) || 0);
  if (mins > 0) {
    refreshTimer = window.setInterval(() => {
      if (settings.mode === "remote") {
        void doRefreshActive();
      }
    }, mins * 60_000);
  }
}

async function doRefreshActive() {
  if (isRefreshing) return;
  isRefreshing = true;
  render();
  try {
    snapshot = await invoke<DashboardSnapshot>("refresh_active");
  } catch (err) {
    if (snapshot) snapshot.statusMessage = String(err);
  } finally {
    isRefreshing = false;
    render();
  }
}

async function doCheckRelease() {
  if (isCheckingRelease) return;
  isCheckingRelease = true;
  render();
  try {
    releaseCheck = await invoke<ReleaseCheckResult>("check_latest_release");
  } catch (err) {
    releaseCheck = {
      currentVersion: "1.5.0",
      hasUpdate: false,
      htmlUrl: "https://github.com/1S7VEN/ai-usage/releases",
      error: String(err),
    };
  } finally {
    isCheckingRelease = false;
    render();
  }
}

async function saveCurrentSettings(patch: Partial<AppSettings>) {
  settings = { ...settings, ...patch };
  try {
    snapshot = await invoke<DashboardSnapshot>("update_settings", { settings });
    scheduleAutoRefresh();
  } catch (err) {
    if (snapshot) snapshot.statusMessage = String(err);
  }
  render();
}

function metricHtml(label: string, pct: number, sub: string): string {
  const clamped = Math.max(0, Math.min(100, pct));
  const color = statusColor(clamped);
  return `
    <div class="metric">
      <div class="metric-top">
        <span>${esc(label)}</span>
        <span style="color:${color}">${Math.round(clamped)}%</span>
      </div>
      <div class="bar"><i style="width:${clamped}%;background:${color}"></i></div>
      ${sub ? `<div class="metric-sub">${esc(sub)}</div>` : ""}
    </div>
  `;
}

function renderOverview(): string {
  if (!snapshot) return `<div class="card empty">${tr("正在加载…", "Loading…")}</div>`;
  const parts: string[] = [];

  if (snapshot.mode === "remote" && snapshot.remoteProviders.length > 0) {
    for (const p of snapshot.remoteProviders) {
      const login = p.logins?.[0];
      if (!login) continue;
      const st = login.status || "healthy";
      const cls = st === "depleted" || st === "critical" ? "crit" : st === "warning" ? "warn" : "ok";
      parts.push(`
        <div class="card">
          <div class="card-head">
            <span class="email">${esc(p.name)}</span>
            <span class="badge ${cls}">${esc(st.toUpperCase())}</span>
          </div>
          <div class="grid">
            ${(login.quotas || []).slice(0, 4).map((q) => metricHtml(quotaLabel(settings.language, q.key || "", q.name || ""), q.percentLeft ?? 0, fmtCd(q.resetsAt))).join("")}
          </div>
          ${login.email ? `<div class="meta">${esc(login.email)}</div>` : ""}
        </div>
      `);
    }
    return parts.join("") || `<div class="card empty">${tr("远端暂无数据", "No remote data")}</div>`;
  }

  const codex = snapshot.activeCodex || snapshot.codexHistory[0];
  if (codex) {
    parts.push(`
      <div class="card">
        <div class="card-head">
          <span class="email">Codex · ${esc(codex.email)}</span>
          ${codex.plan ? `<span class="badge">${esc(codex.plan)}</span>` : ""}
        </div>
        <div class="grid">
          ${codex.windows.map((w) => metricHtml(w.label, w.remaining, fmtCd(w.reset))).join("")}
        </div>
        <div class="meta">${tr("更新于 ", "Updated ")}${esc(fmtAgo(codex.date))}</div>
      </div>
    `);
  }

  const ag = snapshot.antigravityLedger;
  const activeKey = (ag.activeEmail || "").toLowerCase();
  const activeEntry = ag.entries.find((e) => e.email.toLowerCase() === activeKey) || ag.entries[0];
  if (activeEntry) {
    const avail = isEntryAvailable(activeEntry);
    parts.push(`
      <div class="card">
        <div class="card-head">
          <div class="card-left">
            <span class="email">Antigravity · ${esc(activeEntry.nickname || activeEntry.email)}</span>
            ${activeEntry.planBadge ? `<span class="badge">${esc(activeEntry.planBadge)}</span>` : ""}
          </div>
          <span class="badge ${avail ? "ok" : "crit"}">${avail ? tr("可用", "Ready") : tr("不可用", "Low")}</span>
        </div>
        <div class="grid">
          ${orderedQuotas(activeEntry.quotas).map((q) => metricHtml(quotaLabel(settings.language, q.id, q.title), effectivePercent(q), fmtCd(q.resetsAt))).join("")}
        </div>
        <div class="meta">${tr("更新于 ", "Updated ")}${esc(fmtAgo(activeEntry.capturedAt))} · ${tr(`共 ${ag.entries.length} 个台账账号`, `${ag.entries.length} accounts`)}</div>
      </div>
    `);
  }

  if (parts.length === 0) {
    return `
      <div class="card empty">
        ${tr("暂无配额数据。", "No quota data yet.")}<br/>
        ${tr("本机模式请确认已安装 agy / codex，或前往「设置」切换远程看板模式。", "Install agy / codex for Local mode, or switch to Remote Dashboard in Settings.")}
      </div>
    `;
  }
  return parts.join("");
}

function renderCodex(): string {
  if (!snapshot) return "";
  const hist = snapshot.codexHistory;
  if (hist.length === 0) {
    return `<div class="card empty">${tr("暂无 Codex 数据或历史快照。", "No Codex data or history snapshots.")}</div>`;
  }
  return hist.map((entry, idx) => `
    <div class="card">
      <div class="card-head">
        <div class="card-left">
          <span class="email">${esc(entry.email)}</span>
          ${entry.plan ? `<span class="badge">${esc(entry.plan)}</span>` : ""}
          ${idx === 0 && snapshot?.activeCodex ? `<span class="badge ok">${tr("当前", "ACTIVE")}</span>` : ""}
        </div>
        <div class="row-actions">
          ${snapshot?.mode === "local" ? (
            pendingCodexDelete === entry.id
              ? `<button class="link-btn muted" data-codex-cancel="1">${tr("取消", "Cancel")}</button>
                 <button class="pill-btn danger" data-codex-confirm="${esc(entry.id)}">${tr("确认删除", "Confirm")}</button>`
              : `<button class="link-btn danger" data-codex-del="${esc(entry.id)}">${tr("删除", "Delete")}</button>`
          ) : ""}
        </div>
      </div>
      <div class="grid">
        ${entry.windows.map((w) => metricHtml(w.label, w.remaining, fmtCd(w.reset))).join("")}
      </div>
      <div class="meta">${tr("更新于 ", "Updated ")}${esc(fmtAgo(entry.date))}</div>
    </div>
  `).join("");
}

function renderAddAccountCard(): string {
  if (!addState.isAdding) return "";
  return `
    <div class="card inline-add">
      <div class="card-head">
        <span class="email">${tr("添加 Antigravity 新账号（已隔离）", "Add Antigravity Account (Isolated)")}</span>
        <div class="row-actions">
          ${addState.pendingAuthUrl ? `
            <button class="link-btn ${copiedUrl ? "ok" : ""}" id="copyAuthUrlBtn">${copiedUrl ? tr("已复制", "Copied") : tr("复制链接", "Copy Link")}</button>
            <button class="link-btn" id="openAuthUrlBtn">${tr("打开网页", "Open")}</button>
          ` : ""}
          <button class="link-btn muted" id="cancelAddBtn">${tr("取消", "Cancel")}</button>
        </div>
      </div>
      <div class="inline-add-row">
        <input type="text" id="authCodeInput" placeholder="${tr("粘贴网页复制的授权码…", "Paste OAuth code from browser…")}" value="${esc(authCodeDraft)}" />
        <button class="pill-btn primary" id="submitAuthCodeBtn" ${addState.isSubmittingCode ? "disabled" : ""}>
          ${addState.isSubmittingCode ? tr("验证中…", "Verifying…") : tr("粘贴并提交", "Submit")}
        </button>
      </div>
      ${addState.error ? `<div class="error-text">${esc(addState.error)}</div>` : ""}
      ${addState.statusMessage ? `<div class="meta">${esc(addState.statusMessage)}</div>` : ""}
    </div>
  `;
}

function renderAntigravity(): string {
  if (!snapshot) return "";
  const all = snapshot.antigravityLedger.entries || [];
  const activeKey = (snapshot.antigravityLedger.activeEmail || "").toLowerCase();
  const availCount = all.filter((e) => isEntryAvailable(e)).length;
  const unavailCount = all.length - availCount;
  const displayed = filterAndSortEntries(all, settings.ledgerFilter, settings.ledgerSort);
  const vaulted = new Set((snapshot.vaultedEmails || []).map((e) => e.toLowerCase()));
  const isLocal = snapshot.mode === "local";

  let html = isLocal ? renderAddAccountCard() : "";
  html += `
    <div class="toolbar">
      <div class="chips">
        <button class="chip ${settings.ledgerFilter === "all" ? "active" : ""}" data-filter="all">${tr("全部", "All")} ${all.length}</button>
        <button class="chip ${settings.ledgerFilter === "available" ? "active" : ""}" data-filter="available">${tr("可用", "Ready")} ${availCount}</button>
        <button class="chip ${settings.ledgerFilter === "depleted" ? "active" : ""}" data-filter="depleted">${tr("不可用", "Low")} ${unavailCount}</button>
      </div>
      <select id="sortSelect">
        <option value="weeklyFirst" ${settings.ledgerSort === "weeklyFirst" ? "selected" : ""}>${tr("每周优先", "Weekly first")}</option>
        <option value="sessionFirst" ${settings.ledgerSort === "sessionFirst" ? "selected" : ""}>${tr("会话优先", "Session first")}</option>
        <option value="manual" ${settings.ledgerSort === "manual" ? "selected" : ""}>${tr("手动顺序", "Manual")}</option>
      </select>
    </div>
  `;

  if (isLocal) {
    html += `
      <div class="toolbar" style="margin-top:-2px">
        <span class="meta" style="margin:0">${tr(`多账号台账（${all.length}）`, `Accounts (${all.length})`)}</span>
        <div class="row-actions">
          <button class="link-btn" id="refreshAllVaultBtn">${tr("全部刷新", "Refresh All")}</button>
          <button class="link-btn ok" id="startAddBtn">${tr("+ 添加账号", "+ Add Account")}</button>
        </div>
      </div>
    `;
  }

  if (displayed.length === 0) {
    return html + `<div class="card empty">${tr("当前筛选下无账号", "No accounts match filter")}</div>`;
  }

  html += displayed.map((e) => {
    const isCur = e.email.toLowerCase() === activeKey;
    const avail = isEntryAvailable(e);
    const hasVault = vaulted.has(e.email.toLowerCase());
    const initial = (e.nickname || e.email || "?").charAt(0).toUpperCase();
    const editing = editingNicknameEmail === e.email.toLowerCase();

    return `
      <div class="card ${avail ? "" : "dim"}">
        <div class="card-head">
          <div class="card-left">
            <span class="avatar" style="background:${avatarColor(e.email)}">${esc(initial)}</span>
            ${editing
              ? `<input type="text" id="nicknameInput" value="${esc(nicknameDraft)}" style="width:120px" />
                 <button class="link-btn ok" data-nick-save="${esc(e.email)}">${tr("保存", "Save")}</button>`
              : `<span class="email" title="${esc(e.email)}">${esc(e.nickname || e.email)}</span>`}
            ${e.planBadge ? `<span class="badge">${esc(e.planBadge)}</span>` : ""}
            ${isCur ? `<span class="badge ok">${tr("当前", "ACTIVE")}</span>` : ""}
            ${!avail ? `<span class="badge crit">${tr("不可用", "LOW")}</span>` : ""}
          </div>
          <div class="row-actions">
            ${isLocal && hasVault ? `<button class="link-btn" data-ag-refresh="${esc(e.email)}">${tr("刷新", "Sync")}</button>` : ""}
            ${isLocal && settings.ledgerSort === "manual" ? `
              <button class="link-btn muted" data-ag-move="${esc(e.email)}" data-delta="-1">↑</button>
              <button class="link-btn muted" data-ag-move="${esc(e.email)}" data-delta="1">↓</button>
            ` : ""}
            ${isLocal ? `
              <button class="link-btn muted" data-ag-nick="${esc(e.email)}" data-cur="${esc(e.nickname)}">${tr("备注", "Note")}</button>
              <button class="link-btn danger" data-ag-rm="${esc(e.email)}">${tr("移除", "Remove")}</button>
            ` : ""}
          </div>
        </div>
        <div class="grid">
          ${orderedQuotas(e.quotas).map((q) => metricHtml(quotaLabel(settings.language, q.id, q.title), effectivePercent(q), fmtCd(q.resetsAt))).join("")}
        </div>
        <div class="meta">${esc(fmtAgo(e.capturedAt))} · ${esc(e.sourceLabel || "CLI")}</div>
      </div>
    `;
  }).join("");

  return html;
}

function renderSettings(): string {
  const rc = releaseCheck;
  const rcBadge = isCheckingRelease
    ? tr("检查中…", "Checking…")
    : rc?.error
      ? tr("检查失败", "Error")
      : rc?.hasUpdate
        ? tr(`新版本 v${rc.latestVersion}`, `Update v${rc.latestVersion}`)
        : rc
          ? tr("已是最新", "Up to date")
          : tr("未检查", "Not checked");
  const rcCls = rc?.error ? "crit" : rc?.hasUpdate ? "warn" : "ok";

  return `
    <div class="card">
      <div class="setting-row">
        <label>${tr("界面语言 / Language", "Language / 界面语言")}</label>
        <select id="languageSelect">
          <option value="system" ${settings.language === "system" ? "selected" : ""}>${tr("跟随系统", "System")}</option>
          <option value="zh" ${settings.language === "zh" ? "selected" : ""}>简体中文</option>
          <option value="en" ${settings.language === "en" ? "selected" : ""}>English</option>
        </select>
      </div>
      <div class="setting-row">
        <label>${tr("运行模式", "Mode")}</label>
        <select id="modeSelect">
          <option value="local" ${settings.mode === "local" ? "selected" : ""}>${tr("本机完整模式（调用本机 agy / codex，DPAPI 加密）", "Local Full Mode (agy / codex + DPAPI vault)")}</option>
          <option value="remote" ${settings.mode === "remote" ? "selected" : ""}>${tr("远程看板模式（只读连 Mac / 主机 LocalAPI，零凭据）", "Remote Dashboard Mode (Read-only LocalAPI, zero creds)")}</option>
        </select>
      </div>
      ${settings.mode === "remote" ? `
        <div class="setting-row">
          <label>${tr("远端 LocalAPI 地址（SSH 转发 / Tailscale Serve）", "Remote LocalAPI URL (SSH tunnel / Tailscale Serve)")}</label>
          <input type="text" id="remoteUrlInput" value="${esc(settings.remoteUrl)}" placeholder="http://127.0.0.1:19848" />
        </div>
        <div class="setting-row">
          <label>${tr("自动刷新间隔（分钟，0 为手动）", "Auto-refresh interval (min, 0 = manual)")}</label>
          <input type="number" id="intervalInput" min="0" max="60" value="${settings.refreshIntervalMins}" />
        </div>
      ` : `
        <div class="setting-row">
          <label>${tr(`agy CLI 路径（留空自动探测 · 当前${snapshot?.agyAvailable ? "已找到" : "未找到"}）`, `agy CLI path (blank = auto · ${snapshot?.agyAvailable ? "found" : "missing"})`)}</label>
          <input type="text" id="agyPathInput" value="${esc(settings.agyPath)}" placeholder="PATH / ~/.local/bin/agy.exe" />
        </div>
        <div class="setting-row">
          <label>${tr(`codex CLI 路径（留空自动探测 · 当前${snapshot?.codexAvailable ? "已找到" : "未找到"}）`, `codex CLI path (blank = auto · ${snapshot?.codexAvailable ? "found" : "missing"})`)}</label>
          <input type="text" id="codexPathInput" value="${esc(settings.codexPath)}" placeholder="PATH" />
        </div>
      `}
      <div class="setting-row" style="flex-direction:row;align-items:center;gap:8px">
        <input type="checkbox" id="autoStartChk" ${settings.autoStart ? "checked" : ""} />
        <label for="autoStartChk" style="margin:0">${tr("随 Windows 登录自动启动", "Launch on Windows sign-in")}</label>
      </div>
      <div style="display:flex;justify-content:flex-end;gap:6px;margin-top:8px">
        <button class="pill-btn primary" id="saveSettingsBtn">${tr("保存设置", "Save Settings")}</button>
      </div>
    </div>

    <div class="card">
      <div class="card-head">
        <div class="card-left">
          <span class="email">${tr("版本更新", "Updates")}</span>
          <span class="badge ${rcCls}">${rcBadge}</span>
        </div>
        <span class="meta" style="margin:0">v${esc(rc?.currentVersion || "1.5.0")}</span>
      </div>
      <div class="meta" style="margin-top:6px">
        ${rc?.error
          ? esc(rc.error)
          : rc?.hasUpdate
            ? tr(`发现新版本：${rc.title || rc.latestVersion}`, `New version: ${rc.title || rc.latestVersion}`)
            : tr("通过 GitHub Releases（1S7VEN/ai-usage）手动检查与下载。", "Check & download updates from GitHub Releases (1S7VEN/ai-usage).")}
      </div>
      <div style="display:flex;gap:6px;margin-top:8px">
        <button class="pill-btn primary" id="checkUpdateBtn" ${isCheckingRelease ? "disabled" : ""}>${isCheckingRelease ? tr("检查中…", "Checking…") : tr("检查更新", "Check Updates")}</button>
        <button class="pill-btn" id="openReleasesBtn">${tr("打开 Releases", "Open Releases")}</button>
      </div>
    </div>

    <div class="card">
      <div class="meta" style="margin:0;line-height:1.5">
        <strong>${tr("安全说明", "Security Notes")}</strong><br/>
        • ${tr("本机模式全程只调用官方 agy usage --json 与 codex app-server，零私有接口、零后台扫号。", "Local mode calls official agy usage --json and codex app-server only. No private APIs or background multi-account polling.")}<br/>
        • ${tr("多账号凭据使用 Windows DPAPI 加密，仅当前 Windows 用户可解。", "Multi-account credentials are encrypted with Windows DPAPI (current user only).")}<br/>
        • ${tr("远程看板模式不保存任何凭据，通过 LocalAPI /ledger 只读展示。", "Remote mode stores zero credentials and reads /ledger only.")}
      </div>
    </div>
  `;
}

function render() {
  const root = document.getElementById("app");
  if (!root) return;
  const isRemote = (snapshot?.mode || settings.mode) === "remote";
  const bodyHtml =
    tab === "overview"
      ? renderOverview()
      : tab === "codex"
        ? renderCodex()
        : tab === "antigravity"
          ? renderAntigravity()
          : renderSettings();

  root.innerHTML = `
    <div class="topbar">
      <div class="brand">
        <div class="brand-icon">AI</div>
        <div>
          <h1>${tr("AI用量", "AI Usage")}</h1>
          <span>${tr("AI 配额与用量监控 · Windows", "AI Quota & Usage Monitor · Windows")}</span>
        </div>
      </div>
      <div class="row-actions">
        <button class="pill-btn" id="quickLangBtn" style="padding:2px 8px;font-size:10px">${en() ? "中" : "EN"}</button>
        <span class="mode-pill ${isRemote ? "remote" : ""}">${isRemote ? tr("远程只读", "Remote") : tr("本机 CLI", "Local CLI")}</span>
      </div>
    </div>
    <div class="tabs">
      <button class="tab ${tab === "overview" ? "active" : ""}" data-tab="overview">${tr("总览", "Overview")}</button>
      <button class="tab ${tab === "codex" ? "active" : ""}" data-tab="codex">Codex</button>
      <button class="tab ${tab === "antigravity" ? "active" : ""}" data-tab="antigravity">Antigravity</button>
      <button class="tab ${tab === "settings" ? "active" : ""}" data-tab="settings">${tr("设置", "Settings")}</button>
    </div>
    <div class="body">${bodyHtml}</div>
    ${snapshot?.statusMessage ? `<div class="status-line" title="${esc(snapshot.statusMessage)}">${esc(snapshot.statusMessage)}</div>` : ""}
    <div class="footer">
      <div class="footer-left">
        <button class="pill-btn primary" id="refreshBtn" ${isRefreshing ? "disabled" : ""}>${isRefreshing ? tr("同步中…", "Syncing…") : tr("刷新", "Refresh")}</button>
        ${isRemote ? `<button class="pill-btn" id="openDashboardBtn">${tr("网页看板", "Web UI")}</button>` : ""}
      </div>
      <button class="pill-btn" id="hideBtn">${tr("隐藏", "Hide")}</button>
    </div>
  `;

  bindEvents();
}

function bindEvents() {
  document.querySelectorAll<HTMLButtonElement>("[data-tab]").forEach((btn) => {
    btn.onclick = () => {
      tab = btn.dataset.tab as TabKey;
      pendingCodexDelete = null;
      editingNicknameEmail = null;
      render();
    };
  });

  const quickLangBtn = document.getElementById("quickLangBtn");
  if (quickLangBtn) {
    quickLangBtn.onclick = () => {
      void saveCurrentSettings({ language: en() ? "zh" : "en" });
    };
  }

  const refreshBtn = document.getElementById("refreshBtn");
  if (refreshBtn) refreshBtn.onclick = () => void doRefreshActive();

  const hideBtn = document.getElementById("hideBtn");
  if (hideBtn) hideBtn.onclick = () => void invoke("hide_window");

  const dashBtn = document.getElementById("openDashboardBtn");
  if (dashBtn) {
    dashBtn.onclick = () => {
      const base = settings.remoteUrl.trim().replace(/\/+$/, "");
      void invoke("open_external_url", { url: `${base}/dashboard` });
    };
  }

  const checkUpdateBtn = document.getElementById("checkUpdateBtn");
  if (checkUpdateBtn) checkUpdateBtn.onclick = () => void doCheckRelease();

  const openReleasesBtn = document.getElementById("openReleasesBtn");
  if (openReleasesBtn) {
    openReleasesBtn.onclick = () => {
      void invoke("open_external_url", {
        url: releaseCheck?.htmlUrl || "https://github.com/1S7VEN/ai-usage/releases",
      });
    };
  }

  document.querySelectorAll<HTMLButtonElement>("[data-filter]").forEach((btn) => {
    btn.onclick = () => {
      void saveCurrentSettings({ ledgerFilter: btn.dataset.filter as AppSettings["ledgerFilter"] });
    };
  });

  const sortSelect = document.getElementById("sortSelect") as HTMLSelectElement | null;
  if (sortSelect) {
    sortSelect.onchange = () => {
      void saveCurrentSettings({ ledgerSort: sortSelect.value as AppSettings["ledgerSort"] });
    };
  }

  const refreshAllBtn = document.getElementById("refreshAllVaultBtn");
  if (refreshAllBtn) {
    refreshAllBtn.onclick = async () => {
      snapshot = await invoke<DashboardSnapshot>("refresh_all_vaulted");
      render();
    };
  }

  const startAddBtn = document.getElementById("startAddBtn");
  if (startAddBtn) {
    startAddBtn.onclick = async () => {
      authCodeDraft = "";
      try {
        addState = await invoke<AddAccountState>("start_add_account");
      } catch (err) {
        addState = { isAdding: true, isSubmittingCode: false, error: String(err) };
      }
      render();
    };
  }

  const copyAuthBtn = document.getElementById("copyAuthUrlBtn");
  if (copyAuthBtn) {
    copyAuthBtn.onclick = async () => {
      if (!addState.pendingAuthUrl) return;
      await navigator.clipboard.writeText(addState.pendingAuthUrl);
      copiedUrl = true;
      render();
      window.setTimeout(() => {
        copiedUrl = false;
        render();
      }, 2000);
    };
  }

  const openAuthBtn = document.getElementById("openAuthUrlBtn");
  if (openAuthBtn) {
    openAuthBtn.onclick = () => {
      if (addState.pendingAuthUrl) {
        void invoke("open_external_url", { url: addState.pendingAuthUrl });
      }
    };
  }

  const cancelAddBtn = document.getElementById("cancelAddBtn");
  if (cancelAddBtn) {
    cancelAddBtn.onclick = async () => {
      addState = await invoke<AddAccountState>("cancel_add_account");
      authCodeDraft = "";
      copiedUrl = false;
      render();
    };
  }

  const authInput = document.getElementById("authCodeInput") as HTMLInputElement | null;
  if (authInput) {
    authInput.oninput = () => { authCodeDraft = authInput.value; };
  }

  const submitBtn = document.getElementById("submitAuthCodeBtn");
  if (submitBtn) {
    submitBtn.onclick = async () => {
      const code = authCodeDraft.trim();
      if (!code) {
        try {
          const clip = (await navigator.clipboard.readText()).trim();
          if (clip) authCodeDraft = clip;
        } catch { /* ignore */ }
      }
      try {
        addState = await invoke<AddAccountState>("submit_add_account_code", { code: authCodeDraft });
      } catch (err) {
        addState.error = String(err);
      }
      render();
    };
  }

  document.querySelectorAll<HTMLButtonElement>("[data-ag-refresh]").forEach((btn) => {
    btn.onclick = async () => {
      snapshot = await invoke<DashboardSnapshot>("refresh_single_account", { email: btn.dataset.agRefresh });
      render();
    };
  });

  document.querySelectorAll<HTMLButtonElement>("[data-ag-move]").forEach((btn) => {
    btn.onclick = async () => {
      snapshot = await invoke<DashboardSnapshot>("move_account", {
        email: btn.dataset.agMove,
        delta: Number(btn.dataset.delta),
      });
      render();
    };
  });

  document.querySelectorAll<HTMLButtonElement>("[data-ag-nick]").forEach((btn) => {
    btn.onclick = () => {
      editingNicknameEmail = (btn.dataset.agNick || "").toLowerCase();
      nicknameDraft = btn.dataset.cur || "";
      render();
    };
  });

  document.querySelectorAll<HTMLButtonElement>("[data-nick-save]").forEach((btn) => {
    btn.onclick = async () => {
      const input = document.getElementById("nicknameInput") as HTMLInputElement | null;
      snapshot = await invoke<DashboardSnapshot>("set_account_nickname", {
        email: btn.dataset.nickSave,
        nickname: input ? input.value : nicknameDraft,
      });
      editingNicknameEmail = null;
      render();
    };
  });

  document.querySelectorAll<HTMLButtonElement>("[data-ag-rm]").forEach((btn) => {
    btn.onclick = async () => {
      snapshot = await invoke<DashboardSnapshot>("remove_account", { email: btn.dataset.agRm });
      render();
    };
  });

  document.querySelectorAll<HTMLButtonElement>("[data-codex-del]").forEach((btn) => {
    btn.onclick = () => {
      pendingCodexDelete = btn.dataset.codexDel || null;
      render();
    };
  });
  document.querySelectorAll<HTMLButtonElement>("[data-codex-cancel]").forEach((btn) => {
    btn.onclick = () => {
      pendingCodexDelete = null;
      render();
    };
  });
  document.querySelectorAll<HTMLButtonElement>("[data-codex-confirm]").forEach((btn) => {
    btn.onclick = async () => {
      snapshot = await invoke<DashboardSnapshot>("delete_codex_history", { id: btn.dataset.codexConfirm });
      pendingCodexDelete = null;
      render();
    };
  });

  const langSel = document.getElementById("languageSelect") as HTMLSelectElement | null;
  if (langSel) {
    langSel.onchange = () => {
      void saveCurrentSettings({ language: langSel.value as AppSettings["language"] });
    };
  }

  const modeSel = document.getElementById("modeSelect") as HTMLSelectElement | null;
  if (modeSel) {
    modeSel.onchange = () => {
      settings.mode = modeSel.value as AppSettings["mode"];
      render();
    };
  }

  const saveBtn = document.getElementById("saveSettingsBtn");
  if (saveBtn) {
    saveBtn.onclick = () => {
      const patch: Partial<AppSettings> = {
        language: ((document.getElementById("languageSelect") as HTMLSelectElement | null)?.value as AppSettings["language"]) || settings.language,
        mode: ((document.getElementById("modeSelect") as HTMLSelectElement | null)?.value as AppSettings["mode"]) || settings.mode,
        autoStart: Boolean((document.getElementById("autoStartChk") as HTMLInputElement | null)?.checked),
      };
      const remoteInput = document.getElementById("remoteUrlInput") as HTMLInputElement | null;
      if (remoteInput) patch.remoteUrl = remoteInput.value.trim();
      const intervalInput = document.getElementById("intervalInput") as HTMLInputElement | null;
      if (intervalInput) patch.refreshIntervalMins = Math.max(0, Number(intervalInput.value) || 0);
      const agyInput = document.getElementById("agyPathInput") as HTMLInputElement | null;
      if (agyInput) patch.agyPath = agyInput.value.trim();
      const codexInput = document.getElementById("codexPathInput") as HTMLInputElement | null;
      if (codexInput) patch.codexPath = codexInput.value.trim();
      void saveCurrentSettings(patch);
    };
  }
}

async function bootstrap() {
  try {
    settings = await invoke<AppSettings>("get_settings");
    snapshot = await invoke<DashboardSnapshot>("get_snapshot");
  } catch (err) {
    console.error(err);
  }
  await listen<DashboardSnapshot>("snapshot-updated", (event) => {
    snapshot = event.payload;
    render();
  });
  await listen<AddAccountState>("add-account-state", (event) => {
    addState = event.payload;
    render();
  });
  scheduleAutoRefresh();
  render();
}

void bootstrap();
