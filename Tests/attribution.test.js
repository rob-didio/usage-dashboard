const test = require("node:test");
const assert = require("node:assert/strict");
const { breakdown } = require("../Web/attribution.js");

const p = {instanceId:"codex",usageLimits:{checkedAt:"now"}};
const w = {id:"primary",usedPercent:50,resetsAt:"next"};
const report = {instance:"codex", id:"primary", checked:"now", reset:"next",
  threads:[["Alpha",40,2],["Beta",20,6],["Gamma",5,1],["Delta",10,7],["Epsilon",25,4]]
    .map(([title,tokens,cost]) => ({title,tokens,cost}))};

test("top three and Other use all eligible threads, independently in each mode", () => {
  const token = breakdown(p,w,[report],false);
  assert.deepEqual(token.parts.map(t => [t.title,t.value]),[["Alpha",40],["Epsilon",25],["Beta",20],["Other",15]]);
  assert.equal(token.parts[3].count,2);
  const cost = breakdown(p,w,[report],true);
  assert.deepEqual(cost.parts.map(t => [t.title,t.value]),[["Delta",7],["Beta",6],["Epsilon",4],["Other",3]]);
  assert.ok(Math.abs(cost.parts.reduce((a,t)=>a+t.fraction,0) - 1) < 1e-12);
  assert.equal(cost.priced,true);
});

test("use one unit for missing prices and omit empty remainder", () => {
  const result = breakdown(p,w,[{...report,threads:[report.threads[0],{title:"Unknown",tokens:60}]}],true);
  assert.equal(result.priced,false);
  assert.deepEqual(result.parts.map(t=>t.fraction),[.6,.4]);
});

test("never transfer local shares to other instances, remote accounts, or different checks", () => {
  for (const changes of [{checked:"old"},{reset:"old"},{instance:"codex_2"},{id:"different"},{threads:[]}]) {
    assert.equal(breakdown(p,w,[{...report,...changes}],true),null);
  }
  assert.equal(breakdown({...p,remote:true},w,[report],false),null);
  assert.equal(breakdown(p,{...w,usedPercent:0},[report],false),null);
});

test("personal windows accept only the same environment and provider", () => {
  const remote = {...p, remote:true,instanceId:"personal/mac/codex"};
  const source = {...report,instance:remote.instanceId};
  assert.equal(breakdown(remote,w,[report],false),null);
  assert.equal(breakdown(remote,w,[{...source,instance:"personal/other/codex"}],false),null);
  assert.equal(breakdown(remote,w,[source],true).parts.length,4);
});
