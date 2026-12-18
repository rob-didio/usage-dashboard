"use strict";

function matchingWindow(provider, window, windows) {
  if (!!provider.remote !== provider.instanceId.startsWith("personal/") || !(window.usedPercent > 0)) return null;
  return windows.find(w => w.instance === provider.instanceId && w.id === window.id &&
    w.reset === window.resetsAt && w.checked === provider.usageLimits.checkedAt);
}

// Rank by the selected unit. If even one price is missing, use tokens for
// the whole window so the remainder still accounts for every known thread.
function breakdown(provider, window, windows, cost) {
  const record = matchingWindow(provider, window, windows);
  if (!record?.threads.length) return null;
  const priced = cost && record.threads.every(t => Number.isFinite(t.cost)) && record.threads.some(t => t.cost > 0);
  const ranked = record.threads.map(t => ({title:t.title, value:priced ? t.cost : t.tokens}))
    .filter(t => t.value > 0).sort((a,b) => b.value - a.value);
  if (!ranked.length) return null;
  const sum = list => list.reduce((s, t) => s + t.value, 0);
  const total = sum(ranked);
  const parts = ranked.slice(0,3);
  if (ranked.length > 3) parts.push({title:"Other", count:ranked.length - 3, value:sum(ranked.slice(3))});
  return {priced, total, parts:parts.map(t => ({...t, fraction:t.value / total}))};
}

function coverageLabel(c) {
  if (!c || !(c.counted + c.partial + c.unavailable + c.unfinished)) return "";
  return ["Cached turns", c.counted + " with totals", c.partial && c.partial + " partial",
    c.unavailable && c.unavailable + " unavailable", c.unfinished && c.unfinished + " unfinished"]
    .filter(Boolean).join(" · ");
}

function usageTrack(provider, w, q, pace) {
  const caption = q.percent + (settings.used ? " used" : " remaining");
  const fill = `<div class="fill" style="width:${q.value}%"></div>`;
  if (q.tone === "expired" || !(w.usedPercent > 0)) {
    return `<div class="track" role="img" aria-label="${escapeHTML(caption)}">${fill}${pace}</div>`;
  }
  const data = breakdown(provider, w, threadWindows, settings.threadCost);
  const used = settings.used ? q.value : 100 - q.value;
  // Antigravity reports only an account percentage. No exchange rate
  // converts cached API dollars or turn counts into points of plan quota.
  const unattributed = provider.driver === "antigravity" || !data;
  const coverage = coverageLabel(matchingWindow(provider, w, threadWindows)?.coverage);
  const basis = data?.priced ? "estimated API cost" : "tokens";
  const source = provider.remote ? "Linked environment" : "This Mac";
  const parts = data?.parts ?? [];
  const summary = parts.map(t => t.title + " " + (100*t.fraction).toFixed(1) + "%").join(", ");
  const segments = parts.map((t,i) =>
    `<span class="segment part${i}" style="width:${100*t.fraction}%"></span>`).join("");
  const entries = parts.map((t,i) => `
    <span class="shareEntry part${i}"><i></i>
      <span>${escapeHTML(t.title)}${t.count ? " ("+t.count+")" : ""}</span>
      <b>${data.priced ? money(t.value) : amount(t.value)}</b>
      <span>${t.fraction < .001 ? "&lt;0.1" : (100*t.fraction).toFixed(1)}%</span>
    </span>`).join("");
  const quotaNote = "Unattributed usage · No per-thread quota data";
  const empty = "No matching thread totals in this cache.";
  const scope = data ? `Share of cached ${basis}` : empty;
  const label = [caption, source, unattributed && quotaNote, scope, summary, coverage].filter(Boolean).join(". ");
  return `<div class="track attributed" role="img" tabindex="0" aria-label="${escapeHTML(label)}">
    ${settings.used ? "" : fill}
    <div class="segments${unattributed ? ' unattributed' : ''}" style="width:${used}%;${settings.used ? "left" : "right"}:0">${unattributed ? "" : segments}</div>
    ${pace}
    <div class="shareTip" aria-hidden="true">
      <div class="shareHeading">${source} · ${escapeHTML(windowLabel(w))} <span>${data ? (data.priced ? "Est. USD" : "Tokens") : ""}</span></div>
      ${unattributed ? `<div class="quotaNote"><i></i>${quotaNote}</div>` : ""}
      ${unattributed && data ? `<div class="cachedTotal">${scope}<b>${data.priced ? money(data.total) : amount(data.total)}</b></div>
        <div class="cachedSplit">${segments}</div>` : ""}
      ${entries}
      ${!data ? `<div class="shareNote">${empty}</div>` : ""}
      ${coverage ? `<div class="shareNote">${coverage}</div>` : ""}
      ${!unattributed ? `<div class="shareNote">Estimated split by ${basis} from cached threads.</div>` : ""}
      ${settings.threadCost && data && !data.priced ? '<div class="shareNote">Some prices unavailable.</div>' : ""}
    </div>
  </div>`;
}

if (typeof module !== "undefined") module.exports = { breakdown };

// Place long titles on whichever side of the track has more space.
if (typeof document !== "undefined") {
  const placeTip = event => {
    const track = event.target.closest(".attributed");
    if (!track) return;
    const rect = track.getBoundingClientRect();
    track.classList.toggle("below", rect.top < innerHeight - rect.bottom);
  };
  document.getElementById("board").addEventListener("pointerover", placeTip);
  document.getElementById("board").addEventListener("focusin", placeTip);
}
