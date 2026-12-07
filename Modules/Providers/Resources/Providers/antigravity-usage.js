// Antigravity's quota, from the running app, Google with its login, or `agy usage --json`.
// The quota summary states the shared pools by bucket; the older per-model
// answers state one quota per model. A 5-hour bucket is 5 hours, a weekly one
// a week; a model's quota is the 5-hour window. By 2026-10-31 Google's summary
// states the Claude and GPT pool alone for some accounts, with the Gemini pool
// left to the model list: the summary is read first, then the model list fills
// in the pools it left out.
function read(response, context) {
    const object = x => x && typeof x === 'object' && !Array.isArray(x);
    const date = v => {
        if (typeof v !== 'string' || !v) return null;
        const parsed = Date.parse(v);
        if (Number.isFinite(parsed)) return parsed > 0 ? parsed / 1000 : null;
        const num = Number(v);
        return Number.isFinite(num) && num > 0 ? num : null;
    };
    const normalizeEmail = v => {
        if (typeof v !== 'string') return null;
        const trimmed = v.trim();
        return trimmed.includes('@') ? trimmed : null;
    };
    const extractGroups = obj => {
        if (!object(obj)) return null;
        if (object(obj.response) && Array.isArray(obj.response.groups)) return obj.response.groups;
        if (object(obj.summary) && Array.isArray(obj.summary.groups)) return obj.summary.groups;
        if (object(obj.command) && object(obj.command.data) && Array.isArray(obj.command.data.groups)) return obj.command.data.groups;
        return Array.isArray(obj.groups) ? obj.groups : null;
    };
    const bucketRemaining = b => {
        if (!object(b)) return null;
        const direct = typeof b.remainingFraction === 'number' ? b.remainingFraction :
                       typeof b.remaining_fraction === 'number' ? b.remaining_fraction : null;
        if (direct != null && Number.isFinite(direct)) return direct;
        if (object(b.remaining)) {
            const nested = typeof b.remaining.remainingFraction === 'number' ? b.remaining.remainingFraction :
                           typeof b.remaining.remaining_fraction === 'number' ? b.remaining.remaining_fraction :
                           (b.remaining.case === 'remainingFraction' && typeof b.remaining.value === 'number' ? b.remaining.value : null);
            if (nested != null && Number.isFinite(nested)) return nested;
        }
        const pct = typeof b.remainingPercent === 'number' ? b.remainingPercent :
                    typeof b.remaining_percent === 'number' ? b.remaining_percent : null;
        if (pct != null && Number.isFinite(pct)) return pct / 100;
        // Proto3 omits 0.0 float fields while still sending a valid future/non-epoch-zero resetTime.
        if (b.disabled !== true && date(b.resetTime || b.reset_time) != null) return 0;
        return null;
    };
    const bucketCadence = (b, id) => {
        const rawValues = [];
        if (typeof b.window === 'string' && b.window.trim()) rawValues.push(b.window);
        if (id) rawValues.push(id);
        if (typeof b.displayName === 'string' && b.displayName.trim()) rawValues.push(b.displayName);
        if (typeof b.name === 'string' && b.name.trim()) rawValues.push(b.name);
        const sessionRe = /(?:^|[-_\s])(5h|5-hours?|five[-_\s]hours?|session|300m|18000s)(?:$|[-_\s])/;
        const weeklyRe = /(?:^|[-_\s])(weekly|1-week|week|7d|7-days?)(?:$|[-_\s])/;
        for (const raw of rawValues) {
            let norm = String(raw).trim().toLowerCase().replace(/_/g, '-');
            if (!norm) continue;
            if (norm.endsWith(' limit')) norm = norm.slice(0, -' limit'.length).trim();
            if (sessionRe.test(norm)) return 'session';
            if (weeklyRe.test(norm)) return 'weekly';
        }
        return null;
    };

    const resolveCloudPlan = p => {
        if (!object(p)) return null;
        if (object(p.paidTier)) {
            if (typeof p.paidTier.name === 'string' && p.paidTier.name.trim()) return p.paidTier.name.trim();
            if (typeof p.paidTier.id === 'string' && p.paidTier.id.trim()) return 'PAID';
        }
        if (object(p.planInfo) && typeof p.planInfo.planType === 'string' && p.planInfo.planType.trim()) {
            return p.planInfo.planType.trim();
        }
        if (object(p.currentTier)) {
            if (typeof p.currentTier.name === 'string' && p.currentTier.name.trim()) return p.currentTier.name.trim();
            if (typeof p.currentTier.id === 'string' && p.currentTier.id.trim()) {
                const tid = p.currentTier.id.trim();
                if (tid === 'standard-tier') return 'PAID';
                if (tid === 'free-tier') return 'FREE';
                if (tid === 'legacy-tier') return 'LEGACY';
                return tid;
            }
        }
        return null;
    };

    const isClientRejected = p => {
        if (!object(p)) return false;
        const hasProject = typeof p.cloudaicompanionProject === 'string' && p.cloudaicompanionProject.trim();
        if (hasProject || object(p.currentTier) || object(p.paidTier)) return false;
        const ineligible = Array.isArray(p.ineligibleTiers) ? p.ineligibleTiers : [];
        return ineligible.some(t => object(t) && t.reasonCode === 'GOOGLE_TOS_NOT_SUPPORTED_BY_CLIENT');
    };
    // One model's quota: the 5-hour window the model list states.
    const model = (label, info) => {
        if (!object(info)) return null;
        const q = {type: 'model', name: label, percentRemaining: (typeof info.remainingFraction === 'number' ? info.remainingFraction : 0) * 100, windowSeconds: 18000};
        const reset = date(info.resetTime); if (reset != null) q.resetsAt = reset;
        return q;
    };
    // Among matching non-internal models, choose the one with the lowest remainingFraction (sorted key breaks ties).
    const modelQuota = (models, pattern, label, excludePattern) => {
        let bestInfo = null;
        let bestRemaining = Infinity;
        for (const key of Object.keys(models).sort()) {
            const m = models[key];
            if (!object(m) || m.isInternal === true || !object(m.quotaInfo)) continue;
            const name = typeof m.displayName === 'string' ? m.displayName : key;
            if (excludePattern && (excludePattern.test(key) || excludePattern.test(name))) continue;
            if (!pattern.test(key) && !pattern.test(name)) continue;
            const remaining = m.quotaInfo.remainingFraction;
            if (typeof remaining !== 'number' || !Number.isFinite(remaining)) continue;
            if (bestInfo === null || remaining < bestRemaining) {
                bestInfo = m.quotaInfo;
                bestRemaining = remaining;
            }
        }
        return bestInfo ? model(label, bestInfo) : null;
    };
    let data = response.json;
    if (!object(data) && typeof response.text === 'string') {
        // Pipe command merges stdout and stderr; recover the JSON envelope line if extra lines were printed.
        const lines = response.text.split(/\r?\n/).map(l => l.trim()).filter(Boolean);
        for (let i = lines.length - 1; i >= 0; i--) {
            if (!lines[i].startsWith('{')) continue;
            try {
                const parsed = JSON.parse(lines[i]);
                if (object(parsed)) { data = parsed; break; }
            } catch (_) {}
        }
    }
    if (!object(data)) return {error: {parseFailed: 'Invalid JSON: Antigravity answered no object'}};

    if (typeof data.status === 'string' && data.status.toUpperCase() === 'ERROR') {
        const message = typeof data.error === 'string' && data.error.trim()
            ? data.error.trim()
            : (typeof data.response === 'string' && data.response.trim() ? data.response.trim() : 'Antigravity CLI failed');
        if (/not signed in|sign in|unauthenticated|authentication|login|expired/i.test(message)) {
            return {error: 'authenticationRequired'};
        }
        return {error: {executionFailed: message}};
    }

    const cred = object(context) && object(context.credential) ? context.credential : {};
    let plan = null;
    let email = normalizeEmail(cred.email) || normalizeEmail(cred.jwtEmail) || normalizeEmail(cred.topJwtEmail) || normalizeEmail(cred.userEmail);
    let models = null;

    let quotaData = null;
    let clientRejected = false;
    const summarySources = [];

    // From Google: every step's answer by name. The summary is the pools; the
    // model list is the per-model quotas, and the second states what the first
    // leaves out.
    const cloud = ['summaryDaily', 'summary', 'modelsDaily', 'models', 'planDaily', 'plan', 'quota', 'userinfo'].some(k => k in data);
    if (cloud) {
        for (const p of [data.plan, data.planDaily]) {
            if (!plan && object(p)) plan = resolveCloudPlan(p);
        }
        clientRejected = !plan && [data.plan, data.planDaily].some(isClientRejected);
        if (!email && object(data.userinfo)) {
            email = normalizeEmail(data.userinfo.email);
        }
        models = [data.models, data.modelsDaily].find(m => object(m) && object(m.models))
            || [data.models, data.modelsDaily].find(object)
            || null;
        if (object(data.quota) && Array.isArray(data.quota.buckets)) {
            quotaData = data.quota.buckets;
        }
        for (const s of [data.summaryDaily, data.summary]) {
            if (Array.isArray(extractGroups(s))) summarySources.push(s);
        }
        data = summarySources[0] || [data.summaryDaily, data.summary].find(object) || {};
    } else if (Array.isArray(extractGroups(data))) {
        summarySources.push(data);
    }

    const quotas = [];
    const stated = {};
    // The quota summary: { "groups": [{ "buckets": [...] }] }, maybe inside "response", "summary", or "command.data".
    if (summarySources.length > 0) {
        const byId = {};
        let fallbackArgon = null;
        const considerBucket = (key, b) => {
            if (!key || !object(b)) return;
            const newRem = bucketRemaining(b);
            if (newRem == null) return;
            if (!(key in byId)) {
                byId[key] = b;
                return;
            }
            const existing = byId[key];
            const oldRem = bucketRemaining(existing);
            const oldReset = date(existing.resetTime || existing.reset_time);
            const newReset = date(b.resetTime || b.reset_time);
            if (newRem < oldRem || (newRem === oldRem && oldReset == null && newReset != null)) {
                byId[key] = b;
            }
        };
        const aliasEntries = [];
        for (const src of summarySources) {
            for (const g of (extractGroups(src) || [])) {
                const groupName = object(g) && typeof g.displayName === 'string' ? g.displayName
                    : (object(g) && typeof g.name === 'string' ? g.name : '');
                const groupLower = groupName.toLowerCase();
                for (const b of (object(g) && Array.isArray(g.buckets) ? g.buckets : [])) {
                    if (!object(b) || b.disabled === true || bucketRemaining(b) == null) continue;
                    const id = typeof b.bucketId === 'string' ? b.bucketId : typeof b.id === 'string' ? b.id : null;
                    if (id) considerBucket(id, b);
                    const idLower = (id || '').toLowerCase();
                    if (idLower.includes('image')) continue;
                    aliasEntries.push({b, id, idLower, groupLower});
                }
            }
        }
        for (const entry of aliasEntries) {
            const {b, id, idLower, groupLower} = entry;
            if (idLower.includes('argon') || groupLower.includes('argon')) {
                if (!fallbackArgon) {
                    fallbackArgon = b;
                } else {
                    const oldRem = bucketRemaining(fallbackArgon);
                    const newRem = bucketRemaining(b);
                    const oldReset = date(fallbackArgon.resetTime || fallbackArgon.reset_time);
                    const newReset = date(b.resetTime || b.reset_time);
                    if (newRem < oldRem || (newRem === oldRem && oldReset == null && newReset != null)) {
                        fallbackArgon = b;
                    }
                }
                continue;
            }
            const cadence = bucketCadence(b, id || '');
            if (idLower.includes('3p') || groupLower.includes('claude') || groupLower.includes('gpt')) {
                if (cadence === 'session') considerBucket('3p-5h', b);
                else if (cadence === 'weekly') considerBucket('3p-weekly', b);
            } else if (idLower.includes('gemini') || (groupLower.includes('gemini') && !/\d/.test(groupLower))) {
                if (cadence === 'session') considerBucket('gemini-5h', b);
                else if (cadence === 'weekly') considerBucket('gemini-weekly', b);
            }
        }
        if (fallbackArgon) considerBucket('gemini-argon-wtu-weekly', fallbackArgon);
        const specs = [['gemini-5h', {type: 'session', windowSeconds: 18000}], ['gemini-weekly', {type: 'weekly', windowSeconds: 604800}],
                       ['3p-5h', {type: 'model', name: 'Claude 5h', windowSeconds: 18000}], ['3p-weekly', {type: 'model', name: 'Claude 7d', windowSeconds: 604800}],
                       ['gemini-argon-wtu-weekly', {type: 'model', name: 'Argon Weekly', windowSeconds: 604800}]];
        for (const [id, fields] of specs) {
            const b = byId[id];
            if (!b) continue;
            const remaining = bucketRemaining(b);
            if (remaining == null) continue;
            const q = Object.assign({percentRemaining: remaining * 100}, fields);
            const reset = date(b.resetTime || b.reset_time); if (reset != null) q.resetsAt = reset;
            quotas.push(q);
            stated[id] = true;
        }
    }
    // Gemini's pool, when the summary didn't state it: check retrieveUserQuota and models list.
    let geminiFromQuota = null;
    if (Array.isArray(quotaData)) {
        let bestQuota = null;
        let bestRem = Infinity;
        for (const b of quotaData) {
            if (!object(b) || typeof b.modelId !== 'string') continue;
            if (!/gemini/i.test(b.modelId) || /argon|image/i.test(b.modelId)) continue;
            const resetRaw = b.resetTime || b.reset_time;
            const hasReset = date(resetRaw) != null;
            const rem = typeof b.remainingFraction === 'number' && Number.isFinite(b.remainingFraction)
                ? b.remainingFraction
                : (hasReset ? 0 : null);
            if (rem == null) continue;
            if (bestQuota === null || rem < bestRem || (rem === bestRem && date(bestQuota.resetTime) == null && hasReset)) {
                bestRem = rem;
                bestQuota = { remainingFraction: rem, resetTime: resetRaw };
            }
        }
        if (bestQuota) geminiFromQuota = model('Gemini 5h', bestQuota);
    }
    const geminiFromModels = object(models) && object(models.models)
        ? modelQuota(models.models, /gemini/i, 'Gemini 5h', /argon|image/i)
        : null;
    if (!stated['gemini-5h']) {
        let picked = geminiFromQuota || geminiFromModels;
        if (geminiFromQuota && geminiFromModels) {
            picked = (geminiFromQuota.percentRemaining < geminiFromModels.percentRemaining ||
                (geminiFromQuota.percentRemaining === geminiFromModels.percentRemaining && geminiFromQuota.resetsAt != null && geminiFromModels.resetsAt == null))
                ? geminiFromQuota : geminiFromModels;
        }
        if (picked) quotas.push(picked);
    }
    if (object(models) && object(models.models)) {
        const argon = modelQuota(models.models, /argon/i, 'Argon 5h');
        if (argon) quotas.push(argon);
    }
    if (quotas.length) {
        const hasMeasuredQuota = quotas.some(q => q.percentRemaining < 99.9 || q.resetsAt != null);
        if (clientRejected && !hasMeasuredQuota) {
            return {error: {executionFailed: '当前读取的是 VS Code 凭据（被 Google 拒绝云端配额：GOOGLE_TOS_NOT_SUPPORTED_BY_CLIENT，仅返回占位 100%）。请在终端运行 ~/.local/bin/agy 登录后刷新，或在设置中切到 CLI 数据源。'}};
        }
        const result = {quotas};
        if (plan) result.plan = plan.toUpperCase();
        if (email) result.account = {email};
        return result;
    }

    // The per-model answers: the running app's user status or model configs, or Google's models.
    const status = object(data.userStatus) ? data.userStatus : null;
    const configs = status && object(status.cascadeModelConfigData) ? status.cascadeModelConfigData.clientModelConfigs : data.clientModelConfigs;
    if (Array.isArray(configs)) {
        for (const c of configs) if (object(c)) { const q = model(c.label, c.quotaInfo); if (q && c.label) quotas.push(q); }
        if (status) {
            email = normalizeEmail(status.email) || email;
            const name = object(status.planStatus) && object(status.planStatus.planInfo) ? status.planStatus.planInfo.planName : null;
            if (name) plan = name;
        }
    } else if (object(data.models)) {
        for (const key of Object.keys(data.models).sort()) {
            const m = data.models[key];
            if (!object(m) || m.isInternal === true) continue;
            const label = [m.displayName, m.label, key].map(v => typeof v === 'string' ? v.trim() : '').find(v => v) || key;
            const q = model(label, m.quotaInfo); if (q) quotas.push(q);
        }
    }
    if (!quotas.length) return {error: {parseFailed: 'No valid model quotas found'}};
    const result = {quotas};
    if (plan) result.plan = plan.toUpperCase();
    if (email) result.account = {email};
    return result;
}
