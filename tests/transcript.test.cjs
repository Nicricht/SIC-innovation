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
const worker=fs.readFileSync('extension/worker.js','utf8');
const manifest=JSON.parse(fs.readFileSync('extension/manifest.json','utf8'));
assert.equal(manifest.version,'0.4.10');
assert.ok(manifest.permissions.includes('webNavigation'));
assert.ok(manifest.content_scripts.some(x=>x.js.join(',')==='transcript-core.js,youtube.js'));
(async()=>{
 const listeners=[],closed=[],created=[],sent=[],queried=[];
 let wrong=false;
 let frames=[{frameId:0,url:'https://innovacien.com/cursos/test'},{frameId:2,url:'https://www.youtube-nocookie.com/embed/abcdefghijk?autoplay=1'},{frameId:3,url:'https://example.org/embed/zzzzzzzzzzz'}];
 const chrome={webNavigation:{getAllFrames:async args=>{queried.push(args.tabId);return frames;}},runtime:{id:'test-extension',onMessage:{addListener:f=>listeners.push(f)}},tabs:{
   create:async x=>{created.push(x);return {id:77};},update:async()=>{},remove:async id=>{closed.push(id);},
   sendMessage:async(id,m)=>{sent.push({id,m});return {videoId:wrong?'zzzzzzzzzzz':m.id,text:line.repeat(6),segments:7,duration:120,firstSec:0,lastSec:115};},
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
