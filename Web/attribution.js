"use strict";

// Rank by the selected unit. If even one price is missing, use tokens for
// the whole window so the remainder still accounts for every known thread.
function breakdown(provider, window, windows, cost) {
  if (!!provider.remote !== provider.instanceId.startsWith("personal/") || !(window.usedPercent > 0)) return null;
  const record = windows.find(w => w.instance === provider.instanceId && w.id === window.id &&
    w.reset === window.resetsAt && w.checked === provider.usageLimits.checkedAt);
  if (!record?.threads.length) return null;
  const priced = cost && record.threads.every(t => Number.isFinite(t.cost)) && record.threads.some(t => t.cost > 0);
  const ranked = record.threads.map(t => ({title:t.title, value:priced ? t.cost : t.tokens}))
    .filter(t => t.value > 0).sort((a,b) => b.value - a.value);
  if (!ranked.length) return null;
  const sum = list => list.reduce((s, t) => s + t.value, 0);
  const total = sum(ranked);
  const parts = ranked.slice(0,3);
  if (ranked.length > 3) parts.push({title:"Other", count:ranked.length - 3, value:sum(ranked.slice(3))});
  return {priced, parts:parts.map(t => ({...t, fraction:t.value / total}))};
}

function usageTrack(provider, w, q, pace) {
  const caption = q.percent + (settings.used ? " used" : " remaining");
  const fill = `<div class="fill" style="width:${q.value}%"></div>`;
  const data = q.tone === "expired" ? null : breakdown(provider, w, threadWindows, settings.threadCost);
  if (!data) {
    const note = provider.remote && w.usedPercent > 0 && q.tone !== "expired"
      ? ' title="No matching thread usage in the linked environment cache."' : "";
    return `<div class="track" role="img" aria-label="${escapeHTML(caption)}"${note}>${fill}${pace}</div>`;
  }
  const used = settings.used ? q.value : 100 - q.value;
  const basis = data.priced ? "estimated API cost" : "tokens";
  const source = provider.remote ? "Linked environment" : "This Mac";
  const summary = data.parts.map(t => t.title + " " + (100*t.fraction).toFixed(1) + "%").join(", ");
  const segments = data.parts.map((t,i) =>
    `<span class="segment part${i}" style="width:${100*t.fraction}%"></span>`).join("");
  const entries = data.parts.map((t,i) => `
    <span class="shareEntry part${i}"><i></i>
      <span>${escapeHTML(t.title)}${t.count ? " ("+t.count+")" : ""}</span>
      <b>${data.priced ? money(t.value) : amount(t.value)}</b>
      <span>${t.fraction < .001 ? "&lt;0.1" : (100*t.fraction).toFixed(1)}%</span>
    </span>`).join("");
  return `<div class="track attributed" role="img" tabindex="0"
      aria-label="${escapeHTML(caption + '. ' + source + ' · Share of cached ' + basis + '. ' + summary)}">
    ${settings.used ? "" : fill}
    <div class="segments" style="width:${used}%;${settings.used ? "left" : "right"}:0">${segments}</div>
    ${pace}
    <div class="shareTip" aria-hidden="true">
      <div class="shareHeading">${source} · ${escapeHTML(windowLabel(w))} <span>${data.priced ? "Est. USD" : "Tokens"}</span></div>
      ${entries}
      <div class="shareNote">Estimated split by ${basis} from cached threads.${settings.threadCost && !data.priced ? " Some prices unavailable." : ""}</div>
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
