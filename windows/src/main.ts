import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import "./styles.css";
import {
  avatarColor,
  effectivePercent,
  esc,
  filterAndSortEntries,
  formatAgo,
  formatCountdown,
  isEntryAvailable,
  orderedQuotas,
  statusColor,
} from "./logic";
import type {
  AddAccountState,
  AppSettings,
  DashboardSnapshot,
} from "./types";

type TabKey = "overview" | "codex" | "antigravity" | "settings";

let tab: TabKey = "overview";
let snapshot: DashboardSnapshot | null = null;
let settings: AppSettings = {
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
let authCodeDraft = "";
let copiedUrl = false;
let isRefreshing = false;
let pendingCodexDelete: string | null = null;
let editingNicknameEmail: string | null = null;
let nicknameDraft = "";
let refreshTimer: number | null = null;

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
  if (!snapshot) return `<div class="card empty">正在加载…</div>`;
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
            ${(login.quotas || []).slice(0, 4).map((q) => metricHtml(q.name || q.key || "", q.percentLeft ?? 0, formatCountdown(q.resetsAt))).join("")}
          </div>
          ${login.email ? `<div class="meta">${esc(login.email)}</div>` : ""}
        </div>
      `);
    }
    return parts.join("") || `<div class="card empty">远端暂无数据</div>`;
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
          ${codex.windows.map((w) => metricHtml(w.label, w.remaining, formatCountdown(w.reset))).join("")}
        </div>
        <div class="meta">更新于 ${esc(formatAgo(codex.date))}</div>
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
          <span class="badge ${avail ? "ok" : "crit"}">${avail ? "可用" : "不可用"}</span>
        </div>
        <div class="grid">
          ${orderedQuotas(activeEntry.quotas).map((q) => metricHtml(q.title || q.id, effectivePercent(q), formatCountdown(q.resetsAt))).join("")}
        </div>
        <div class="meta">更新于 ${esc(formatAgo(activeEntry.capturedAt))} · 共 ${ag.entries.length} 个台账账号</div>
      </div>
    `);
  }

  if (parts.length === 0) {
    return `
      <div class="card empty">
        暂无配额数据。<br/>
        本机模式请确认已安装 <code>agy</code> / <code>codex</code>，或前往「设置」切换远程看板模式。
      </div>
    `;
  }
  return parts.join("");
}

function renderCodex(): string {
  if (!snapshot) return "";
  const hist = snapshot.codexHistory;
  if (hist.length === 0) {
    return `<div class="card empty">暂无 Codex 数据或历史快照。</div>`;
  }
  return hist.map((entry, idx) => `
    <div class="card">
      <div class="card-head">
        <div class="card-left">
          <span class="email">${esc(entry.email)}</span>
          ${entry.plan ? `<span class="badge">${esc(entry.plan)}</span>` : ""}
          ${idx === 0 && snapshot?.activeCodex ? `<span class="badge ok">当前</span>` : ""}
        </div>
        <div class="row-actions">
          ${snapshot?.mode === "local" ? (
            pendingCodexDelete === entry.id
              ? `<button class="link-btn muted" data-codex-cancel="1">取消</button>
                 <button class="pill-btn danger" data-codex-confirm="${esc(entry.id)}">确认删除</button>`
              : `<button class="link-btn danger" data-codex-del="${esc(entry.id)}">删除</button>`
          ) : ""}
        </div>
      </div>
      <div class="grid">
        ${entry.windows.map((w) => metricHtml(w.label, w.remaining, formatCountdown(w.reset))).join("")}
      </div>
      <div class="meta">更新于 ${esc(formatAgo(entry.date))}</div>
    </div>
  `).join("");
}

function renderAddAccountCard(): string {
  if (!addState.isAdding) return "";
  return `
    <div class="card inline-add">
      <div class="card-head">
        <span class="email">添加 Antigravity 新账号（已隔离）</span>
        <div class="row-actions">
          ${addState.pendingAuthUrl ? `
            <button class="link-btn ${copiedUrl ? "ok" : ""}" id="copyAuthUrlBtn">${copiedUrl ? "已复制" : "复制链接"}</button>
            <button class="link-btn" id="openAuthUrlBtn">打开网页</button>
          ` : ""}
          <button class="link-btn muted" id="cancelAddBtn">取消</button>
        </div>
      </div>
      <div class="inline-add-row">
        <input type="text" id="authCodeInput" placeholder="粘贴网页复制的授权码…" value="${esc(authCodeDraft)}" />
        <button class="pill-btn primary" id="submitAuthCodeBtn" ${addState.isSubmittingCode ? "disabled" : ""}>
          ${addState.isSubmittingCode ? "验证中…" : "粘贴并提交"}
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
        <button class="chip ${settings.ledgerFilter === "all" ? "active" : ""}" data-filter="all">全部 ${all.length}</button>
        <button class="chip ${settings.ledgerFilter === "available" ? "active" : ""}" data-filter="available">可用 ${availCount}</button>
        <button class="chip ${settings.ledgerFilter === "depleted" ? "active" : ""}" data-filter="depleted">不可用 ${unavailCount}</button>
      </div>
      <select id="sortSelect">
        <option value="weeklyFirst" ${settings.ledgerSort === "weeklyFirst" ? "selected" : ""}>每周优先</option>
        <option value="sessionFirst" ${settings.ledgerSort === "sessionFirst" ? "selected" : ""}>会话优先</option>
        <option value="manual" ${settings.ledgerSort === "manual" ? "selected" : ""}>手动顺序</option>
      </select>
    </div>
  `;

  if (isLocal) {
    html += `
      <div class="toolbar" style="margin-top:-2px">
        <span class="meta" style="margin:0">多账号台账（${all.length}）</span>
        <div class="row-actions">
          <button class="link-btn" id="refreshAllVaultBtn">全部刷新</button>
          <button class="link-btn ok" id="startAddBtn">+ 添加账号</button>
        </div>
      </div>
    `;
  }

  if (displayed.length === 0) {
    return html + `<div class="card empty">当前筛选下无账号</div>`;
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
                 <button class="link-btn ok" data-nick-save="${esc(e.email)}">保存</button>`
              : `<span class="email" title="${esc(e.email)}">${esc(e.nickname || e.email)}</span>`}
            ${e.planBadge ? `<span class="badge">${esc(e.planBadge)}</span>` : ""}
            ${isCur ? `<span class="badge ok">当前</span>` : ""}
            ${!avail ? `<span class="badge crit">不可用</span>` : ""}
          </div>
          <div class="row-actions">
            ${isLocal && hasVault ? `<button class="link-btn" data-ag-refresh="${esc(e.email)}">刷新</button>` : ""}
            ${isLocal && settings.ledgerSort === "manual" ? `
              <button class="link-btn muted" data-ag-move="${esc(e.email)}" data-delta="-1">↑</button>
              <button class="link-btn muted" data-ag-move="${esc(e.email)}" data-delta="1">↓</button>
            ` : ""}
            ${isLocal ? `
              <button class="link-btn muted" data-ag-nick="${esc(e.email)}" data-cur="${esc(e.nickname)}">备注</button>
              <button class="link-btn danger" data-ag-rm="${esc(e.email)}">移除</button>
            ` : ""}
          </div>
        </div>
        <div class="grid">
          ${orderedQuotas(e.quotas).map((q) => metricHtml(q.title || q.id, effectivePercent(q), formatCountdown(q.resetsAt))).join("")}
        </div>
        <div class="meta">${esc(formatAgo(e.capturedAt))} · ${esc(e.sourceLabel || "官方 CLI")}</div>
      </div>
    `;
  }).join("");

  return html;
}

function renderSettings(): string {
  return `
    <div class="card">
      <div class="setting-row">
        <label>运行模式</label>
        <select id="modeSelect">
          <option value="local" ${settings.mode === "local" ? "selected" : ""}>本机完整模式（调用本机 agy / codex，DPAPI 加密）</option>
          <option value="remote" ${settings.mode === "remote" ? "selected" : ""}>远程看板模式（只读连 Mac / 主机 LocalAPI，零凭据）</option>
        </select>
      </div>
      ${settings.mode === "remote" ? `
        <div class="setting-row">
          <label>远端 LocalAPI 地址（配合 SSH 转发 / Tailscale Serve）</label>
          <input type="text" id="remoteUrlInput" value="${esc(settings.remoteUrl)}" placeholder="http://127.0.0.1:19848" />
        </div>
        <div class="setting-row">
          <label>自动刷新间隔（分钟，0 为手动）</label>
          <input type="number" id="intervalInput" min="0" max="60" value="${settings.refreshIntervalMins}" />
        </div>
      ` : `
        <div class="setting-row">
          <label>agy CLI 路径（留空自动探测 · 当前${snapshot?.agyAvailable ? "已找到" : "未找到"}）</label>
          <input type="text" id="agyPathInput" value="${esc(settings.agyPath)}" placeholder="自动探测 PATH / ~/.local/bin/agy.exe" />
        </div>
        <div class="setting-row">
          <label>codex CLI 路径（留空自动探测 · 当前${snapshot?.codexAvailable ? "已找到" : "未找到"}）</label>
          <input type="text" id="codexPathInput" value="${esc(settings.codexPath)}" placeholder="自动探测 PATH" />
        </div>
      `}
      <div class="setting-row" style="flex-direction:row;align-items:center;gap:8px">
        <input type="checkbox" id="autoStartChk" ${settings.autoStart ? "checked" : ""} />
        <label for="autoStartChk" style="margin:0">随 Windows 登录自动启动</label>
      </div>
      <div style="display:flex;justify-content:flex-end;gap:6px;margin-top:8px">
        <button class="pill-btn primary" id="saveSettingsBtn">保存设置</button>
      </div>
    </div>
    <div class="card">
      <div class="meta" style="margin:0;line-height:1.5">
        <strong>安全说明</strong><br/>
        • 本机模式全程只调用官方 <code>agy usage --json</code> 与 <code>codex app-server</code>，零私有接口、零后台扫号。<br/>
        • 多账号凭据使用 Windows DPAPI 加密，仅当前 Windows 用户可解。<br/>
        • 远程看板模式不存储任何凭据，通过 LocalAPI <code>/ledger</code> 只读展示。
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
          <h1>AI用量</h1>
          <span>AI 配额与用量监控 · Windows</span>
        </div>
      </div>
      <span class="mode-pill ${isRemote ? "remote" : ""}">${isRemote ? "远程只读" : "本机 CLI"}</span>
    </div>
    <div class="tabs">
      <button class="tab ${tab === "overview" ? "active" : ""}" data-tab="overview">总览</button>
      <button class="tab ${tab === "codex" ? "active" : ""}" data-tab="codex">Codex</button>
      <button class="tab ${tab === "antigravity" ? "active" : ""}" data-tab="antigravity">Antigravity</button>
      <button class="tab ${tab === "settings" ? "active" : ""}" data-tab="settings">设置</button>
    </div>
    <div class="body">${bodyHtml}</div>
    ${snapshot?.statusMessage ? `<div class="status-line" title="${esc(snapshot.statusMessage)}">${esc(snapshot.statusMessage)}</div>` : ""}
    <div class="footer">
      <div class="footer-left">
        <button class="pill-btn primary" id="refreshBtn" ${isRefreshing ? "disabled" : ""}>${isRefreshing ? "同步中…" : "刷新"}</button>
        ${isRemote ? `<button class="pill-btn" id="openDashboardBtn">网页看板</button>` : ""}
      </div>
      <button class="pill-btn" id="hideBtn">隐藏</button>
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
        mode: (document.getElementById("modeSelect") as HTMLSelectElement | null)?.value as AppSettings["mode"] || settings.mode,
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
