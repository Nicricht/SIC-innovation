// Reliability helpers: no remote execution, no course data in diagnostics.
(()=>{
  'use strict';
  const VERSION='0.4.32';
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
      if(!c||!['0.4.0','0.4.1','0.4.2','0.4.3','0.4.4','0.4.5','0.4.6','0.4.7','0.4.8','0.4.9','0.4.12','0.4.13','0.4.14','0.4.15','0.4.16','0.4.17','0.4.18','0.4.19','0.4.20','0.4.29','0.4.30','0.4.31',VERSION].includes(c.version)||c.classId!==expectedClass||!stages.has(c.stage)||!Number.isFinite(c.at)||Date.now()-c.at>86400000||c.at>Date.now()+60000)return null;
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

  
// Flutter can expose a named semantic button through text rather than aria-label.
function semanticButton(elements,name,visible){
 const normalize=value=>String(value||'').replace(/\s+/g,' ').trim().toLowerCase();
 const expected=normalize(name);
 return Array.from(elements).find(e=>e.isConnected!==false&&e.getAttribute('role')==='button'&&e.getAttribute('aria-disabled')!=='true'&&!e.disabled&&visible(e)&&[e.innerText,e.textContent,e.getAttribute('aria-label')].some(v=>normalize(v)===expected))||null;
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

 globalThis.SICRecovery={collapsePlayer,VERSION,compareVersion,retryDelay,errorCode,checkpoint,canResume,canSubmit,event,enableSemantics,semanticButton,isQuestionText,numberedQuestion,quizSignal,overlapsQuiz,layoutError,canRecoverLayout,stableLayout};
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
root.innerHTML=`<style>:host{font:13px system-ui;color:#eaf1ff}section{background:#17253a;border:1px solid #617ca3;border-radius:12px;padding:12px;box-shadow:0 4px 16px #0006}header{font-weight:700;font-size:15px;margin-bottom:8px}button{border:0;border-radius:6px;padding:9px;cursor:pointer;font:inherit;font-weight:600}#go{background:#73e0b3;color:#102a26;width:100%;margin:8px 0}button:disabled{opacity:.45;cursor:default}#min{float:right;padding:2px 7px;background:#344962;color:white}#status{font-size:12px;color:#c9ddf5;margin:8px 0;overflow-wrap:anywhere}#studyChoices{max-height:180px;overflow:auto;font-size:12px}#tools{display:flex;flex-wrap:wrap;gap:5px}summary{cursor:pointer;color:#c9ddf5;margin:8px 0}</style><section><header>SIC · Asistente local <button id="min" aria-label="Minimizar">−</button></header><div id="body"><div>Versión ${R.VERSION} · Modo estudio</div><div id="status" role="status">Listo para obtener la transcripción de la clase.</div><button id="go">Iniciar · Guardar en Chrome</button><label style="display:block;font-size:11px;margin:6px 0"><input id="studyQuiz" type="checkbox"> Autorizo capturar localmente preguntas de práctica o revisión ya accesibles, si el curso lo permite.</label><label style="display:block;font-size:11px;margin:6px 0"><input id="studyAI" type="checkbox"> Autorizo enviar los subtítulos de este video a Groq para crear apuntes y ejercicios originales de práctica, si el curso lo permite.</label><label style="display:block;font-size:11px;margin:6px 0">Tema opcional para Groq <input id="studyTopic" maxlength="160" placeholder="Visión general" style="width:95%"></label><button id="library">Biblioteca local</button><button id="quota">Consumo IA</button><div id="studyChoices" hidden aria-live="polite"></div><details><summary>Herramientas</summary><div id="tools"><button id="diag">Diagnóstico</button><button id="version">Versión</button><button id="updateNow">Actualizar ahora</button><button id="syntheticLab">Laboratorio de automatización</button></div></details></div></section>`;
const $=id=>root.getElementById(id);
function status(text,code='idle'){$('status').textContent=text;lastStatus=code;}

 // Read-only reuse of the legacy Flutter traversal. Never start an assessment,
 // select an answer, send a submission, or transmit question text.
 async function readStudyQuiz({valid,onProgress=()=>{}}){
 const C=globalThis.SICCore,deadline=Date.now()+90000;
 const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
 const check=()=>{if(!valid())throw Error('Cambió la clase o se retiró el permiso.');if(Date.now()>deadline)throw Error('Tiempo de captura agotado.');};
 const log=onProgress;
 function all(sel,base=document,out=[]){out.push(...base.querySelectorAll(sel));for(const e of base.querySelectorAll('*'))if(e.shadowRoot&&e!==host)all(sel,e.shadowRoot,out);return out;}
function label(e){return (e.getAttribute('aria-label')||e.innerText||e.textContent||'').trim();}
function nodes(){return all('flt-semantics,[aria-label],[role=tab],button').filter(e=>e!==host&&!host.contains(e));}
function visible(e){const r=e.getBoundingClientRect();return r.width>0&&r.height>0&&r.bottom>0&&r.top<innerHeight&&r.right>0&&r.left<innerWidth;}
function matches(e,t){let v=C.norm(label(e)),n=C.norm(t);return v===n||v===n+' '+n;}
function find(t){const a=nodes().filter(e=>matches(e,t)&&e.isConnected&&e.getAttribute('aria-disabled')!=='true'&&!e.disabled);return a.find(e=>visible(e)&&e.getAttribute('role')==='tab')||a.find(e=>visible(e)&&!a.some(x=>x!==e&&e.contains(x)))||a.find(visible)||a.find(e=>e.tagName?.toLowerCase()==='flt-semantics'||e.getAttribute('role')==='tab')||a[0];}
function live(){return nodes().filter(visible);}
function snap(){let prev='';return live().map(label).filter(t=>{const n=C.norm(t);if(!n||n===prev)return false;prev=n;return true;});}
function question(t){return R.numberedQuestion(t);}
function commentsOpen(){return all('textarea,[role=textbox],input,[contenteditable=true]').some(e=>visible(e)&&/tienes dudas o quieres compartir|escribe aqui/i.test(C.norm((e.getAttribute('aria-label')||'')+' '+(e.getAttribute('placeholder')||'')+' '+(e.innerText||''))));}
function visibleFind(t){return live().find(e=>matches(e,t)&&e.getAttribute('aria-disabled')!=='true'&&!e.disabled);}
function quizReady(){const a=snap();const radio=live().some(e=>/^(radio|checkbox)$/.test(e.getAttribute('role')||'')||e.hasAttribute('aria-checked')||e.matches('input[type=radio]'));return R.quizSignal(a,commentsOpen(),radio,!!visibleFind('Enviar respuestas'),!!find('Cuestionario'));}

async function until(fn,ms=6000){for(let i=0;i<ms/250;i++){check();const a=fn();if(a)return a;await wait(250);}return null;}
function click(e){check();if(!e||!e.isConnected||e.getAttribute('aria-disabled')==='true'||e.disabled)return false;if(!visible(e)&&e.tagName?.toLowerCase()!=='flt-semantics'&&e.getAttribute('role')!=='tab')return false;try{e.click();return true;}catch{return false;}}
function paneles(){return all('*').filter(e=>{try{return e!==host&&e.clientHeight>35&&e.scrollHeight>e.clientHeight+5&&(/auto|scroll/.test(getComputedStyle(e).overflowY)||e.tagName==='FLT-SEMANTICS');}catch{return false;}}).sort((a,b)=>(b.scrollHeight-b.clientHeight)-(a.scrollHeight-a.clientHeight));}

// Flutter's scrollable accessibility nodes may reset scrollTop after a semantic action.
// Judge success by changed quiz content, not by the temporary scroll offset.
function rectContains(r,x,y){return r&&r.width>25&&r.height>25&&x>=r.left&&x<=r.right&&y>=r.top&&y<=r.bottom;}
function deepHit(x,y){
 let e=document.elementFromPoint(x,y);
 for(let i=0;i<8&&e?.shadowRoot?.elementFromPoint;i++){
   const next=e.shadowRoot.elementFromPoint(x,y);if(!next||next===e)break;e=next;
 }
 return e;
}
function ancestor(e){return e?.parentElement||e?.getRootNode()?.host||null;}
function quizLabels(onlyVisible=false){
 const a=onlyVisible?live():nodes();
 return C.captureLabels(a.filter(e=>{
   if(e.closest?.('[aria-hidden=true]')||!label(e))return false;
   // A Flutter wrapper without its own accessible label can repeat the entire subtree.
   if(!e.getAttribute('aria-label')&&e.querySelector('flt-semantics,[aria-label]'))return false;
   return true;
 }).map(label));
}
function wheelTarget(){
 const tab=live().find(e=>matches(e,'Cuestionario'));
 const tr=tab?.getBoundingClientRect();
 const pool=live().filter(e=>{
   const t=label(e),r=e.getBoundingClientRect();
   return (question(t)||R.isQuestionText(t)||/^\d{1,3}$/.test(t)||/^(radio|checkbox)$/.test(e.getAttribute('role')||'')||e.hasAttribute('aria-checked')||matches(e,'Enviar respuestas'))&&(!tr||r.bottom>tr.bottom);
 });
 const a=pool.find(e=>question(label(e))||R.isQuestionText(label(e)))||pool[0]||tab;
 if(!a)return null;
 const r=a.getBoundingClientRect();
 let x=Math.max(8,Math.min(innerWidth-8,r.left+r.width/2));
 let y=Math.max(8,Math.min(innerHeight-8,r.top+r.height/2));
 if(a===tab)y=Math.min(innerHeight-25,r.bottom+Math.max(25,Math.min(140,(innerHeight-r.bottom)/2)));
 return {a,x,y};
}
function scrollCandidates(target){
 if(!target)return [];
 const {a,x,y}=target;
 const semantic=new Set(all('flt-semantics-scroll-overflow').map(e=>e.parentElement).filter(Boolean));
 const candidates=new Set([...semantic,...paneles()]);
 for(let e=a;e;e=ancestor(e))if(e.scrollHeight>e.clientHeight+4)candidates.add(e);
 return [...candidates].filter(e=>{
   if(!e?.isConnected||e===host||e.clientHeight<25||e.scrollHeight<=e.clientHeight+3)return false;
   return rectContains(e.getBoundingClientRect(),x,y);
 }).sort((a,b)=>Number(semantic.has(b))-Number(semantic.has(a))||a.clientHeight-b.clientHeight).map(e=>({e,semantic:semantic.has(e)}));
}
function captureSignature(){return quizLabels(true).map(C.norm).join('|');}
async function scrollOne(dir,target,visit,done){
 const before=captureSignature();
 const changed=()=>captureSignature()!==before;
 for(const p of scrollCandidates(target)){
   check();if(!p.e.isConnected)continue;
   const e=p.e,step=p.semantic?Math.max(8,Math.min(25,e.scrollHeight-e.clientHeight)):Math.max(15,Math.min(55,Math.floor(e.clientHeight*.10)));
   e.scrollTop+=dir*step;
   await wait(300);check();await visit();check();
   if(done()||changed())return true;
 }
 if(!target)return false;
 const {x,y,a}=target;
 const old=host.style.pointerEvents;host.style.pointerEvents='none';
 let hit;try{hit=deepHit(x,y);}finally{host.style.pointerEvents=old;}
 const layers=[hit,a,...all('flt-glass-pane,flutter-view').filter(e=>rectContains(e.getBoundingClientRect(),x,y))];
 for(const e of [...new Set(layers.filter(Boolean))]){
   check();if(!e.isConnected)continue;
   e.dispatchEvent(new WheelEvent('wheel',{bubbles:true,cancelable:true,composed:true,deltaMode:0,deltaY:dir*55,clientX:x,clientY:y,view:window}));
   await wait(350);check();await visit();check();
   if(done()||changed())return true;
 }
 return false;
}

// Restore the scrollTop traversal that worked on earlier course pages.
// The candidate is not required to contain a possibly clipped semantic anchor.
function broadCandidates(){
 const sem=new Set(all('flt-semantics-scroll-overflow').map(e=>e.parentElement).filter(Boolean));
 return [...new Set([...sem,...all('*')])].filter(e=>e!==host&&e.isConnected&&!host.contains(e)).map(e=>{
   const labels=Array.from(e.querySelectorAll('flt-semantics,[aria-label]')).slice(0,150).map(label);
   const quiz=labels.some(t=>R.numberedQuestion(t)||R.isQuestionText(t)||C.norm(t)==='enviar respuestas');
   const sidebar=labels.some(t=>/^\d+\.\s*(?:clase|tarea|actividad)\b/i.test(C.norm(t)));
   const range=e.scrollHeight-e.clientHeight;
   const vertical=/auto|scroll/.test(getComputedStyle(e).overflowY)||sem.has(e);
   return {e,rank:C.scrollRank({height:e.clientHeight,range,vertical,semantic:sem.has(e),quiz,sidebar})};
 }).filter(x=>x.rank>=0).sort((a,b)=>b.rank-a.rank).slice(0,20).map(x=>x.e);
}
async function broadScan(visit,done){
 const progress=()=>quizLabels(false).map(C.norm).join('|')+'::'+captureSignature();
 for(const dir of [-1,1,-1,1]){
   let noMove=0;
   for(let i=0;i<420;i++){
     check();if(commentsOpen())throw Error('Se abrió Comentarios; extracción detenida.');
     await visit();if(done())return true;
     const before=progress();let moved=false;
     for(const p of broadCandidates()){
       check();if(!p.isConnected)continue;
       const pos=p.scrollTop;
       const step=Math.max(12,Math.min(65,Math.floor(p.clientHeight*.12)));
       p.scrollTop=pos+dir*step;
       await wait(350);check();await visit();if(done())return true;
       if(progress()!==before){moved=true;break;}
       // Real scroll offsets can move while the semantic tree waits to refresh.
       if(p.isConnected&&p.scrollTop!==pos){
         await wait(250);check();await visit();if(done())return true;
         if(progress()!==before){moved=true;break;}
         // Continue the same container on the next pass even if one viewport has identical labels.
         moved=true;
       }
     }
     noMove=moved?0:noMove+1;
     if(noMove>=3)break;
   }
 }
 return done();
}

async function scan(dir,visit,done){
 let stalls=0;
 for(let step=0;step<180;step++){
   check();if(commentsOpen())throw Error('Se abrió Comentarios; extracción detenida.');
   await visit();check();if(done())return;
   const target=wheelTarget();
   if(!target)return;
   const moved=await scrollOne(dir,target,visit,done);
   if(done())return;
   stalls=moved?0:stalls+1;
   if(stalls>=3)return;
 }
}


 async function extract(expected){
 const countLabel=snap().find(s=>/^\d+\s+preguntas$/i.test(s));
 expected=expected||(countLabel?parseInt(countLabel):null);
 const ledger=C.newLedger();let end=false,last='';
 const qs=()=>C.ledgerStatus(ledger).questions;
 const visit=()=>{
   C.observeLedger(ledger,quizLabels(true),'visible');
   C.observeLedger(ledger,quizLabels(false),'semantic');
   if(live().some(e=>matches(e,'Enviar respuestas')))end=true;
   const status=C.ledgerStatus(ledger);
   const message='Capturadas '+status.captured+(expected?'/'+expected:'')+' · verificadas '+status.questions.length+' · conflictos '+status.conflicts.length;
   if(message!==last){last=message;log(message);}
 };
 const complete=()=>{const state=C.ledgerStatus(ledger),a=state.questions;return end&&!state.conflicts.length&&C.validate(a,expected||Math.max(0,...a.map(q=>q.n)));};
 visit();
 if(!complete()){log('Recorriendo contenedores de Flutter mediante desplazamiento directo…');await broadScan(visit,complete);}
 if(!complete())await scan(-1,visit,()=>false);
 if(!complete())await scan(1,visit,complete);
 if(!complete())await scan(-1,visit,complete);
 if(!complete())await scan(1,visit,complete);

 if(!complete()){const state=C.ledgerStatus(ledger);const total=expected||Math.max(0,...state.questions.map(q=>q.n),...state.conflicts);const seen=new Set(state.questions.map(q=>q.n));const missing=Array.from({length:total},(_,i)=>i+1).filter(n=>!seen.has(n));throw Error('Extracción incompleta: '+state.captured+' capturadas, '+state.questions.length+' verificadas; faltan '+(missing.join(', ')||'ninguna')+'; conflictos '+(state.conflicts.join(', ')||'ninguno')+'; final visible: '+end+'.');}
 return qs();
}
 check();
 const semanticTab=()=>R.semanticButton(all('flt-semantics[role="button"]'),'Cuestionario',visible);
 const semanticStart=()=>R.semanticButton(all('flt-semantics[role="button"]'),'Comenzar cuestionario',visible);
 const ready=await R.enableSemantics({hasControls:()=>!!(semanticTab()||find('Cuestionario')||quizReady()),placeholders:()=>all('flt-semantics-placeholder'),wait,check},40);
 if(!ready)throw Error('Flutter no expuso controles accesibles.');
 if(!quizReady()&&!semanticStart()&&!visibleFind('Comenzar cuestionario')){
   const tab=semanticTab()||find('Cuestionario');
   log('Abriendo pestaña Cuestionario…');
   if(!tab||!click(tab))throw Error('No se pudo abrir la pestaña Cuestionario.');
   await until(()=>quizReady()||semanticStart()||visibleFind('Comenzar cuestionario'),6000);
 }
 // A closed assessment is not a read-only practice view. Keep its attempt untouched.
 if(semanticStart()||visibleFind('Comenzar cuestionario'))throw Error('Pestaña Cuestionario abierta; se detectó Comenzar cuestionario. No se inició un intento.');
 if(!quizReady())throw Error('No se confirmó una vista de práctica accesible.');
 await R.collapsePlayer({findMin:()=>find('Minimizar video')||find('Ocultar video'),findShow:()=>find('Mostrar video')||find('Maximizar video')||find('Expandir video'),click,wait,check});
 check();
 return await extract(null);
 }

function controls(){
 $('go').disabled=studyLaunching||updateInstalled||checkingUpdate||!globalThis.SICStudyVideo;
 $('updateNow').disabled=studyLaunching||updateInstalled||checkingUpdate;
 $('version').disabled=updateInstalled;
 $('library').disabled=studyLaunching||updateInstalled||checkingUpdate;
 $('quota').disabled=studyLaunching||updateInstalled||checkingUpdate;
 $('syntheticLab').disabled=studyLaunching||updateInstalled||checkingUpdate;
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
   const reason=studyLaunching?'working':updateInstalled?'stale':prior?.uncertain||prior?.active?'legacy-checkpoint':null;
   reply({version:R.VERSION,idle:!reason,reason});
 }
 if(m?.type==='sic-update-installed'&&R.compareVersion(m.version,R.VERSION)===1){
   updateInstalled=true;controls();status('SIC '+m.version+' instalada. Refresca esta página cuando quieras utilizarla.','updated');reply({ok:true});
 }
});
$('syntheticLab').onclick=async()=>{
 if(studyLaunching||updateInstalled||checkingUpdate)return;
 studyLaunching=true;controls();
 try{
   const result=await chrome.runtime.sendMessage({type:'sic-open-synthetic-lab'});
   if(!result?.ok)throw Error('No se pudo abrir el laboratorio.');
   status('Laboratorio ficticio abierto en una pestaña independiente. Sin IA ni evaluación real.','lab');
 }catch{status('No se pudo abrir el laboratorio aislado.','error');}
 finally{studyLaunching=false;controls();}
};
$('version').onclick=async()=>{
 try{const r=await chrome.runtime.sendMessage({type:'sic-version'});const n=R.compareVersion(r?.version,R.VERSION);
 status(n===1?'Versión '+r.version+' disponible en GitHub.':n===0?'Versión local '+R.VERSION+' actualizada.':'No se pudo confirmar la versión remota.','version');
 }catch{status('No se pudo comprobar la versión.','error');}
};
$('updateNow').onclick=async()=>{
 if(studyLaunching||updateInstalled||checkingUpdate)return;
 checkingUpdate=true;controls();status('Buscando y descargando actualización verificada…','updating');
 try{const r=await chrome.runtime.sendMessage({type:'sic-update-now'});
 const messages={busy:'Hay una operación activa. Actualización aplazada.','course-busy':'Otra pestaña está ocupada.','course-unreachable':'Una pestaña no confirmó su estado.','course-changed':'Cambió una pestaña.','unchanged':'No hay una versión nueva aprobada.','download-busy':'Windows está comprobando o descargando un paquete. Se aplicará cuando esté listo.','host-outdated':'El actualizador de Windows aún requiere la migración para buscar al pulsar el botón.','deferred':'Actualización aplazada.','reloading':'Actualización instalada. Refresca esta página.'};
 if(!updateInstalled){
   status(messages[r?.status]||'Comprueba la versión local.','update');
   if(Array.isArray(r?.blockers)&&r.blockers.length){
     const panel=$('studyChoices');panel.replaceChildren();panel.hidden=false;
     const reasons={'no-response':'Panel sin respuesta: refresca solo esa pestaña (F5).','stale':'Panel anterior: refresca solo esa pestaña (F5).','working':'SIC está trabajando. No refresques ni cierres esa pestaña.','legacy-checkpoint':'Existe un registro anterior pendiente. No se descarta automáticamente.','busy':'Pestaña ocupada. No interrumpas el trabajo.'};
     for(const [i,b] of r.blockers.entries()){
       if(!Number.isInteger(b.id))continue;
       const msg=document.createElement('p');msg.textContent='Pestaña '+(i+1)+': '+(reasons[b.reason]||reasons.busy);
       const focus=document.createElement('button');focus.textContent='Mostrar pestaña '+(i+1);
       focus.onclick=async()=>{try{const result=await chrome.runtime.sendMessage({type:'sic-update-focus',tabId:b.id});if(!result?.ok)status('La pestaña cambió o ya no está abierta. Vuelve a comprobar.','update');}catch{status('No se pudo localizar la pestaña.','update');}};
       panel.append(msg,focus);
     }
   }
 }
 }catch{if(!updateInstalled)status('Comprueba si Chrome instaló la actualización.','update');}
 finally{checkingUpdate=false;controls();}
};
if(globalThis.SICStudyVideo){
 const library=globalThis.SICStudyVideo.createLibrary(chrome.storage.local);
 $('quota').onclick=async()=>{
   if(studyLaunching||updateInstalled||checkingUpdate)return;
   studyLaunching=true;controls();
   try{
     const r=await chrome.runtime.sendMessage({type:'sic-groq-stats'});
     if(!r?.ok)throw Error('Sin datos de cuota');
     const s=r.stats,panel=$('studyChoices');panel.replaceChildren();panel.hidden=false;
     const pre=document.createElement('pre');pre.style.cssText='white-space:pre-wrap;overflow-wrap:anywhere';
     pre.textContent='PRESUPUESTO SIC (no saldo de la cuenta Groq)\nÚltimos 60 s: '+s.minute.tokens+' / '+s.limits.tpm+' tokens · '+s.minute.requests+' / '+s.limits.rpm+' consultas\nÚltimas 24 h: '+s.day.tokens+' / '+s.limits.tpd+' tokens · '+s.day.requests+' / '+s.limits.rpd+' consultas\nMedidos: '+s.day.measuredTokens+' · reservados/estimados: '+s.day.estimatedTokens+'\n'+(s.active?'Consulta activa. ':'')+(s.retryAfter?'Pausa: '+s.retryAfter+' s.':'')+'\nNo incluye consultas externas a SIC.';
     panel.append(pre);status('Presupuesto local consultado.','quota');
   }catch(e){status('Consumo IA no disponible: '+e.message,'error');}
   finally{studyLaunching=false;controls();}
 };
 $('library').onclick=async()=>{
   if(studyLaunching||updateInstalled||checkingUpdate)return;
   studyLaunching=true;controls();
   const panel=$('studyChoices');panel.replaceChildren();panel.hidden=false;
   try{
     const records=await library.list();
     const info=document.createElement('p');info.textContent=records.length+' registros guardados en Chrome';panel.append(info);
     for(const record of records){
       const label=document.createElement('p');
       label.textContent=(new URL(record.route).searchParams.get('claseId')||new URL(record.route).pathname)+' · '+record.id;
       panel.append(label);globalThis.SICStudyVideo.showRecord(document,panel,record);
     }
   }catch(e){status('Biblioteca no disponible: '+e.message,'error');}
   finally{studyLaunching=false;controls();}
 };
 globalThis.SICStudyVideo.mount({
   button:$('go'),panel:$('studyChoices'),library,query:()=>$('studyTopic').value,
   canLaunch:()=>!studyLaunching&&!updateInstalled&&!checkingUpdate,
   setBusy:value=>{studyLaunching=value;controls();},
   onStatus:status,
   allowQuiz:()=>$('studyQuiz').checked&&!updateInstalled,
   captureQuiz:readStudyQuiz,
   allowAI:()=>$('studyAI').checked&&!updateInstalled
 });
}else status('No se cargó el módulo de estudio. Comprueba la actualización.','error');
controls();
})();
