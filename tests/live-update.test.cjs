const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync('extension/worker.js','utf8');
const start=source.indexOf('function createLiveUpdater(');
const end=source.indexOf('\nif(chrome.alarms',start);
assert.ok(start>=0&&end>start);
const ctx=vm.createContext({URL,setTimeout,clearTimeout});
vm.runInContext(source.slice(start,end),ctx);
(async()=>{
 let tabs=[],jobs=false,calls=0,reloads=0,reply={ok:true,version:'0.4.16'},release;
 let state={version:'0.4.15',idle:true},notified=[],unreachable=false,change=false,checks=0,checkReply={ok:true,status:'staged'};
 const api={tabs:{query:async()=>tabs,sendMessage:async(id,m,opts)=>{
   assert.equal(opts.frameId,0);
   if(m.type==='sic-update-installed'){notified.push([id,m.version]);return {ok:true};}
   if(unreachable)throw Error('no receiver');
   if(change)tabs=[...tabs,{id:99,url:'https://innovacien.com/cursos/new'}];
   return state;
 }},runtime:{id:'id',getManifest:()=>({version:'0.4.15'}),sendNativeMessage:async(host,req)=>{
   assert.equal(host,'com.nicricht.sic_updater');assert.equal(req.version,'0.4.15');
   if(req.op==='check'){checks++;return checkReply;}
   calls++;assert.equal(req.op,'apply');
   return release?await new Promise(r=>{release=r;}):reply;
 },reload:()=>{reloads++;}}};
 const u=ctx.createLiveUpdater(api,()=>jobs);
 const sender={id:'id',frameId:0,tab:{id:1,url:'https://innovacien.com/cursos/test'}};
 tabs=[sender.tab];state.idle=false;assert.equal(await u.tick(),'course-busy');assert.equal(calls,0);
 state.idle=true;state.version='0.4.14';assert.equal(await u.tick(),'course-unreachable');assert.equal(calls,0);
 state.version='0.4.15';unreachable=true;assert.equal(await u.tick(),'course-unreachable');assert.equal(calls,0);unreachable=false;
 change=true;assert.equal(await u.tick(),'course-changed');assert.equal(calls,0);change=false;tabs=[sender.tab];
 jobs=true;assert.equal(await u.tick(),'busy');assert.equal(calls,0);jobs=false;
 const yt={id:'id',frameId:0,url:'https://www.youtube.com/watch?v=abcdefghijk',tab:{id:2}};
 let allowed;
 u.guardStudyExport({type:'sic-study-export-begin'},yt,r=>{allowed=r.ok;});assert.equal(allowed,true);
 assert.equal(await u.tick(),'busy');assert.equal(calls,0);
 u.guardStudyExport({type:'sic-study-export-end'},yt,()=>{});
 u.allowOperation({type:'sic-operation-start'},sender,r=>{allowed=r.ok;});assert.equal(allowed,true);
 reply={ok:true,version:'0.4.15'};assert.equal(await u.tick(),'unchanged');assert.equal(reloads,0);
 reply={ok:false,version:'0.4.16'};assert.equal(await u.tick(),'unchanged');assert.equal(reloads,0);
 let invalid=false;u.allowOperation({type:'sic-update-now'},{...sender,id:'other'},()=>{invalid=true;});assert.equal(invalid,false);
 reply={ok:true,version:'0.4.15'};
 assert.equal(await new Promise(resolve=>{assert.equal(u.allowOperation({type:'sic-update-now'},sender,r=>resolve(r.status)),true);}), 'unchanged');
 assert.equal(checks,1);
 state.idle=false;assert.equal(await u.tick(true),'course-busy');assert.equal(checks,2);state.idle=true;
 checkReply={ok:false,error:'INVALID_REQUEST'};assert.equal(await u.tick(true),'host-outdated');
 checkReply={ok:true,status:'busy'};const previous=calls;assert.equal(await u.tick(true),'download-busy');assert.equal(calls,previous);
 checkReply={ok:true,status:'staged'};
 reply={ok:true,version:'0.4.16'};release=true;const running=u.tick();
 for(let i=0;i<30&&typeof release!=='function';i++)await Promise.resolve();
 assert.equal(typeof release,'function');
 u.allowOperation({type:'sic-operation-start'},sender,r=>{allowed=r.ok;});assert.equal(allowed,false);
 u.guardStudyExport({type:'sic-study-export-begin'},yt,r=>{allowed=r.ok;});assert.equal(allowed,false);
 assert.equal(await u.tick(),'busy');release(reply);
 assert.equal(await running,'reloading');assert.equal(reloads,1);assert.deepEqual(notified,[[1,'0.4.16']]);
 console.log('Live update tests: idle course, stale/unknown context, changed tab, study export, manual request and extension-only reload OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
