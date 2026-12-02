const wait=ms=>new Promise(r=>setTimeout(r,ms));
chrome.runtime.onMessage.addListener((m,s,reply)=>{
  if(m?.type!=='sic-transcript' || !s.tab?.url?.startsWith('https://innovacien.com/cursos/') || !/^[\w-]{11}$/.test(m.id)) return;
  (async()=>{let tab;try{
    tab=await chrome.tabs.create({url:'https://www.youtube.com/watch?v='+m.id,active:false});
    for(let i=0;i<16;i++) {await wait(1200);try {const r=await chrome.tabs.sendMessage(tab.id,{type:'sic-read'});if(r?.text?.length>300){reply(r);return;} if(r?.error){reply(r);return;}}catch{}}
    reply({error:'YouTube no expuso una transcripción accesible en su interfaz.'});
  }catch(e){reply({error:String(e.message||e)});}finally{if(tab?.id)try{await chrome.tabs.remove(tab.id);}catch{}}})();return true;
});

chrome.runtime.onMessage.addListener((m,s,reply)=>{
  if(m?.type!=='sic-version'||!s.tab?.url?.startsWith('https://innovacien.com/cursos/'))return;
  (async()=>{try{const r=await fetch('https://raw.githubusercontent.com/Nicricht/SIC-innovation/dev/sic-asistente/extension/manifest.json',{cache:'no-store',credentials:'omit',redirect:'error',signal:AbortSignal.timeout(8000)});if(!r.ok)throw Error('HTTP '+r.status);const j=await r.json();reply({version:/^\d+\.\d+\.\d+$/.test(j.version)?j.version:null});}catch{reply({version:null});}})();return true;
});
