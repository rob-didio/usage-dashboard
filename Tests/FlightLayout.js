const find = selector => document.querySelector("#flight "+selector);
const click = selector => {
  const button = find(selector);
  if (!button) throw new Error("Missing "+selector+" at "+innerWidth);
  button.click();
};
const key = key => document.activeElement.dispatchEvent(new KeyboardEvent("keydown",{key,bubbles:true}));
function fits() {
  for (const node of document.querySelectorAll("header, #flight, #flight *")) {
    if (!node.clientWidth) continue;
    const b = node.getBoundingClientRect();
    if (node.scrollWidth > node.clientWidth+1 || node.scrollHeight > node.clientHeight+1 ||
        b.left < -1 || b.right > innerWidth+1 || b.bottom > innerHeight+1 || b.top < -1 ||
        ["scroll","auto"].includes(getComputedStyle(node).overflowY))
      throw new Error([innerWidth,innerHeight,node.className,node.tagName,node.clientHeight,node.scrollHeight,
        node.clientWidth,node.scrollWidth,b.bottom,node.textContent.slice(0,45)].join(" "));
  }
}
const now = Date.now()/1000;
const many = (n, make) => Array.from({length:n},(_,i) => make(i));
const long = "Unbroken".repeat(44);
const stamp = new Date().toISOString();
const pull = (number,base) => ({number:String(number),title:"Test "+number,base,head:"branch/"+number,
  stamp,state:"open",draft:"1",checks:"passing",decision:"review-required",pullKey:"link"+number});
function queueFixture() {
  const titles = ["Forest light","Water shading","Camera motion","Trail shadows","Distant terrain"];
  const presets = ["Scene tests","Render checks","Motion tests","Lighting tests","Geometry tests"];
  const jobs = titles.map((title,i) => ({run:"sample-"+i,resource:i ? "gpu":"cpu",preset:presets[i],
    state:i < 2 ? "running":"waiting",started:now-[960,420,240,180,60][i],commit:String(i+1).repeat(40)}));
  const pulls = titles.map((title,i) => ({...pull(10+i,"epic/1-landscape"),head:"feature/"+title.toLowerCase().replace(" ","-")}));
  const branches = Object.fromEntries(jobs.map((job,i) => [job.run,pulls[i].head]));
  const line = jobs.slice(2).map(j => ({run:j.run,deadline:now+300}));
  return {jobs,branches,line,pulls,poolAvailable:true};
}
if (typeof sampleMode !== "undefined" && sampleMode) {
  // Only generated examples appear in this capture.
  const sample = queueFixture();
  const groups = ["landscape","camera-tools","wildlife","mobile-controls","performance"];
  const recent = ["Lens controls","Snow tracks","Cloud shadows","Meadow lighting","Path markers"];
  sample.pulls.push(...many(10,i => pull(20+i,"epic/"+(i%5+1)+"-"+groups[i%5])),
    pull(31,"main"),pull(32,"main"),...recent.map((title,i)=>({...pull(50-i,"main"),title,state:"merged"})));
  document.getElementById("flightTab").click();
  await window.refreshFlight();
  window.receiveFlight(JSON.stringify({...sample,configured:true,name:"SAMPLE DATA",
    revisions:recent.map((_,i)=>({time:now-480*(i+1),sha:String(8-i).repeat(40),number:50-i,merge:true}))}));
  find("[data-back=overview]")?.click();
  fits();
  if (!find('[data-card="colab"]').textContent.includes("Queue 3")) throw new Error("Sample queue clipped");
  return;
}
const report = {configured:true,name:"Test project",
  revisions:many(24,i => ({sha:String(i).padStart(40,"a"),number:100+i,time:now-i*100,merge:true})),
  pulls:[...many(24,i=>pull(i+1,i === 0 ? "epic/1-test" : "branch/"+i)),
    ...many(18,i=>pull(30+i,"epic/"+i+"-group")), ...many(16,i=>pull(60+i,"main")),
    ...many(24,i=>({...pull(i+100,"main"),state:"merged"}))],
  jobs:many(22,i=>({run:"run-"+i,resource:"cpu",preset:"fixture",target:"Job "+i,started:now-900+i,
    updated:now-(i===21 ? 130 : 0),commit:"f".repeat(40),state:"waiting"})),
  metal:{updated:now,checked:"a".repeat(39)+"4",main:"f".repeat(40),
    items:many(18,i=>({id:"item"+i,title:"Check "+i,state:"running",detail:"Fixture label"}))}};
report.pulls[0].stamp = new Date(Date.now()-7200000).toISOString();
report.pulls[0].title = long+"<img>";
report.pulls[24].base = "epic/"+long;
report.pulls.at(-24).title = long;
report.jobs[0].target = long.slice(0,80);
report.metal.items[0].title = long.slice(0,140);
report.metal.items[0].detail = long.slice(0,140);
const update = () => window.receiveFlight(JSON.stringify(report));
document.getElementById("flightTab").click();
await window.refreshFlight();
update();
const compactView = !!find(".flightJump");
fits();
const card = name => '[data-card="'+name+'"] ';
function visit(name) {
  click('[data-expand="'+name+'"]');
  fits();
}
function overview() {
  if (compactView) visit("pulls");
  else click("[data-back=overview]");
  fits();
}
function all(name,selector,count) {
  const root = card(name), labels = [];
  while (find(root+'[data-page="-1"]:not(:disabled)')) click(root+'[data-page="-1"]');
  for (let i=0; i<100; i++) {
    fits();
    const node = find(root.trim());
    labels.push(...[...node.querySelectorAll(selector)].map(n=>n.dataset.link || n.dataset.group || n.textContent));
    const next = node.querySelector('[data-page="1"]:not(:disabled)');
    if (!next) break;
    next.focus();
    if (!i) key("ArrowRight"); else next.click();
    if (!i) {
      const current = find(root+".flightPages span").textContent;
      update();
      if (!current.startsWith("2 /") || find(root+".flightPages span").textContent !== current)
        throw new Error("Lost active page");
    }
  }
  if (new Set(labels).size !== count || labels.length !== count) throw new Error("Missing records "+name+" "+labels.length+"/"+count);
}
if (!compactView && !find(".flightRail").textContent.includes("#100")) throw new Error("Main tip");
visit("pulls");
while (find(card("pulls")+'[data-page="-1"]:not(:disabled)')) click(card("pulls")+'[data-page="-1"]');
if (find("img") || !find(".flightGroup").textContent.includes("24")) throw new Error("Nested grouping");
if (!find(".flightGroup").textContent.includes("1 stale")) throw new Error("Stale group metadata");
click(".flightGroup");
all("pulls","[data-link]",24);
key("Escape");
if (!find(".flightGroup")) throw new Error("Return to groups");
all("pulls",".flightGroup",19);
click("[data-tab=direct]");
all("pulls","[data-link]",16);
click("[data-tab=recent]");
all("pulls","[data-link]",24);
click("[data-tab=staging]");
overview();
if (document.querySelector("#flight").innerText.includes("Metal")) throw new Error("Metal in overview");
for (const name of ["colab","main"]) {
  visit(name);
  if (name === "colab" && !find(".flightHead").textContent.includes("21 waiting")) throw new Error("Stale waiting job counted");
  all(name,name === "main" ? "[data-link]" : ".flightRow",name === "main" ? 24 : 22);
  if (name === "main") {
    click("[data-metal=open]");
    all("main",".flightRow",19);
    click("[data-metal=close]");
  }
  overview();
}
const sample = queueFixture();
Object.assign(report,sample);
report.pulls = [];
// Deliberately reverse note order and wait ages. Only the line gives positions.
report.jobs.reverse();
report.jobs[0].started = now-800;
report.line.unshift({run:"expired",deadline:now-1});
report.jobs.push({run:"expired",preset:"Gone",state:"waiting",resource:"gpu"},
  {run:"extra",preset:"Other",state:"waiting",resource:"gpu",updated:now,started:now-70},
  ...[20,60].map(seconds=>({run:"cpu-"+seconds,preset:"Task",resource:"cpu",state:"waiting",started:now-seconds,updated:now})));
update();
visit("colab");
const queue = card("colab");
const readPage = () => [...document.querySelectorAll("#flight "+queue+".flightRow")].map(r=>r.textContent);
const labels = [];
while (find(queue+'[data-page="-1"]:not(:disabled)')) click(queue+'[data-page="-1"]');
for (let n=0;n<10;n++) {
  fits();
  labels.push(...readPage());
  if (!find(queue+'[data-page="1"]:not(:disabled)')) break;
  click(queue+'[data-page="1"]');
}
const expected = ["sample-0","sample-1","sample-2","sample-3","sample-4","extra","cpu-60","cpu-20"];
if (labels.length !== expected.length || !expected.every((id,i)=>labels[i].includes(id)) ||
    !labels[2].includes("Next") || !labels[3].includes("Queue 2") || !labels[4].includes("Queue 3") ||
    !labels[5].includes("Unranked wait") || !labels[2].includes("waiting"))
  throw new Error("Mixed queue order or wait time "+labels.join("|"));
delete report.line;
report.poolAvailable = false;
report.jobs = report.jobs.filter(j=>j.run === "extra");
update();
if (!find(queue+".flightFoot").textContent.includes("GPU queue unknown") || !readPage()[0].includes("Unranked wait"))
  throw new Error("Missing queue cannot establish position");
overview();
report.metal.updated -= 90000;
update();
visit("main");
click("[data-metal=open]");
if (!find(".flightHead").textContent.includes("Stale") || find(".flightBody .good")) throw new Error("Stale Metal");
overview();
window.receiveFlight(JSON.stringify({configured:true,revisions:[],jobs:[]}));
fits();
document.getElementById("reviewsTab").click();
if (!document.getElementById("flight").hidden) throw new Error("Switch to reviews");
document.getElementById("usageTab").click();
