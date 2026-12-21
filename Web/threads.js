"use strict";

const compactTokens = new Intl.NumberFormat("en-US", {notation:"compact", maximumFractionDigits:1});
const exactTokens = new Intl.NumberFormat("en-US");
const dollars = new Intl.NumberFormat("en-US", {style:"currency", currency:"USD"});
const amount = n => n == null ? "—" : compactTokens.format(n);
const totalTokens = tokens => tokens ? tokens.input + tokens.output : null;
const tokenTitle = n => n == null ? "No usage reported" : exactTokens.format(n) + " tokens";
const numberCell = (n, cls = "") => `<span class="${cls}" title="${tokenTitle(n)}">${amount(n)}</span>`;

const money = n => n == null ? "—" : n > 0 && n < .01 ? "&lt;$0.01" : dollars.format(n);
function totalPrice(r) {
  const label = r.totalCost == null ? "No price available" :
    (r.costPartial ? "Partial estimate" : "Estimated API cost") + " · $" + r.totalCost.toFixed(6) + " USD";
  return `<span title="${label}">${r.costPartial && r.totalCost != null ? "≥ " : ""}${money(r.totalCost)}</span>`;
}

function rateCell(row, cost, strip = false) {
  const n = cost ? row.costPerMinute : totalTokens(row.minuteTokens);
  let value = amount(n), title = tokenTitle(n);
  if (cost) {
    value = money(n);
    title = n == null ? "Usage or model price unavailable" : "Estimated API cost · $" + n.toFixed(6) + " USD";
  }
  return `<span class="speed" title="${title} in the last 60 seconds">${value}${strip ? "<small> /min</small>" : ""}</span>`;
}

function flow(tokens) {
  if (!tokens) return '<span class="flow">No recent token reading</span>';
  return `<span class="flow"><span title="${tokenTitle(tokens.input)}">In <b>${amount(tokens.input)}</b></span>
    <span title="${tokenTitle(tokens.output)}">Out <b>${amount(tokens.output)}</b></span><span class="unit">tokens/min</span></span>`;
}
function shortModel(model) {
  return model.replace(/^claude-/, "").replace(/^gpt-/, "GPT-")
    .replace(/^([a-z])/, c => c.toUpperCase()).replace(/-(\d+)-(\d+)$/, " $1.$2").replace(/-astra$/, " Astra").replace(/-sol$/, " Sol");
}

const orchestrationStatus = {
  agentsWorking: "Delegated work", waiting: "Waiting", starting: "Starting", queued: "Queued"
};
function threadState(row) {
  if (orchestrationStatus[row.activity]) return orchestrationStatus[row.activity];
  if (row.running) return row.turn == null ? "Waiting for usage" : "Active";
  return row.partial ? "Partial" : "Finished";
}

function modelLine(row, details = false) {
  if (details) {
    return [row.model, threadState(row), row.running && row.partial ? "Partial" : ""].filter(Boolean).join(" · ");
  }
  return [orchestrationStatus[row.activity], row.model ? shortModel(row.model) : ""].filter(Boolean).join(" · ");
}

const threadLink = row => `data-thread-key="${escapeHTML(row.threadKey)}" aria-label="Open ${escapeHTML(row.title)} in T3 Code"`;
function detailThreadName(row) {
  const name = escapeHTML(row.title);
  return row.threadKey
    ? `<button class="threadName" ${threadLink(row)} title="${name}">${name}</button>`
    : `<div class="threadName" title="${name}">${name}</div>`;
}

let threadRows, threadWindows = [];
function renderThreads() {
  if (!settings || threadRows === undefined) return;
  const rows = threadRows;
  const cost = settings.threadCost === true;
  for (const button of document.querySelectorAll("[data-rate]")) {
    button.setAttribute("aria-pressed", (button.dataset.rate === "cost") === cost);
  }
  $("rateHeading").textContent = cost ? "Est. $/min" : "Tokens/min";
  $("costHelp").hidden = !cost;
  $("threadDetails").classList.toggle("withCost",cost);
  const active = rows?.filter(row => row.running) ?? [];
  const shown = active.length ? active : rows?.slice(0,3) ?? [];
  $("threadStrip").hidden = false;
  $("threadCount").textContent = active.length ? active.length + " active" : "Recent";
  const empty = rows ? "No top-level threads yet" : "Local thread data unavailable";
  $("threadCards").innerHTML = shown.map(r => `
    <button class="threadCard${r.running ? ' running' : ''}" ${r.threadKey ? threadLink(r) : ""}
      title="${escapeHTML(r.title)} · ${escapeHTML(modelLine(r, true))}${r.threadKey ? " · Open in T3 Code" : ""}">
      <span class="threadName">${escapeHTML(r.title)}</span>
      ${rateCell(r, cost, true)}
      <span class="model">${escapeHTML(modelLine(r))}</span>
      <span class="sum">${cost ? totalPrice(r) :
        `<span title="${tokenTitle(totalTokens(r.tokens))}">${r.partial && r.tokens ? "≥ " : ""}${amount(totalTokens(r.tokens))}</span>`} total</span>
      ${flow(r.minuteTokens)}
    </button>`).join("") || `<span class="noThreads">${empty}</span>`;
  $("threadSummary").textContent = rows ? `${active.length} active · ${rows.length-active.length} recent · This Mac` : empty;
  $("threadRows").innerHTML = (rows ?? []).map(r => `
    <div class="threadRow${r.running ? ' running' : ''}">
      <div>${detailThreadName(r)}
        <div class="model">${escapeHTML(modelLine(r, true))}</div>
      </div>
      ${rateCell(r,cost)}${numberCell(r.minuteTokens?.input)}${numberCell(r.minuteTokens?.output)}
      ${numberCell(r.turn)}${numberCell(r.tokens?.input)}${numberCell(r.tokens?.cached)}${numberCell(r.tokens?.output)}
      ${numberCell(totalTokens(r.tokens), "threadTotal")}
      ${cost ? `<span class="costColumn threadTotal">${totalPrice(r)}</span>` : ""}
    </div>`).join("");
}

window.receiveThreads = data => {
  const report = JSON.parse(data);
  threadRows = report?.rows ?? null;
  const next = report?.windows ?? [];
  if (JSON.stringify(next) !== JSON.stringify(threadWindows)) {
    threadWindows = next;
    if (settings) render();
  }
  renderThreads();
};
$("detailSwitch").append(document.querySelector(".rateSwitch").cloneNode(true));
for (const button of document.querySelectorAll("[data-rate]")) {
  button.onclick = () => {
    settings.threadCost = button.dataset.rate === "cost";
    save();
    renderThreads();
    render();
  };
}
function followThread(event) {
  const key = event.target.closest("button[data-thread-key]")?.dataset.threadKey;
  if (!key) return false;
  if (event.isTrusted) send("threadLink", key);
  return true;
}
$("showThreads").onclick = () => $("threadDetails").showModal();
$("threadCards").onclick = event => {
  if (!followThread(event)) $("threadDetails").showModal();
};
$("threadRows").onclick = followThread;
