'use strict';
const assert=require('node:assert/strict');
const {parse,candidates,mount,chunks,generateNotes,embeddedCandidate,createLibrary,libraryKey,compactContext,generateCompactNotes,createBudgetRequest,ensureBridge}=require('../extension/study-video.js');
const base='https://innovacien.com/cursos/test',id='abcdefghijk',id2='12345678901';
assert.deepEqual(parse('https://img.youtube.com/vi/'+id+'/maxresdefault.jpg',base),{id,kind:'thumbnail'});
assert.deepEqual(parse('https://www.youtube.com/embed/'+id,base),{id,kind:'link'});
assert.deepEqual(parse('https://youtu.be/'+id,base),{id,kind:'link'});
assert.equal(parse('https://www.youtube.com.evil.test/watch?v='+id,base),null);
assert.equal(parse('http://www.youtube.com/watch?v='+id,base),null);
assert.equal(parse('https://www.youtube.com/embed/videoseries?list=test',base),null);
assert.equal(parse('https://www.youtube.com/embed/live_stream?channel=test',base),null);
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
assert.match(source,/Guardar en Chrome/);
assert.ok(manifest.permissions.includes('storage'));
assert.doesNotMatch(source,/onclick=testTranscript/);
assert.match(source,/const reason=studyLaunching\?'working'/);assert.match(source,/idle:!reason/);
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
 loc.href=base+'?claseId=2';allowed=false;clicks();assert.equal(sent.length,1);allowed=true;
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
 // No top-level candidates: use the route-bound frame detector, require stability.
 const samples=[{ids:[],unresolved:1},{ids:[id]},{ids:[id]},{ids:[id]}];
 const frameItem=await embeddedCandidate({send:async m=>{assert.deepEqual(m,{type:'sic-player-frames',url:base});return samples.shift();},route:base,valid:()=>true,wait:async()=>{}});
 assert.deepEqual(frameItem,{id,sources:['frame:link']});
 const codes=[];
 assert.equal(await embeddedCandidate({send:async()=>({ids:[id,id2]}),route:base,valid:()=>true,wait:async()=>{},onDiagnostic:d=>codes.push(d)}),null);
 assert.equal(codes.at(-1),'AMBIGUOUS');
 let late=0;const lateItem=await embeddedCandidate({send:async()=>++late<10?{ids:[],unresolved:1}:{ids:[id]},route:base,valid:()=>true,wait:async()=>{}});
 assert.equal(lateItem.id,id);assert.equal(late,12);
 assert.equal(await embeddedCandidate({send:async()=>({ids:[id],unresolved:1}),route:base,valid:()=>true,wait:async()=>{}}),null);
 let validRoute=true;
 assert.equal(await embeddedCandidate({send:async()=>{validRoute=false;return {ids:[id]};},route:base,valid:()=>validRoute,wait:async()=>{}}),null);
 let frameCalls=0,launched;
 const launchDone=new Promise(resolve=>{
  mount({button,panel,doc,perf:{getEntriesByType:()=>[],now:()=>0},loc,wait:async()=>{},setBusy:()=>{},send:async m=>{
    if(m.type==='sic-player-frames'){frameCalls++;return {ids:[id]};}
    assert.equal(m.type,'sic-study-launch');launched=m.id;resolve();return {ok:true};
  },schedule:()=>{}});
 });
 clicks();await launchDone;assert.equal(frameCalls,3);assert.equal(launched,id);
 const sample='Texto de prueba sobre un tema inventado.\n'.repeat(600);
 assert.equal(chunks(sample).join(''),sample);
 assert.ok(chunks(sample).every(x=>x.length<=12000));
 assert.throws(()=>chunks('x'.repeat(192001)));
 let calls=0;
 const notes=await generateNotes(sample,{signalFor:()=>undefined,request:async(url,opts)=>{
   assert.equal(url,'http://127.0.0.1:8765/analizar');
   assert.equal(opts.method,'POST');assert.equal(opts.targetAddressSpace,'loopback');const p=JSON.parse(opts.body).prompt;
   assert.ok(p.length<=16000);assert.match(p,/ejercicios originales/);calls++;
   return {ok:true,json:async()=>({modelo:'openai/gpt-oss-120b',respuesta:'Apunte sintético'})};
 }});
 assert.equal(calls,chunks(sample).length);assert.match(notes,/Apunte sintético/);
 await assert.rejects(generateNotes(sample,{signalFor:()=>undefined,valid:()=>false,request:async()=>{throw Error('unexpected');}}),/permiso/);
 await assert.rejects(generateNotes(sample,{signalFor:()=>undefined,request:async()=>({ok:false,status:403})}),/403/);
 const rows=Array.from({length:600},(_,i)=>({sec:i*10,text:i===300?'Tema especial regresión logística clasificación':'Texto sintético de estudio número '+i+' sobre datos.'}));
 const context=compactContext(rows,'regresión logística');
 assert.ok(context.text.includes('regresión logística'));assert.ok(Buffer.byteLength(context.text,'utf8')<=3900);assert.ok(context.selected<context.total);
 const overview=compactContext(rows);assert.equal(overview.seconds[0],0);assert.ok(overview.seconds.at(-1)>5000);
 assert.throws(()=>compactContext(rows,'ornitorrinco'),/No se encontraron/);
 let compactCalls=0;
 const result=await generateCompactNotes(rows,'regresión logística',{signalFor:()=>undefined,request:async(url,opts)=>{
   compactCalls++;assert.equal(opts.targetAddressSpace,'loopback');const payload=JSON.parse(opts.body);assert.ok(payload.prompt.length<16000);assert.equal(payload.max_completion_tokens,1500);
   return {ok:true,json:async()=>({modelo:'openai/gpt-oss-120b',respuesta:JSON.stringify({resumen:'Resumen',conceptos:[{concepto:'Regresión',explicacion:'Concepto',segundo:context.seconds[0]}],ejercicios:[],limitaciones:'Contexto parcial'}),usage:{prompt_tokens:500,completion_tokens:100,total_tokens:600}})};
 }});
 assert.equal(compactCalls,1);assert.equal(result.usage.total_tokens,600);assert.ok(result.inputChars<result.originalChars);
 await assert.rejects(generateCompactNotes(rows,'regresión',{signalFor:()=>undefined,request:async()=>({ok:true,json:async()=>({modelo:'openai/gpt-oss-120b',respuesta:'bad'})})}),/JSON válido/);
 const memory={},storage={get:async k=>k===null?{...memory}:{[k]:memory[k]},set:async value=>Object.assign(memory,value)};
 const library=createLibrary(storage),key=libraryKey(base,id);memory[key]={schema:1,route:base,id,revision:'r1',rows,segments:rows.length,gaps:0};
 assert.equal((await library.get(base,id)).segments,600);
 await library.patch(base,id,'r1',{notes:[result]});assert.equal((await library.list())[0].notes[0].query,'regresión logística');
 await assert.rejects(library.patch(base,id,'stale',{notes:[]}),/cambió/);
 assert.equal(await library.get(base+'?claseId=2',id),null);
 // Independent storage: video failure preserves authorized synthetic practice.
 const practiceRoute=base+'?claseId=99';
 const practiceMemory={},practiceStorage={get:async k=>k===null?{...practiceMemory}:{[k]:practiceMemory[k]},set:async value=>Object.assign(practiceMemory,value)};
 const practiceLibrary=createLibrary(practiceStorage);
 await practiceLibrary.savePractice(practiceRoute,id,questions);
 assert.equal(await practiceLibrary.get(practiceRoute,id),null,'practice-only must not suppress video retry');
 assert.deepEqual((await practiceLibrary.list())[0].questions,questions);
 assert.equal((await practiceLibrary.list())[0].practiceOnly,true);
 await assert.rejects(practiceLibrary.savePractice(practiceRoute,id2,questions,()=>false),/permiso/);
 assert.equal(await practiceLibrary.getPractice(practiceRoute,id2),null);
 practiceMemory[libraryKey(practiceRoute,id)]={schema:1,route:practiceRoute,id,revision:'video',rows,segments:rows.length,gaps:0};
 assert.deepEqual((await practiceLibrary.get(practiceRoute,id)).questions,questions);
 assert.equal((await practiceLibrary.list()).length,1);
 assert.deepEqual((await practiceLibrary.patch(practiceRoute,id,'video',{notes:[result]})).questions,questions);
 assert.equal(practiceMemory[libraryKey(practiceRoute,id)].questions,undefined,'separate writes must not overwrite worker record');
 // Exercise the actual one-click persistent path with a failed transcript launch.
 const failMemory={},failLibrary=createLibrary({get:async k=>k===null?{...failMemory}:{[k]:failMemory[k]},set:async value=>Object.assign(failMemory,value)});
 let captures=0,doneFail;
 const failed=new Promise(resolve=>{doneFail=resolve;});
 mount({button,panel,doc,perf,loc,library:failLibrary,allowQuiz:()=>true,
   captureQuiz:async()=>{captures++;return questions;},send:async()=>({ok:false}),wait:async()=>{},
   setBusy:v=>{if(!v)doneFail();},schedule:()=>{}});
 clicks();await failed;
 assert.equal(captures,1);
 assert.deepEqual((await failLibrary.list())[0].questions,questions);
 assert.equal((await failLibrary.list())[0].practiceOnly,true);
 let providerCalls=0,settled=null,probes=0,reserves=0;
 const endpoint='http://127.0.0.1:8765/analizar';
 const options={body:JSON.stringify({prompt:'test',max_completion_tokens:1500})};
 const probe=opts=>{assert.equal(opts.targetAddressSpace,'loopback');assert.equal(opts.credentials,'omit');assert.equal(opts.redirect,'error');probes++;return {ok:true,status:204};};
 const guarded=createBudgetRequest(async m=>{reserves++;return {ok:false,reason:'day'};},async(url,opts)=>{assert.equal(url,endpoint);if(opts.method==='OPTIONS')return probe(opts);providerCalls++;});
 await assert.rejects(guarded(endpoint,options),/diario/);
 assert.equal(providerCalls,0);assert.equal(reserves,1);assert.equal(probes,1);
 const offline=createBudgetRequest(async()=>{throw Error('unexpected reservation');},async(url,opts)=>{assert.equal(opts.method,'OPTIONS');throw Error('offline');});
 await assert.rejects(offline(endpoint,options),/Puente local no accesible/);
 const blocked=createBudgetRequest(async()=>{throw Error('unexpected reservation');},async()=>({ok:false,status:403}));
 await assert.rejects(blocked(endpoint,options),/HTTP 403/);
 let permitted=true;
 const revoked=createBudgetRequest(async()=>{throw Error('unexpected reservation');},async(url,opts)=>{permitted=false;return probe(opts);},()=>permitted);
 await assert.rejects(revoked(endpoint,options),/permiso/);
 await assert.rejects(guarded('http://example.test/',options),/Destino/);
 const guardedOk=createBudgetRequest(async m=>{if(m.type==='sic-groq-reserve'){assert.equal(m.inputBytes,5);return {ok:true,token:'lease'};}settled=m;return {ok:true};},async(url,opts)=>{assert.equal(url,endpoint);if(opts.method==='OPTIONS')return probe(opts);assert.equal(opts.targetAddressSpace,'loopback');providerCalls++;return {ok:true,status:200,json:async()=>({usage:{total_tokens:123},respuesta:'invalid JSON'})};});
 const wrapped=await guardedOk(endpoint,{body:JSON.stringify({prompt:'ñabc',max_completion_tokens:1500})});
 assert.equal((await wrapped.json()).respuesta,'invalid JSON');assert.equal(settled.usage.total_tokens,123);assert.equal(providerCalls,1);
 let starts=0,healthChecks=0;
 await ensureBridge(async m=>{assert.equal(m.type,'sic-bridge-start');starts++;return {ok:true};},async()=>{if(++healthChecks===1)throw Error('offline');return {ok:true,status:204};},()=>true,async()=>{});
 assert.equal(starts,1);assert.equal(healthChecks,2);
 await assert.rejects(ensureBridge(async()=>{starts++;return {ok:false,error:'KEY_MISSING'};},async()=>{throw Error('offline');},()=>true,async()=>{}),/clave Groq/);
 assert.equal(starts,2);
 await assert.rejects(ensureBridge(async()=>{throw Error('unexpected start');},async()=>({ok:false,status:403})),/403/);
 let allowedStart=true;
 await assert.rejects(ensureBridge(async()=>{throw Error('unexpected start');},async()=>{allowedStart=false;throw Error('offline');},()=>allowedStart),/permiso/);
 console.log('Study notes: limits, model response, no permission and HTTP error checks OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
