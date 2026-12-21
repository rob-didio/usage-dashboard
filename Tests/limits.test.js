const test = require("node:test");
const assert = require("node:assert/strict");
const { slots, binding, assignDefaults, resolve, countdown, quota } = require("../Web/limits.js");

function instance(driver, name, props = {}) {
  return { instanceId:driver, driver, displayName:name, state:"ready", usageLimits:{windows:[{}]}, ...props };
}
const codex = instance("codex", "Codex", {plan:"ChatGPT Business Premium Subscription",identity:"work"});
const ag = instance("antigravity","Antigravity");
const claude = instance("claudeAgent","Claude");
const fetchSlot = (id, providers, refs) => resolve(slots.find(s => s.id === id), providers, refs);

test("the three existing subscriptions stay separate", () => {
  const refs = {};
  const providers = [ag,codex,claude];
  assignDefaults(providers,refs);
  assert.deepEqual(refs,{"work-claude":binding(claude),"work-openai":binding(codex),"personal-google":binding(ag)});
  assert.equal(fetchSlot("work-google",providers,refs).issue,"Set up");
  assert.equal(fetchSlot("personal-openai",providers,refs).issue,"Set up");
});

test("T3 display names match new instances, preserving manual overrides", () => {
  const refs = {};
  const a = instance("antigravity","Work Antigravity",{instanceId:"ag2"});
  const b = instance("codex","Personal OpenAI",{instanceId:"c2",identity:"other"});
  const providers = [ag,codex,claude,a,b];
  assignDefaults(providers,refs);
  assert.equal(fetchSlot("work-google",providers,refs).provider,a);
  assert.equal(fetchSlot("personal-openai",providers,refs).provider,b);
  refs["work-google"] = null;
  assignDefaults(providers,refs);
  assert.equal(refs["work-google"],null);
});

test("a provider can't be counted twice and changing the login needs confirmation", () => {
  const refs = {};
  assignDefaults([codex, {...codex,displayName:"Personal",instanceId:"other"}],refs);
  assert.equal(refs["personal-openai"],undefined);
  assert.equal(fetchSlot("work-openai",[{...codex,identity:"changed"}],refs).issue,"Check login");
  assert.equal(fetchSlot("work-openai",[],refs).issue,"Source missing");
  assert.equal(fetchSlot("work-openai",[{...codex,usageLimits:null}],refs).issue,"No limits reported");
});

test("remaining and used are complementary, including time marker", () => {
  const w = {usedPercent:81, resetsAt:new Date(3600000).toISOString(),windowDurationMins:300};
  assert.equal(quota(w,false,0).percent,"19%");
  assert.equal(quota(w,false,0).pace,20);
  assert.equal(quota(w,true,0).percent,"81%");
  assert.equal(quota(w,true,0).pace,80);
  assert.equal(quota(w,false,0).tone,"low");
  assert.equal(quota({...w,usedPercent:100},false,0).tone,"empty");
  assert.equal(quota({...w,usedPercent:99.6},false,0).percent,"<1%");
});

test("expired limits never imply a refill, unknown resets stay unknown", () => {
  assert.equal(quota({usedPercent:100,resetsAt:new Date(0).toISOString()},false,1).percent,"—");
  const q = quota({usedPercent:0},false,1);
  assert.equal(q.time,null);
  assert.equal(q.pace,null);
  assert.equal(q.percent,"100%");
  assert.equal(countdown(12000),"12s");
  assert.equal(countdown(3660000),"1h 1m");
  assert.equal(countdown(90000000),"1d 1h");
});

test("personal sources are scoped to their Mac and CLI limits replace an unsupported ChatGPT connection", () => {
  const { changeSource, eligible } = require("../Web/limits.js");
  const state = { assignments: { "personal-google":binding(ag), "work-openai":binding(codex) } };
  changeSource(state, "laptop");
  const google = { ...ag, remote:true, instanceId:"personal/laptop/antigravity" };
  const unsupported = instance("codex","Codex",{
    remote:true, instanceId:"personal/laptop/codex", usageLimits:{windows:[], unavailable:{reason:"unsupported"}}
  });
  const providers = [claude, ag, codex, google, unsupported];
  const refs = state.assignments;
  const slot = slots.find(s => s.id === "personal-openai");
  const lookup = () => resolve(slot,providers,refs,"laptop");
  assignDefaults(providers,refs,"laptop");
  assert.deepEqual(refs["personal-google"],binding(google));
  assert.deepEqual(refs["work-openai"],binding(codex));
  assert.equal(lookup().issue,"Codex CLI needed");
  assert.equal(eligible(slot,codex,"laptop"),false);
  assert.equal(eligible(slots[1],unsupported,"laptop"),false);
  const personal = instance("codex","Personal OpenAI",{
    remote:true, instanceId:"personal/laptop/cli", identity:"personal", plan:"ChatGPT Plus"
  });
  providers.push(personal);
  assignDefaults(providers,refs,"laptop");
  assert.equal(lookup().provider,personal);
  assert.equal(resolve(slot,[codex],refs,"laptop",false).issue,"Linked data missing");
  changeSource(state,"");
  assert.equal(refs["personal-google"],undefined);
  assert.equal(refs["personal-openai"],undefined);
  assert.deepEqual(refs["work-openai"],binding(codex));
});

test("source ages and the second-by-second countdown use distinct timestamps", () => {
  const { readingAge, liveCountdown } = require("../Web/limits.js");
  assert.equal(readingAge(5000,7000),"Just now");
  assert.equal(readingAge(0,59000),"59s ago");
  assert.equal(readingAge(0,900000),"15m ago");
  assert.equal(readingAge(NaN,5000),"Time unknown");
  assert.equal(liveCountdown(90061000),"1d 01:01:01");
  assert.equal(liveCountdown(999),"00:00:01");
  assert.equal(liveCountdown(-100),"00:00:00");
});

test("custom sections can use local and linked accounts and lose only linked bindings when the source changes", () => {
  const { changeSource, eligible } = require("../Web/limits.js");
  const local = {id:"local", group:"section-1", driver:"claudeAgent"};
  const linked = {id:"linked", group:"section-2", driver:"codex"};
  const remote = {...codex, remote:true, instanceId:"personal/laptop/cli"};
  const assignments = {local:binding(claude), linked:binding(remote)};
  const settings = {slots:[local, linked], assignments, personalMac:"laptop"};
  assert.equal(eligible(linked,codex,"laptop"),true);
  assert.equal(resolve(linked,[remote],assignments,"laptop").provider,remote);
  assert.equal(resolve(linked,[],assignments,"laptop",false).issue,"Linked data missing");
  changeSource(settings,"desktop");
  assert.deepEqual(assignments,{local:binding(claude)});
});
