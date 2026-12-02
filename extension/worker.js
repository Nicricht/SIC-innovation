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
chrome.runtime.onMessage.addListener((m,s,reply)=>{
 const tabId=source(s);
 if(m?.type!=='sic-player-frames'||tabId===null||s.frameId!==0||m.url!==s.tab.url)return;
 (async()=>{
   try{
     const frames=await chrome.webNavigation.getAllFrames({tabId});
     reply(frameVideo(frames||[],m.url));
   }catch{reply({error:'FRAME_ACCESS_UNAVAILABLE'});}
 })();
 return true;
});
