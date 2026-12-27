"use strict";

(() => {
  const panel = $("flight"), esc = escapeHTML;
  const compact = () => innerWidth < 900 || innerHeight < 660;
  const pages = new Map();
  let data, metalDetail = false, section = "", tab = "staging", group = "", returnKey = "";
  const now = () => Date.now()/1000;
  const short = sha => sha?.slice(0,9) || "unavailable";
  const date = seconds => new Date(seconds*1000).toLocaleString([], {month:"short",day:"numeric",hour:"numeric",minute:"2-digit"});
  function age(seconds) {
    const minutes = Math.floor((now()-seconds)/60);
    if (!Number.isFinite(minutes) || minutes < 0) return "unknown";
    if (minutes < 1) return "<1m";
    if (minutes < 60) return minutes+"m";
    if (minutes < 1440) return Math.floor(minutes/60)+"h";
    return Math.floor(minutes/1440)+"d";
  }
  const stale = p => !(now()-Date.parse(p.stamp)/1000 <= 3600 && Date.parse(p.stamp) <= Date.now());
  const tone = state => ["passed","running","passing","approved"].includes(state) ? "good" :
    ["failed","infrastructure-failure","failing","changes-requested"].includes(state) ? "bad" : "warn";
  const empty = (title,detail="") => `<div class="flightEmpty"><b>${esc(title)}</b>${esc(detail)}</div>`;
  function byBranch(pulls) {
    const heads = new Map(), groups = new Map();
    for (const p of pulls) {
      if (p.head) heads.set(p.head, heads.has(p.head) ? null : p);
    }
    for (const p of pulls) {
      if (p.base === "main") continue;
      let base = p.base, seen = new Set();
      while (heads.get(base) && heads.get(base).base !== "main") {
        if (seen.has(base)) { base = null; break; }
        seen.add(base);
        base = heads.get(base).base;
      }
      const key = base || "Destination unavailable";
      if (!groups.has(key)) groups.set(key,[]);
      groups.get(key).push(p);
    }
    return [...groups].sort((a,b) => b[1].length-a[1].length || a[0].localeCompare(b[0]));
  }

  function model() {
    const {revisions,metal} = data;
    const pulls = data.pulls || [], cache = new Map(pulls.map(p => [+p.number,p]));
    const checked = revisions.findIndex(r => r.sha === metal?.checked);
    const merged = revisions.flatMap((r,i) => r.number || r.merge ?
      [{...r, pull:cache.get(r.number), since:i < checked}] : []);
    const landed = new Set(merged.map(r => r.number));
    const open = pulls.filter(p => p.state === "open" && !landed.has(+p.number));
    if (!revisions.length) {
      for (const pull of pulls) {
        const time = Date.parse(pull.mergedAt)/1000;
        if (pull.state === "merged" && pull.base === "main" && Number.isFinite(time))
          merged.push({number:+pull.number,pull,time});
      }
      merged.sort((a,b) => b.time-a.time);
    }
    const current = now();
    const positions = new Map();
    let position = 0;
    for (const place of data.line || []) {
      positions.set(place.run, place.deadline >= current ? ++position : 0);
    }
    const jobs = data.jobs.filter(job => positions.get(job.run) !== 0).map(job => {
      const active = ["running","waiting"].includes(job.state);
      const expired = active && job.updated != null && current-job.updated > 120;
      return {...job, live:active && !expired, expired, position:positions.get(job.run)};
    });
    // Queue positions apply only to participating GPUs. Keep other reports
    // outside that order, including CPU waits sorted by their own start time.
    const rank = j => !j.live ? (j.expired ? 5 : 6) : j.state === "running" ? (j.resource === "cpu" ? 0 : 1) :
      j.position ? 2 : j.resource === "gpu" ? 3 : 4;
    jobs.sort((a,b) => rank(a)-rank(b) || (a.position ? a.position-b.position :
      a.live ? (a.started ?? Infinity)-(b.started ?? Infinity) : b.updated-a.updated));
    return {merged, checked, open, groups:byBranch(open), direct:open.filter(p => p.base === "main"), jobs};
  }

  function link(p) {
    if (!p) return "";
    return p.pullKey ? `<button data-link="${esc(p.pullKey)}">#${esc(p.number)} ↗</button>` : `<b>#${esc(p.number)}</b>`;
  }
  function prRow(p) {
    const status = p.draft === "1" ? "Draft" : p.draft === "0" ? "Open" : "Draft status unknown";
    const checks = ["passing","pending","failing","none"].includes(p.checks) ? p.checks : "unknown";
    const review = new Map([["approved","Approved"],["changes-requested","Changes requested"],["review-required","Review required"]]);
    const when = Date.parse(p.stamp)/1000;
    return `<div class="flightRow">${link(p)}<div><b>${esc(p.title || "Title unavailable")}</b>
      <p>${esc(p.head || "Unknown branch")} → ${esc(p.base || "Unknown destination")}</p></div>
      <div class="flightState"><span><b class="accent">${status}</b> · <span class="${tone(checks)}">CI ${checks}</span></span>
      <p>${review.get(p.decision) || "Review unknown"} · <b class="${stale(p) ? "warn":""}">${stale(p) ? "Stale " : ""}${esc(age(when))}</b></p></div></div>`;
  }
  function mergeRow(r) {
    return `<div class="flightRow">${link(r.pull) || (r.number ? "#"+r.number : "")}
      <div><b>${esc(r.pull?.title || "PR title unavailable")}</b><p>${date(r.time)} · ${r.sha ? short(r.sha) : "PR cache"}</p></div>
      </div>`;
  }
  function timeline({merged}) {
    const {revisions} = data;
    const rail = merged.slice(0,5).reverse().map(r => {
      const title = r.pull?.title || short(r.sha);
      const branch = r.pull?.head?.split("/").pop().replace(/^\d+-/,"").replaceAll("-"," ");
      const label = title.length > 28 && branch && /[a-z]/i.test(branch) ? branch.replace(/^./,c => c.toUpperCase()) : title;
      return `<button class="flightStop dim" data-revision="${r.sha || r.number}" title="${esc(title)}">
        <i></i><b>${r.number ? "#"+r.number : short(r.sha)}</b><span>${esc(label)}</span><span>${date(r.time)}</span></button>`;
    }).join("");
    return `<div class="flightCard whole"><div class="flightHead"><h2>On <code>main</code> · ${revisions.length ? "Local history" : "Cached merges"}</h2>
      <strong class="dim">Local tip <code>${short(revisions[0]?.sha)}</code></strong>${expand("main")}</div>
      <div class="flightRail">${rail || empty("No recent merges available")}</div></div>`;
  }

  function expand(key) {
    if (compact()) return "";
    return section ? '<button data-back="overview">← Overview</button>' :
      `<button data-expand="${key}" aria-label="Expand ${key}">Expand ↗</button>`;
  }
  function card(key,head,note) {
    return `<div data-card="${key}" class="flightCard whole">
      <div class="flightHead">${head}${expand(key)}</div><div class="flightBody"></div>
      <div class="flightFoot"><span>${note}</span><div class="flightPages"></div></div></div>`;
  }
  function colab(jobs) {
    const running = jobs.filter(j => j.live && j.state === "running").length;
    const waiting = jobs.filter(j => j.live && j.state === "waiting");
    const ordered = waiting.filter(j => j.position).length;
    const counts = [running && running+" running", waiting.length && waiting.length+" waiting",
      ordered && ordered+" in GPU queue"];
    const summary = counts.filter(Boolean).join(" · ") || "No confirmed active jobs";
    const rows = jobs.map(j => {
      const branch = Object.hasOwn(data.branches || {},j.run) ? data.branches[j.run] : null;
      const matched = branch && data.pulls?.filter(p => p.head === branch && p.state === "open");
      const topic = branch?.split("/").pop().replace(/^\d+-/,"").replaceAll("-"," ");
      const name = topic && (matched?.length === 1 ? "#"+matched[0].number+" · " : "")+
        topic.replace(/^./,c => c.toUpperCase());
      const label = [name, j.target || j.preset, !name && !j.commit && j.run.slice(-6)].filter(Boolean).join(" · ");
      const state = j.expired ? "Stale · was "+j.state : j.position ? (j.position === 1 ? "Next" : "Queue "+j.position) :
        j.state === "waiting" && j.resource === "gpu" ? "Unranked wait" : j.state.replaceAll("-"," ");
      const detail = j.commit ? (j.snapshot ? "Snapshot · " : "")+short(j.commit) : branch;
      const elapsed = j.started ? (j.live ? age(j.started)+(j.state === "waiting" ? " waiting" : " elapsed") :
        "updated "+age(j.updated)+" ago") : (j.state === "waiting" ? "Wait unknown" : "Pool confirmed");
      return `<div class="flightRow"><b class="flightTag accent">${esc(j.resource.toUpperCase())}</b>
        <b class="jobState ${j.expired ? "warn" : tone(j.state)}">${esc(state)}</b>
        <div><b>${esc(label)}</b>${section === "colab" ? "<p>"+esc(j.run)+"</p>" : ""}</div>
        <div class="dim jobInfo">${esc([detail,elapsed].filter(Boolean).join(" · "))}</div></div>`;
    });
    const order = ordered ? "GPU order covers participating jobs only. Older worktrees can jump ahead." :
      data.line ? "No verified GPU positions" : "GPU queue unknown";
    const notes = [order, waiting.some(j => j.resource === "cpu") && "CPU waits by age",
      (data.incomplete || !data.poolAvailable) && "Partial coverage"];
    return {head:`<h2>Colab</h2><strong class="${running ? "good" : "warn"}">${summary}</strong>`,
      rows, note:notes.filter(Boolean).join(" · "),
      blank:empty("No job records available","Pool coverage may be incomplete")};
  }
  function metalQueue({checked,merged}) {
    const m = data.metal, old = m && now()-m.updated > 86400;
    const paused = m?.paused;
    const state = !m ? "Unavailable" : (old ? "Stale · " : "")+(paused ? "Paused · " : "")+age(m.updated)+" ago";
    const rows = (m?.items || []).map(item => {
      const historic = old || (paused && item.state === "running");
      return `<div class="flightRow"><div><b>${esc(item.title)}</b>${item.detail ? "<p>"+esc(item.detail)+"</p>" : ""}</div>
        <b class="${historic ? "warn" : tone(item.state)}">${historic ? "Was " : ""}${esc(item.state)}</b></div>`;
    });
    if (m?.checked) {
      const count = merged.filter(r => r.since).length;
      rows.unshift(`<div class="flightRow"><div><b>Last render check · ${short(m.checked)}</b><p>${checked < 0 ?
        "Render gap unknown" : count+" merge"+(count === 1 ? "" : "s")+" since check"}</p></div></div>`);
    }
    return {head:`<button data-metal="close">← Main</button><h2>Metal history</h2><strong class="${paused || old || !m ? "warn":"dim"}">${esc(state)}</strong>`,
      note:!m ? "No local batch snapshot" : [!paused && "Target "+short(m.main),m.result && esc(m.result)].filter(Boolean).join(" · ") || "No target scheduled",
      rows, blank:empty(paused ? "Metal testing paused" : m ? "No items reported" : "Queue unavailable",
        m?.checked ? "Last render check · "+short(m.checked) : "")};
  }

  function pullPanel({merged,groups,open,direct},mainOnly) {
    const selected = groups.find(([key]) => key === group);
    const view = mainOnly ? "recent" : tab;
    const staleCount = open.filter(stale).length;
    const tabs = [["staging","Staging",open.length-direct.length],["direct","Into main",direct.length],["recent","Recent merges",merged.length]];
    const controls = tabs.map(([key,name,count]) =>
      `<button data-tab="${key}" aria-pressed="${key === tab}">${name} <b>${!data.pulls && key !== "recent" ? "—":count}</b></button>`).join("");
    let head = mainOnly ? '<h2>Recent merges into main</h2><button data-metal="open">Metal history</button>'  : `<div class="flightTabs">${controls}</div>`;
    let rows, note = !data.pulls ? "PR cache unavailable" : "PR cache · "+staleCount+" stale";
    if (view === "recent") {
      rows = merged.map(mergeRow);
      note = data.revisions.length ? "Local main · first-parent history" : "Local history unavailable · PR cache only";
    } else if (view === "direct") rows = direct.map(prRow);
    else if (selected) {
      head = '<button data-back="groups">← Staging</button><h2>Staged PRs · '+selected[1].length+'</h2>';
      rows = selected[1].map(prRow);
    } else {
      rows = groups.map(([key,items]) => {
        const drafts = items.filter(p => p.draft === "1").length;
        const regular = items.filter(p => p.draft === "0").length;
        const unknown = items.length-drafts-regular;
        const outdated = items.filter(stale).length;
        const stats = [drafts && drafts+" draft"+(drafts === 1 ? "" : "s"), regular && regular+" non-draft",unknown && unknown+" unknown"];
        const title = key.replace(/^(epic|staging)\/(\d+-)?/,"").replaceAll("-"," ").replace(/^./,c => c.toUpperCase());
        return `<button class="flightRow flightGroup" data-group="${esc(key)}" title="${esc(key)}">
          <b>${esc(title)}</b><i><i style="width:${items.length/groups[0][1].length*100}%"></i></i>
          <strong>${items.length}</strong><span class="dim">${stats.filter(Boolean).join(" · ")}${outdated ? ' · <b class="warn">'+outdated+' stale</b>' : ""}</span></button>`;
      });
    }
    return {head,rows,note,blank:empty(!data.pulls ? "PR cache unavailable" : "No matching records in local data")};
  }

  // Measure the real wrapped rows at the final card width. An unusually long
  // record gets continuation pages, keeping its action on the first fragment.
  function paginate(card, content, key, target) {
    const body = card.querySelector(".flightBody"), controls = card.querySelector(".flightPages");
    if (!content.rows.length) { body.innerHTML = content.blank; return; }
    controls.innerHTML = '<button data-page="-1">Previous</button><span aria-live="polite">1 / 1</span><button data-page="1">Next</button>';
    body.innerHTML = content.rows.join("");
    const height = body.getBoundingClientRect().height-1;
    const batches = [[]];
    let used = 0, index = pages.get(key) || 0;
    function place(row, size) {
      if (used && used+size > height) { batches.push([]); used = 0; }
      batches.at(-1).push(row);
      used += size;
    }
    const measured = [...body.children].map(row => [row,row.getBoundingClientRect().height]);
    for (const [i,[row,size]] of measured.entries()) {
      if (size <= height) place(row,size);
      else {
        const text = Array.from(row.innerText.replace(/\s+/g," ").trim());
        let part = row.cloneNode(false);
        part.className = "flightRow continued";
        const action = row.querySelector("button")?.cloneNode(true);
        if (action) part.append(action);
        while (text.length) {
          const label = document.createElement("div");
          part.append(label);
          body.append(part);
          let low = 1, high = text.length;
          while (low < high) {
            const mid = Math.ceil((low+high)/2);
            label.textContent = text.slice(0,mid).join("");
            if (part.getBoundingClientRect().height <= height) low = mid;
            else high = mid-1;
          }
          label.textContent = text.splice(0,low).join("");
          place(part,part.getBoundingClientRect().height);
          part = document.createElement("div");
          part.className = "flightRow continued";
        }
      }
      if (i === target) index = batches.length-1;
    }
    index = Math.max(0,Math.min(batches.length-1,index));
    pages.set(key,index);
    card.dataset.pages = key;
    body.replaceChildren(...batches[index]);
    controls.children[0].disabled = index === 0;
    controls.children[1].textContent = (index+1)+" / "+batches.length;
    controls.children[2].disabled = index+1 === batches.length;
    if (batches.length === 1) controls.replaceChildren();
  }

  function render(focus, target) {
    if (panel.hidden || !data) return;
    const previous = panel.contains(document.activeElement) ? document.activeElement : null;
    const oldKey = previous?.dataset;
    const oldCard = previous?.closest("[data-card]")?.dataset.card;
    if (!data.configured) {
      panel.innerHTML = '<div class="flightCard whole">'+empty("No repository selected","Set the local flightRepository preference to owner/repository.")+'</div>';
      return;
    }
    const m = model();
    if (data.pulls && !m.groups.some(([key]) => key === group)) group = "";
    const active = section || (compact() ? "pulls" : "");
    panel.classList.toggle("focused",!!active);
    const sections = {main:"Main", colab:"Colab", pulls:"Pull requests"};
    let html = compact() ? '<div class="flightJump">'+Object.entries(sections).map(([key,label]) =>
      `<button data-expand="${key}" aria-pressed="${active === key}">${label}</button>`).join("")+'</div>' : "";
    const lists = {};
    for (const key in sections) {
      if (active && active !== key) continue;
      if (key === "main" && !active) { html += timeline(m); continue; }
      const content = key === "colab" ? colab(m.jobs) : key === "main" && metalDetail ? metalQueue(m) : pullPanel(m,key === "main");
      html += card(key,content.head,content.note);
      lists[key] = content;
    }
    panel.innerHTML = html;
    // Keep the rail to one line per label. Each stop opens its complete record.
    for (const label of panel.querySelectorAll(".flightStop span:first-of-type")) {
      const full = Array.from(label.textContent);
      const width = label.parentElement.clientWidth-12;
      let low = 0, high = full.length;
      if (label.offsetWidth <= width) continue;
      while (low < high) {
        const mid = Math.ceil((low+high)/2);
        label.textContent = full.slice(0,mid).join("")+"…";
        if (label.offsetWidth <= width) low = mid;
        else high = mid-1;
      }
      label.textContent = full.slice(0,low).join("")+"…";
    }
    for (const node of panel.querySelectorAll("[data-card]")) {
      const key = node.dataset.card;
      const stateKey = key === "main" && metalDetail ? "metal" : key === "pulls" ? tab+(tab === "staging" ? ":"+group : "") : key;
      paginate(node,lists[key],stateKey,key === "main" ? target : undefined);
    }
    const buttons = [...panel.querySelectorAll("button:not(:disabled)")];
    let next = focus && buttons.find(focus);
    if (!next && oldKey) {
      const sameCard = b => b.closest("[data-card]")?.dataset.card === oldCard;
      next = buttons.find(b => sameCard(b) && Object.keys(oldKey).every(k => b.dataset[k] === oldKey[k])) ||
        buttons.find(b => sameCard(b) && b.dataset.page) || buttons.find(sameCard);
    }
    if (focus || previous) (next || buttons[0])?.focus({preventScroll:true});
  }

  function back(groups) {
    if (groups) {
      const key = group;
      group = "";
      render(b => b.dataset.group === key);
    } else {
      section = "";
      metalDetail = false;
      render(b => b.dataset.expand === returnKey);
    }
  }
  panel.onclick = event => {
    const button = event.target.closest("button");
    if (!button) return;
    const d = button.dataset;
    if (d.link && event.isTrusted) send("flightLink",d.link);
    if (d.retry) return window.refreshFlight();
    if (d.metal) {
      metalDetail = d.metal === "open";
      render(b => b.dataset.metal);
    } else if (d.expand || d.revision) {
      metalDetail = false;
      section = returnKey = d.expand || "main";
      const target = d.revision && model().merged.findIndex(r => (r.sha || String(r.number)) === d.revision);
      render(b => b.dataset.back === "overview" || b.dataset.expand === section,target);
    } else if (d.back) back(d.back === "groups");
    else if (d.tab) { tab = d.tab; render(b => b.dataset.tab === tab); }
    else if (d.group) { group = d.group; render(b => b.dataset.back === "groups"); }
    else if (d.page) {
      const key = button.closest("[data-pages]").dataset.pages;
      pages.set(key,pages.get(key)+Number(d.page));
      render(b => b.dataset.page === d.page && b.closest("[data-pages]")?.dataset.pages === key);
    }
  };
  document.addEventListener("keydown",event => {
    if (panel.hidden || document.querySelector("dialog[open]") || event.metaKey || event.altKey || event.ctrlKey) return;
    const card = event.target.closest("[data-card]") || panel.querySelector("[data-card=pulls]") || panel.querySelector("[data-card]");
    if (event.key === "Escape") {
      if (metalDetail) { metalDetail = false; render(b => b.dataset.metal); }
      else if (card?.querySelector('[data-back="groups"]')) back(true);
      else if (section) back(false);
    }
    const delta = {ArrowLeft:-1,ArrowRight:1,PageUp:-1,PageDown:1}[event.key];
    if (delta) {
      event.preventDefault();
      card?.querySelector(`[data-page="${delta}"]:not(:disabled)`)?.click();
    }
  });
  new ResizeObserver(() => render()).observe(panel);
  // Expire records even if the next native refresh is delayed.
  let expiry;
  function scheduleExpiry() {
    clearTimeout(expiry);
    const current = now();
    const deadlines = data.jobs.filter(j => ["waiting","running"].includes(j.state) && j.updated)
      .map(j => j.updated+120);
    for (const place of data.line || []) deadlines.push(place.deadline);
    if (data.metal) deadlines.push(data.metal.updated+86400);
    const next = Math.min(...deadlines.filter(t => t >= current));
    if (Number.isFinite(next)) expiry = setTimeout(() => {
      render();
      scheduleExpiry();
    }, Math.min(2147483647,(next-current)*1000+10));
  }
  // Coalesce startup, full-screen and manual refreshes. A failed bridge
  // request leaves the tab usable and the next refresh can recover.
  let pending;
  window.refreshFlight = () => {
    if (panel.hidden) return;
    if (pending) return pending;
    let timeout;
    const deadline = new Promise((_,reject) => { timeout = setTimeout(reject,10000); });
    pending = Promise.race([deadline,Promise.resolve().then(() =>
      window.webkit.messageHandlers.flight.postMessage("read"))])
      .then(window.receiveFlight)
      .catch(() => {
        clearTimeout(expiry);
        data = undefined;
        $("flightTitle").textContent = "In Flight";
        panel.innerHTML = '<div class="flightCard whole"><div class="flightEmpty">Project data unavailable' +
          '<button class="accent" data-retry="true">Retry</button></div></div>';
      })
      .finally(() => { clearTimeout(timeout); pending = undefined; });
    return pending;
  };
  setInterval(window.refreshFlight,16000);
  window.receiveFlight = json => {
    data = JSON.parse(json);
    scheduleExpiry();
    $("flightTitle").innerHTML = esc(data.name || "In Flight")+'<span>Local snapshot · '+date(now())+'</span>';
    render();
  };
})();
