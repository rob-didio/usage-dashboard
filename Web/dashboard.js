"use strict";

const $ = id => document.getElementById(id);
const send = (action, value = "") => window.webkit.messageHandlers.dashboard.postMessage({ action, value });
const escapeHTML = text => String(text).replaceAll("&", "&amp;").replaceAll("<", "&lt;")
  .replaceAll(">", "&gt;").replaceAll('"', "&quot;");
const paths = {
  Work: "M4 7h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V9q0-2 2-2ZM8 7V5q0-2 2-2h4q2 0 2 2v2M2 12q10 5 20 0M12 13v3",
  Personal: "M16 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0ZM4 21v-1a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v1Z",
  refresh: "M20 11a8 8 0 0 0-14-5L3 9m0-5v5h5M4 13a8 8 0 0 0 14 5l3-3m0 5v-5h-5",
  settings: "M3 7h4m4 0h10M3 17h10m4 0h4M11 7a2 2 0 1 1-4 0 2 2 0 1 1 4 0ZM17 17a2 2 0 1 1-4 0 2 2 0 1 1 4 0Z",
  monitor: "M4 4h16q2 0 2 2v10q0 2-2 2H4q-2 0-2-2V6q0-2 2-2ZM12 18v3m-4 0h8M9 10l3 3 3-3",
  expand: "M3 9V4h5m8 0h5v5m0 6v5h-5M8 20H3v-5",
  shrink: "M8 4v5H3m18 0h-5V4M3 15h5v5m8 0v-5h5",
  close: "M6 6l12 12M6 18 18 6",
  clock: "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0ZM12 6v6l4 2",
  next: "M3 10a9 9 0 1 1 2 8M3 4v6h6M12 7v5l4 2",
  plus: "M5 12h14M12 5v14"
};
const icon = name => `<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`;
function logo(slot) {
  const id = slot.id;
  const marks = {
    claudeAgent: Array.from({length: 14}, (_, i) =>
      `<path fill="#ec916e" transform="rotate(${i * 360 / 14} 12 12)" d="M10.3 12 11 ${i%3 ? 0.5 : 1.5}l1.9-.3 .7 12Z"/>`).join(""),
    antigravity: `<defs><linearGradient id="g-${id}" x1="0" y1="0.5" x2="1" y2="0.5"><stop stop-color="#96db91"/><stop offset=".25" stop-color="#6bbaff"/><stop offset=".5" stop-color="#8e94ff"/><stop offset=".72" stop-color="#f1869c"/><stop offset="1" stop-color="#ffd48b"/></linearGradient></defs>
      <path d="M1.5 18C7 18 6.4 5.1 12 5.1S17 18 22.5 18" stroke="url(#g-${id})" stroke-linecap="round" stroke-width="3.1" fill="none"/>`,
    codex: Array.from({length:6}, (_,i) =>
      `<path transform="rotate(${60*i} 12 12)" d="M8.6 13.96V6.93l4.55-2.63a5.6 5.6 0 0 1 7.65 7.65" fill="none" stroke="currentColor" stroke-linejoin="round" stroke-width="1.65"/>`).join("")
  };
  return `<svg class="logo" aria-hidden="true" viewBox="0 0 24 24">${marks[slot.driver]}</svg>`;
}

let providers = [], settings, screens = [], currentScreen, failed, snapshot;
const save = () => send("save", JSON.stringify(settings));
const stamp = value => new Date(value).toLocaleString([], {weekday:"short", month:"short", day:"numeric",hour:"numeric",minute:"2-digit"});
function isOld(checked, now) {
  const age = now - checked;
  return !(age >= -minute && age < 15 * minute);
}

function windowLabel(w) {
  if (w.label === "Session" && w.windowDurationMins === 300) return "5-hour session";
  return w.label.replace("Gemini Models", "Gemini").replace("Claude and GPT models", "Claude & GPT");
}

function row(p, w, now) {
  const q = quota(w, settings.used, now);
  const pace = q.pace == null ? "" : `<span class="pace" style="left:${q.pace}%" title="${Math.round(q.pace)}% of the window ${settings.used ? "elapsed" : "left"}"></span>`;
  const timer = q.time ? `<span class="timer" title="${stamp(q.reset)}">${icon("clock")}<span data-reset="${q.reset}">${q.time}</span></span>` : "";
  return `<div class="row ${q.tone}">
    <div class="line"><span class="label">${escapeHTML(windowLabel(w))}</span>${timer}
    <strong>${escapeHTML(q.percent)}</strong></div>
    ${usageTrack(p, w, q, pace)}
  </div>`;
}

function card({slot, provider: p, issue, remote}, now) {
  const heading = `${logo(slot)}<h3>${slot.name}</h3>`;
  if (issue) {
    return `<article class="missing"><div class="title">${heading}
      ${remote ? '<span class="plan">Linked environment</span>' : ""}
      <button data-slot="${slot.id}" aria-label="Set up ${slot.group} ${slot.name}">${issue === "Set up" ? icon("plus") : ""}${issue}</button></div></article>`;
  }
  const {windows, resetCredits, checkedAt} = p.usageLimits;
  const credits = resetCredits?.availableCount;
  const checked = Date.parse(checkedAt);
  const old = isOld(checked, now);
  const plan = p.remote ? "Linked environment" : (p.plan || "").replace(/ Subscription$/i,"").replace(/^Claude /,"");
  return `<article style="--weight:${windows.length}">
    <div class="title" title="Checked by T3 · ${stamp(checkedAt)}">${heading}
      <span class="plan">${escapeHTML(plan)}</span>
      ${credits ? `<span class="badge">${credits} reset${credits === 1 ? "" : "s"} available</span>` : ""}
      <span class="age${old ? " stale" : ""}" data-checked="${checked}">${old ? "Stale · " : ""}${readingAge(checked, now)}</span>
    </div>
    <div class="rows">${windows.map(w => row(p, w, now)).join("")}</div>
  </article>`;
}

let nextReset = Infinity;
let renderedAt = 0;

// Update text independently of provider reads. No disk reads or full board
// replacements on a one-second tick, including while editing assignments.
function tick() {
  if (!settings) return;
  const now = Date.now();
  if (now >= nextReset || Math.floor(now / minute) !== Math.floor(renderedAt / minute)) {
    render();
    return;
  }
  for (const node of document.querySelectorAll("[data-checked]")) {
    const checked = Number(node.dataset.checked);
    if (node.classList.contains("stale") !== isOld(checked, now)) return render();
    const text = (isOld(checked, now) ? "Stale · " : "") + readingAge(checked, now);
    if (node.textContent !== text) node.textContent = text;
  }
  for (const node of document.querySelectorAll("[data-reset]")) {
    const left = Number(node.dataset.reset) - now;
    if (left > 0 && node.textContent !== countdown(left)) node.textContent = countdown(left);
  }
  const counter = $("next").querySelector("b");
  if (counter) counter.textContent = "in " + liveCountdown(nextReset - now);
}
setInterval(tick, 1000);
document.addEventListener("visibilitychange", () => {
  if (settings && !document.hidden) { tick(); send("refresh"); }
});

function render() {
  const now = Date.now();
  renderedAt = now;
  const accounts = slots.map(slot => resolve(slot, providers, settings.assignments, settings.personalMac, snapshot));
  const active = accounts.filter(a => a.provider);
  const dense = ["Work", "Personal"].some(group =>
    active.filter(a => a.slot.group === group).reduce((n,a) => n + a.provider.usageLimits.windows.length, 0) > 5);
  document.documentElement.classList.toggle("dense", dense);
  const stale = active.some(a => isOld(Date.parse(a.provider.usageLimits.checkedAt), now));
  const status = failed ? "T3 cache unavailable" : !active.length ? "No limits reported" :
    settings.personalMac && !snapshot ? "Personal data unavailable" :
    stale ? "T3 Code · Stale data" : "T3 Code";
  $("status").textContent = status;
  $("status").classList.toggle("stale", !!(failed || stale || !active.length || (settings.personalMac && !snapshot)));
  $("status").title = "Watches for changes from T3 Code. Times on each card show when T3 last checked that provider.";
  $("used").setAttribute("aria-pressed", !!settings.used);
  $("remaining").setAttribute("aria-pressed", !settings.used);
  const focused = document.activeElement?.dataset.slot;
  const focusedBar = [...document.querySelectorAll(".track")].indexOf(document.activeElement);
  $("board").innerHTML = ["Work", "Personal"].map(group => {
    const list = accounts.filter(a => a.slot.group === group);
    const count = list.filter(a => a.provider).length;
    return `<section class="${group}">
      <div class="group">${icon(group)}<h2>${group}</h2><small>${count} of ${list.length} connected</small></div>
      ${list.map(a => card(a, now)).join("")}
    </section>`;
  }).join("");
  if (focusedBar >= 0) document.querySelectorAll(".track")[focusedBar]?.focus({preventScroll:true});
  if (focused) document.querySelector(`[data-slot="${focused}"]`)?.focus({preventScroll:true});
  const next = active.flatMap(({slot,provider:p}) => p.usageLimits.windows.map(w =>
    ({slot, w, reset: Date.parse(w.resetsAt)}))).filter(x => x.reset > now).sort((a,b) => a.reset-b.reset)[0];
  nextReset = next?.reset ?? Infinity;
  $("next").innerHTML = next ? `${icon("next")}Next reset <strong>${next.slot.group} · ${next.slot.name} · ${escapeHTML(windowLabel(next.w))}</strong><b>in ${liveCountdown(next.reset-now)}</b>` : "Waiting for a reset time from T3 Code";
  $("legend").title = settings.used ? "Share of the current window already elapsed" : "Share of the current window left until reset";
  document.querySelector("time").textContent = new Date(now).toLocaleString([], {weekday:"short", hour:"numeric", minute:"2-digit"});
}

function edit(focus) {
  const dialog = $("accounts");
  $("sourceHelp").textContent = settings.personalMac
    ? "Personal OpenAI uses the linked T3 environment. Use a Codex CLI subscription login there. Personal Antigravity can also use a local instance."
    : "In T3 Code, use Settings → Providers → Add provider. For limits from a linked environment, choose View → Personal Source in this app.";
  $("mappings").innerHTML = slots.map(slot => {
    const options = providers.filter(p => eligible(slot, p, settings.personalMac));
    const selected = settings.assignments[slot.id];
    const match = options.find(p => p.instanceId === selected?.instanceId);
    const changed = match && match.identity !== selected.identity;
    const sourceLabel = p => {
      const duplicate = options.some(o => o !== p && p.displayName === o.displayName && o.plan === p.plan);
      return [p.remote ? "Linked environment" : "This Mac", p.displayName, p.plan, duplicate ? p.instanceId.split("/").pop() : null].filter(Boolean).join(" · ");
    };
    return `<label><span>${slot.group} · ${slot.name}</span>
      <select id="${slot.id}"><option value="">${changed ? "Login changed — choose an account" : "Unassigned"}</option>
      ${options.map(p => `<option value="${escapeHTML(p.instanceId)}" ${p === match && !changed ? "selected" : ""} ${p.remote && p.usageLimits?.unavailable?.reason === "unsupported" ? "disabled" : ""}>
        ${escapeHTML(sourceLabel(p))}
      </option>`).join("")}</select></label>`;
  }).join("");
  if (!dialog.open) dialog.showModal();
  if (focus) $(focus).focus();
  for (const slot of slots) $(slot.id).dataset.initial = $(slot.id).value;
}

function selectedProvider(slot) {
  return providers.find(p => p.driver === slot.driver && p.instanceId === $(slot.id).value);
}

$("mappings").onchange = event => {
  const current = selectedProvider(slots.find(slot => slot.id === event.target.id));
  if (!current) return;
  for (const slot of slots) {
    const other = selectedProvider(slot);
    if (other && slot.id !== event.target.id && accountKey(other) === accountKey(current)) $(slot.id).value = "";
  }
};
$("save").onclick = () => {
  for (const slot of slots) {
    if ($(slot.id).value === $(slot.id).dataset.initial) continue;
    const source = selectedProvider(slot);
    const ref = settings.assignments[slot.id];
    if (source) settings.assignments[slot.id] = binding(source);
    else if (ref && providers.some(p => p.instanceId === ref.instanceId)) settings.assignments[slot.id] = null;
  }
  save();
  $("accounts").close();
  render();
};
$("settings").onclick = () => edit();
$("board").onclick = e => {
  const id = e.target.closest("button")?.dataset.slot;
  if (id) edit(id);
};
$("t3").onclick = () => send("t3");
let rescan = false;
$("rescan").onclick = () => { rescan = true; send("refresh"); };
$("monitor").onclick = () => {
  send("refresh");
  $("displays").showModal();
};
$("choices").onclick = event => {
  const id = event.target.closest("button")?.dataset.screen;
  if (id) { $("displays").close(); send("display", id); }
};
$("expand").onclick = () => send("fullscreen");
$("refresh").onclick = () => {
  $("refresh").querySelector("svg").animate([{transform:"rotate(0)"},{transform:"rotate(360deg)"}],450);
  send("refresh");
};
for (const id of ["used","remaining"]) $(id).onclick = () => { settings.used = id === "used"; save(); render(); };
for (const b of document.querySelectorAll("[data-icon]")) {
  b.innerHTML = icon(b.dataset.icon);
  b.setAttribute("aria-label", b.title);
  if (b.hasAttribute("data-close")) b.onclick = () => b.closest("dialog").close();
}

window.receive = payload => {
  failed = payload.failed;
  snapshot = payload.snapshot;
  providers = JSON.parse(payload.data);
  if (!settings) {
    settings = {assignments: {}, ...JSON.parse(payload.settings)};
    renderThreads();
  }
  const previous = JSON.stringify(settings);
  changeSource(settings, payload.personalMac || "");
  assignDefaults(providers, settings.assignments, settings.personalMac);
  if (JSON.stringify(settings) !== previous) save();
  if (rescan) { edit(); rescan = false; }
  $("expand").innerHTML = icon(payload.fullscreen ? "shrink" : "expand");
  if (JSON.stringify(screens) !== JSON.stringify(payload.screens) || currentScreen !== payload.screen) {
    screens = payload.screens;
    currentScreen = payload.screen;
    $("choices").innerHTML = screens.map(s => `<button data-screen="${escapeHTML(s.id)}">${icon("monitor")}
      ${escapeHTML(s.name)} ${s.id === currentScreen ? "· Current" : ""}<small>${escapeHTML(s.size)}</small></button>`).join("");
  }
  render();
};
