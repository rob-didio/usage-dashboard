"use strict";
const slots = [
  { id: "work-claude", group: "Work", driver: "claudeAgent", name: "Claude" },
  { id: "work-openai", group: "Work", driver: "codex", name: "OpenAI" },
  { id: "work-google", group: "Work", driver: "antigravity", name: "Antigravity" },
  { id: "personal-google", group: "Personal", driver: "antigravity", name: "Antigravity" },
  { id: "personal-openai", group: "Personal", driver: "codex", name: "OpenAI" }
];

// Store one instance per slot. A different login in an existing instance
// needs to be explicitly confirmed before we attribute it to that group.
function binding(p) {
  return p && { instanceId: p.instanceId, identity: p.identity };
}

function accountKey(p) {
  return JSON.stringify([p.driver, p.identity || p.instanceId]);
}

function eligible(slot, provider, personalMac) {
  if (provider.driver !== slot.driver) return false;
  if (provider.remote) return !!personalMac && slot.group === "Personal";
  return !personalMac || slot.id !== "personal-openai";
}

function changeSource(settings, personalMac) {
  if ((settings.personalMac || "") === personalMac) return;
  settings.personalMac = personalMac;
  for (const slot of slots) {
    if (slot.group === "Personal") delete settings.assignments[slot.id];
  }
}

function assignDefaults(providers, assignments, personalMac = "") {
  for (const slot of slots) {
    if (Object.hasOwn(assignments, slot.id)) continue;
    if (personalMac && slot.group === "Personal") {
      // A plain ChatGPT connection may coexist with a new Codex CLI instance.
      // Only pin a personal source after it actually supplies usage windows.
      const candidates = providers.filter(p => p.remote && eligible(slot, p, personalMac) &&
        p.state === "ready" && p.usageLimits?.windows.length &&
        !/\bwork\b/i.test(p.displayName) && !/business|team|enterprise/i.test(p.plan) &&
        !Object.values(assignments).some(a => a?.identity && a.identity === p.identity));
      const named = candidates.filter(p => /\bpersonal\b/i.test(p.displayName));
      const choices = named.length ? named : candidates;
      if (choices.length === 1) assignments[slot.id] = binding(choices[0]);
      continue;
    }
    const match = providers.find(p => {
      if (p.state !== "ready" || !eligible(slot, p, personalMac)) return false;
      if (Object.values(assignments).some(a => a && (a.instanceId === p.instanceId ||
          (a.identity && a.identity === p.identity)))) return false;
      if (p.displayName.match(/\b(work|personal)\b/i)) {
        return new RegExp("\\b" + slot.group + "\\b", "i").test(p.displayName);
      }
      return (slot.id === "work-claude" && p.instanceId === "claudeAgent") ||
        (slot.id === "work-openai" && p.instanceId === "codex" && /business|team|enterprise/i.test(p.plan)) ||
        (slot.id === "personal-google" && p.instanceId === "antigravity");
    });
    if (match) assignments[slot.id] = binding(match);
  }
}

function resolve(slot, providers, assignments, personalMac = "", snapshot = true) {
  const ref = assignments[slot.id];
  if (personalMac && slot.group === "Personal" && (!ref || ref.instanceId.startsWith("personal/"))) {
    if (!snapshot) return { slot, issue: "Linked data missing", remote: true };
    const sources = providers.filter(p => p.remote && p.driver === slot.driver);
    if (!ref && slot.driver === "codex" && !sources.some(p => p.usageLimits?.windows.length) &&
        sources.some(p => p.usageLimits?.unavailable?.reason === "unsupported")) {
      return { slot, issue: "Codex CLI needed", remote: true };
    }
  }
  if (!ref) return { slot, issue: "Set up" };
  const provider = providers.find(p => eligible(slot, p, personalMac) && p.instanceId === ref.instanceId);
  if (!provider) return { slot, issue: "Source missing" };
  if (provider.state !== "ready") return { slot, issue: provider.state };
  if (ref.identity !== provider.identity) return { slot, issue: "Check login" };
  if (!provider.usageLimits?.windows.length) return { slot, remote: provider.remote,
    issue: provider.remote && provider.driver === "codex" && provider.usageLimits?.unavailable?.reason === "unsupported"
      ? "Codex CLI needed" : "No limits reported" };
  return { slot, provider };
}

const minute = 60000;
function countdown(ms) {
  const mins = Math.ceil(ms / minute);
  if (mins >= 1440) return Math.floor(mins / 1440) + "d " + Math.floor(mins % 1440 / 60) + "h";
  if (mins >= 60) return Math.floor(mins / 60) + "h " + (mins % 60) + "m";
  if (ms >= minute) return mins + "m";
  return Math.max(0, Math.ceil(ms / 1000)) + "s";
}

function readingAge(checkedAt, now) {
  const seconds = Math.floor((now - checkedAt) / 1000);
  if (!Number.isFinite(seconds) || seconds < -60) return "Time unknown";
  if (seconds < 5) return "Just now";
  if (seconds < 60) return seconds + "s ago";
  if (seconds < 3600) return Math.floor(seconds / 60) + "m ago";
  if (seconds < 86400) return Math.floor(seconds / 3600) + "h ago";
  return Math.floor(seconds / 86400) + "d ago";
}

function liveCountdown(ms) {
  const seconds = Math.max(0, Math.ceil(ms / 1000));
  const days = Math.floor(seconds / 86400);
  const clock = [Math.floor(seconds / 3600) % 24, Math.floor(seconds / 60) % 60, seconds % 60]
    .map(n => String(n).padStart(2, "0")).join(":");
  return (days ? days + "d " : "") + clock;
}

function quota(w, used, now) {
  const reset = Date.parse(w.resetsAt);
  const expired = reset <= now;
  const consumed = Math.min(100, Math.max(0, w.usedPercent));
  const value = used ? consumed : 100 - consumed;
  const text = value > 0 && value < 1 ? "<1" : value > 99 && value < 100 ? ">99" : Math.round(value);
  const fraction = (reset - now) / (w.windowDurationMins * minute);
  return {
    value: expired ? 0 : value,
    percent: expired ? "—" : text + "%",
    reset,
    time: expired ? "Awaiting update" : isFinite(reset) ? countdown(reset - now) : null,
    pace: fraction > 0 && fraction < 1 ? 100 * (used ? 1 - fraction : fraction) : null,
    tone: expired ? "expired" : consumed >= 100 ? "empty" : consumed >= 80 ? "low" : ""
  };
}

if (typeof module !== "undefined") module.exports = { slots, changeSource, eligible, binding, accountKey, assignDefaults, resolve, countdown, readingAge, liveCountdown, quota };
