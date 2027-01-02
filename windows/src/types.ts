export interface AntigravityLedgerQuota {
  id: string;
  title: string;
  percentRemaining: number;
  resetsAt?: string | null;
  resetText?: string | null;
  windowDuration?: number | null;
}

export interface AntigravityLedgerEntry {
  email: string;
  nickname: string;
  planBadge?: string | null;
  quotas: AntigravityLedgerQuota[];
  capturedAt: string;
  sourceLabel?: string | null;
}

export interface AntigravityLedger {
  activeEmail?: string | null;
  entries: AntigravityLedgerEntry[];
}

export interface CodexWindowView {
  label: string;
  remaining: number;
  reset?: string | null;
}

export interface CodexHistoryView {
  id: string;
  login: string;
  email: string;
  plan?: string | null;
  date: string;
  windows: CodexWindowView[];
}

export interface RemoteQuota {
  key?: string;
  name?: string;
  percentLeft?: number | null;
  resetsAt?: string | null;
}

export interface RemoteLogin {
  id?: string;
  name?: string;
  email?: string | null;
  status?: string;
  quotas?: RemoteQuota[];
}

export interface RemoteProvider {
  id: string;
  name: string;
  logins: RemoteLogin[];
}

export interface DashboardSnapshot {
  mode: "local" | "remote" | string;
  updatedAt: string;
  antigravityLedger: AntigravityLedger;
  vaultedEmails: string[];
  activeCodex?: CodexHistoryView | null;
  codexHistory: CodexHistoryView[];
  remoteProviders: RemoteProvider[];
  statusMessage?: string | null;
  agyAvailable: boolean;
  codexAvailable: boolean;
}

export interface AppSettings {
  language: "system" | "zh" | "en";
  mode: "local" | "remote";
  remoteUrl: string;
  agyPath: string;
  codexPath: string;
  refreshIntervalMins: number;
  autoStart: boolean;
  ledgerSort: "weeklyFirst" | "sessionFirst" | "manual";
  ledgerFilter: "all" | "available" | "depleted";
}

export interface AddAccountState {
  isAdding: boolean;
  pendingAuthUrl?: string | null;
  isSubmittingCode: boolean;
  error?: string | null;
  statusMessage?: string | null;
}

export interface ReleaseCheckResult {
  currentVersion: string;
  latestVersion?: string | null;
  hasUpdate: boolean;
  title?: string | null;
  notes?: string | null;
  htmlUrl: string;
  error?: string | null;
}
