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


// Inspect only the requesting Innovacien tab and its current committed player frames.
function frameVideo(frames,courseUrl){
 const top=frames.find(f=>f.frameId===0);
 if(!top||top.url!==courseUrl)return {error:'CLASS_CHANGED'};
 const ids=new Set();
 for(const frame of frames){
   if(frame.frameId===0||frame.errorOccurred||frame.documentLifecycle&&frame.documentLifecycle!=='active')continue;
   try{
     const u=new URL(frame.url);
     if(u.protocol!=='https:'||!['www.youtube.com','youtube.com','www.youtube-nocookie.com','youtube-nocookie.com','m.youtube.com'].includes(u.hostname))continue;
     const match=u.pathname.match(/^\/embed\/([\w-]{11})\/?$/);
     if(match)ids.add(match[1]);
   }catch{}
 }
 return {ids:[...ids]};
}
// Some iframe players load the video after navigating to /embed/ without an ID.
// Ask only those frames for the normal YouTube player title link, never private APIs.
async function frameVideoWithUI(frames,courseUrl,tabId){
 const result=frameVideo(frames,courseUrl);
 if(result.error)return result;
 const pending=frames.filter(frame=>{
   if(frame.frameId===0||frame.errorOccurred||frame.documentLifecycle&&frame.documentLifecycle!=='active')return false;
   try{const u=new URL(frame.url);return u.protocol==='https:'&&['www.youtube.com','youtube.com','www.youtube-nocookie.com','youtube-nocookie.com','m.youtube.com'].includes(u.hostname)&&/^\/embed\/?$/.test(u.pathname);}catch{return false;}
 });
 if(!pending.length)return result;
 const ids=new Set(result.ids);
 let unresolved=0;
 for(const frame of pending){
   let r;
   try{r=await chrome.tabs.sendMessage(tabId,{type:'sic-embed-id'},{frameId:frame.frameId});}catch{}
   if(r?.url!==frame.url||!Array.isArray(r.ids)||!r.ids.length){unresolved++;continue;}
   if(r.ids.some(id=>typeof id!=='string'||!/^[-\w]{11}$/.test(id))){unresolved++;continue;}
   for(const id of r.ids)ids.add(id);
 }
 const latest=await chrome.webNavigation.getAllFrames({tabId});
 if(!latest?.some(f=>f.frameId===0&&f.url===courseUrl))return {error:'CLASS_CHANGED'};
 if(pending.some(f=>!latest.some(n=>n.frameId===f.frameId&&n.url===f.url&&(!f.documentId||n.documentId===f.documentId))))return {ids:[],unresolved:1};
 return {ids:[...ids],unresolved};
}
chrome.runtime.onMessage.addListener((m,s,reply)=>{
 const tabId=source(s);
 if(m?.type!=='sic-player-frames'||tabId===null||s.frameId!==0||m.url!==s.tab.url)return;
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
 async function tick(){
   if(applying||hasJobs()||exportBusy())return 'busy';
   applying=true;
   try{
     const tabs=await api.tabs.query({url:origin+'*'});
     const version=api.runtime.getManifest().version;
     // All open course contexts must explicitly report idle. Old/unreachable
     // contexts fail closed. Never reload the actual course page.
     for(const tab of tabs){
       if(!Number.isInteger(tab.id))return 'course-unreachable';
       const state=await requestTab(tab.id,{type:'sic-update-idle'});
       if(state?.version!==version||state?.idle!==true)return state?.version===version?'course-busy':'course-unreachable';
     }
     const latest=await api.tabs.query({url:origin+'*'});
     if(latest.length!==tabs.length||latest.some(t=>!tabs.some(old=>old.id===t.id&&old.url===t.url)))return 'course-changed';
     if(hasJobs()||exportBusy())return 'busy';
     const response=await api.runtime.sendNativeMessage(HOST,{op:'apply',version});
     if(response?.ok===true&&newer(response.version,version)){
       await Promise.all(tabs.map(tab=>requestTab(tab.id,{type:'sic-update-installed',version:response.version})));
       api.runtime.reload();
       return 'reloading';
     }
     return 'unchanged';
   }catch{return 'deferred';}
   finally{applying=false;}
 }
 function allowOperation(message,sender,reply){
   if(sender.id!==api.runtime.id||sender.frameId!==0||!sender.tab?.url?.startsWith(origin))return;
   if(message?.type==='sic-operation-start'){reply({ok:!applying});return;}
   if(message?.type==='sic-update-now'){
     void tick().then(status=>reply({status}),()=>reply({status:'deferred'}));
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
         const tab=await api.tabs.create({url:'https://www.youtube.com/watch?v='+t.id+'#sic-study='+token,active:!t.studyLocal});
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
     t.claimed=true;reply({ok:true,studyAI:t.studyAI,...(t.studyLocal?{studyLocal:true}:{}),...(t.persist?{persist:true}:{})});return;
   }
   if(!t.claimed){reply({ok:false});return;}
   if(m.type==='sic-study-done'){
     const segments=Number.isInteger(m.segments)&&m.segments>=4&&m.segments<=100000?m.segments:0;
     const gaps=Number.isInteger(m.gaps)&&m.gaps>=0&&m.gaps<=segments?m.gaps:0;
     if(t.persist){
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
           if(source.url!==t.route||tickets.get(m.token)!==t)throw Error('Changed class');
           const key='sic-library-v1:'+JSON.stringify([t.route,t.id]);
           const old=(await api.storage.local.get(key))[key];
           if(tickets.get(m.token)!==t)throw Error('Expired ticket');
           const record={route:t.route,id:t.id,rows,segments,gaps,savedAt:now(),revision:nonce(),schema:1};
           // Preserve other fields only for the same transcript; never reuse
           // AI output after the source has changed.
           if(old&&JSON.stringify(old.rows)===JSON.stringify(rows)){record.revision=old.revision||record.revision;record.notes=old.notes||[];record.questions=old.questions||[];}
           await api.storage.local.set({[key]:record});
           result={status:'stored',segments,gaps};
         }catch{result={status:'error',reason:'storage'};}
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
if(chrome.alarms&&chrome.runtime.sendNativeMessage){
 let updater;
 const study=createStudyLaunch(chrome,()=>crypto.randomUUID(),()=>!updater?.isApplying());
 updater=createLiveUpdater(chrome,()=>jobs.size>0||study.busy());
 study.start();updater.start();
}
