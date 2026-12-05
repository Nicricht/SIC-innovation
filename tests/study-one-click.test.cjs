'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const {gatherStudy,coverage,findTranscriptControl,videoState,coverageDetails,readDuration,studyTicket}=require('../extension/study-export.js');
const source=fs.readFileSync('extension/worker.js','utf8');
const start=source.indexOf('function createStudyLaunch('),end=source.indexOf('\nif(chrome.alarms',start);
assert.ok(start>=0&&end>start);
const ctx=vm.createContext({URL});vm.runInContext(source.slice(start,end),ctx);
(async()=>{
 const id='abcdefghijk',token='12345678-1234-1234-1234-123456789abc';
 let time=0,canStart=true,created=[];
 const api={runtime:{id:'extension'},tabs:{create:async x=>{created.push(x);return{id:8};}}};
 const u=ctx.createStudyLaunch(api,()=>token,()=>canStart,()=>time);
 const course={id:'extension',frameId:0,tab:{id:4},url:'https://innovacien.com/cursos/test'};
 const yt={id:'extension',frameId:0,tab:{id:8},url:'https://www.youtube.com/watch?v='+id+'#sic-study='+token};
 const call=(m,s)=>new Promise(resolve=>u.handle(m,s,resolve));
 canStart=false;assert.equal((await call({type:'sic-study-launch',id},course)).ok,false);canStart=true;
 assert.equal((await call({type:'sic-study-launch',id},course)).ok,true);
 assert.equal(created[0].url,yt.url);assert.equal(u.busy(),true);
 assert.equal((await call({type:'sic-study-launch',id},course)).ok,false);
 const claim={type:'sic-study-claim',id,token};
 assert.equal((await call(claim,{...yt,tab:{id:9}})).ok,false);
 assert.equal((await call({...claim,id:'12345678901'},yt)).ok,false);
 assert.equal((await call(claim,yt)).ok,true);
 assert.equal((await call(claim,yt)).ok,false);
 assert.equal((await call({...claim,type:'sic-study-ping'},yt)).ok,true);
 assert.equal((await call({type:'sic-study-status',token},course)).status,'working');
 assert.equal((await call({type:'sic-study-status',token},{...course,tab:{...course.tab,id:99}})).status,'unknown');
 assert.equal((await call({...claim,type:'sic-study-done',requested:true,segments:7,gaps:1,studyText:'x'.repeat(500)},yt)).ok,true);assert.equal(u.busy(),false);
 const outcome=await call({type:'sic-study-status',token},course);assert.equal(outcome.status,'requested');assert.equal(outcome.segments,7);assert.equal(outcome.gaps,1);assert.equal(outcome.studyText,undefined);
 assert.equal((await call({type:'sic-study-launch',id,studyAI:true},course)).ok,true);
 const allowedClaim=await call(claim,yt);assert.equal(allowedClaim.studyAI,true);
 assert.equal((await call({...claim,type:'sic-study-done',requested:true,segments:7,gaps:0,studyText:'x'.repeat(500)},yt)).ok,true);
 assert.equal((await call({type:'sic-study-status',token},course)).studyText,'x'.repeat(500));
 assert.equal((await call({type:'sic-study-status',token},course)).studyText,undefined);
 assert.equal((await call({type:'sic-study-launch',id,studyLocal:true},course)).ok,true);
 assert.equal(created.at(-1).active,false);
 const localClaim=await call(claim,yt);assert.equal(localClaim.studyAI,false);assert.equal(localClaim.studyLocal,true);
 assert.equal((await call({...claim,type:'sic-study-done',requested:true,segments:7,gaps:0,studyText:'x'.repeat(500)},yt)).ok,true);
 assert.equal((await call({type:'sic-study-status',token},course)).studyText,'x'.repeat(500));
 assert.equal((await call({type:'sic-study-status',token},course)).studyText,undefined);
 assert.equal((await call({type:'sic-study-launch',id},course)).ok,true);time=120001;assert.equal(u.busy(),false);
 const memory={};time=0;
 const persistentApi={...api,tabs:{...api.tabs,get:async()=>({url:course.url})},storage:{local:{get:async key=>({[key]:memory[key]}),set:async obj=>Object.assign(memory,obj)}}};
 const persistent=ctx.createStudyLaunch(persistentApi,()=>token,()=>true,()=>time);
 const pc=(m,s)=>new Promise(resolve=>persistent.handle(m,s,resolve));
 assert.equal((await pc({type:'sic-study-launch',id,persist:true,studyLocal:true},course)).ok,true);
 const storeYt={...yt,url:yt.url.replace('#sic-study=','#sic-store=')};
 assert.equal(created.at(-1).url,storeYt.url);
 assert.equal(studyTicket('#sic-store='+token).persist,true);assert.equal(studyTicket('#sic-study='+token).persist,false);assert.equal(studyTicket('#other='+token),null);
 assert.equal((await pc(claim,storeYt)).ok,false);
 assert.equal((await pc({type:'sic-study-status',token},course)).reason,'exporter-version');
 assert.equal((await pc({type:'sic-study-launch',id,persist:true,studyLocal:true},course)).ok,true);
 assert.equal((await pc({...claim,protocol:2},storeYt)).persist,true);
 const savedRows=[0,10,20,30].map(sec=>({sec,text:'Synthetic caption'}));
 assert.equal((await pc({...claim,type:'sic-study-done',saved:true,rows:savedRows,segments:4,gaps:0},storeYt)).ok,true);
 assert.equal((await pc({type:'sic-study-status',token},course)).status,'stored');
 assert.equal(Object.values(memory)[0].rows.length,4);
 assert.equal((await pc({type:'sic-study-status',token},course)).studyText,undefined);
 assert.equal((await pc({type:'sic-study-launch',id,persist:true},course)).ok,true);
 assert.equal((await pc({...claim,protocol:2},storeYt)).ok,true);
 assert.equal((await pc({...claim,type:'sic-study-done',reason:'capture'},storeYt)).ok,true);
 assert.equal((await pc({type:'sic-study-status',token},course)).reason,'capture');
 // An ordinary YouTube watch page must not create a SIC button or request capture.
 const exportSource=fs.readFileSync('extension/study-export.js','utf8');
 let ordinaryMessages=0,createdElements=0;
 const win={};win.top=win;
 const ordinaryLocation=new URL('https://www.youtube.com/watch?v='+id);
 vm.runInContext(exportSource,vm.createContext({URL,window:win,location:ordinaryLocation,
   document:{createElement:()=>{createdElements++;throw Error('unexpected element');},addEventListener:()=>{}},
   chrome:{runtime:{sendMessage:async()=>{ordinaryMessages++;return {ok:true};}}}}));
 assert.equal(createdElements,0);assert.equal(ordinaryMessages,0);
 // A ticketed store must not fall back to downloads and must send complete rows.
 const watch='https://www.youtube.com/watch?v='+id;
 assert.equal(videoState(watch,null,id),'loading');
 assert.equal(videoState(watch,'',id),'loading');
 assert.equal(videoState(watch,'12345678901',id),'loading');
 assert.equal(videoState(watch,id,id),'ready');
 assert.equal(videoState('https://www.youtube.com/watch?v=12345678901',id,id),'changed');
 let expanded=false,opened=false,clicks=0;
 const button={getBoundingClientRect:()=>({width:10,height:10}),closest:()=>null,getAttribute:()=>null,innerText:'Mostrar transcripción',click:()=>{opened=true;clicks++;}};
 const more={getBoundingClientRect:()=>({width:10,height:10}),click:()=>{expanded=true;clicks++;}};
 const line='Synthetic transcript line used only for testing. '.repeat(2);
 const rows=[0,20,40,60,80,100,115].map(sec=>({closest:()=>null,parentElement:null,querySelector:s=>({textContent:s.includes('Timestamp')?Math.floor(sec/60)+':'+String(sec%60).padStart(2,'0'):line})}));
 const doc={querySelectorAll:s=>s.startsWith('button')?(expanded?[button]:[]):(opened?rows:[]),querySelector:s=>s.includes('#expand')?more:rows[0]};
 let loading=3;
 const result=await gatherStudy(doc,{valid:async()=>loading-->0?'loading':'ready',wait:async()=>{},scrollBox:()=>null,duration:()=>120});
 assert.equal(clicks,2);assert.equal(result.rows.length,7);assert.equal(coverage(result.rows,120),true);assert.equal(coverage(result.rows,300),false);
 let finishStore;
 const storeFinished=new Promise(resolve=>{finishStore=resolve;});
 const calls=[];
 const storeDoc={
   querySelectorAll:s=>s.startsWith('button')?[]:rows,
   querySelector:s=>s.includes('ytd-watch-flexy')?{getAttribute:()=>id}:s.startsWith('video')?{duration:120}:rows[0],
   createElement:()=>{throw Error('unexpected download or overlay');},addEventListener:()=>{}
 };
 vm.runInContext(exportSource,vm.createContext({URL,window:win,location:new URL(storeYt.url),document:storeDoc,
   setTimeout:fn=>{queueMicrotask(fn);},getComputedStyle:()=>({overflowY:'visible'}),
   chrome:{runtime:{sendMessage:async m=>{
     calls.push(m);
     if(m.type==='sic-study-claim')return {ok:true,persist:true};
     if(m.type==='sic-study-done'){assert.equal(m.saved,true);assert.equal(m.rows.length,7);return {ok:true};}
     if(m.type==='sic-study-export-end')finishStore();
     return {ok:true};
   }}}}));
 await storeFinished;
 assert.equal(calls.filter(m=>m.type==='sic-study-done').length,1);
 assert.equal(calls.find(m=>m.type==='sic-study-claim').protocol,2);
 const box={scrollTop:800,clientHeight:100,scrollHeight:5000};
 const fastWaits=[];
 const full=await gatherStudy(doc,{valid:async()=> 'ready',wait:async ms=>fastWaits.push(ms),scrollBox:()=>box,duration:()=>120});
 assert.equal(full.rows.length,7);assert.equal(box.scrollTop,800);
 assert.deepEqual(fastWaits,[150,150],'direct DOM path must not scroll or wait 750 ms');
 // Synthetic virtualized transcript: delayed repaint after each move.
 const timeline=Array.from({length:30},(_,i)=>i*10);
 let pos=170,rendered=170,delay=0,scrolls=0;
 const virtualBox={clientHeight:100,scrollHeight:300,get scrollTop(){return pos;},set scrollTop(v){pos=Math.min(200,Math.max(0,v));delay=2;scrolls++;}};
 const makeRow=sec=>({closest:()=>null,parentElement:null,querySelector:s=>({textContent:s.includes('Timestamp')?Math.floor(sec/60)+':'+String(sec%60).padStart(2,'0'):line})});
 const virtualDoc={querySelectorAll:()=>timeline.slice(Math.floor(rendered/10),Math.floor(rendered/10)+10).map(makeRow),querySelector:()=>makeRow(0)};
 const virtual=await gatherStudy(virtualDoc,{valid:async()=>true,wait:async()=>{if(delay&&!--delay)rendered=pos;},scrollBox:()=>virtualBox,duration:()=>300});
 assert.equal(virtual.rows.length,30,'all virtual rows captured despite delayed repaint');
 assert.ok(scrolls>=3);assert.equal(pos,200);
 // Synthetic long-class fixture: two long caption gaps and matching endpoints.
 const secs=[0,10,20,30,40,50,60,70,80,90,100,1210,1220,1230,1240,1250,1260,1270,1280,2200,2210,2220,2230,2240,2250,2260];
 const longRows=secs.map(sec=>({sec,text:line}));
 assert.equal(coverage(longRows,2267),true);
 assert.equal(coverageDetails(longRows,2267).longGaps,2);
 assert.equal(coverageDetails(longRows,2267).maxGap,1110);
 assert.equal(coverage(longRows,2600),false);
 const gapDom=secs.map(sec=>({closest:()=>null,parentElement:null,querySelector:s=>({textContent:s.includes('Timestamp')?Math.floor(sec/60)+':'+String(sec%60).padStart(2,'0'):line})}));
 const gapDoc={querySelectorAll:()=>gapDom,querySelector:()=>gapDom[0]};
 const gapped=await gatherStudy(gapDoc,{valid:async()=>true,wait:async()=>{},scrollBox:()=>null,duration:()=>2267});
 assert.equal(gapped.rows.length,secs.length);assert.equal(gapped.details.longGaps,2);
 assert.equal(readDuration({querySelector:s=>s.startsWith('video')?{duration:NaN}:{textContent:'3:35:17'}}),12917);
 assert.equal(readDuration({querySelector:()=>null}),NaN);
 assert.equal(findTranscriptControl({querySelectorAll:()=>[]}),null);
 await assert.rejects(gatherStudy(doc,{valid:async()=>false,wait:async()=>{},scrollBox:()=>null,duration:()=>120}),/Cambió/);
 await assert.rejects(gatherStudy(doc,{valid:async()=>true,wait:async()=>{},scrollBox:()=>null,duration:()=>300}),/incompleto/);
 console.log('One-click study: ticket binding, replay rejection, idle guard, auto-open and coverage checks passed');
})().catch(e=>{console.error(e);process.exitCode=1;});
