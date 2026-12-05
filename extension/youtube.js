// Reads only the transcript exposed by YouTube's normal user interface.
(()=>{
'use strict';
const T=globalThis.SICTranscript;
let session=null;
// Read only the ordinary navigation links and visible player artwork.
// A title link can use a relative URL, mobile host, or youtu.be.
function publicPlayerId(raw,base,poster=false){
 try{
   const u=new URL(raw,base);
   if(u.protocol!=='https:'||u.username||u.password||u.port)return null;
   let id=null;
   if(['www.youtube.com','youtube.com','m.youtube.com','www.youtube-nocookie.com','youtube-nocookie.com'].includes(u.hostname)){
     if(u.pathname==='/watch')id=u.searchParams.get('v');
     else id=u.pathname.match(/^\/embed\/([\w-]{11})\/?$/)?.[1];
   }else if(u.hostname==='youtu.be')id=u.pathname.match(/^\/([\w-]{11})\/?$/)?.[1];
   else if(poster&&['i.ytimg.com','img.youtube.com'].includes(u.hostname))id=u.pathname.match(/^\/vi(?:_webp)?\/([\w-]{11})\//)?.[1];
   return /^[\w-]{11}$/.test(id||'')&&!['videoseries','live_stream'].includes(id)?id:null;
 }catch{return null;}
}
function embeddedIds(){
 const u=new URL(location.href);
 if(!/^\/embed(?:\/(?:videoseries|live_stream))?\/?$/.test(u.pathname))return [];
 const ids=new Set();
 for(const a of document.querySelectorAll('a.ytp-title-link[href],.ytp-title a[href],a.ytp-youtube-button[href],#movie_player a[href*="/watch?"],#movie_player a[href*="youtu.be/"]')){
   const id=publicPlayerId(a.href||a.getAttribute?.('href'),u.href);
   if(id)ids.add(id);
 }
 // Title links take precedence: artwork can briefly lag playlist changes.
 if(ids.size)return [...ids];
 for(const el of document.querySelectorAll('#movie_player .ytp-cued-thumbnail-overlay-image,#movie_player video[poster]')){
   if(!el.getAttribute)continue;
   if(el.closest?.('[hidden],[aria-hidden="true"]'))continue;
   const poster=el.getAttribute('poster');
   const style=el.style?.backgroundImage||'';
   for(const raw of [poster,...[...style.matchAll(/url\(["']?([^"')]+)["']?\)/g)].map(m=>m[1])]){
     if(!raw)continue;const id=publicPlayerId(raw,u.href,true);if(id)ids.add(id);
   }
 }
 return [...ids];
}
const visible=e=>!!e&&e.getBoundingClientRect().width>0&&e.getBoundingClientRect().height>0&&!e.closest('[hidden],[aria-hidden=true]');
const label=e=>(e.getAttribute('aria-label')||e.innerText||e.textContent||'').trim();
function rows(){
 return [...document.querySelectorAll('ytd-transcript-segment-renderer,yt-transcript-segment-view-model')].filter(e=>!e.closest('[hidden],[aria-hidden=true]')).map(e=>{
   const time=e.querySelector('.segment-timestamp,#segment-timestamp,.ytTranscriptSegmentViewModelTimestamp');
   const content=e.querySelector('.segment-text,#segment-text,.ytTranscriptSegmentViewModelSegmentText');
   return {node:e,sec:T.seconds(time?.textContent),text:content?.textContent?.trim()||''};
 }).filter(r=>r.sec!==null&&r.text);
}
function scrollBox(row){
 for(let p=row?.parentElement;p;p=p.parentElement){
   if(/auto|scroll/.test(getComputedStyle(p).overflowY)&&p.clientHeight>50&&p.scrollHeight>p.clientHeight+10)return p;
   if(p.tagName==='YTD-ENGAGEMENT-PANEL-SECTION-LIST-RENDERER')break;
 }
 return null;
}
function read(id,job){
 if(T.videoId(location.href)!==id)return {error:'VIDEO_MISMATCH'};
 const flex=document.querySelector('ytd-watch-flexy[video-id]');
 if(flex&&flex.getAttribute('video-id')!==id)return {pending:true};
 if(!session||session.job!==job)session={job,id,map:new Map(),stable:0,signature:'',opened:false,expanded:false,rewound:false};
 const v=document.querySelector('video.html5-main-video')||document.querySelector('video');
 // This tab was created by SIC solely to read the transcript.
 if(v&&!v.paused)v.pause();
 const list=rows();
 if(list.length){
   const box=scrollBox(list[0].node);
   if(box&&!session.rewound){session.rewound=true;box.scrollTop=0;return {pending:true};}
   const merged=T.merge(session.map,list);
   const duration=Number(v?.duration);
   const metrics=T.inspect(merged,duration);
   const atEnd=!box||box.scrollTop+box.clientHeight>=box.scrollHeight-6;
   const signature=merged.length+':'+merged.at(-1)?.sec+':'+metrics.chars+':'+atEnd;
   session.stable=signature===session.signature?session.stable+1:0;session.signature=signature;
   if(metrics.complete&&atEnd&&session.stable>=2){
     const text=merged.map(r=>r.text).join('\n');
     if(text.length>1000000)return {error:'TRANSCRIPT_TOO_LARGE'};
     return {videoId:id,text,segments:merged.length,duration,firstSec:metrics.first,lastSec:metrics.last};
   }
   if(box&&!atEnd)box.scrollTop+=Math.max(50,Math.floor(box.clientHeight*.60));
   return {pending:true,segments:merged.length};
 }
 const button=[...document.querySelectorAll('button,[role=button],tp-yt-paper-button')].find(e=>visible(e)&&/^(?:mostrar transcripci[oó]n|show transcript)$/i.test(label(e)));
 if(button&&!session.opened){session.opened=true;button.click();return {pending:true};}
 const more=document.querySelector('ytd-watch-metadata #expand,ytd-watch-metadata ytd-text-inline-expander #expand');
 if(more&&visible(more)&&!session.expanded){session.expanded=true;more.click();}
 return {pending:true};
}
chrome.runtime.onMessage.addListener((m,s,reply)=>{
 if(m?.type==='sic-embed-id'&&s.id===chrome.runtime.id){
   try{reply({url:location.href,ids:embeddedIds()});}catch{reply({url:location.href,ids:[]});}
   return;
 }
 if(m?.type!=='sic-read'||s.id!==chrome.runtime.id||!/^[-\w]{11}$/.test(m.id||'')||typeof m.job!=='string')return;
 try{reply(read(m.id,m.job));}catch{reply({error:'TRANSCRIPT_UI_ERROR'});}
});
})();
