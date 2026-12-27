"use strict";

(() => {
  const panel = $("reviews");
  const tab = $("reviewsTab");
  function select(view) {
    const reviews = view === "reviews", flight = view === "flight";
    $("flight").hidden = !flight;
    $("flightTab").setAttribute("aria-pressed",flight);
    document.body.classList.toggle("flightMode",flight);
    send("flight",flight ? "on" : "off");
    panel.hidden = !reviews;
    if (reviews) updateAges();
    document.body.classList.toggle("reviewMode", reviews);
    tab.setAttribute("aria-pressed", reviews);
    $("usageTab").setAttribute("aria-pressed", view === "usage");
  }
  tab.onclick = () => select("reviews");
  $("flightTab").onclick = () => select("flight");
  $("usageTab").onclick = () => select("usage");
  panel.onclick = event => {
    const edit = event.target.closest("[data-edit]");
    if (edit) editReview(edit.dataset.edit);
    if (event.target.id === "addReview") editReview();
    const link = event.target.closest("button[data-key]");
    if (link && event.isTrusted) send("reviewLink", link.dataset.key);
  };

  const link = (key, label) => key ?
    `<button data-key="${escapeHTML(key)}">${escapeHTML(label)} ↗</button>` :
    `<span>${escapeHTML(label)} · Link unavailable</span>`;
  const threadLink = row => link(row.threadKey, row.thread || "Untitled thread");
  function ageText(ms) {
    const minutes = Math.floor((Date.now() - ms) / 60000);
    if (minutes < 0) return "Time unavailable";
    if (!minutes) return "just now";
    if (minutes < 60) return minutes + "m ago";
    if (minutes < 1440) return Math.floor(minutes / 60) + "h ago";
    return Math.floor(minutes / 1440) + "d ago";
  }
  function stamp(row, prefix = "") {
    const ms = Date.parse(row.stamp);
    if (!Number.isFinite(ms)) return "Time unavailable";
    const exact = new Date(ms).toLocaleString([], {dateStyle:"medium",timeStyle:"short"});
    return `${prefix}<span title="${escapeHTML(exact)}" data-review-age="${ms}">${ageText(ms)}</span>`;
  }
  function updateAges() {
    for (const node of panel.querySelectorAll("[data-review-age]")) {
      node.textContent = ageText(Number(node.dataset.reviewAge));
    }
  }
  setInterval(() => { if (!panel.hidden) updateAges(); }, 60000);
  const requestLabels = new Map([["command","Command approval"], ["file-change","File change approval"],
    ["user_input","Input requested"], ["mcp-elicitation","MCP input requested"], ["permission","Permission approval"],
    ["file-read","File read approval"]]);
  const decisions = new Map([["approved","Approved"], ["changes-requested","Changes requested"],
    ["review-required","Review required"]]);

  let previous, snapshot, editing;
  const assignments = new Map();
  const targets = new Map();
  const editor = $("reviewEditor");
  const project = $("reviewProject");
  const thread = $("reviewThread");
  const role = $("reviewRole");
  const reason = $("reviewReason");
  const roles = ["owner", "agent", "optional"];
  const threadID = row => JSON.stringify(["thread",row.projectID,row.id]);

  const filter = $("reviewFilter");
  project.onchange = () => {
    filter.value = "";
    filter.oninput();
  };
  filter.oninput = () => {
    const query = filter.value.trim().toLowerCase();
    thread.replaceChildren(...(snapshot.threads || []).filter(row =>
      row.projectID === project.value && (row.thread || "").toLowerCase().includes(query))
      .map(row => new Option(row.thread || "Untitled thread", threadID(row))));
    if (!thread.length) thread.add(new Option("No matching threads",""));
    thread.onchange();
  };
  thread.onchange = () => {
    const assignment = assignments.get(thread.value);
    role.value = assignment?.role || "";
    reason.value = assignment?.reason || "";
    $("clearReview").hidden = !assignment;
  };
  function editReview(key) {
    editing = key;
    $("threadPicker").hidden = !!key;
    thread.required = !key;
    $("reviewTarget").textContent = targets.get(key) || "Record a decision or review without a PR.";
    if (key) {
      const assignment = assignments.get(key);
      role.value = assignment?.role || "";
      reason.value = assignment?.reason || "";
      $("clearReview").hidden = !assignment;
    } else {
      const projects = new Map(snapshot.threads.map(row => [row.projectID,row.project]));
      project.replaceChildren(...Array.from(projects, ([id,name]) => new Option(name,id)));
      project.onchange();
    }
    editor.showModal();
  }
  function save(clear) {
    const key = editing || thread.value;
    if (!key) return;
    if (clear) assignments.delete(key);
    else assignments.set(key,{role:role.value,reason:reason.value.trim()});
    send("reviewAssignments", JSON.stringify([...assignments]));
    editor.close();
    renderReviews();
  }
  $("clearReview").onclick = () => save(true);
  reason.oninput = () => reason.setCustomValidity("");
  editor.onclose = () => reason.setCustomValidity("");
  $("reviewForm").onsubmit = event => {
    event.preventDefault();
    if (!reason.value.trim()) {
      reason.setCustomValidity("Enter a project rule or reason.");
      reason.reportValidity();
      return;
    }
    save(false);
  };

  window.receiveReviews = (data, saved = "[]") => {
    if (previous === undefined) {
      try {
        for (const [key,value] of JSON.parse(saved)) {
          if (typeof key === "string" && roles.includes(value?.role) &&
              typeof value.reason === "string" && value.reason.trim()) assignments.set(key,value);
        }
      } catch { assignments.clear(); }
    }
    if (data === previous) return;
    previous = data;
    snapshot = JSON.parse(data);
    renderReviews();
  };

  function renderReviews() {
    const {requests, pulls, threads} = snapshot;
    const warnings = [snapshot.gateWarning && "Some agent handoffs unavailable",!requests && "T3 requests unavailable",!pulls && "PR cache unavailable",!threads && "Thread list unavailable"].filter(Boolean);
    const positions = [...panel.querySelectorAll(".reviewList")].map(list => list.scrollTop);
    targets.clear();
    const lanes = new Map([["owner","Needs you"],["input","Pending T3 input & approvals"],
      ["agent","Agent reviews & work"],["optional","Optional feedback"],["linked","PRs with owner requests"],["unknown","Unclassified PRs"]]);
    const groups = new Map();
    let open = 0, needed = 0;
    function add(key, row, label, first, body, time, fallback) {
      targets.set(key, (row.project || "Untitled project") + " · " + label);
      const assignment = assignments.get(key);
      if (!assignment && !fallback) return;
      const lane = assignment?.role || fallback;
      const alreadyCounted = key && lane === "owner" && registered.has(JSON.stringify([row.projectID,row.pullKey || row.threadKey]));
      if (lane === "owner" && !alreadyCounted) needed++;
      if (!groups.has(lane)) groups.set(lane,new Map());
      const projects = groups.get(lane);
      if (!projects.has(row.projectID)) projects.set(row.projectID,{name:row.project || "Untitled project",cards:[]});
      const edit = key ? `<button data-edit="${escapeHTML(key)}">${assignment ? "Edit" : "Assign"}</button>` : "";
      const note = assignment ? `<p class="reviewReason">${escapeHTML(assignment.reason)}</p>` : "";
      const cards = projects.get(row.projectID).cards;
      if (lane === "owner") {
        const decision = assignment ? assignment.reason : row.decision;
        cards.push(`<div class="reviewRow decision">
          <div class="reviewMeta"><b>${escapeHTML(row.project || "Untitled project")}</b><small>${time}</small></div>
          <h3>${escapeHTML(decision)}</h3>
          <div class="reviewContext">${first}</div>
          <div class="reviewLinks">${body}${edit}</div>
        </div>`);
      } else {
        cards.push(`<div class="reviewRow activityRow">
          <div class="reviewMeta"><div>${first}</div><small>${time}</small></div>
          ${note}<div class="reviewLinks">${body}${edit}</div></div>`);
      }
    }
    const registered = new Set();
    for (const row of snapshot.gates || []) {
      const target = row.pullKey || row.threadKey;
      registered.add(JSON.stringify([row.projectID,target]));
      const pr = row.pullKey ? link(row.pullKey,row.pr.replace("#"," #")) : "";
      add(null,row,"",`<span>Rule</span> ${escapeHTML(row.rule)}`,
        `${pr}${threadLink(row)}`,stamp(row,"Asked "),"owner");
    }
    for (const row of threads || []) {
      const key = threadID(row);
      if (assignments.has(key)) add(key,row,row.thread,"Local assignment",threadLink(row),"Age unavailable");
    }
    for (const row of requests || []) {
      const key = JSON.stringify(["request",row.projectID,row.id,row.requestID]);
      const label = requestLabels.get(row.kind) || "Pending T3 request";
      add(key,row,label + " · " + row.thread,`<strong>${label}</strong>`,threadLink(row),stamp(row),"input");
    }
    // Resolve terminal states before matching locally recorded assignments.
    const unique = new Map();
    for (const row of pulls || []) {
      const key = JSON.stringify(["pr",row.projectID,row.host,row.repo,row.number]);
      if (!unique.has(key)) unique.set(key,{row,links:new Map()});
      unique.get(key).links.set(row.id,threadLink(row));
    }
    for (const [key,{row,links}] of unique) {
      if (["merged","closed"].includes(row.state)) continue;
      if (row.state === "open") open++;
      const linked = registered.has(JSON.stringify([row.projectID,row.pullKey]));
      const status = row.state === "open" ? (row.draft === "1" ? "Open · Draft" : "Open") : "State unavailable";
      const review = decisions.get(row.decision) || "Review unavailable";
      const [first,...rest] = links.values();
      const more = rest.length ? `<details><summary>${rest.length} more thread${rest.length === 1 ? "" : "s"}</summary>${rest.join("")}</details>` : "";
      const label = row.repo + " #" + row.number;
      add(key,row,label, `${link(row.pullKey,label)}<p>${status}</p>`,
        `<b>${escapeHTML(row.title || "PR title unavailable")}</b>
        <p>${review} · CI ${escapeHTML(row.checks || "unavailable")}</p>${first}${more}`,
        stamp(row,"Synced "),linked ? "linked" : "unknown");
    }
    const owner = [], activity = [];
    for (const [lane,name] of lanes) {
      const projects = groups.get(lane);
      if (!projects) continue;
      if (lane !== "owner") activity.push(`<h3>${name}</h3>`);
      for (const {name,cards} of projects.values()) {
        const title = lane === "owner" ? "" : `<h4>${escapeHTML(name)}</h4>`;
        (lane === "owner" ? owner : activity).push(`<div class="reviewGroup">${title}${cards.join("")}</div>`);
      }
    }
    const empty = warnings.length ?
      '<b>No decisions in available data</b><p>Some local sources could not be read.</p>' :
      `<svg viewBox="0 0 32 32" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><circle cx="16" cy="16" r="13"/><path d="m10 16 4 4 8-8"/></svg>
       <b>No decisions waiting</b><p>Decisions you assign or agents request will appear here.</p>`;
    tab.textContent = needed ? `Reviews · ${needed}` : "Reviews";
    tab.classList.toggle("waiting", needed > 0);
    const counts = `${requests ? requests.length : "—"} pending request${requests?.length === 1 ? "" : "s"} · ${pulls ? open : "—"} open PR${open === 1 ? "" : "s"}`;
    panel.innerHTML = `${warnings.length ? `<div class="reviewWarning">${warnings.join(" · ")}</div>` : ""}
      <div class="reviewColumns">
        <div class="reviewPane ownerPane">
          <div class="reviewHeading"><h2>Needs you <span class="decisionCount ${needed ? "active" : ""}">${needed}</span></h2>
          ${threads?.length ? '<button id="addReview">+ Assign a thread</button>' : ""}</div>
          <div class="reviewList" tabindex="0" aria-label="Owner decisions">
            ${owner.join("") || `<div class="emptyReviews">${empty}</div>`}
          </div>
        </div>
        <div class="reviewPane activityPane">
          <div class="reviewHeading"><h2>Activity</h2><small title="Local T3 snapshots may be stale">${counts}</small></div>
          <div class="reviewList" tabindex="0" aria-label="Other review activity">
            ${activity.join("") || `<div class="emptyReviews"><b>No other activity</b><p>Other requests and pull requests from the local T3 cache appear here.</p></div>`}
          </div>
        </div>
      </div>`;
    panel.querySelectorAll(".reviewList").forEach((list,i) => { list.scrollTop = positions[i] || 0; });
  }
})();
