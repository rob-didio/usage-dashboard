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
  previous: "m15 5-7 7 7 7",
  forward: "m9 5 7 7-7 7",
  close: "M6 6l12 12M6 18 18 6",
  clock: "M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0ZM12 6v6l4 2",
  next: "M3 10a9 9 0 1 1 2 8M3 4v6h6M12 7v5l4 2",
  plus: "M5 12h14M12 5v14"
};
const icon = name => `<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`;
function logo(slot) {
  const id = escapeHTML(slot.id);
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

function card({slot, provider: p, issue, remote}, now, accountLabel, groupName) {
  const heading = `${logo(slot)}<h3>${slot.name}${accountLabel
    ? `<span class="accountName" title="${escapeHTML(accountLabel)}">${escapeHTML(accountLabel)}</span>` : ""}</h3>`;
  if (issue) {
    return `<article class="missing"><div class="title">${heading}
      ${remote ? '<span class="plan">Linked environment</span>' : ""}
      <button data-slot="${slot.id}" aria-label="Set up ${escapeHTML(groupName)} ${slot.name}">${issue === "Set up" ? icon("plus") : ""}${issue}</button></div></article>`;
  }
  const {windows, resetCredits, checkedAt} = p.usageLimits;
  const credits = resetCredits?.availableCount;
  const checked = Date.parse(checkedAt);
  const old = isOld(checked, now);
  const plan = p.remote ? "Linked environment" : (p.plan || "").replace(/ Subscription$/i,"").replace(/^Claude /,"");
  return `<article>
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

let quotaPages = [], quotaPage = 0;
const elementHeight = element => element.getBoundingClientRect().height;

function fitColumns(items, capacity, gap = 0) {
  const columns = [[]];
  let used = 0;
  for (const {element, height} of items) {
    if (used && used + height > capacity) {
      columns.push([]);
      used = 0;
    }
    columns.at(-1).push(element);
    used += height + gap;
  }
  return columns;
}

function paginateQuotas(markup) {
  const board = $("board");
  if (!markup) {
    board.innerHTML = `<button class="emptyGroup" data-edit-group="">${icon("plus")}Add section</button>`;
    quotaPages = [[board.firstElementChild]];
    showQuotaPage(0);
    return;
  }
  const layout = getComputedStyle(board);
  const widths = layout.gridTemplateColumns.split(" ");
  const height = board.clientHeight - parseFloat(layout.paddingBottom);
  const measure = document.createElement("div");
  measure.className = "quotaMeasure";
  measure.style.width = widths[0];
  measure.innerHTML = markup;
  board.replaceChildren(measure);

  // Repeat the section heading on continuation pages. Keep each account
  // card together unless its windows need more height than an empty column.
  const groups = [...measure.children].map(section => {
    const [heading, ...cards] = section.children;
    const gap = parseFloat(getComputedStyle(section).rowGap);
    const capacity = height - elementHeight(heading) - gap - 1;
    const items = cards.flatMap(element => {
      const height = elementHeight(element);
      const rows = [...element.querySelectorAll(".row")].map(element => ({element, height: elementHeight(element)}));
      if (height <= capacity || rows.length < 2) return [{element, height}];
      const frame = height - rows.reduce((sum, row) => sum + row.height, 0);
      return fitColumns(rows, capacity - frame).map(page => {
        const card = element.cloneNode(true);
        card.querySelector(".rows").replaceChildren(...page.map(row => row.cloneNode(true)));
        return {element: card, height: frame + page.reduce((sum, row) => sum + elementHeight(row), 0)};
      });
    });
    return fitColumns(items, capacity, gap).map(cards => {
      const column = section.cloneNode(false);
      column.append(heading.cloneNode(true), ...cards.map(card => card.cloneNode(true)));
      return column;
    });
  });
  quotaPages = [];
  for (let start = 0; start < groups.length; start += widths.length) {
    const columns = groups.slice(start, start + widths.length);
    const count = Math.max(...columns.map(column => column.length));
    for (let page = 0; page < count; page++) {
      quotaPages.push(columns.map(column => column[page] ?? document.createElement("div")));
    }
  }
  showQuotaPage(Math.min(quotaPage, quotaPages.length - 1));
}

function showQuotaPage(index) {
  quotaPage = index;
  $("board").replaceChildren(...quotaPages[index]);
  $("quotaPager").hidden = quotaPages.length === 1;
  const label = `${index + 1} / ${quotaPages.length}`;
  if ($("quotaPage").textContent !== label) $("quotaPage").textContent = label;
  $("previousQuota").disabled = index === 0;
  $("nextQuota").disabled = index === quotaPages.length - 1;
}

$("previousQuota").onclick = () => showQuotaPage(quotaPage - 1);
$("nextQuota").onclick = () => showQuotaPage(quotaPage + 1);
new ResizeObserver(() => { if (settings) render(); }).observe($("board"));

function render() {
  const now = Date.now();
  renderedAt = now;
  const sections = configuredGroups(settings);
  const accounts = configuredSlots(settings).map(slot => resolve(slot, providers, settings.assignments, settings.personalMac, snapshot));
  const active = accounts.filter(a => a.provider);
  const dense = sections.some(({id}) =>
    active.filter(a => a.slot.group === id).reduce((n,a) => n + a.provider.usageLimits.windows.length, 0) > 5);
  document.documentElement.classList.toggle("dense", dense);
  const stale = active.some(a => isOld(Date.parse(a.provider.usageLimits.checkedAt), now));
  const linkedMissing = accounts.some(a => a.issue === "Linked data missing");
  const status = failed ? "T3 cache unavailable" : linkedMissing ? "Linked data unavailable" :
    !active.length ? "No limits reported" :
    stale ? "T3 Code · Stale data" : "T3 Code";
  $("status").textContent = status;
  $("status").classList.toggle("stale", !!(failed || stale || !active.length || linkedMissing));
  $("status").title = "Watches for changes from T3 Code. Times on each card show when T3 last checked that provider.";
  $("used").setAttribute("aria-pressed", !!settings.used);
  $("remaining").setAttribute("aria-pressed", !settings.used);
  const focused = document.activeElement?.dataset.slot;
  const focusedBar = [...document.querySelectorAll(".track")].indexOf(document.activeElement);
  $("overview").classList.toggle("singleSection", sections.length === 1);
  const markup = sections.map(({id, name}) => {
    const list = accounts.filter(a => a.slot.group === id);
    const count = list.filter(a => a.provider).length;
    return `<section class="${id}">
      <div class="group">${paths[id] ? icon(id) : ""}<h2>${escapeHTML(name)}</h2>${list.length ? `<small>${count} of ${list.length} connected</small>` : ""}</div>
      ${list.map(a => {
        const sameType = list.filter(other => other.slot.driver === a.slot.driver);
        const ref = settings.assignments[a.slot.id];
        const account = a.provider || providers.find(p => p.driver === a.slot.driver && p.instanceId === ref?.instanceId);
        const instance = ref?.instanceId.split("/").pop();
        const duplicate = sameType.some(other => other !== a && other.provider?.displayName === account?.displayName);
        const label = account && duplicate ? `${account.displayName} · ${account.instanceId}` : account?.displayName || instance;
        return card(a, now, sameType.length > 1 ? label : "", name);
      }).join("")}
      ${list.length ? "" : `<button class="emptyGroup" data-edit-group="${id}">${icon("plus")}Add account</button>`}
    </section>`;
  }).join("");
  paginateQuotas(markup);
  if (focusedBar >= 0) document.querySelectorAll(".track")[focusedBar]?.focus({preventScroll:true});
  if (focused) document.querySelector(`[data-slot="${focused}"]`)?.focus({preventScroll:true});
  const next = active.flatMap(({slot,provider:p}) => p.usageLimits.windows.map(w =>
    ({slot, w, reset: Date.parse(w.resetsAt)}))).filter(x => x.reset > now).sort((a,b) => a.reset-b.reset)[0];
  nextReset = next?.reset ?? Infinity;
  const nextGroup = next && sections.find(section => section.id === next.slot.group);
  const nextLabel = next && `${escapeHTML(nextGroup.name)} · ${next.slot.name} · ${escapeHTML(windowLabel(next.w))}`;
  $("next").innerHTML = next ? `${icon("next")}<span class="nextLabel">Next reset</span><strong title="${nextLabel}">${nextLabel}</strong><b>in ${liveCountdown(next.reset-now)}</b>` : "Waiting for a reset time from T3 Code";
  $("legend").title = settings.used ? "Share of the current window already elapsed" : "Share of the current window left until reset";
  document.querySelector("time").textContent = new Date(now).toLocaleString([], {weekday:"short", hour:"numeric", minute:"2-digit"});
}

let draftGroups, draftSlots, edits, editorProviders;
const draftBinding = id => Object.hasOwn(edits, id) ? edits[id] : settings.assignments[id];

function renderEditor() {
  editorProviders = providers;
  $("sourceHelp").textContent = settings.personalMac
    ? "Linked OpenAI limits require a Codex CLI subscription login."
    : "In T3 Code, use Settings → Providers → Add provider. For limits from a linked environment, choose View → Personal Source in this app.";
  const mapping = (slot, groupName) => {
    const options = editorProviders.filter(p => eligible(slot, p, settings.personalMac));
    const selected = draftBinding(slot.id);
    const match = options.find(p => p.instanceId === selected?.instanceId);
    const changed = match && match.identity !== selected.identity;
    const sourceLabel = p => {
      const duplicate = options.some(o => o !== p && p.displayName === o.displayName && o.plan === p.plan);
      return [p.remote ? "Linked environment" : "This Mac", p.displayName, p.plan, duplicate ? p.instanceId.split("/").pop() : null].filter(Boolean).join(" · ");
    };
    const unavailable = changed ? "Login changed" : selected && !match ? "Source missing" : "";
    return `<div class="mapping"><label><span>${slot.name}</span>
      <select id="${slot.id}" aria-label="${escapeHTML(groupName)} ${slot.name} account">
      ${unavailable ? `<option selected disabled>${unavailable}</option>` : ""}
      <option value="">Unassigned</option>
      ${options.map(p => `<option value="${escapeHTML(p.instanceId)}" ${p === match && !changed ? "selected" : ""} ${p.remote && p.usageLimits?.unavailable?.reason === "unsupported" ? "disabled" : ""}>
        ${escapeHTML(sourceLabel(p))}
      </option>`).join("")}</select></label>
      <button data-remove="${slot.id}" aria-label="Remove ${escapeHTML(groupName)} ${slot.name} card" title="Remove card">${icon("close")}</button></div>`;
  };
  $("mappings").innerHTML = draftGroups.map(({id, name}) => {
    const list = draftSlots.filter(slot => slot.group === id);
    return `<fieldset aria-label="${escapeHTML(name || "New section")}">
      <div class="sectionEditor">
        <input id="name-${id}" data-name="${id}" aria-label="Section name" placeholder="Section name" value="${escapeHTML(name)}">
        <button data-remove-group="${id}">Remove section</button>
      </div>
      ${list.map(slot => mapping(slot, name)).join("")}
      <select class="addAccount" id="add-${id}" data-add="${id}" aria-label="Add account to ${escapeHTML(name || "new section")}">
        <option value="">Add account…</option>
        ${Object.entries(providerNames).map(([driver, name]) => `<option value="${driver}">${name}</option>`).join("")}
      </select></fieldset>`;
  }).join("");
}

function edit(focus) {
  draftGroups = configuredGroups(settings).map(group => ({...group}));
  draftSlots = [...configuredSlots(settings)];
  edits = {};
  renderEditor();
  if (!$("accounts").open) $("accounts").showModal();
  if (focus) $(focus)?.focus();
}

$("addSection").onclick = () => {
  let index = 1;
  while (draftGroups.some(group => group.id === `section-${index}`)) index++;
  const id = `section-${index}`;
  draftGroups.push({id, name: ""});
  renderEditor();
  $(`name-${id}`).focus();
};
$("mappings").oninput = event => {
  const group = draftGroups.find(group => group.id === event.target.dataset.name);
  if (group) group.name = event.target.value;
};
$("mappings").onchange = event => {
  const {id, value, dataset} = event.target;
  if (dataset.add) {
    if (!Object.hasOwn(providerNames, value)) return;
    let index = 1;
    const existing = [...configuredSlots(settings), ...draftSlots];
    while (existing.some(slot => slot.id === `account-${index}`)) index++;
    const slot = {id: `account-${index}`, group: dataset.add, driver: value, name: providerNames[value]};
    draftSlots.push(slot);
    edits[slot.id] = null;
    renderEditor();
    $(slot.id).focus();
    return;
  }
  const slot = draftSlots.find(slot => slot.id === id);
  if (!slot) return;
  const current = editorProviders.find(p => p.instanceId === value && eligible(slot, p, settings.personalMac));
  edits[id] = binding(current) ?? null;
  if (!current) return;
  for (const other of draftSlots) {
    const ref = draftBinding(other.id);
    if (other.id === id || !ref || accountKey({driver: other.driver, ...ref}) !== accountKey(current)) continue;
    edits[other.id] = null;
    $(other.id).value = "";
  }
};
$("mappings").onclick = event => {
  const data = event.target.closest("button")?.dataset;
  if (data?.removeGroup) {
    draftGroups = draftGroups.filter(group => group.id !== data.removeGroup);
    draftSlots = draftSlots.filter(slot => slot.group !== data.removeGroup);
    renderEditor();
    $("addSection").focus();
    return;
  }
  const id = data?.remove;
  if (!id) return;
  const {group} = draftSlots.find(slot => slot.id === id);
  draftSlots = draftSlots.filter(slot => slot.id !== id);
  renderEditor();
  $(`add-${group}`).focus();
};
$("save").onclick = () => {
  const selected = new Set(draftSlots.filter(slot => edits[slot.id])
    .map(slot => accountKey({driver: slot.driver, ...edits[slot.id]})));
  for (const slot of draftSlots) {
    const ref = draftBinding(slot.id);
    if (!Object.hasOwn(edits, slot.id) && ref && selected.has(accountKey({driver: slot.driver, ...ref}))) edits[slot.id] = null;
  }
  settings.groups = draftGroups.map(group => ({...group, name: group.name.trim() || "New section"}));
  settings.slots = draftSlots;
  settings.assignments = Object.fromEntries(draftSlots.filter(slot => draftBinding(slot.id) !== undefined)
    .map(slot => [slot.id, draftBinding(slot.id)]));
  save();
  $("accounts").close();
  render();
};
$("settings").onclick = () => edit();
$("board").onclick = e => {
  const data = e.target.closest("button")?.dataset;
  if (data?.slot) edit(data.slot);
  if (data?.editGroup) edit(`add-${data.editGroup}`);
  if (data?.editGroup === "") {
    edit();
    $("addSection").click();
  }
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
  const personalMac = payload.personalMac || "";
  const previousSource = settings.personalMac;
  const sourceChanged = (previousSource || "") !== personalMac;
  changeSource(settings, personalMac);
  assignDefaults(providers, settings.assignments, settings.personalMac, configuredSlots(settings));
  if (JSON.stringify(settings) !== previous) save();
  if ($("accounts").open && (sourceChanged || rescan)) {
    if (sourceChanged) changeSource({personalMac: previousSource, slots: draftSlots, assignments: edits}, personalMac);
    renderEditor();
  }
  rescan = false;
  if (JSON.stringify(screens) !== JSON.stringify(payload.screens) || currentScreen !== payload.screen) {
    screens = payload.screens;
    currentScreen = payload.screen;
    $("choices").innerHTML = screens.map(s => `<button data-screen="${escapeHTML(s.id)}">${icon("monitor")}
      ${escapeHTML(s.name)} ${s.id === currentScreen ? "· Current" : ""}<small>${escapeHTML(s.size)}</small></button>`).join("");
  }
  render();
};
