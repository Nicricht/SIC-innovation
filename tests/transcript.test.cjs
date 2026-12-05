const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
const ctx=vm.createContext({URL});
vm.runInContext(fs.readFileSync('extension/transcript-core.js','utf8'),ctx);
const T=ctx.SICTranscript;
assert.equal(T.seconds('1:03:25'),3805);
assert.equal(T.seconds('12:34'),754);
assert.equal(T.seconds('1:70'),null);
assert.equal(T.videoId('https://www.youtube.com/watch?v=abcdefghijk'),'abcdefghijk');
assert.equal(T.videoId('https://example.com/watch?v=abcdefghijk'),null);
const map=new Map(),line='A synthetic line of caption text for integration testing, no real content.';
const rows=T.merge(map,[{sec:0,text:line},{sec:20,text:line},{sec:40,text:line},{sec:60,text:line},{sec:80,text:line},{sec:100,text:line},{sec:115,text:line}]);
assert.equal(rows.length,7);
assert.equal(T.merge(map,[{sec:0,text:line}]).length,7);
assert.equal(T.inspect(rows,120).complete,true);
assert.equal(T.inspect(rows,300).complete,false);
assert.equal(T.inspect(rows,NaN).complete,false);
assert.equal(T.inspect(rows.slice(1),120).complete,false);
const embedListeners=[];
 const embedCtx=vm.createContext({URL,location:{href:'https://www.youtube.com/embed/?autoplay=1'},document:{querySelectorAll:()=>[{href:'https://www.youtube.com/watch?v=abcdefghijk'},{href:'https://evil.example/watch?v=zzzzzzzzzzz'}]},chrome:{runtime:{id:'test-extension',onMessage:{addListener:f=>embedListeners.push(f)}}}});
 vm.runInContext(fs.readFileSync('extension/transcript-core.js','utf8'),embedCtx);
 vm.runInContext(fs.readFileSync('extension/youtube.js','utf8'),embedCtx);
 let embedReply;embedListeners[0]({type:'sic-embed-id'},{id:'test-extension'},r=>{embedReply=r;});
 assert.equal(embedReply.ids.join(','),'abcdefghijk');
 embedCtx.location.href='https://www.youtube-nocookie.com/embed?autoplay=1';
 embedCtx.document.querySelectorAll=()=>[{href:'https://m.youtube.com/watch?v=abcdefghijk'},{href:'https://youtu.be/abcdefghijk'}];
 embedListeners[0]({type:'sic-embed-id'},{id:'test-extension'},r=>{embedReply=r;});assert.equal(embedReply.ids.join(','),'abcdefghijk');
 embedCtx.document.querySelectorAll=s=>s.includes('thumbnail')?[{getAttribute:()=>null,style:{backgroundImage:'url("https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg")'}}]:[];
 embedListeners[0]({type:'sic-embed-id'},{id:'test-extension'},r=>{embedReply=r;});assert.equal(embedReply.ids.join(','),'abcdefghijk');
 embedCtx.document.querySelectorAll=s=>s.includes('thumbnail')?[{getAttribute:()=>null,style:{backgroundImage:'url("https://evil.example/vi/abcdefghijk/hqdefault.jpg")'}}]:[];
 embedListeners[0]({type:'sic-embed-id'},{id:'test-extension'},r=>{embedReply=r;});assert.equal(embedReply.ids.length,0);
// Model the real page world and isolated world sharing only DOM events.
 const handlers=new Map();
 const player={getVideoUrl:()=> 'https://www.youtube.com/watch?v=abcdefghijk',getVideoData:()=>({video_id:'abcdefghijk'})};
 const documentBridge={
   addEventListener:(name,fn)=>{if(!handlers.has(name))handlers.set(name,new Set());handlers.get(name).add(fn);},
   removeEventListener:(name,fn)=>handlers.get(name)?.delete(fn),
   dispatchEvent:event=>{for(const fn of handlers.get(event.type)||[])fn(event);},
   querySelector:()=>player,querySelectorAll:()=>[]
 };
 const CustomEvent=class{constructor(type,init){this.type=type;this.detail=init.detail;}};
 const embeddedURL=new URL('https://www.youtube-nocookie.com/embed/?autoplay=1');
 vm.runInContext(fs.readFileSync('extension/player-identity-main.js','utf8'),vm.createContext({URL,location:embeddedURL,document:documentBridge,CustomEvent}));
 const isolatedListeners=[];
 const isolated=vm.createContext({URL,location:embeddedURL,document:documentBridge,CustomEvent,chrome:{runtime:{id:'test-extension',onMessage:{addListener:f=>isolatedListeners.push(f)}}}});
 vm.runInContext(fs.readFileSync('extension/transcript-core.js','utf8'),isolated);
 vm.runInContext(fs.readFileSync('extension/youtube.js','utf8'),isolated);
 function methodResponse(){let r;isolatedListeners[0]({type:'sic-embed-id'},{id:'test-extension'},v=>{r=v;});return r.ids.join(',');}
 assert.equal(methodResponse(),'abcdefghijk');
 player.getVideoData=()=>({video_id:'zzzzzzzzzzz'});
 assert.equal(methodResponse(),'abcdefghijk,zzzzzzzzzzz');
 player.getVideoData=()=>({video_id:'short'});
 assert.equal(methodResponse(),'');
 assert.equal(handlers.get('sic-player-id-response-v2').size,0);
const worker=fs.readFileSync('extension/worker.js','utf8');
const manifest=JSON.parse(fs.readFileSync('extension/manifest.json','utf8'));
assert.match(manifest.version,/^\d+\.\d+\.\d+$/);
const [major,minor,patch]=manifest.version.split('.').map(Number);
assert.ok(major>0 || minor>4 || (minor===4 && patch>=13), 'release must not regress below 0.4.13');
assert.ok(manifest.content_scripts.some(x=>x.matches.includes('https://www.youtube.com/watch*')&&x.js.includes('study-export.js')));
assert.ok(manifest.content_scripts.some(x=>x.all_frames&&x.matches.includes('https://www.youtube.com/embed/*')));
assert.ok(manifest.permissions.includes('webNavigation'));
assert.ok(manifest.content_scripts.some(x=>x.world==='MAIN'&&x.all_frames&&x.matches.includes('https://www.youtube-nocookie.com/embed/*')&&x.js.includes('player-identity-main.js')));
assert.ok(manifest.content_scripts.some(x=>x.js.join(',')==='transcript-core.js,youtube.js'));
(async()=>{
 const listeners=[],closed=[],created=[],sent=[],queried=[];
 let wrong=false, embedIds=['abcdefghijk'];
 let frames=[{frameId:0,url:'https://innovacien.com/cursos/test'},{frameId:2,url:'https://www.youtube-nocookie.com/embed/abcdefghijk?autoplay=1'},{frameId:3,url:'https://example.org/embed/zzzzzzzzzzz'}];
 const chrome={webNavigation:{getAllFrames:async args=>{queried.push(args.tabId);return frames;}},runtime:{id:'test-extension',onMessage:{addListener:f=>listeners.push(f)}},tabs:{
   create:async x=>{created.push(x);return {id:77};},update:async()=>{},remove:async id=>{closed.push(id);},
   sendMessage:async(id,m,opts)=>{if(m.type==='sic-embed-id'){assert.equal(id,42);assert.equal(opts.frameId,2);return {url:frames.find(f=>f.frameId===2).url,ids:embedIds};}sent.push({id,m});return {videoId:wrong?'zzzzzzzzzzz':m.id,text:line.repeat(6),segments:7,duration:120,firstSec:0,lastSec:115};},
   onRemoved:{addListener:()=>{}}
 }};
 vm.runInContext(worker,vm.createContext({chrome,URL,AbortSignal,setTimeout:f=>{f();}}));
 const handler=listeners[0];
 const sender={id:chrome.runtime.id,frameId:0,tab:{id:42,url:'https://innovacien.com/cursos/test'}};
 const frameHandler=listeners.at(-1),req={type:'sic-player-frames',url:sender.tab.url};
 const result=await new Promise(resolve=>frameHandler(req,sender,resolve));
 assert.equal(result.ids.join(','),'abcdefghijk');
 assert.equal(queried.join(','),'42');
 assert.equal(frameHandler(req,{...sender,frameId:3},()=>{}),undefined);
 frames[1].url='https://www.youtube.com/embed/?autoplay=1';
 const dynamic=await new Promise(resolve=>frameHandler(req,sender,resolve));
 assert.equal(dynamic.ids.join(','),'abcdefghijk');
 assert.equal(dynamic.unresolved,0);
 frames[1].url='https://www.youtube.com/embed?autoplay=1';
 const bare=await new Promise(resolve=>frameHandler(req,sender,resolve));assert.equal(bare.ids.join(','),'abcdefghijk');
 frames[1].url='https://www.youtube.com/embed/videoseries?list=synthetic';
 const playlist=await new Promise(resolve=>frameHandler(req,sender,resolve));assert.equal(playlist.ids.join(','),'abcdefghijk');
 const lag=await new Promise(resolve=>frameHandler(req,{...sender,url:req.url,tab:{id:42,url:'https://innovacien.com/cursos/previous'}},resolve));assert.equal(lag.ids.join(','),'abcdefghijk');
 embedIds=[];const pending=await new Promise(resolve=>frameHandler(req,sender,resolve));assert.equal(pending.unresolved,1);assert.equal(pending.ids.length,0);
 embedIds=['abcdefghijk','zzzzzzzzzzz'];const conflict=await new Promise(resolve=>frameHandler(req,sender,resolve));assert.equal(conflict.ids.length,2);
 frames[1].url='https://www.youtube-nocookie.com/embed/abcdefghijk?autoplay=1';
 frames.push({frameId:4,url:'https://www.youtube.com/embed/zzzzzzzzzzz'});
 const ambiguous=await new Promise(resolve=>frameHandler(req,sender,resolve));
 assert.equal(ambiguous.ids.length,2);
 frames[0].url='https://innovacien.com/cursos/other';
 const changed=await new Promise(resolve=>frameHandler(req,sender,resolve));
 assert.equal(changed.error,'CLASS_CHANGED');
 const message={type:'sic-transcript',id:'abcdefghijk',job:'test-job'};
 assert.equal(handler(message,{...sender,tab:{id:42,url:'https://evil.example/cursos/test'}},()=>{}),undefined);
 const good=await new Promise(resolve=>{assert.equal(handler(message,sender,resolve),true);});
 assert.equal(good.videoId,message.id);
 assert.equal(created[0].active,false);
 assert.equal(closed[0],77);
 assert.equal(sent[0].m.id,message.id);
 wrong=true;
 const bad=await new Promise(resolve=>handler(message,sender,resolve));
 assert.equal(bad.error,'TRANSCRIPT_INVALID');
 assert.equal(closed.length,2);
 console.log('Transcript tests: identity, coverage, duplicate segments, tab cleanup, denied sender OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
