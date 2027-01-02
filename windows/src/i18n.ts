import type { AppSettings } from "./types";

export function isEnglish(mode: AppSettings["language"]): boolean {
  if (mode === "en") return true;
  if (mode === "zh") return false;
  return !(navigator.language || "zh").toLowerCase().startsWith("zh");
}

export function t(mode: AppSettings["language"], zh: string, en: string): string {
  return isEnglish(mode) ? en : zh;
}

export function quotaLabel(mode: AppSettings["language"], id: string, fallback: string): string {
  if (id === "session") return t(mode, "会话", "Session");
  if (id === "weekly") return t(mode, "每周", "Weekly");
  return fallback || id;
}

export function formatCountdownLocalized(iso: string | null | undefined, en: boolean, nowMs: number = Date.now()): string {
  if (!iso) return "";
  const ts = Date.parse(iso);
  if (!Number.isFinite(ts)) return "";
  const diff = ts - nowMs;
  if (diff <= 0) return en ? "Reset" : "已重置";
  const mins = Math.floor(diff / 60000);
  const hrs = Math.floor(mins / 60);
  const days = Math.floor(hrs / 24);
  if (days > 0) return en ? `Resets in ${days}d ${hrs % 24}h` : `距重置 ${days} 天 ${hrs % 24} 小时`;
  if (hrs > 0) return en ? `Resets in ${hrs}h ${mins % 60}m` : `距重置 ${hrs} 小时 ${mins % 60} 分`;
  return en ? `Resets in ${Math.max(1, mins)}m` : `距重置 ${Math.max(1, mins)} 分`;
}

export function formatAgoLocalized(iso: string | null | undefined, en: boolean, nowMs: number = Date.now()): string {
  if (!iso) return "";
  const ts = Date.parse(iso);
  if (!Number.isFinite(ts)) return "";
  const diff = Math.max(0, nowMs - ts);
  const mins = Math.floor(diff / 60000);
  const hrs = Math.floor(mins / 60);
  const days = Math.floor(hrs / 24);
  if (days > 0) return en ? `${days}d ago` : `${days} 天前`;
  if (hrs > 0) return en ? `${hrs}h ago` : `${hrs} 小时前`;
  if (mins > 0) return en ? `${mins}m ago` : `${mins} 分钟前`;
  return en ? "Just now" : "刚刚";
}
