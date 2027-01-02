import Foundation
import Quotas
import DataSources
import Providers
import Monitoring

/// THE ROUTES — the closed table between a request and a read, plus the MCP
/// tool list, which is this table read twice: one tool per route, each
/// answering the same payload its HTTP route answers. This is also the one
/// owner of the read-only law: no row here mutates anything.
///
/// Every answer encodes one read of the *All* page's `Overview` — the
/// router never refreshes, never decides, and never holds a number of its own.
struct LocalAPIRouter: Sendable {
    /// The Overview as it stands now — read on the main actor, where the
    /// Monitor's state lives. The app hands `{ Overview(monitor) }`; tests
    /// hand one built by hand.
    private let read: @MainActor @Sendable () -> Overview
    /// The clock the answers' `updatedAt` reads.
    private let now: @Sendable () -> Date
    /// The version `serverInfo` names — the app's own.
    private let version: String

    /// The n `/usage/days` and `usage_days` clamp to: a year of days is the
    /// most any surface asks the history for.
    static let usageDaysRange = 1...365

    /// Builds the router. `version` names what `serverInfo` and the index
    /// answer with — the app's short version when nil (tests name their own).
    init(read: @escaping @MainActor @Sendable () -> Overview, version: String? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.read = read
        self.now = now
        self.version = version ?? Self.bundleVersion
    }

    // MARK: - The four answers, each one read of the Overview

    /// `GET /status` — the one line: the ring All leads with, the overall status.
    func statusSummary() async -> StatusSummary { StatusSummary(await read(), at: now()) }

    /// `GET /providers` — every card's logins: quotas, status, best, inUse.
    func providersReport() async -> ProvidersReport { ProvidersReport(await read(), at: now()) }

    /// `GET /forecast` — every quota that has a forecast line.
    func forecastReport() async -> ForecastReport { ForecastReport(await read(), at: now()) }

    /// `GET /usage/days?n=` — per login, day by day, read on the ask.
    func usageDays(count: Int) async -> UsageDaysReport {
        await UsageDaysReport.read(await read(), count: count, endingOn: now())
    }

    /// `GET /ledger` — combined non-secret snapshot of live providers plus the
    /// persisted Antigravity multi-account ledger and Codex history snapshots.
    func ledgerResponse() async -> LocalAPIResponse {
        let currentStatus = await statusSummary()
        let currentProviders = await providersReport()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claudebar", isDirectory: true)
        let agLedgerObj = Self.readAntigravityLedgerJSON(at: home.appendingPathComponent("antigravity-ledger.json"))
        let codexHistoryArr = Self.readCodexHistoryJSON(at: home.appendingPathComponent("codex-history.json"))

        var payload: [String: Any] = [
            "updatedAt": ISO8601DateFormatter().string(from: now()),
            "antigravityLedger": agLedgerObj,
            "codexHistory": codexHistoryArr,
        ]
        if let statusData = try? encoder.encode(currentStatus),
           let statusObj = try? JSONSerialization.jsonObject(with: statusData) {
            payload["status"] = statusObj
        }
        if let providersData = try? encoder.encode(currentProviders),
           let providersObj = try? JSONSerialization.jsonObject(with: providersData) as? [String: Any],
           let list = providersObj["providers"] {
            payload["providers"] = list
        } else {
            payload["providers"] = []
        }

        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            return LocalAPIResponse.error(500, "could not encode ledger")
        }
        return LocalAPIResponse(status: 200, body: data)
    }

    /// Reads `~/.claudebar/antigravity-ledger.json` safely, stripping unexpected keys if any.
    static func readAntigravityLedgerJSON(at url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ["activeEmail": NSNull(), "entries": []]
        }
        var out: [String: Any] = [
            "activeEmail": (raw["activeEmail"] as? String) ?? NSNull(),
        ]
        let entries = (raw["entries"] as? [[String: Any]]) ?? []
        let allowedKeys = ["email", "nickname", "planBadge", "quotas", "capturedAt", "sourceLabel"]
        out["entries"] = entries.map { entry -> [String: Any] in
            var clean: [String: Any] = [:]
            for k in allowedKeys {
                if let v = entry[k] { clean[k] = v }
            }
            return clean
        }
        return out
    }

    /// Reads `~/.claudebar/codex-history.json` safely and normalizes Apple epoch timestamps to ISO 8601.
    static func readCodexHistoryJSON(at url: URL) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        let iso = ISO8601DateFormatter()
        func toISO(_ value: Any?) -> Any {
            if let s = value as? String { return s }
            if let n = value as? NSNumber {
                return iso.string(from: Date(timeIntervalSinceReferenceDate: n.doubleValue))
            }
            return NSNull()
        }
        return raw.map { item in
            let windows = ((item["windows"] as? [[String: Any]]) ?? []).map { w -> [String: Any] in
                [
                    "label": (w["label"] as? String) ?? "",
                    "remaining": (w["remaining"] as? NSNumber) ?? 0,
                    "reset": toISO(w["reset"]),
                ]
            }
            var clean: [String: Any] = [
                "id": (item["id"] as? String) ?? "",
                "login": (item["login"] as? String) ?? "",
                "email": (item["email"] as? String) ?? "",
                "date": toISO(item["date"]),
                "windows": windows,
            ]
            if let plan = item["plan"] as? String { clean["plan"] = plan }
            return clean
        }
    }

    /// `GET /dashboard` — self-contained dark glass web dashboard reading `/ledger`.
    static func dashboardResponse(version: String) -> LocalAPIResponse {
        let html = Self.dashboardHTML.replacingOccurrences(of: "{{VERSION}}", with: version)
        return LocalAPIResponse(
            status: 200,
            headers: ["Content-Type": "text/html; charset=utf-8"],
            body: Data(html.utf8)
        )
    }

    /// The app's short version, as the Settings window shows it.
    static var bundleVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    /// Answers one request — a whole one, or the reason the parser refused
    /// it. Errors are JSON, so a launcher always gets something to read.
    func answer(_ result: LocalAPIRequestResult) async -> LocalAPIResponse {
        switch result {
        case let .request(request): await answer(request)
        case let .failed(error): Self.response(for: error)
        }
    }

    /// Answers one parsed request from the closed route table.
    func answer(_ request: LocalAPIRequest) async -> LocalAPIResponse {
        guard Self.isLocalOrigin(request) else {
            return LocalAPIResponse.error(403, "forbidden")
        }
        switch (request.method, request.path) {
        case ("GET", "/"):
            return Self.index(version: version)
        case ("GET", "/status"):
            return .json(await statusSummary())
        case ("GET", "/providers"):
            return .json(await providersReport())
        case ("GET", "/forecast"):
            return .json(await forecastReport())
        case ("GET", "/usage/days"):
            return .json(await usageDays(count: Self.clampedDays(from: request.query["n"])))
        case ("GET", "/ledger"):
            return await ledgerResponse()
        case ("GET", "/dashboard"):
            return Self.dashboardResponse(version: version)
        case ("POST", "/mcp"):
            return await answerMCP(request)
        case (_, "/"), (_, "/status"), (_, "/providers"), (_, "/forecast"), (_, "/usage/days"), (_, "/ledger"), (_, "/dashboard"):
            return Self.methodNotAllowed(allowed: "GET")
        case (_, "/mcp"):
            return Self.methodNotAllowed(allowed: "POST")
        default:
            return LocalAPIResponse.error(404, "not found")
        }
    }

    // MARK: - MCP

    /// POST /mcp — one JSON-RPC message in, one JSON answer out. A
    /// notification is answered with 202 and silence; a body that is not one
    /// message is a JSON-RPC error at 400.
    func answerMCP(_ request: LocalAPIRequest) async -> LocalAPIResponse {
        let inbound = MCPKernel.decode(request.body)
        switch inbound {
        case let .malformed(code, message):
            return .jsonValue(Self.envelope(id: .null, reply: .error(code: code, message: message)), status: 400)
        case .notification:
            return .accepted
        case let .request(id, method, params):
            let reply = await MCPKernel.handle(
                id: id, method: method, params: params,
                serverInfo: MCPServerInfo(name: "claudebar", version: version),
                tools: tools
            )
            return .jsonValue(Self.envelope(id: id, reply: reply))
        }
    }

    /// The tool table — the route list read twice. Each tool runs the same
    /// read its route runs and answers the same JSON, as text content.
    var tools: [MCPTool] {
        [
            MCPTool(name: "quota_status", description: "One line: the quota that runs out first across your AI coding products, each read by its login with the most room, and the overall status. Ask this before starting a big task.") { [self] _ in
                Self.text(await statusSummary())
            },
            MCPTool(name: "providers", description: "Every watched login with its quotas and status, which login has the most left (best), and which one new terminal sessions start with (inUse).") { [self] _ in
                Self.text(await providersReport())
            },
            MCPTool(name: "forecast", description: "Every quota that has a forecast: whether it lasts until it resets at the pace it has been spent, or runs out first, and when.") { [self] _ in
                Self.text(await forecastReport())
            },
            MCPTool(name: "usage_days", description: "Daily usage per login — cost, tokens, cache, working time — for the last n days.", inputSchema: .object([
                "type": .string("object"),
                "properties": .object(["n": .object([
                    "type": .string("integer"),
                    "description": .string("How many days back, 1 to 365. Default 30."),
                ])]),
            ])) { [self] arguments in
                Self.text(await usageDays(count: Self.clampedDays(from: arguments?["n"]?.intValue)))
            },
        ]
    }

    /// The JSON-RPC 2.0 envelope: the id back, and a result or an error.
    static func envelope(id: MCPValue, reply: MCPReply) -> MCPValue {
        var pairs: [String: MCPValue] = ["jsonrpc": .string("2.0"), "id": id]
        switch reply {
        case let .result(value): pairs["result"] = value
        case let .error(code, message):
            pairs["error"] = .object(["code": .number(Double(code)), "message": .string(message)])
        case .none: break
        }
        return .object(pairs)
    }

    // MARK: - Values in, answers out

    /// `n` clamped to the days a history answers: a default of 30, at most a
    /// year, never below one. The query's word, read as a number or not at all.
    static func clampedDays(from raw: String?) -> Int {
        guard let raw, let asked = Int(raw) else { return 30 }
        return clampedDays(from: asked)
    }

    /// `n` clamped to the days a history answers: a default of 30, at most a
    /// year, never below one.
    static func clampedDays(from raw: Int?) -> Int {
        guard let raw else { return 30 }
        return min(max(raw, usageDaysRange.lowerBound), usageDaysRange.upperBound)
    }

    /// A payload as the text content a tool call returns.
    static func text<T: Encodable>(_ payload: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// GET / — what this service is and what it answers, for a person who
    /// just pointed curl at it.
    static func index(version: String) -> LocalAPIResponse {
        .jsonValue(.object([
            "name": .string("claudebar"),
            "version": .string(version),
            "description": .string("Read-only AI coding quota data for this Mac."),
            "endpoints": .array(["/status", "/providers", "/forecast", "/usage/days?n=30", "/ledger", "/dashboard"].map { .string($0) }),
            "mcp": .string("/mcp"),
        ]))
    }

    /// Whether the request names this Mac: a `Host` or `Origin` that is
    /// present must be loopback. The peer check stops other machines, not a
    /// browser — a web page can rebind a hostname it owns to `127.0.0.1` and
    /// read the answers same-origin. A header left out is curl's way of
    /// asking; only a named foreign host is turned away.
    static func isLocalOrigin(_ request: LocalAPIRequest) -> Bool {
        func loopback(_ host: String) -> Bool {
            switch host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) {
            case "127.0.0.1", "localhost", "::1": return true
            default: return false
            }
        }
        // `Host` is an authority (host[:port]); `Origin` is a whole URL.
        if let host = request.header("host"),
           !loopback(URL(string: "http://\(host)")?.host ?? host) { return false }
        if let origin = request.header("origin"),
           !loopback(URL(string: origin)?.host ?? origin) { return false }
        return true
    }


    private static let dashboardHTML = """
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>AI Usage · AI用量</title>
<style>
  :root {
    --bg: #0c121e;
    --card: rgba(20, 29, 46, 0.82);
    --card-border: rgba(148, 163, 184, 0.16);
    --text: #f1f5f9;
    --muted: #94a3b8;
    --accent: #38bdf8;
    --ok: #34d399;
    --warn: #fbbf24;
    --crit: #f87171;
    --pill: rgba(148, 163, 184, 0.14);
  }
  * { box-sizing: border-box; }
  body {
    margin: 0; padding: 20px; min-height: 100vh;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", sans-serif;
    background: radial-gradient(circle at top left, #16243d, var(--bg) 58%);
    color: var(--text);
  }
  .wrap { max-width: 760px; margin: 0 auto; }
  header { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-bottom: 16px; }
  .brand h1 { margin: 0; font-size: 20px; letter-spacing: 0.2px; }
  .brand p { margin: 2px 0 0; font-size: 12px; color: var(--muted); }
  .header-actions { display: flex; gap: 8px; align-items: center; }
  .btn {
    border: 1px solid var(--card-border); background: var(--pill); color: var(--text);
    border-radius: 999px; padding: 6px 12px; font-size: 12px; cursor: pointer;
  }
  .btn:hover { background: rgba(56, 189, 248, 0.2); border-color: rgba(56, 189, 248, 0.45); }
  .tabs { display: flex; gap: 8px; margin-bottom: 14px; flex-wrap: wrap; }
  .tab {
    border: 1px solid var(--card-border); background: var(--pill); color: var(--muted);
    border-radius: 999px; padding: 6px 14px; font-size: 13px; font-weight: 600; cursor: pointer;
  }
  .tab.active { background: var(--accent); color: #081220; border-color: transparent; }
  .card {
    background: var(--card); border: 1px solid var(--card-border);
    border-radius: 14px; padding: 14px; margin-bottom: 12px; backdrop-filter: blur(16px);
  }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
  .email { font-weight: 700; font-size: 14px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .badge {
    font-size: 10px; font-weight: 700; padding: 2px 8px; border-radius: 999px;
    background: rgba(56, 189, 248, 0.18); color: #7dd3fc; white-space: nowrap;
  }
  .badge.active { background: rgba(52, 211, 153, 0.2); color: var(--ok); }
  .badge.warn { background: rgba(251, 191, 36, 0.2); color: var(--warn); }
  .badge.crit { background: rgba(248, 113, 113, 0.2); color: var(--crit); }
  .grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px; margin-top: 10px; }
  @media (max-width: 520px) { .grid { grid-template-columns: 1fr; } }
  .metric { background: rgba(15, 23, 42, 0.55); border-radius: 10px; padding: 8px 10px; }
  .metric-top { display: flex; justify-content: space-between; font-size: 12px; font-weight: 600; }
  .metric-sub { font-size: 11px; color: var(--muted); margin-top: 2px; }
  .bar { height: 5px; border-radius: 999px; background: rgba(148, 163, 184, 0.2); margin-top: 6px; overflow: hidden; }
  .bar > i { display: block; height: 100%; border-radius: 999px; }
  .toolbar { display: flex; justify-content: space-between; align-items: center; gap: 8px; margin-bottom: 10px; flex-wrap: wrap; }
  .chips { display: flex; gap: 6px; }
  .chip {
    border: none; background: var(--pill); color: var(--muted);
    border-radius: 999px; padding: 4px 10px; font-size: 12px; cursor: pointer;
  }
  .chip.active { background: rgba(56, 189, 248, 0.24); color: var(--text); font-weight: 600; }
  select {
    background: rgba(15, 23, 42, 0.8); color: var(--text);
    border: 1px solid var(--card-border); border-radius: 8px; padding: 4px 8px; font-size: 12px;
  }
  .meta { font-size: 11px; color: var(--muted); margin-top: 8px; }
  .err { color: var(--crit); font-size: 13px; }
  .empty { color: var(--muted); font-size: 13px; text-align: center; padding: 20px; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div class="brand">
      <h1 id="title">AI用量 看板</h1>
      <p id="subtitle">Read-only LocalAPI · v{{VERSION}}</p>
    </div>
    <div class="header-actions">
      <button class="btn" id="langBtn">EN</button>
      <button class="btn" id="refreshBtn">Refresh</button>
    </div>
  </header>
  <nav class="tabs">
    <button class="tab active" data-tab="overview" id="tabOverview">总览</button>
    <button class="tab" data-tab="codex">Codex</button>
    <button class="tab" data-tab="antigravity">Antigravity</button>
  </nav>
  <main id="content"><div class="card empty">Loading /ledger …</div></main>
</div>
<script>
(() => {
  const MIN_USABLE = 3.0;
  const savedLang = localStorage.getItem('ai-usage-lang');
  let isEn = savedLang ? savedLang === 'en' : !(navigator.language || 'zh').toLowerCase().startsWith('zh');
  const t = (zh, en) => isEn ? en : zh;
  let state = { data: null, tab: 'overview', filter: 'all', sort: 'weekly' };
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const color = p => p < 15 ? '#f87171' : (p < 40 ? '#fbbf24' : '#34d399');
  function fmtCountdown(iso) {
    if (!iso) return '';
    const diff = Date.parse(iso) - Date.now();
    if (!Number.isFinite(diff)) return '';
    if (diff <= 0) return t('已重置', 'Reset');
    const m = Math.floor(diff / 60000), h = Math.floor(m / 60), d = Math.floor(h / 24);
    if (d > 0) return isEn ? `Resets in ${d}d ${h % 24}h` : `距重置 ${d} 天 ${h % 24} 小时`;
    if (h > 0) return isEn ? `Resets in ${h}h ${m % 60}m` : `距重置 ${h} 小时 ${m % 60} 分`;
    return isEn ? `Resets in ${Math.max(1, m)}m` : `距重置 ${Math.max(1, m)} 分`;
  }
  function fmtAgo(iso) {
    if (!iso) return '';
    const diff = Math.max(0, Date.now() - Date.parse(iso));
    if (!Number.isFinite(diff)) return '';
    const m = Math.floor(diff / 60000), h = Math.floor(m / 60), d = Math.floor(h / 24);
    if (d > 0) return isEn ? `${d}d ago` : `${d} 天前`;
    if (h > 0) return isEn ? `${h}h ago` : `${h} 小时前`;
    if (m > 0) return isEn ? `${m}m ago` : `${m} 分钟前`;
    return t('刚刚', 'Just now');
  }
  function effPct(q) {
    if (q.resetsAt && Date.parse(q.resetsAt) <= Date.now()) return 100;
    return Number(q.percentRemaining ?? q.percentLeft ?? q.remaining ?? 0);
  }
  function isAvailable(entry) {
    const qs = entry.quotas || [];
    const w = qs.find(q => q.id === 'weekly');
    const s = qs.find(q => q.id === 'session');
    if (w || s) {
      return (w ? effPct(w) : 100) >= MIN_USABLE && (s ? effPct(s) : 100) >= MIN_USABLE;
    }
    return qs.some(q => effPct(q) >= MIN_USABLE);
  }
  function sortVal(entry, id) {
    const q = (entry.quotas || []).find(x => x.id === id);
    return q ? effPct(q) : -1;
  }
  function quotaTitle(q) {
    const id = q.id || q.key || '';
    if (id === 'session') return t('会话', 'Session');
    if (id === 'weekly') return t('每周', 'Weekly');
    return q.title || q.name || q.label || id;
  }
  function metricBox(title, pct, sub) {
    const p = Math.max(0, Math.min(100, Math.round(pct * 10) / 10));
    const c = color(p);
    return `<div class="metric">
      <div class="metric-top"><span>${esc(title)}</span><span style="color:${c}">${Math.round(p)}%</span></div>
      <div class="bar"><i style="width:${p}%;background:${c}"></i></div>
      ${sub ? `<div class="metric-sub">${esc(sub)}</div>` : ''}
    </div>`;
  }
  function renderChrome() {
    document.getElementById('title').textContent = t('AI用量 看板', 'AI Usage Dashboard');
    document.getElementById('langBtn').textContent = isEn ? '中' : 'EN';
    document.getElementById('refreshBtn').textContent = t('立即刷新', 'Refresh');
    document.getElementById('tabOverview').textContent = t('总览', 'Overview');
    const sub = document.getElementById('subtitle');
    if (state.data) {
      sub.textContent = isEn
        ? `Read-only LocalAPI · v{{VERSION}} · Updated ${fmtAgo(state.data.updatedAt)} · Auto 60s`
        : `只读 LocalAPI · v{{VERSION}} · 更新于 ${fmtAgo(state.data.updatedAt)} · 每 60s 自动刷新`;
    } else {
      sub.textContent = isEn ? 'Read-only LocalAPI · v{{VERSION}} · Syncing…' : '只读 LocalAPI · v{{VERSION}} · 正在同步…';
    }
  }
  function renderOverview(d) {
    const providers = d.providers || [];
    if (!providers.length) return `<div class="card empty">${t('暂无在线 Provider 数据', 'No active providers')}</div>`;
    return providers.map(p => {
      const login = (p.logins || [])[0];
      if (!login) return '';
      const qs = (login.quotas || []).slice(0, 4);
      const st = login.status || 'healthy';
      const cls = st === 'depleted' || st === 'critical' ? 'crit' : (st === 'warning' ? 'warn' : 'active');
      return `<section class="card">
        <div class="row">
          <strong>${esc(p.name)}</strong>
          <span class="badge ${cls}">${esc(st.toUpperCase())}</span>
        </div>
        <div class="grid">${qs.map(q => metricBox(quotaTitle(q), q.percentLeft ?? 0, fmtCountdown(q.resetsAt))).join('')}</div>
        ${login.email ? `<div class="meta">${esc(login.email)}</div>` : ''}
      </section>`;
    }).join('');
  }
  function renderCodex(d) {
    const prov = (d.providers || []).find(p => p.id === 'codex');
    const hist = d.codexHistory || [];
    let html = '';
    if (prov && (prov.logins || []).length) {
      html += prov.logins.map(l => `<section class="card">
        <div class="row"><span class="email">${esc(l.email || l.name)}</span><span class="badge active">${t('实时', 'LIVE')}</span></div>
        <div class="grid">${(l.quotas || []).map(q => metricBox(quotaTitle(q), q.percentLeft ?? 0, fmtCountdown(q.resetsAt))).join('')}</div>
      </section>`).join('');
    }
    if (hist.length) {
      html += `<div class="meta" style="margin:8px 4px">${t(`历史快照（非实时 · ${hist.length}）`, `History Snapshots (Not Live · ${hist.length})`)}</div>`;
      html += hist.map(h => `<section class="card">
        <div class="row">
          <span class="email">${esc(h.email)}</span>
          ${h.plan ? `<span class="badge">${esc(h.plan)}</span>` : ''}
        </div>
        <div class="grid">${(h.windows || []).map(w => metricBox(w.label, w.remaining, fmtCountdown(w.reset))).join('')}</div>
        <div class="meta">${t('更新于 ', 'Updated ')}${esc(fmtAgo(h.date))}</div>
      </section>`).join('');
    }
    return html || `<div class="card empty">${t('暂无 Codex 数据', 'No Codex data')}</div>`;
  }
  function renderAntigravity(d) {
    const ledger = d.antigravityLedger || { entries: [] };
    const active = (ledger.activeEmail || '').toLowerCase();
    const all = ledger.entries || [];
    const availCount = all.filter(isAvailable).length;
    const unavailCount = all.length - availCount;
    let list = all.filter(e => state.filter === 'all' ? true : (state.filter === 'avail' ? isAvailable(e) : !isAvailable(e)));
    if (state.sort === 'weekly' || state.sort === 'session') {
      const pKey = state.sort === 'weekly' ? 'weekly' : 'session';
      const sKey = state.sort === 'weekly' ? 'session' : 'weekly';
      list = [...list].sort((a, b) => {
        const av = isAvailable(a) ? 0 : 1, bv = isAvailable(b) ? 0 : 1;
        if (av !== bv) return av - bv;
        const dp = sortVal(b, pKey) - sortVal(a, pKey);
        if (dp !== 0) return dp;
        return sortVal(b, sKey) - sortVal(a, sKey);
      });
    }
    let html = `<div class="toolbar">
      <div class="chips">
        <button class="chip ${state.filter==='all'?'active':''}" data-filter="all">${t('全部', 'All')} ${all.length}</button>
        <button class="chip ${state.filter==='avail'?'active':''}" data-filter="avail">${t('可用', 'Ready')} ${availCount}</button>
        <button class="chip ${state.filter==='unavail'?'active':''}" data-filter="unavail">${t('不可用', 'Unavailable')} ${unavailCount}</button>
      </div>
      <select id="sortSelect">
        <option value="weekly" ${state.sort==='weekly'?'selected':''}>${t('每周优先', 'Weekly first')}</option>
        <option value="session" ${state.sort==='session'?'selected':''}>${t('会话优先', 'Session first')}</option>
        <option value="manual" ${state.sort==='manual'?'selected':''}>${t('手动顺序', 'Manual')}</option>
      </select>
    </div>`;
    if (!list.length) return html + `<div class="card empty">${t('当前筛选下无账号', 'No accounts match filter')}</div>`;
    html += list.map(e => {
      const isCur = e.email && e.email.toLowerCase() === active;
      const avail = isAvailable(e);
      const qs = (e.quotas || []).slice().sort((a,b) => ['session','weekly','model:Claude 5h','model:Claude 7d'].indexOf(a.id) - ['session','weekly','model:Claude 5h','model:Claude 7d'].indexOf(b.id));
      return `<section class="card" style="opacity:${avail?1:0.7}">
        <div class="row">
          <div style="display:flex;align-items:center;gap:6px;min-width:0">
            <span class="email">${esc(e.nickname || e.email)}</span>
            ${e.planBadge ? `<span class="badge">${esc(e.planBadge)}</span>` : ''}
            ${isCur ? `<span class="badge active">${t('当前', 'ACTIVE')}</span>` : ''}
            ${!avail ? `<span class="badge crit">${t('不可用', 'LOW')}</span>` : ''}
          </div>
          <span class="meta" style="margin:0">${esc(fmtAgo(e.capturedAt))}</span>
        </div>
        <div class="grid">${qs.map(q => metricBox(quotaTitle(q), effPct(q), fmtCountdown(q.resetsAt))).join('')}</div>
      </section>`;
    }).join('');
    return html;
  }
  function render() {
    renderChrome();
    const el = document.getElementById('content');
    if (!state.data) return;
    if (state.tab === 'overview') el.innerHTML = renderOverview(state.data);
    else if (state.tab === 'codex') el.innerHTML = renderCodex(state.data);
    else el.innerHTML = renderAntigravity(state.data);
    el.querySelectorAll('[data-filter]').forEach(btn => btn.onclick = () => { state.filter = btn.dataset.filter; render(); });
    const sel = document.getElementById('sortSelect');
    if (sel) sel.onchange = () => { state.sort = sel.value; render(); };
  }
  async function load() {
    try {
      const res = await fetch('/ledger', { cache: 'no-store' });
      if (!res.ok) throw new Error('HTTP ' + res.status);
      state.data = await res.json();
      render();
    } catch (err) {
      document.getElementById('subtitle').textContent = t('读取失败', 'Fetch failed');
      document.getElementById('content').innerHTML = `<div class="card err">${t('无法读取 /ledger：', 'Failed to load /ledger: ')}${esc(err.message)}</div>`;
    }
  }
  document.querySelectorAll('.tab').forEach(btn => btn.onclick = () => {
    document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
    btn.classList.add('active');
    state.tab = btn.dataset.tab;
    render();
  });
  document.getElementById('langBtn').onclick = () => {
    isEn = !isEn;
    localStorage.setItem('ai-usage-lang', isEn ? 'en' : 'zh');
    render();
  };
  document.getElementById('refreshBtn').onclick = load;
  renderChrome();
  load();
  setInterval(load, 60000);
})();
</script>
</body>
</html>
"""

    static func methodNotAllowed(allowed: String) -> LocalAPIResponse {
        LocalAPIResponse.error(405, "method not allowed", headers: ["Allow": allowed])
    }

    /// The refusal each parse error earns.
    static func response(for error: LocalAPIParseError) -> LocalAPIResponse {
        switch error {
        case .malformed: LocalAPIResponse.error(400, "malformed request")
        case .oversized: LocalAPIResponse.error(413, "request too large")
        case .chunkedUnsupported: LocalAPIResponse.error(400, "chunked bodies are not supported; send Content-Length")
        case .unsupportedProtocol: LocalAPIResponse.error(505, "only HTTP/1.x is supported")
        }
    }
}
