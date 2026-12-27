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
