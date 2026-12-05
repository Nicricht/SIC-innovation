// No private YouTube endpoints, no remote code, no external transcript service.
const wait=ms=>new Promise(r=>setTimeout(r,ms));
const jobs=new Map();
function source(s){
 try{const u=new URL(s.tab?.url||'');return s.id===chrome.runtime.id&&u.origin==='https://innovacien.com'&&u.pathname.startsWith('/cursos/')&&Number.isInteger(s.tab?.id)?s.tab.id:null;}catch{return null;}
}
async function closeJob(job){
 if(Number.isInteger(job.tab)){const id=job.tab;job.tab=null;try{await chrome.tabs.remove(id);}catch{}}
}
chrome.runtime.onMessage.addListener((m,s,reply)=>{
 const from=source(s);
 if(from===null)return;
 if(m?.type==='sic-transcript-cancel'){
   const job=jobs.get(from);
   if(job&&job.token===m.job){job.cancelled=true;void closeJob(job);}
   reply({ok:true});return;
 }
 if(m?.type!=='sic-transcript'||!/^[\w-]{11}$/.test(m.id||'')||typeof m.job!=='string'||m.job.length>100)return;
 if(jobs.has(from)){reply({error:'TRANSCRIPT_BUSY'});return;}
 const job={token:m.job,tab:null,cancelled:false};
 jobs.set(from,job);
 (async()=>{
   let response={error:'TRANSCRIPT_UNAVAILABLE'};
   try{
     const tab=await chrome.tabs.create({url:'https://www.youtube.com/watch?v='+m.id,active:false});
     job.tab=tab.id;
     if(!job.cancelled)try{await chrome.tabs.update(tab.id,{muted:true});}catch{}
     // Bounded polling. Every extension API call also refreshes the worker lifetime.
     for(let i=0;i<48&&!job.cancelled;i++){
       await wait(1000);
       if(job.cancelled)break;
       let r;try{r=await chrome.tabs.sendMessage(tab.id,{type:'sic-read',id:m.id,job:m.job});}catch{continue;}
       if(r?.error){response={error:r.error};break;}
       if(typeof r?.text==='string'){
         const valid=r.videoId===m.id&&r.text.length>=300&&r.text.length<=1000000&&Number.isInteger(r.segments)&&r.segments>=4&&Number.isFinite(r.duration)&&r.duration>0&&Number.isFinite(r.firstSec)&&Number.isFinite(r.lastSec)&&r.firstSec>=0&&r.lastSec<=r.duration+5;
         response=valid?r:{error:'TRANSCRIPT_INVALID'};
         break;
       }
     }
     if(job.cancelled)response={error:'TRANSCRIPT_CANCELLED'};
   }catch{response={error:'TRANSCRIPT_BROWSER_ERROR'};}
   finally{await closeJob(job);jobs.delete(from);reply(response);}
 })();
 return true;
});
chrome.tabs.onRemoved.addListener(id=>{
 const job=jobs.get(id);
 if(job){job.cancelled=true;void closeJob(job);}
});

chrome.runtime.onMessage.addListener((m,s,reply)=>{
  if(m?.type!=='sic-version'||!s.tab?.url?.startsWith('https://innovacien.com/cursos/'))return;
  (async()=>{try{const r=await fetch('https://raw.githubusercontent.com/Nicricht/SIC-innovation/dev/sic-asistente/extension/manifest.json',{cache:'no-store',credentials:'omit',redirect:'error',signal:AbortSignal.timeout(8000)});if(!r.ok)throw Error('HTTP '+r.status);const j=await r.json();reply({version:/^\d+\.\d+\.\d+$/.test(j.version)?j.version:null});}catch{reply({version:null});}})();return true;
});


// Inspect only the requesting Innovacien tab and its current player frames.
function playerFrame(frame){
 if(frame.frameId===0||frame.errorOccurred||frame.documentLifecycle&&frame.documentLifecycle!=='active')return null;
 try{
   const u=new URL(frame.url);
   if(u.protocol!=='https:'||u.username||u.password||u.port||!['www.youtube.com','youtube.com','www.youtube-nocookie.com','youtube-nocookie.com','m.youtube.com'].includes(u.hostname))return null;
   if(/^\/embed\/?$/.test(u.pathname)||/^\/embed\/(?:videoseries|live_stream)\/?$/.test(u.pathname))return {dynamic:true};
   const match=u.pathname.match(/^\/embed\/([\w-]{11})\/?$/);
   if(match)return {id:match[1]};
 }catch{}
 return null;
}
function frameVideo(frames,courseUrl){
 const top=frames.find(f=>f.frameId===0);
 if(!top||top.url!==courseUrl)return {error:'CLASS_CHANGED'};
 const ids=new Set();
 for(const frame of frames){const p=playerFrame(frame);if(p?.id)ids.add(p.id);}
 return {ids:[...ids]};
}
// Resolve dynamic embeds from the normal player links and rendered poster.
// Bind both frame identity and class route; no access to private endpoints.
async function frameVideoWithUI(frames,courseUrl,tabId){
 const result=frameVideo(frames,courseUrl);
 if(result.error)return result;
 const pending=frames.filter(frame=>playerFrame(frame)?.dynamic);
 if(!pending.length)return result;
 const ids=new Set(result.ids);
 let unresolved=0;
 const replies=await Promise.all(pending.map(async frame=>{
   try{return await chrome.tabs.sendMessage(tabId,{type:'sic-embed-id'},{frameId:frame.frameId});}catch{return null;}
 }));
 for(let i=0;i<pending.length;i++){
   const frame=pending[i],r=replies[i];
   if(r?.url!==frame.url||!Array.isArray(r.ids)||!r.ids.length||r.ids.some(id=>typeof id!=='string'||!/^[-\w]{11}$/.test(id))){unresolved++;continue;}
   for(const id of r.ids)ids.add(id);
 }
 const latest=await chrome.webNavigation.getAllFrames({tabId});
 if(!latest?.some(f=>f.frameId===0&&f.url===courseUrl))return {error:'CLASS_CHANGED'};
 const before=frames.filter(f=>playerFrame(f)),after=latest.filter(f=>playerFrame(f));
 if(before.length!==after.length||before.some(f=>!after.some(n=>n.frameId===f.frameId&&n.url===f.url&&(!f.documentId||n.documentId===f.documentId))))return {ids:[],unresolved:1};
 return {ids:[...ids],unresolved};
}
chrome.runtime.onMessage.addListener((m,s,reply)=>{
 if(m?.type!=='sic-player-frames'||s.id!==chrome.runtime.id||s.frameId!==0||!Number.isInteger(s.tab?.id))return;
 // sender.url describes the actual content-script document. tab.url can
 // temporarily lag SPA navigation; validate the committed frames separately.
 let senderUrl;
 try{senderUrl=new URL(s.url||s.tab.url);}catch{return;}
 if(senderUrl.origin!=='https://innovacien.com'||!senderUrl.pathname.startsWith('/cursos/'))return;
 if(m.url!==senderUrl.href){reply({error:'CLASS_CHANGED'});return;}
 const tabId=s.tab.id;
 (async()=>{
   try{
     const frames=await chrome.webNavigation.getAllFrames({tabId});
     reply(await frameVideoWithUI(frames||[],m.url,tabId));
   }catch{reply({error:'FRAME_ACCESS_UNAVAILABLE'});}
 })();
 return true;
});

// SIC live updater: the native host applies only a previously CI-verified local package.
// Never reload a course tab or allow a new SIC operation during the short apply window.
function createLiveUpdater(api, hasJobs){
 let applying=false;
 const exports=new Map();
 function exportBusy(){for(const [id,until] of exports)if(until<=Date.now())exports.delete(id);return exports.size>0;}
 const HOST='com.nicricht.sic_updater';
 const ALARM='sic-live-update';
 const origin='https://innovacien.com/cursos/';
 function newer(a,b){
   if(!/^\d+\.\d+\.\d+$/.test(a||'')||!/^\d+\.\d+\.\d+$/.test(b||''))return false;
   const x=a.split('.').map(Number),y=b.split('.').map(Number);
   for(let i=0;i<3;i++){if(x[i]!==y[i])return x[i]>y[i];}
   return false;
 }
 async function requestTab(id,message){
   let timer;
   try{
     return await Promise.race([
       api.tabs.sendMessage(id,message,{frameId:0}),
       new Promise(resolve=>{timer=setTimeout(()=>resolve(null),1500);})
     ]);
   }catch{return null;}finally{clearTimeout(timer);}
 }
 async function tick(manual=false,onBlock=()=>{}){
   if(applying||hasJobs()||exportBusy())return 'busy';
   applying=true;
   try{
     const version=api.runtime.getManifest().version;
     let oldHost=false;
     if(manual){
       const check=await api.runtime.sendNativeMessage(HOST,{op:'check',version});
       oldHost=check?.error==='INVALID_REQUEST';
       if(!oldHost&&check?.ok!==true)return 'deferred';
       if(!oldHost&&check.status==='busy')return 'download-busy';
       if(!oldHost&&check.status==='deferred')return 'deferred';
       // Even an unchanged result may mean the browser is behind disk.
     }
     const tabs=await api.tabs.query({url:origin+'*'});
     // Chrome-discarded tabs have no running document. Verify the discard
     // state again before applying; loaded but unresponsive tabs fail closed.
     const live=tabs.filter(t=>t.discarded!==true);
     const states=await Promise.all(live.map(async tab=>{
       if(!Number.isInteger(tab.id))return {tab,state:null};
       let state=await requestTab(tab.id,{type:'sic-update-idle'});
       // Retry a missing response once, not a known busy or stale panel.
       if(!state)state=await requestTab(tab.id,{type:'sic-update-idle'});
       return {tab,state};
     }));
     const blocked=states.filter(({state})=>state?.version!==version||state?.idle!==true);
     if(blocked.length){
       const reasons=blocked.map(({tab,state})=>({id:tab.id,reason:!state?'no-response':state.version!==version?'stale':state.reason||'busy'})).filter(x=>Number.isInteger(x.id));
       onBlock(reasons);
       return blocked.some(({state})=>state?.version!==version)?'course-unreachable':'course-busy';
     }
     const latest=await api.tabs.query({url:origin+'*'});
     if(latest.length!==tabs.length||latest.some(t=>!tabs.some(old=>old.id===t.id&&old.url===t.url&&(old.discarded===true)===(t.discarded===true))))return 'course-changed';
     if(hasJobs()||exportBusy())return 'busy';
     const response=await api.runtime.sendNativeMessage(HOST,{op:'apply',version});
     if(response?.ok===true&&newer(response.version,version)){
       await Promise.all(live.map(tab=>requestTab(tab.id,{type:'sic-update-installed',version:response.version})));
       api.runtime.reload();
       return 'reloading';
     }
     if(response?.error==='BUSY')return 'download-busy';
     if(manual&&oldHost)return 'host-outdated';
     return 'unchanged';
   }catch{return 'deferred';}
   finally{applying=false;}
 }
 function allowOperation(message,sender,reply){
   if(sender.id!==api.runtime.id||sender.frameId!==0||!sender.tab?.url?.startsWith(origin))return;
   if(message?.type==='sic-operation-start'){reply({ok:!applying});return;}
   if(message?.type==='sic-update-now'){
     let blockers=[];
     void tick(true,items=>{blockers=items;}).then(status=>reply({status,blockers}),()=>reply({status:'deferred'}));
     return true;
   }
   if(message?.type==='sic-update-focus'&&Number.isInteger(message.tabId)){
     // Explicit click only. Revalidate that the target is still a course tab.
     void (async()=>{
       try{
         const tabs=await api.tabs.query({url:origin+'*'});
         const target=tabs.find(t=>t.id===message.tabId&&t.url?.startsWith(origin));
         if(!target){reply({ok:false});return;}
         await api.tabs.update(target.id,{active:true});
         if(Number.isInteger(target.windowId)&&api.windows?.update)await api.windows.update(target.windowId,{focused:true});
         reply({ok:true});
       }catch{reply({ok:false});}
     })();
     return true;
   }
 }
 function guardStudyExport(message,sender,reply){
   if(sender.id!==api.runtime.id||sender.frameId!==0||!Number.isInteger(sender.tab?.id))return;
   let url;try{url=new URL(sender.url||sender.tab.url);}catch{return;}
   if(url.origin!=='https://www.youtube.com'||url.pathname!=='/watch')return;
   if(message?.type==='sic-study-export-begin'){
     if(applying||(exportBusy()&&exports.has(sender.tab.id))){reply({ok:false});return;}
     exports.set(sender.tab.id,Date.now()+15000);reply({ok:true});
   }else if(message?.type==='sic-study-export-end'){
     exports.delete(sender.tab.id);reply({ok:true});
   }
 }
 async function ensureAlarm(){
   try{if(!await api.alarms.get(ALARM))await api.alarms.create(ALARM,{periodInMinutes:1});}catch{}
 }
 function start(){
   api.runtime.onMessage.addListener(allowOperation);
   api.runtime.onMessage.addListener(guardStudyExport);
   api.tabs.onRemoved.addListener(id=>exports.delete(id));
   api.alarms.onAlarm.addListener(alarm=>{if(alarm.name===ALARM)void tick();});
   api.runtime.onStartup.addListener(()=>{void ensureAlarm();});
   api.runtime.onInstalled.addListener(()=>{void ensureAlarm();});
   void ensureAlarm();
 }
 return {tick,allowOperation,guardStudyExport,start,isApplying:()=>applying};
}

// Separate, user-initiated study workflow. Tickets are bound to the tab created
// by this extension, never to an arbitrary YouTube URL or quiz operation.
function createStudyLaunch(api, nonce, canStart, now=()=>Date.now()){
 const tickets=new Map(), outcomes=new Map();
 const validId=id=>typeof id==='string'&&/^[-\w]{11}$/.test(id);
 function prune(){for(const [key,t] of tickets)if(t.until<=now())tickets.delete(key);for(const [key,t] of outcomes)if(t.until<=now())outcomes.delete(key);}
 function busy(){prune();return tickets.size>0;}
 function from(sender){
   if(sender.id!==api.runtime.id||sender.frameId!==0||!Number.isInteger(sender.tab?.id))return null;
   try{return new URL(sender.url||sender.tab.url);}catch{return null;}
 }
 function handle(m,s,reply){
   const url=from(s);if(!url||url.protocol!=='https:')return;
   prune();
   if(m?.type==='sic-study-status'){
     if(url.origin!=='https://innovacien.com'||!url.pathname.startsWith('/cursos/'))return;
     const t=tickets.get(m.token),o=outcomes.get(m.token);
     if(t?.source===s.tab.id&&t.route===url.href){reply({status:'working'});return;}
     if(o?.source===s.tab.id&&o.route===url.href){const result={...o.result};delete o.result.studyText;reply(result);return;}
     reply({status:'unknown'});return;
   }
   if(m?.type==='sic-study-launch'){
     if(url.origin!=='https://innovacien.com'||!url.pathname.startsWith('/cursos/'))return;
     if(!validId(m.id)||!canStart()||[...tickets.values()].some(t=>t.source===s.tab.id)){reply({ok:false});return;}
     const token=nonce(),t={source:s.tab.id,route:url.href,tab:null,id:m.id,studyAI:m.studyAI===true,studyLocal:m.studyLocal===true,persist:m.persist===true,claimed:false,until:now()+120000};
     tickets.set(token,t);
     void (async()=>{
       try{
         const tab=await api.tabs.create({url:'https://www.youtube.com/watch?v='+t.id+(t.persist?'#sic-store=':'#sic-study=')+token,active:!t.studyLocal});
         if(!Number.isInteger(tab.id))throw Error('No tab');
         t.tab=tab.id;reply({ok:true,token});
       }catch{tickets.delete(token);reply({ok:false});}
     })();
     return true;
   }
   if(!['sic-study-claim','sic-study-ping','sic-study-done'].includes(m?.type)||url.origin!=='https://www.youtube.com'||url.pathname!=='/watch')return;
   const t=tickets.get(m.token);
   if(!t||t.tab!==s.tab.id||t.id!==url.searchParams.get('v')||t.id!==m.id){reply({ok:false});return;}
   if(m.type==='sic-study-claim'){
     if(t.claimed){reply({ok:false});return;}
     // A persistent ticket is never handed to the old TXT-only exporter.
     if(t.persist&&(m.protocol!==2||url.hash!=='#sic-store='+m.token)){
       outcomes.set(m.token,{source:t.source,route:t.route,result:{status:'error',reason:'exporter-version'},until:now()+120000});
       tickets.delete(m.token);reply({ok:false});return;
     }
     t.claimed=true;reply({ok:true,studyAI:t.studyAI,...(t.studyLocal?{studyLocal:true}:{}),...(t.persist?{persist:true}:{})});return;
   }
   if(!t.claimed){reply({ok:false});return;}
   if(m.type==='sic-study-done'){
     const segments=Number.isInteger(m.segments)&&m.segments>=4&&m.segments<=100000?m.segments:0;
     const gaps=Number.isInteger(m.gaps)&&m.gaps>=0&&m.gaps<=segments?m.gaps:0;
     if(t.persist){
       if(m.saved!==true){
         const reason=['capture','identity','ticket','update','storage','exporter-version'].includes(m.reason)?m.reason:'capture';
         outcomes.set(m.token,{source:t.source,route:t.route,result:{status:'error',reason},until:now()+120000});
         tickets.delete(m.token);reply({ok:true});return;
       }
       if(t.saving){reply({ok:false});return;}
       t.saving=true;
       void (async()=>{
         let result={status:'error'};
         try{
           const rows=m.rows;
           if(m.saved!==true||!segments||!Array.isArray(rows)||rows.length!==segments)throw Error('Invalid transcript');
           let size=0,prev=-1;
           for(const row of rows){
             if(!row||!Number.isInteger(row.sec)||row.sec<prev||row.sec<0||typeof row.text!=='string'||!row.text.trim())throw Error('Invalid row');
             prev=row.sec;size+=row.text.length+1;
             if(size>1000001)throw Error('Transcript too large');
           }
           const source=await api.tabs.get(t.source);
           if(source.url!==t.route||tickets.get(m.token)!==t){result={status:'error',reason:'identity'};throw Error('Changed class');}
           const key='sic-library-v1:'+JSON.stringify([t.route,t.id]);
           const old=(await api.storage.local.get(key))[key];
           if(tickets.get(m.token)!==t)throw Error('Expired ticket');
           const record={route:t.route,id:t.id,rows,segments,gaps,savedAt:now(),revision:nonce(),schema:1};
           // Preserve other fields only for the same transcript; never reuse
           // AI output after the source has changed.
           if(old&&JSON.stringify(old.rows)===JSON.stringify(rows)){record.revision=old.revision||record.revision;record.notes=old.notes||[];record.questions=old.questions||[];}
           await api.storage.local.set({[key]:record});
           const confirmed=(await api.storage.local.get(key))[key];
           if(confirmed?.revision!==record.revision||confirmed.segments!==segments||confirmed.gaps!==gaps||
              JSON.stringify(confirmed.rows)!==JSON.stringify(rows))throw Error('Storage verification failed');
           result={status:'stored',segments,gaps};
         }catch{if(!result.reason)result={status:'error',reason:'storage'};}
         outcomes.set(m.token,{source:t.source,route:t.route,result,until:now()+120000});
         tickets.delete(m.token);reply({ok:result.status==='stored'});
       })();
       return true;
     }
     const result=m.requested===true&&segments?{status:'requested',segments,gaps}:{status:'error'};
     if((t.studyAI||t.studyLocal)&&result.status==='requested'&&typeof m.studyText==='string'&&m.studyText.length>=300&&m.studyText.length<=192000)result.studyText=m.studyText;
     outcomes.set(m.token,{source:t.source,route:t.route,result,until:now()+120000});
     tickets.delete(m.token);
   }
   reply({ok:true});
 }
 function start(){
   api.runtime.onMessage.addListener(handle);
   api.tabs.onRemoved.addListener(id=>{for(const [key,t] of tickets)if(t.tab===id){outcomes.set(key,{source:t.source,route:t.route,result:{status:'closed'},until:now()+120000});tickets.delete(key);}});
 }
 return {busy,handle,start};
}

 // Local budget for study requests only. Rolling windows and a durable lease
 // survive worker suspension, browser reload and multiple course tabs.
 function createGroqQuota(api,nonce,now=()=>Date.now()){
   const key='sic-groq-budget-v1',minute=60000,day=86400000,lease=180000;
   const limits={tpm:6400,tpd:160000,rpm:24,rpd:800};
   let queue=Promise.resolve();
   const serialize=fn=>{const next=queue.then(fn,fn);queue=next.catch(()=>{});return next;};
   const fresh=()=>({schema:1,events:[],pending:null,cooldown:0});
   async function load(){
     const stored=(await api.storage.local.get(key))[key];
     if(stored!==undefined&&(!stored||stored.schema!==1||!Array.isArray(stored.events)))throw Error('Invalid local quota');
     const s=stored||fresh(),t=now();
     // If a worker/browser disappeared during a call, conservatively charge
     // the full reservation. Do not silently release unknown usage.
     if(s.pending&&s.pending.until<=t){
       s.events.push({at:s.pending.until,tokens:s.pending.reserved,measured:false});
       s.pending=null;
     }
     s.events=s.events.filter(e=>e.at>t-day);
     return s;
   }
   const save=s=>api.storage.local.set({[key]:s});
   function snapshot(s){
     const t=now(),last=s.events.filter(e=>e.at>t-minute);
     const sum=rows=>rows.reduce((n,e)=>n+e.tokens,0);
     const pending=s.pending?.reserved||0;
     return {limits:{...limits},minute:{tokens:sum(last)+pending,requests:last.length+(s.pending?1:0)},day:{tokens:sum(s.events)+pending,requests:s.events.length+(s.pending?1:0),measuredTokens:sum(s.events.filter(e=>e.measured)),estimatedTokens:sum(s.events.filter(e=>!e.measured))+pending},active:!!s.pending,retryAfter:Math.max(0,Math.ceil((s.cooldown-t)/1000))};
   }
   function reserve(tab,inputBytes,outputCap){
     return serialize(async()=>{
       if(!Number.isInteger(inputBytes)||inputBytes<1||inputBytes>16000||!Number.isInteger(outputCap)||outputCap<256||outputCap>2000)return {ok:false,reason:'invalid'};
       // UTF-8 bytes plus overhead is deliberately conservative, not a
       // tokenizer measurement. Completion cap includes reasoning tokens.
       const reserved=inputBytes+128+outputCap,s=await load(),t=now(),stats=snapshot(s);
       if(reserved>limits.tpm)return {ok:false,reason:'context',stats};
       if(s.pending)return {ok:false,reason:'busy',stats};
       if(s.cooldown>t)return {ok:false,reason:'cooldown',stats};
       if(stats.day.requests>=limits.rpd||stats.day.tokens+reserved>limits.tpd)return {ok:false,reason:'day',stats};
       if(stats.minute.requests>=limits.rpm||stats.minute.tokens+reserved>limits.tpm)return {ok:false,reason:'minute',stats};
       const token=nonce();s.pending={token,tab,reserved,until:t+lease};
       await save(s);return {ok:true,token,reserved,stats:snapshot(s)};
     });
   }
   function settle(tab,token,usage,status){
     return serialize(async()=>{
       const s=await load(),p=s.pending;
       if(!p||p.tab!==tab||p.token!==token)return {ok:false};
       const measured=usage&&Number.isInteger(usage.total_tokens)&&usage.total_tokens>=0&&usage.total_tokens<=1000000;
       s.events.push({at:now(),tokens:measured?usage.total_tokens:p.reserved,measured:!!measured});
       s.pending=null;
       // Do not retry a provider rejection. Respect a conservative pause
       // even when the older local bridge does not expose Retry-After.
       if(status===429)s.cooldown=Math.max(s.cooldown,now()+minute);
       await save(s);return {ok:true,stats:snapshot(s)};
     });
   }
   function stats(){return serialize(async()=>{const s=await load();await save(s);return {ok:true,stats:snapshot(s)};});}
   function handle(m,s,reply){
     if(!['sic-groq-reserve','sic-groq-settle','sic-groq-stats'].includes(m?.type))return;
     if(s.id!==api.runtime.id||s.frameId!==0||!Number.isInteger(s.tab?.id))return;
     try{const u=new URL(s.url||s.tab.url);if(u.origin!=='https://innovacien.com'||!u.pathname.startsWith('/cursos/'))return;}catch{return;}
     const tab=s.tab.id;
     const result=m.type==='sic-groq-reserve'?reserve(tab,m.inputBytes,m.outputCap):m.type==='sic-groq-settle'?settle(tab,m.token,m.usage,m.status):stats();
     void result.then(reply,()=>reply({ok:false,reason:'storage'}));return true;
   }
   return {reserve,settle,stats,handle,start:()=>api.runtime.onMessage.addListener(handle)};
 }

function createBridgeStarter(api,isApplying=()=>false){
  return (m,s,reply)=>{
    if(m?.type!=='sic-bridge-start')return;
    if(s.id!==api.runtime.id||s.frameId!==0||!Number.isInteger(s.tab?.id))return;
    try{const u=new URL(s.url||s.tab.url);if(u.origin!=='https://innovacien.com'||!u.pathname.startsWith('/cursos/'))return;}catch{return;}
    if(Object.keys(m).length!==1||isApplying()){reply({ok:false,error:'BUSY'});return;}
    void api.runtime.sendNativeMessage('com.nicricht.sic_updater',{op:'bridge-start',version:api.runtime.getManifest().version})
      .then(r=>reply({ok:r?.ok===true,error:r?.error||null}),()=>reply({ok:false,error:'HOST_OUTDATED'}));
    return true;
  };
}
// Open exactly one fixed extension-owned page, never a caller-supplied URL.
function createSyntheticLabLauncher(api,isApplying=()=>false){
  let opening=null;
  return (m,s,reply)=>{
    if(m?.type!=='sic-open-synthetic-lab')return;
    if(s.id!==api.runtime.id||s.frameId!==0||!Number.isInteger(s.tab?.id))return;
    try{const u=new URL(s.url||s.tab.url);if(u.origin!=='https://innovacien.com'||!u.pathname.startsWith('/cursos/'))return;}catch{return;}
    if(Object.keys(m).length!==1||isApplying()){reply({ok:false});return;}
    if(!opening){
      opening=api.tabs.create({url:api.runtime.getURL('lab/index.html'),active:true})
        .then(tab=>({ok:Number.isInteger(tab.id)}),()=>({ok:false}))
        .finally(()=>{opening=null;});
    }
    void opening.then(reply);return true;
  };
}
if(chrome.alarms&&chrome.runtime.sendNativeMessage){
 let updater;
 const study=createStudyLaunch(chrome,()=>crypto.randomUUID(),()=>!updater?.isApplying());
 updater=createLiveUpdater(chrome,()=>jobs.size>0||study.busy());
 const groqQuota=createGroqQuota(chrome,()=>crypto.randomUUID());
 study.start();groqQuota.start();updater.start();
 chrome.runtime.onMessage.addListener(createBridgeStarter(chrome,()=>updater.isApplying()));
 chrome.runtime.onMessage.addListener(createSyntheticLabLauncher(chrome,()=>updater.isApplying()));
}
