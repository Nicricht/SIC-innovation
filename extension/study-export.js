// Local study-only export. No network, course interaction, or assessment actions.
'use strict';
function collectStudyRows(doc) {
  const selector = 'transcript-segment-view-model, yt-transcript-segment-view-model, ytd-transcript-segment-renderer';
  const nodes = Array.from(doc.querySelectorAll(selector)).filter(node => !node.closest('[hidden],[aria-hidden="true"]') && !node.parentElement?.closest(selector));
  const rows = [], seen = new Set();
  let skipped = 0;
  for (const node of nodes) {
    const time = node.querySelector('.ytwTranscriptSegmentViewModelTimestamp,.ytTranscriptSegmentViewModelTimestamp,.segment-timestamp,#segment-timestamp')?.textContent?.trim();
    const caption = node.querySelector('span[role="text"],.segment-text,#segment-text,.ytTranscriptSegmentViewModelSegmentText')?.textContent?.trim();
    if (!time || !caption || !/^\d{1,4}:\d{2}(?::\d{2})?$/.test(time)) { skipped++; continue; }
    const parts = time.split(':').map(Number);
    if (parts.slice(1).some(n=>n>=60)) { skipped++; continue; }
    const sec = parts.reduce((n,p)=>n*60+p,0);
    const key = sec + '\n' + caption;
    if (!seen.has(key)) { seen.add(key); rows.push({sec,text:caption}); }
  }
  rows.sort((a,b)=>a.sec-b.sec);
  return {observed:nodes.length, skipped, rows, text:rows.map(r=>r.text).join('\n')};
}
function findTranscriptControl(doc) {
  const visible=e=>e.getBoundingClientRect().width>0&&e.getBoundingClientRect().height>0&&!e.closest('[hidden],[aria-hidden="true"]');
  const label=e=>(e.getAttribute('aria-label')||e.innerText||e.textContent||'').trim();
  return [...doc.querySelectorAll('button,[role="button"],tp-yt-paper-button')].find(e=>visible(e)&&/^(mostrar transcripci[oó]n|show transcript)$/i.test(label(e)))||null;
}
function coverageDetails(rows,duration){
  const tolerance=Math.min(120,Math.max(15,duration*.05));
  const chars=rows.reduce((n,r)=>n+r.text.length,0);
  const gaps=rows.slice(1).map((r,i)=>r.sec-rows[i].sec);
  const maxGap=gaps.reduce((n,g)=>Math.max(n,g),0);
  const endpoints=Number.isFinite(duration)&&duration>0&&rows.length>=4&&chars>=300&&rows[0].sec<=tolerance&&rows.at(-1).sec>=duration-tolerance&&rows.at(-1).sec<=duration+5;
  // Caption gaps can reflect silence or absent source captions. Keep all
  // available rows, flag gaps, and never label the result as complete.
  return {endpoints,maxGap,longGaps:gaps.filter(g=>g>Math.max(120,tolerance*2)).length};
}
function coverage(rows,duration){return coverageDetails(rows,duration).endpoints;}
function readDuration(doc){
  const video=doc.querySelector('video.html5-main-video,video');
  const d=Number(video?.duration);
  if(Number.isFinite(d)&&d>0)return d;
  const label=doc.querySelector('.ytp-time-duration')?.textContent?.trim()||'';
  if(!/^\d{1,4}:\d{2}(?::\d{2})?$/.test(label))return NaN;
  const p=label.split(':').map(Number);
  if(p.slice(1).some(n=>n>=60))return NaN;
  return p.reduce((n,x)=>n*60+x,0);
}
// The URL is authoritative for cancellation. YouTube's SPA can expose a stale,
// empty or not-yet-mounted player while the requested video is loading.
function studyTicket(hash){
  const m=String(hash).match(/^#sic-(store|study)=([a-f0-9-]{36})$/i);
  return m?{token:m[2],persist:m[1]==='store'}:null;
}
function videoState(href,playerId,expected){
  try{
    const u=new URL(href);
    if(u.origin!=='https://www.youtube.com'||u.pathname!=='/watch'||u.searchParams.get('v')!==expected)return 'changed';
    return playerId===expected?'ready':'loading';
  }catch{return 'changed';}
}
async function gatherStudy(doc,env){
  const FAST=150, SLOW=750, MAX_WAIT=75000;
  let expanded=false,opened=false,stable=0,signature='',rewound=false;
  let pendingScroll=null,spent=0,idle=0;
  const map=new Map();
  const pause=async ms=>{spent+=ms;await env.wait(ms);};
  for(let i=0;i<500&&spent<MAX_WAIT;i++){
    const state=await env.valid();
    if(state==='loading'){
      map.clear();stable=0;signature='';rewound=false;opened=false;expanded=false;pendingScroll=null;idle++;
      await pause(idle<8?FAST:SLOW);continue;
    }
    if(state!==true&&state!=='ready')throw Error('Cambió el video o venció la autorización.');
    const result=collectStudyRows(doc);
    if(result.rows.length){
      const node=doc.querySelector('transcript-segment-view-model,yt-transcript-segment-view-model,ytd-transcript-segment-renderer');
      const box=env.scrollBox(node);
      const localSig=JSON.stringify(result.rows);
      for(const row of result.rows)map.set(row.sec+'\n'+row.text,row);
      const rows=[...map.values()].sort((a,b)=>a.sec-b.sec);
      const text=rows.map(r=>r.text).join('\n');
      if(text.length>1000000)throw Error('Transcripción demasiado extensa.');
      const details=coverageDetails(rows,env.duration());
      const atEnd=!box||box.scrollTop+box.clientHeight>=box.scrollHeight-6;
      // After moving a virtualized list, allow delayed DOM changes before
      // moving again; never skip unseen windows by repeatedly scrolling stale rows.
      if(pendingScroll){
        if(localSig===pendingScroll.sig&&pendingScroll.waited<SLOW){
          pendingScroll.waited+=FAST;await pause(FAST);continue;
        }
        pendingScroll=null;stable=0;signature='';
      }
      // Fast path: the DOM already contains the whole visible transcript.
      // After a rewind, finish the forward traversal before claiming coverage.
      const complete=details.endpoints&&(!rewound||atEnd);
      const sig=JSON.stringify(rows);
      stable=sig===signature?stable+1:0;signature=sig;
      if(complete&&stable>=2)return {rows,text,details};
      if(!complete&&box&&!rewound){
        rewound=true;stable=0;signature='';
        pendingScroll={sig:localSig,waited:FAST};
        box.scrollTop=0;await pause(FAST);continue;
      }
      if(!complete&&box&&!atEnd){
        stable=0;signature='';
        pendingScroll={sig:localSig,waited:FAST};
        box.scrollTop+=Math.max(1,Math.floor(box.clientHeight*.85));
        await pause(FAST);continue;
      }
      await pause(complete?FAST:SLOW);continue;
    }
    const control=findTranscriptControl(doc);
    if(control&&!opened){control.click();opened=true;idle=0;}
    else if(!expanded){
      const more=doc.querySelector('ytd-watch-metadata #expand,ytd-watch-metadata ytd-text-inline-expander #expand');
      if(more&&more.getBoundingClientRect().width>0&&more.getBoundingClientRect().height>0){more.click();expanded=true;idle=0;}
    }
    idle++;await pause(idle<8?FAST:SLOW);
  }
  throw Error('No se obtuvo una transcripción con cobertura suficiente. No se descargó un TXT incompleto.');
}
if(typeof module==='object'&&module.exports) module.exports={collectStudyRows,findTranscriptControl,coverage,gatherStudy,videoState,coverageDetails,readDuration,studyTicket};
else if(location.hostname==='www.youtube.com'&&window===window.top){
  const button=document.createElement('button');
  button.textContent='SIC · Obtener transcripción TXT';
  button.style.cssText='position:fixed;bottom:18px;left:18px;z-index:2147483647;background:#26364c;color:white;border:1px solid #91abc8;border-radius:8px;padding:10px 14px;font:14px system-ui;cursor:pointer';
  let running=false,autoStarted=false;
  const wait=ms=>new Promise(r=>setTimeout(r,ms));
  const identity=id=>location.pathname==='/watch'&&new URL(location.href).searchParams.get('v')===id;
  async function exportNow(id,token=null,storeOnly=false){
    if(running||!/^[-\w]{11}$/.test(id||''))return;
    running=true;button.disabled=true;button.textContent='SIC · Buscando transcripción…';
    let granted=false,claimed=false,lastPing=0,requested=false,segments=0,gaps=0,studyAI=false,studyText=null,persist=false,stored=false,reason='capture';
    try{
      if(token){
        reason='ticket';
        for(let i=0;i<10&&!claimed;i++){
          const r=await chrome.runtime.sendMessage({type:'sic-study-claim',id,token,protocol:2});
          claimed=r?.ok===true;if(claimed){studyAI=r.studyAI===true||r.studyLocal===true;persist=r.persist===true;}else await wait(500);
        }
        if(!claimed)throw Error('Autorización de captura no disponible. Refresca SIC y vuelve a iniciar.');
        if(storeOnly&&!persist){reason='exporter-version';throw Error('El exportador no confirmó el guardado local. No se descargará un TXT.');}
      }
      const valid=async()=>{
        if(!identity(id))throw Error('Cambió la dirección del video.');
        if(token&&Date.now()-lastPing>5000){
          const r=await chrome.runtime.sendMessage({type:'sic-study-ping',id,token});
          if(!r?.ok)throw Error('La autorización de esta descarga ya no está disponible.');lastPing=Date.now();
        }
        const flex=document.querySelector('ytd-watch-flexy[video-id]');
        return videoState(location.href,flex?.getAttribute('video-id'),id);
      };
      const scrollBox=node=>{
        for(let p=node?.parentElement;p;p=p.parentElement){
          if(/auto|scroll/.test(getComputedStyle(p).overflowY)&&p.clientHeight>50&&p.scrollHeight>p.clientHeight+10)return p;
          if(p.tagName==='YTD-ENGAGEMENT-PANEL-SECTION-LIST-RENDERER')break;
        }
        return null;
      };
      reason='capture';
      const result=await gatherStudy(document,{valid,wait,scrollBox,duration:()=>readDuration(document)});
      reason='update';
      const state=await chrome.runtime.sendMessage({type:'sic-study-export-begin'});
      if(state?.ok!==true)throw Error('Actualización en curso. Vuelve a intentar.');
      granted=true;
      reason='identity';
      if(await valid()!=='ready')throw Error('El reproductor cambió antes de guardar. No se descargó el archivo.');
      if(persist||storeOnly){
        reason='storage';
        const saved=await chrome.runtime.sendMessage({type:'sic-study-done',id,token,saved:true,rows:result.rows,segments:result.rows.length,gaps:result.details.longGaps});
        if(!saved?.ok)throw Error('No se pudo guardar en Chrome. Comprueba el espacio o la clase.');
        stored=true;claimed=false;
        button.textContent='SIC · Guardado en Chrome ('+result.rows.length+' segmentos)';
        button.title='Sin descarga automática. Pulsa el botón si deseas exportar un TXT.';
        return;
      }
      const url=URL.createObjectURL(new Blob([result.text],{type:'text/plain;charset=utf-8'}));
      const a=document.createElement('a');a.href=url;a.download='SIC-transcripcion-'+id+(result.details.longGaps?'-con-saltos':'')+'.txt';a.click();requested=true;segments=result.rows.length;gaps=result.details.longGaps;if(studyAI&&result.text.length<=192000)studyText=result.text;setTimeout(()=>URL.revokeObjectURL(url),1000);
      button.textContent='SIC · TXT solicitado ('+result.rows.length+' segmentos'+(result.details.longGaps?', '+result.details.longGaps+' saltos largos':'')+')';
      button.title=result.details.longGaps?'Se guardó el texto disponible; mayor salto entre subtítulos: '+result.details.maxGap+' s. No se garantiza que exista texto para esos intervalos.':'Se guardó el texto disponible; no se garantiza una cobertura perfecta.';
    }catch(e){button.textContent='SIC · Reintentar transcripción';button.title=e.message;button.textContent='SIC · '+e.message;}
    finally{
      if(granted)try{await chrome.runtime.sendMessage({type:'sic-study-export-end'});}catch{}
      if(claimed)try{await chrome.runtime.sendMessage({type:'sic-study-done',id,token,requested,segments,gaps,reason,...(studyText?{studyText}:{})});}catch{}
      running=false;button.disabled=false;
    }
  }
  button.addEventListener('click',()=>{void exportNow(new URL(location.href).searchParams.get('v'));});
  const sync=()=>{
    if(location.pathname!=='/watch'){button.remove();return;}
    if(!button.isConnected)document.body.append(button);
    const u=new URL(location.href),ticket=studyTicket(u.hash);
    if(ticket&&!autoStarted){autoStarted=true;void exportNow(u.searchParams.get('v'),ticket.token,ticket.persist);}
  };
  document.addEventListener('yt-navigate-finish',sync);sync();
}
