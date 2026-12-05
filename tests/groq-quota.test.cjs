'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('extension/worker.js','utf8');
const start=source.indexOf('function createGroqQuota('),end=source.indexOf('\nif(chrome.alarms',start);
assert.ok(start>=0&&end>start);
const ctx=vm.createContext({URL});vm.runInContext(source.slice(start,end),ctx);
(async()=>{
 let time=100000000,seq=0;const memory={};
 const api={storage:{local:{get:async k=>memory[k]===undefined?{}:{[k]:structuredClone(memory[k])},set:async data=>Object.assign(memory,structuredClone(data))}}};
 const make=()=>ctx.createGroqQuota(api,()=>String(++seq),()=>time);
 let q=make();
 assert.equal((await q.reserve(1,6000,1500)).reason,'context');
 const [a,b]=await Promise.all([q.reserve(1,3000,1500),q.reserve(2,3000,1500)]);
 assert.equal(a.ok,true);assert.equal(b.reason,'busy');
 assert.equal((await q.settle(2,a.token,{total_tokens:200},200)).ok,false);
 // Worker restart retains the active reservation and subsequent real usage.
 q=make();assert.equal((await q.reserve(2,100,256)).reason,'busy');
 await q.settle(1,a.token,{total_tokens:3000},200);
 assert.equal((await q.stats()).stats.day.measuredTokens,3000);
 assert.equal((await q.reserve(1,3000,1500)).reason,'minute');
 time+=60001;
 const c=await q.reserve(1,3000,1500);assert.equal(c.ok,true);
 await q.settle(1,c.token,null,429);
 assert.equal((await q.stats()).stats.day.estimatedTokens,4628);
 assert.equal((await q.reserve(1,10,256)).reason,'cooldown');
 time+=60001;
 const d=await q.reserve(1,1000,1500);assert.equal(d.ok,true);
 time+=180001;q=make();
 const expired=(await q.stats()).stats;
 assert.equal(expired.active,false);assert.equal(expired.day.estimatedTokens,7256);
 // Accumulate the rolling daily budget, allowing minute windows to expire.
 for(let i=0;i<24;i++){
   time+=60001;const n=await q.reserve(1,4600,1500);assert.equal(n.ok,true);await q.settle(1,n.token,{total_tokens:6200},200);
 }
 time+=60001;assert.equal((await q.reserve(1,4600,1500)).reason,'day');
 time+=86400001;assert.equal((await q.stats()).stats.day.tokens,0);
 // Persistence failure must prevent a provider call from being authorized.
 const broken=ctx.createGroqQuota({storage:{local:{get:async()=>({}),set:async()=>{throw Error('disk');}}}},()=> 'x',()=>time);
 await assert.rejects(broken.reserve(1,100,256),/disk/);
 console.log('Groq quota: concurrency, durable reservations, actual/estimated usage, minute/day limits, 429 and fail-closed storage checks passed');
})().catch(e=>{console.error(e);process.exitCode=1;});
