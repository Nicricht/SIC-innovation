'use strict';
const assert=require('node:assert/strict');
const {parse,candidates,mount,chunks,generateNotes}=require('../extension/study-video.js');
const base='https://innovacien.com/cursos/test',id='abcdefghijk',id2='12345678901';
assert.deepEqual(parse('https://img.youtube.com/vi/'+id+'/maxresdefault.jpg',base),{id,kind:'thumbnail'});
assert.deepEqual(parse('https://www.youtube.com/embed/'+id,base),{id,kind:'link'});
assert.deepEqual(parse('https://youtu.be/'+id,base),{id,kind:'link'});
assert.equal(parse('https://www.youtube.com.evil.test/watch?v='+id,base),null);
assert.equal(parse('http://www.youtube.com/watch?v='+id,base),null);
assert.equal(parse('https://www.youtube.com/watch?v=short',base),null);
assert.equal(parse('https://innovacien.com/assets/packages/youtube_player_iframe/assets/player.html',base),null);
const el=(tag,url,hidden=false)=>({tagName:tag,closest:()=>hidden?{}:null,getAttribute:()=>url});
const doc={querySelectorAll:()=>[el('IFRAME','https://www.youtube.com/embed/'+id),el('A','https://youtu.be/'+id),el('IMG','https://i.ytimg.com/vi/'+id2+'/hqdefault.jpg',true)]};
const perf={getEntriesByType:()=>[{name:'https://img.youtube.com/vi/'+id+'/maxresdefault.jpg',startTime:5},{name:'https://img.youtube.com/vi/'+id2+'/maxresdefault.jpg',startTime:15}]};
assert.deepEqual(candidates(doc,perf,base,10),[{id,sources:['page:link']},{id:id2,sources:['resource:thumbnail']}]);
assert.deepEqual(candidates({querySelectorAll:()=>[]},perf,base,20),[]);
assert.equal(candidates({querySelectorAll:()=>[]},perf,base,0).length,2);
console.log('Study video tests: 10 checks passed');

// The study action belongs to the existing panel, not another floating overlay.
const fs=require('node:fs');
const manifest=JSON.parse(fs.readFileSync('extension/manifest.json','utf8'));
const scripts=manifest.content_scripts.find(x=>x.matches.includes('https://innovacien.com/cursos/*')).js;
assert.ok(scripts.indexOf('study-video.js')<scripts.indexOf('panel.js'));
const source=fs.readFileSync('extension/panel.js','utf8');
assert.match(source,/SICStudyVideo\.mount\(/);
assert.match(source,/Obtener transcripción TXT/);
assert.doesNotMatch(source,/onclick=testTranscript/);
assert.match(source,/idle:!studyLaunching/);
assert.match(source,/button:\$\('go'\)/);
assert.doesNotMatch(source,/id="testTrans"|id="consent"|id="dry"/);
(async()=>{
 let clicks, sent=[],busy=[],allowed=true;
 const button={addEventListener:(type,fn)=>{assert.equal(type,'click');clicks=fn;}};
 const panel={hidden:true,children:[],replaceChildren(){this.children=[];},append(x){this.children.push(x);}};
 const loc={href:base};
 const doc={querySelectorAll:()=>[],createElement:()=>({})};
 const perf={getEntriesByType:()=>[{name:'https://img.youtube.com/vi/'+id+'/maxresdefault.jpg',startTime:5}],now:()=>10};
 mount({button,panel,doc,perf,loc,canLaunch:()=>allowed,setBusy:v=>busy.push(v),send:async m=>{sent.push(m);return {ok:true};},schedule:()=>{}});
 allowed=false;clicks();assert.equal(sent.length,0);
 allowed=true;clicks();await Promise.resolve();await Promise.resolve();
 assert.deepEqual(sent,[{type:'sic-study-launch',id}]);
 assert.deepEqual(busy,[true,false]);
 assert.equal(panel.hidden,false);
 assert.match(panel.children[0].textContent,/YouTube abierto/);
 loc.href=base+'?claseId=2';clicks();assert.equal(sent.length,1);
 // Poll a worker ticket until the browser download is requested; never report
 // success based only on opening YouTube.
 loc.href=base;sent=[];busy=[];
 let completed;const finished=new Promise(resolve=>{completed=resolve;});
 const states=['working','requested'];
 mount({button,panel,doc,perf,loc,wait:async()=>{},setBusy:v=>{busy.push(v);if(!v)completed();},send:async m=>{
   sent.push(m);
   return m.type==='sic-study-launch'?{ok:true,token:'test-token'}:{status:states.shift(),segments:12,gaps:2};
 },schedule:()=>{}});
 clicks();await finished;
 assert.deepEqual(busy,[true,false]);assert.equal(sent.length,3);
 assert.match(panel.children[0].textContent,/12 segmentos, 2 saltos largos/);
 // Both tasks are in flight before either finishes; no provider permission implied.
 let captureResolve,workerResolve,bundle,quizStarted=false,videoStarted=false;
 const capturePending=new Promise(r=>{captureResolve=r;});
 const videoPending=new Promise(r=>{workerResolve=r;});
 const doneParallel=new Promise(resolve=>{
   mount({button,panel,doc,perf,loc,wait:async()=>{},allowQuiz:()=>true,setBusy:v=>{if(!v)resolve();},
     captureQuiz:()=>{quizStarted=true;return capturePending;},onBundle:value=>{bundle=value;},
     send:async m=>{if(m.type==='sic-study-launch'){assert.equal(m.studyLocal,true);assert.equal(m.studyAI,undefined);return {ok:true,token:'parallel'};}videoStarted=true;return videoPending;},schedule:()=>{}});
 });
 clicks();for(let i=0;i<10;i++)await Promise.resolve();
 assert.equal(quizStarted,true);assert.equal(videoStarted,true);assert.equal(bundle,undefined);
 const questions=[{n:1,pregunta:'Pregunta sintética?',opciones:['A','B','C','D']}];
 captureResolve(questions);workerResolve({status:'requested',segments:7,gaps:0,studyText:'texto sintético'});
 await doneParallel;assert.equal(bundle.questions,questions);assert.equal(bundle.transcript,'texto sintético');
 const sample='Texto de prueba sobre un tema inventado.\n'.repeat(600);
 assert.equal(chunks(sample).join(''),sample);
 assert.ok(chunks(sample).every(x=>x.length<=12000));
 assert.throws(()=>chunks('x'.repeat(192001)));
 let calls=0;
 const notes=await generateNotes(sample,{signalFor:()=>undefined,request:async(url,opts)=>{
   assert.equal(url,'http://127.0.0.1:8765/analizar');
   assert.equal(opts.method,'POST');const p=JSON.parse(opts.body).prompt;
   assert.ok(p.length<=16000);assert.match(p,/ejercicios originales/);calls++;
   return {ok:true,json:async()=>({modelo:'openai/gpt-oss-120b',respuesta:'Apunte sintético'})};
 }});
 assert.equal(calls,chunks(sample).length);assert.match(notes,/Apunte sintético/);
 await assert.rejects(generateNotes(sample,{signalFor:()=>undefined,valid:()=>false,request:async()=>{throw Error('unexpected');}}),/permiso/);
 await assert.rejects(generateNotes(sample,{signalFor:()=>undefined,request:async()=>({ok:false,status:403})}),/403/);
 console.log('Study notes: limits, model response, no permission and HTTP error checks OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
