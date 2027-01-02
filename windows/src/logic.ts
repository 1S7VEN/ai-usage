import type { AntigravityLedgerEntry, AntigravityLedgerQuota } from "./types";

export const MINIMUM_USABLE_PERCENT = 3.0;

export function esc(value: unknown): string {
  return String(value ?? "").replace(/[&<>"']/g, (ch) => {
    switch (ch) {
      case "&": return "&amp;";
      case "<": return "&lt;";
      case ">": return "&gt;";
      case '"': return "&quot;";
      case "'": return "&#39;";
      default: return ch;
    }
  });
}

export function effectivePercent(q: AntigravityLedgerQuota, nowMs: number = Date.now()): number {
  if (q.resetsAt) {
    const t = Date.parse(q.resetsAt);
    if (Number.isFinite(t) && t <= nowMs) return 100;
  }
  return Math.max(0, Math.min(100, q.percentRemaining ?? 0));
}

export function quotaById(entry: AntigravityLedgerEntry, id: string): AntigravityLedgerQuota | undefined {
  return entry.quotas.find((q) => q.id === id);
}

export function isEntryAvailable(entry: AntigravityLedgerEntry, nowMs: number = Date.now()): boolean {
  const weekly = quotaById(entry, "weekly");
  const session = quotaById(entry, "session");
  if (weekly || session) {
    const wVal = weekly ? effectivePercent(weekly, nowMs) : 100;
    const sVal = session ? effectivePercent(session, nowMs) : 100;
    return wVal >= MINIMUM_USABLE_PERCENT && sVal >= MINIMUM_USABLE_PERCENT;
  }
  return entry.quotas.some((q) => effectivePercent(q, nowMs) >= MINIMUM_USABLE_PERCENT);
}

export function filterAndSortEntries(
  entries: AntigravityLedgerEntry[],
  filter: "all" | "available" | "depleted",
  sort: "weeklyFirst" | "sessionFirst" | "manual",
  nowMs: number = Date.now(),
): AntigravityLedgerEntry[] {
  const filtered = entries.filter((e) => {
    const avail = isEntryAvailable(e, nowMs);
    if (filter === "available") return avail;
    if (filter === "depleted") return !avail;
    return true;
  });
  if (sort === "manual") return filtered;

  const primary = sort === "weeklyFirst" ? "weekly" : "session";
  const secondary = sort === "weeklyFirst" ? "session" : "weekly";

  return [...filtered].sort((a, b) => {
    const av = isEntryAvailable(a, nowMs) ? 0 : 1;
    const bv = isEntryAvailable(b, nowMs) ? 0 : 1;
    if (av !== bv) return av - bv;

    const ap = quotaById(a, primary);
    const bp = quotaById(b, primary);
    const apv = ap ? effectivePercent(ap, nowMs) : -1;
    const bpv = bp ? effectivePercent(bp, nowMs) : -1;
    if (bpv !== apv) return bpv - apv;

    const as = quotaById(a, secondary);
    const bs = quotaById(b, secondary);
    const asv = as ? effectivePercent(as, nowMs) : -1;
    const bsv = bs ? effectivePercent(bs, nowMs) : -1;
    return bsv - asv;
  });
}

export function formatCountdown(iso?: string | null, nowMs: number = Date.now()): string {
  if (!iso) return "";
  const t = Date.parse(iso);
  if (!Number.isFinite(t)) return "";
  const diff = t - nowMs;
  if (diff <= 0) return "已重置";
  const mins = Math.floor(diff / 60000);
  const hrs = Math.floor(mins / 60);
  const days = Math.floor(hrs / 24);
  if (days > 0) return `距重置 ${days} 天 ${hrs % 24} 小时`;
  if (hrs > 0) return `距重置 ${hrs} 小时 ${mins % 60} 分`;
  return `距重置 ${Math.max(1, mins)} 分`;
}

export function formatAgo(iso?: string | null, nowMs: number = Date.now()): string {
  if (!iso) return "";
  const t = Date.parse(iso);
  if (!Number.isFinite(t)) return "";
  const diff = Math.max(0, nowMs - t);
  const mins = Math.floor(diff / 60000);
  const hrs = Math.floor(mins / 60);
  const days = Math.floor(hrs / 24);
  if (days > 0) return `${days} 天前`;
  if (hrs > 0) return `${hrs} 小时前`;
  if (mins > 0) return `${mins} 分钟前`;
  return "刚刚";
}

export function statusColor(percent: number): string {
  if (percent < 3) return "#f87171";
  if (percent < 15) return "#f87171";
  if (percent < 40) return "#fbbf24";
  return "#34d399";
}

export function orderedQuotas(quotas: AntigravityLedgerQuota[]): AntigravityLedgerQuota[] {
  const rank = ["session", "weekly", "model:Claude 5h", "model:Claude 7d"];
  return [...quotas].sort((a, b) => {
    const ai = rank.indexOf(a.id);
    const bi = rank.indexOf(b.id);
    return (ai === -1 ? 99 : ai) - (bi === -1 ? 99 : bi);
  });
}

export function avatarColor(email: string): string {
  const palette = ["#ec4899", "#f59e0b", "#14b8a6", "#3b82f6", "#a855f7", "#ef4444", "#22c55e"];
  let hash = 0;
  for (let i = 0; i < email.length; i++) {
    hash = (hash * 31 + email.charCodeAt(i)) | 0;
  }
  return palette[Math.abs(hash) % palette.length];
}
