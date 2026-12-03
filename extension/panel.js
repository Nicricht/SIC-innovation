// Reliability helpers: no remote execution, no course data in diagnostics.
(()=>{
  'use strict';
  const VERSION='0.4.21';
  const stages=new Set(['idle','opening','extracting','video','transcript','analysis','selecting','submit-pending','result-confirmed','advancing','done','stopped','error']);
  const codes=new Set(['OK','STOP','NETWORK','RATE_LIMIT','AUTH','BAD_REQUEST','SERVER','UNKNOWN','EXTRACTION','VIDEO','TRANSCRIPT','SELECTION','SUBMIT_UNKNOWN','NAVIGATION','LAYOUT']);
  function compareVersion(a,b){
    if(!/^\d+\.\d+\.\d+$/.test(a)||!/^\d+\.\d+\.\d+$/.test(b))return null;
    const x=a.split('.').map(Number), y=b.split('.').map(Number);
    for(let i=0;i<3;i++)if(x[i]!==y[i])return Math.sign(x[i]-y[i]);
    return 0;
  }
  function retryDelay(status,attempt,localLimit=false){
    if(localLimit||attempt>=2)return null;
    if(status===429)return 65000;
    if([502,503,504].includes(status))return 3000*(attempt+1);
    if(status===0&&attempt===0)return 2500;
    return null;
  }
  function errorCode(status){
    if(status===429)return 'RATE_LIMIT';
    if(status===401||status===403)return 'AUTH';
    if(status===0)return 'NETWORK';
    if(status>=500)return 'SERVER';
    if(status>=400)return 'BAD_REQUEST';
    return 'UNKNOWN';
  }
  function checkpoint(raw,expectedClass){
    try{
      const c=typeof raw==='string'?JSON.parse(raw):raw;
      if(!c||!['0.4.0','0.4.1','0.4.2','0.4.3','0.4.4','0.4.5','0.4.6','0.4.7','0.4.8','0.4.9','0.4.12','0.4.13','0.4.14','0.4.15','0.4.16','0.4.17','0.4.18','0.4.19','0.4.20',VERSION].includes(c.version)||c.classId!==expectedClass||!stages.has(c.stage)||!Number.isFinite(c.at)||Date.now()-c.at>86400000||c.at>Date.now()+60000)return null;
      return {version:VERSION,classId:c.classId,stage:c.stage,dry:c.dry===true,active:c.active===true,resumes:Math.max(0,Math.min(1,Number(c.resumes)||0)),uncertain:c.uncertain===true,at:c.at};
    }catch{return null;}
  }
  function canResume(c){return !!c&&c.dry&&c.active&&!c.uncertain&&c.resumes<1&&['opening','extracting'].includes(c.stage);}
  function canSubmit(c){return !c||(!c.uncertain&&c.stage!=='submit-pending');}
  function event(stage,code='OK',count=0){return {at:new Date().toISOString(),stage:stages.has(stage)?stage:'error',code:codes.has(code)?code:'UNKNOWN',count:Number.isInteger(count)?Math.min(100,Math.max(0,count)):0};}
  
// Flutter's accessibility placeholder can intentionally be positioned off-screen.
async function enableSemantics({hasControls,placeholders,wait,check},limit=32){
  for(let i=0;i<limit;i++){
    check();
    if(hasControls())return true;
    if(i%4===0)for(const el of placeholders()){if(el?.isConnected!==false&&typeof el?.click==='function'){try{el.click();}catch{}}}
    await wait(250);
  }
  return !!hasControls();
}

  
function isQuestionText(raw){
 const t=String(raw||'').replace(/\s+/g,' ').trim();
 return t.length>=6&&t.length<1800&&/\?$/.test(t)&&!/^(?:clase|tarea|actividad|comentarios|cuestionario|mis cursos|volver|resultado|¿tienes dudas o quieres compartir)/i.test(t);
}
function numberedQuestion(raw){
 const m=String(raw||'').trim().match(/^(\d{1,3})[.)\-]?\s+(.+)$/s);
 return !!m&&+m[1]>=1&&+m[1]<=100&&isQuestionText(m[2]);
}
function quizSignal(labels,hasComment,hasRadio,hasSend,tabPresent=false){
 if(hasComment)return false;
 const a=labels.map(x=>String(x||'').trim()).filter(Boolean);
 const headings=a.filter((s,i)=>numberedQuestion(s)||(/^\d{1,3}$/.test(s)&&+s>=1&&+s<=100&&isQuestionText(a[i+1])));
 return headings.length>0&&(hasRadio||hasSend||headings.length>=2||tabPresent);
}
function overlapsQuiz(panel,anchor){
 if(!panel||!anchor||panel.width<30||panel.height<30||anchor.width<=0||anchor.height<=0)return false;
 const x=anchor.left+anchor.width/2;
 return x>=panel.left&&x<=panel.right&&panel.bottom>anchor.top&&panel.top<anchor.bottom;
}

 
function layoutError(){const e=Error('La distribución de la ventana cambió.');e.code='SIC_LAYOUT_CHANGED';return e;}
function canRecoverLayout(stage,uncertain,attempt){return !uncertain&&attempt<3&&['opening','extracting'].includes(stage);}
async function stableLayout({read,wait,check},quiet=1000,max=12000){
 let prev=read(),stable=0;
 for(let elapsed=0;elapsed<max;elapsed+=250){
   check();await wait(250);check();const next=read();
   stable=next===prev?stable+250:0;prev=next;
   if(stable>=quiet)return next;
 }
 throw Error('La ventana sigue cambiando de tamaño; estabilízala y pulsa Iniciar.');
}

 
async function collapsePlayer({findMin,findShow,click,wait,check},attempts=3){
 for(let i=0;i<attempts;i++){
   check();
   if(findShow()&&!findMin())return 'collapsed';
   const btn=findMin();
   if(!btn){await wait(400);continue;}
   click(btn);
   for(let j=0;j<12;j++){
     await wait(250);check();
     if(!findMin()&&findShow())return 'collapsed';
   }
 }
 return findMin()?'expanded':'unknown';
}

 globalThis.SICRecovery={collapsePlayer,VERSION,compareVersion,retryDelay,errorCode,checkpoint,canResume,canSubmit,event,enableSemantics,isQuestionText,numberedQuestion,quizSignal,overlapsQuiz,layoutError,canRecoverLayout,stableLayout};
})();

// SIC: versión de desarrollo para extensión Chrome.
(() => {
  const norm = x => String(x||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/\s+/g,' ').trim().toLowerCase();
  function parse(labels, map = new Map()) {
    let n = null, q = null;
    for (let raw of labels) {
      raw = String(raw).trim();
      const combined = raw.match(/^(\d{1,3})\s*[.)\-]?\s+(.+\?)$/s);
      if (combined && globalThis.SICRecovery.isQuestionText(combined[2])) { n=+combined[1]; raw=combined[2].replace(/\s+/g,' ').trim(); q=null; }
      else if (/^\d{1,3}$/.test(raw)) { n=+raw; q=null; continue; }
      if (n < 1 || n > 100 || !n) continue;
      if (!q && globalThis.SICRecovery.isQuestionText(raw)) {
        q=map.get(n)||{n,pregunta:raw,opciones:[]};
        if (norm(q.pregunta)!==norm(raw)) { n=null;q=null;continue; }
        map.set(n,q); continue;
      }
      if (!q || !raw || /^enviar respuestas|^comenzar cuestionario|^mis cursos$|^clases$|^volver |^cuestionario$|^comentarios$|^clase \d+$|^\d+\.\s|^minimizar |^mostrar video|^reproducir video|^siguiente|^anterior|^resultado:/i.test(raw)) { if(q) {n=null;q=null;} continue; }
      if (norm(raw)===norm(q.pregunta)) continue;
      if (/^(?:flutter typography measurement|inicio|curso|SIC 2026|¿tienes dudas o quieres compartir|escribe aquí)/i.test(raw)) {n=null;q=null;continue;}
      if (!q.opciones.some(o=>norm(o)===norm(raw)) && q.opciones.length<4) q.opciones.push(raw);
    }
    return map;
  }
  function validate(qs, count=20) {return count>0 && qs.length===count && qs.every((q,i)=>q.n===i+1 && q.opciones.length===4 && q.pregunta.includes('?'));}
  function context(text, q) {
    const words = [...new Set(norm(q.pregunta+' '+q.opciones.join(' ')).match(/[a-z0-9]{4,}/g)||[])].filter(w=>!['para','porque','cuando','como','entre','sobre','cual','cuales','mostro','donde','segun','cada','esta','este','puede'].includes(w));
    const parts=[]; for(let i=0;i<text.length;i+=1000) {const s=text.slice(i,i+1400), t=norm(s);parts.push({s,score:words.reduce((v,w)=>v+Number(t.includes(w)),0)});}
    return parts.sort((a,b)=>b.score-a.score).slice(0,2).map(x=>x.s).join('\n[...]\n');
  }
  function videoId(url) {try {let u=new URL(url); if(!/^(?:(?:www|m)\.)?youtube(?:-nocookie)?\.com$|^youtu\.be$|^(?:i|img)\.ytimg\.com$/.test(u.hostname)) return null; let id=u.searchParams.get('v')||u.pathname.match(/\/(?:embed|vi|vi_webp)\/([\w-]{11})(?:\/|$)/)?.[1]||(u.hostname==='youtu.be'?u.pathname.slice(1):'');return /^[\w-]{11}$/.test(id)?id:null;}catch{return null;}}
  
  // Keep only the quiz's labels; do not join snapshots without observed overlap.
  function captureLabels(labels){
    const output=[];
    for(const value of labels){
      const t=String(value||'').trim(), n=norm(t);
      if(!n||/^(?:flutter typography measurement|inicio|curso|cursos|mis cursos|clases|comentarios|cuestionario|volver al inicio|volver a las clases|minimizar panel|minimizar video|reproducir video|mostrar video|comenzar cuestionario|clase \d+|\d+\s+preguntas|sic 2026 - inteligencia artificial)$/.test(n)||/^\d+\.\s*(?:clase|tarea|actividad)\b/i.test(n))continue;
      if(/^¿tienes dudas o quieres compartir|^escribe aqui|^se el primero/i.test(n))continue;
      if(norm(output[output.length-1])!==n)output.push(t);
    }
    return output;
  }
  function mergeCapture(a,b){
    a=captureLabels(a);b=captureLabels(b);
    if(!a.length)return b;
    if(!b.length)return a;
    const aa=a.map(norm),bb=b.map(norm);
    const contains=(x,y)=>x.some((_,i)=>i+y.length<=x.length&&y.every((v,j)=>x[i+j]===v));
    if(contains(aa,bb))return a;
    if(contains(bb,aa))return b;
    for(let len=Math.min(a.length,b.length);len>=1;len--){
      const unique=x=>x.length>=20&&!/^\d/.test(x)&&aa.filter(v=>v===x).length===1&&bb.filter(v=>v===x).length===1;
      if(len===1&&!unique(aa[aa.length-1])&&!unique(bb[bb.length-1]))continue;
      if(aa.slice(-len).every((v,i)=>v===bb[i]))return [...a,...b.slice(len)];
      if(bb.slice(-len).every((v,i)=>v===aa[i]))return [...b,...a.slice(len)];
    }
    return null;
  }
  function addCapture(windows,labels){
    let current=captureLabels(labels);
    if(!current.length)return;
    for(let i=windows.length-1;i>=0;i--){
      const joined=mergeCapture(windows[i],current);
      if(joined){current=joined;windows.splice(i,1);}
    }
    windows.push(current);
    if(windows.length>150)windows.shift();
  }
  function questionsFromWindows(windows){
    const result=new Map();
    const conflicts=new Set();
    for(const w of windows){
      const parsed=parse(w);
      for(const [n,q] of parsed){
        if(q.opciones.length!==4)continue;
        const old=result.get(n);
        if(old&&(norm(old.pregunta)!==norm(q.pregunta)||old.opciones.some((v,i)=>norm(v)!==norm(q.opciones[i])))){conflicts.add(n);continue;}
        result.set(n,q);
      }
    }
    for(const n of conflicts)result.delete(n);
    return [...result.values()].sort((a,b)=>a.n-b.n);
  }

  
  function scrollRank(p){
    if(!p||p.height<=35||p.range<=4||!p.vertical)return -1;
    if(p.sidebar&&!p.quiz)return -1;
    return (p.quiz?10000000:0)+(p.height>100&&p.range>500?1000000:0)+(p.semantic?100000:0)+Math.min(p.range,90000);
  }

  
  // Record only four distinct options bounded by the next numbered question or the end.
  function headerAt(a,i){
    const raw=String(a[i]||'').trim();
    const m=raw.match(/^(\d{1,3})[.)\-]?\s+(.+)$/s);
    if(m&&+m[1]>=1&&+m[1]<=100&&globalThis.SICRecovery.isQuestionText(m[2]))
      return {n:+m[1],pregunta:m[2].replace(/\s+/g,' ').trim(),used:1};
    if(/^\d{1,3}$/.test(raw)&&+raw>=1&&+raw<=100&&globalThis.SICRecovery.isQuestionText(a[i+1]))
      return {n:+raw,pregunta:String(a[i+1]).replace(/\s+/g,' ').trim(),used:2};
    return null;
  }
  function boundedQuestions(labels){
    const a=captureLabels(labels), out=[];
    let q=null;
    const finish=boundary=>{
      if(q&&q.opciones.length===4&&new Set(q.opciones.map(norm)).size===4&&(boundary==='end'||boundary===q.n+1))out.push(q);
      q=null;
    };
    for(let i=0;i<a.length;i++){
      const h=headerAt(a,i);
      if(h){finish(h.n);q={n:h.n,pregunta:h.pregunta,opciones:[]};i+=h.used-1;continue;}
      if(norm(a[i])==='enviar respuestas'){finish('end');continue;}
      if(q&&norm(a[i])!==norm(q.pregunta)&&!q.opciones.some(o=>norm(o)===norm(a[i])))q.opciones.push(a[i]);
    }
    return out;
  }
  function newLedger(){return {windows:{visible:[],semantic:[]},questions:new Map()};}
  function observeLedger(ledger,labels,source='visible'){
    const windows=ledger.windows[source];
    if(!windows)return;
    addCapture(windows,labels);
    for(const w of windows){
      for(const q of boundedQuestions(w)){
        if(!ledger.questions.has(q.n))ledger.questions.set(q.n,new Map());
        const sig=JSON.stringify([norm(q.pregunta),...q.opciones.map(norm)]);
        ledger.questions.get(q.n).set(sig,q);
      }
    }
  }
  function ledgerStatus(ledger){
    const qs=[], conflicts=[];
    for(const [n,choices] of ledger.questions){
      if(choices.size===1)qs.push([...choices.values()][0]);else conflicts.push(n);
    }
    return {captured:ledger.questions.size,questions:qs.sort((a,b)=>a.n-b.n),conflicts:conflicts.sort((a,b)=>a-b)};
  }

  globalThis.SICCore={norm,parse,validate,context,videoId,captureLabels,mergeCapture,addCapture,questionsFromWindows,scrollRank,headerAt,boundedQuestions,newLedger,observeLedger,ledgerStatus};
})();

// Study runtime: optional authorized transcript-only notes through the local bridge.
(()=>{
'use strict';
if(window!==window.top||document.querySelector('#sic-extension-panel'))return;
if(document.querySelector('#sic-local-panel')||document.querySelector('#sic-console-panel'))return;
const R=globalThis.SICRecovery;
let studyLaunching=false,updateInstalled=false,checkingUpdate=false,lastStatus='idle';
const host=document.createElement('div');
host.id='sic-extension-panel';
host.style.cssText='position:fixed;z-index:2147483647;left:12px;bottom:75px;width:290px;max-width:95vw';
document.documentElement.append(host);
const root=host.attachShadow({mode:'closed'});
root.innerHTML=`<style>:host{font:13px system-ui;color:#eaf1ff}section{background:#17253a;border:1px solid #617ca3;border-radius:12px;padding:12px;box-shadow:0 4px 16px #0006}header{font-weight:700;font-size:15px;margin-bottom:8px}button{border:0;border-radius:6px;padding:9px;cursor:pointer;font:inherit;font-weight:600}#go{background:#73e0b3;color:#102a26;width:100%;margin:8px 0}button:disabled{opacity:.45;cursor:default}#min{float:right;padding:2px 7px;background:#344962;color:white}#status{font-size:12px;color:#c9ddf5;margin:8px 0;overflow-wrap:anywhere}#studyChoices{max-height:180px;overflow:auto;font-size:12px}#tools{display:flex;flex-wrap:wrap;gap:5px}summary{cursor:pointer;color:#c9ddf5;margin:8px 0}</style><section><header>SIC · Asistente local <button id="min" aria-label="Minimizar">−</button></header><div id="body"><div>Versión ${R.VERSION} · Modo estudio</div><div id="status" role="status">Listo para obtener la transcripción de la clase.</div><button id="go">Iniciar · Obtener transcripción TXT</button><label style="display:block;font-size:11px;margin:6px 0"><input id="studyAI" type="checkbox"> Autorizo enviar los subtítulos de este video a Groq para crear apuntes y ejercicios originales de práctica, si el curso lo permite.</label><div id="studyChoices" hidden aria-live="polite"></div><details><summary>Herramientas</summary><div id="tools"><button id="diag">Diagnóstico</button><button id="version">Versión</button><button id="updateNow">Actualizar ahora</button></div></details></div></section>`;
const $=id=>root.getElementById(id);
function status(text,code='idle'){$('status').textContent=text;lastStatus=code;}
function controls(){
 $('go').disabled=studyLaunching||updateInstalled||checkingUpdate||!globalThis.SICStudyVideo;
 $('updateNow').disabled=studyLaunching||updateInstalled||checkingUpdate;
 $('version').disabled=updateInstalled;
}
$('min').onclick=()=>{$('body').hidden=!$('body').hidden;$('min').textContent=$('body').hidden?'+':'−';};
$('diag').onclick=()=>{
 const data={version:R.VERSION,mode:'study',status:lastStatus,busy:studyLaunching,updateInstalled};
 const url=URL.createObjectURL(new Blob([JSON.stringify(data,null,2)],{type:'application/json'}));
 const a=document.createElement('a');a.href=url;a.download='sic-diagnostico.json';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
};
chrome.runtime.onMessage.addListener((m,sender,reply)=>{
 if(sender.id!==chrome.runtime.id)return;
 if(m?.type==='sic-update-idle'){
   // Preserve unresolved legacy checkpoints; never resume the old assessment flow.
   let prior=null;try{const key=new URLSearchParams(location.search).get('claseId');prior=R.checkpoint(sessionStorage.getItem('sic-recovery-v04:'+location.pathname+':'+key),key);}catch{}
   reply({version:R.VERSION,idle:!studyLaunching&&!updateInstalled&&!prior?.uncertain&&!prior?.active});
 }
 if(m?.type==='sic-update-installed'&&R.compareVersion(m.version,R.VERSION)===1){
   updateInstalled=true;controls();status('SIC '+m.version+' instalada. Refresca esta página cuando quieras utilizarla.','updated');reply({ok:true});
 }
});
$('version').onclick=async()=>{
 try{const r=await chrome.runtime.sendMessage({type:'sic-version'});const n=R.compareVersion(r?.version,R.VERSION);
 status(n===1?'Versión '+r.version+' disponible en GitHub.':n===0?'Versión local '+R.VERSION+' actualizada.':'No se pudo confirmar la versión remota.','version');
 }catch{status('No se pudo comprobar la versión.','error');}
};
$('updateNow').onclick=async()=>{
 if(studyLaunching||updateInstalled||checkingUpdate)return;
 checkingUpdate=true;controls();status('Comprobando paquete verificado…','updating');
 try{const r=await chrome.runtime.sendMessage({type:'sic-update-now'});
 const messages={busy:'Hay una operación activa. Actualización aplazada.','course-busy':'Otra pestaña está ocupada.','course-unreachable':'Una pestaña no confirmó su estado.','course-changed':'Cambió una pestaña.','unchanged':'No hay un paquete nuevo preparado.','deferred':'Actualización aplazada.','reloading':'Actualización instalada. Refresca esta página.'};
 if(!updateInstalled)status(messages[r?.status]||'Comprueba la versión local.','update');
 }catch{if(!updateInstalled)status('Comprueba si Chrome instaló la actualización.','update');}
 finally{checkingUpdate=false;controls();}
};
if(globalThis.SICStudyVideo){
 globalThis.SICStudyVideo.mount({
   button:$('go'),panel:$('studyChoices'),
   canLaunch:()=>!studyLaunching&&!updateInstalled&&!checkingUpdate,
   setBusy:value=>{studyLaunching=value;controls();},
   onStatus:status,
   allowAI:()=>$('studyAI').checked&&!updateInstalled,
   onNotes:async(text,{valid,gaps})=>{
     const notes=await globalThis.SICStudyVideo.generateNotes(text,{valid,progress:(i,total)=>status('Groq · fragmento '+i+'/'+total,'ai')});
     if(!valid())throw Error('Cambió la clase o se retiró el permiso.');
     const file=URL.createObjectURL(new Blob(['Aviso: '+(gaps||0)+' saltos largos de subtítulos.\n\n'+notes],{type:'text/plain;charset=utf-8'}));
     const a=document.createElement('a');a.href=file;a.download='SIC-apuntes-'+new Date().toISOString().replace(/[:.]/g,'-')+'.txt';a.click();setTimeout(()=>URL.revokeObjectURL(file),1000);
   }
 });
}else status('No se cargó el módulo de estudio. Comprueba la actualización.','error');
controls();
})();
