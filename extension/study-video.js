// Study-only video discovery and main-panel control; no quiz or bridge access.
'use strict';
(() => {
  const youtubeHosts = new Set(['www.youtube.com','youtube.com','m.youtube.com','www.youtube-nocookie.com','youtube-nocookie.com']);
  const thumbHosts = new Set(['img.youtube.com','i.ytimg.com']);
  function parse(raw, base) {
    try {
      const u = new URL(raw, base);
      if(u.protocol !== 'https:' || u.username || u.password || u.port) return null;
      let id = null, kind = null;
      if(youtubeHosts.has(u.hostname)) {
        if(u.pathname === '/watch') id=u.searchParams.get('v');
        else id=u.pathname.match(/^\/embed\/([A-Za-z0-9_-]{11})\/?$/)?.[1];
        kind='link';
      } else if(u.hostname === 'youtu.be') {
        id=u.pathname.match(/^\/([A-Za-z0-9_-]{11})\/?$/)?.[1]; kind='link';
      } else if(thumbHosts.has(u.hostname)) {
        id=u.pathname.match(/^\/vi(?:_webp)?\/([A-Za-z0-9_-]{11})\/[^/]+$/)?.[1]; kind='thumbnail';
      }
      return /^[A-Za-z0-9_-]{11}$/.test(id||'')?{id,kind}:null;
    } catch {return null;}
  }
  function candidates(doc, perf, base, since=0) {
    const found=new Map();
    function add(raw, origin) {
      if(!raw)return;
      const hit=parse(raw,base);
      if(!hit)return;
      const item=found.get(hit.id)||{id:hit.id,sources:new Set()};
      item.sources.add(origin+':'+hit.kind);found.set(hit.id,item);
    }
    for(const el of doc.querySelectorAll('iframe[src],a[href],img[src],video[poster]')) {
      if(el.closest('[hidden],[aria-hidden="true"]'))continue;
      const tag=el.tagName.toLowerCase(), attr=tag==='a'?'href':tag==='video'?'poster':'src';
      add(el.getAttribute(attr),'page');
    }
    for(const entry of perf.getEntriesByType('resource')) {
      if(Number.isFinite(entry.startTime)&&entry.startTime>=since)add(entry.name,'resource');
    }
    return Array.from(found.values(),item=>({id:item.id,sources:[...item.sources]}));
  }
  function mount({button,panel,canLaunch=()=>true,setBusy=()=>{},doc=document,perf=performance,loc=location,send=m=>chrome.runtime.sendMessage(m),schedule=setInterval}) {
  if(!button||!panel)return;
  panel.hidden=true;
  let route=loc.href, since=0;
  function sync(){
    if(route!==loc.href){route=loc.href;since=perf.now();panel.hidden=true;panel.replaceChildren();}
  }
  let launching=false;
  async function launch(item,expectedRoute){
    if(launching||!canLaunch()||expectedRoute!==loc.href)return;
    launching=true;setBusy(true);
    panel.replaceChildren();panel.hidden=false;
    const msg=doc.createElement('p');
    msg.textContent='Abriendo YouTube para obtener y guardar el TXT automáticamente…';
    panel.append(msg);
    try{
      const r=await send({type:'sic-study-launch',id:item.id});
      msg.textContent=r?.ok?'YouTube abierto. SIC buscará y guardará la transcripción sin más clics. Comprueba que el título corresponde a la clase.':'No se pudo iniciar. Comprueba que SIC no esté actualizándose y vuelve a intentar.';
    }catch{msg.textContent='Actualiza o refresca SIC cuando sea seguro y vuelve a intentar.';}
    finally{launching=false;setBusy(false);}
  }
  button.addEventListener('click',()=>{
    sync();if(launching||!canLaunch())return;
    panel.replaceChildren();
    const list=candidates(doc,perf,route,since);
    if(list.length===1){void launch(list[0],route);return;}
    const intro=doc.createElement('p');
    intro.textContent=list.length?'Hay varios videos posibles. Elige uno para obtener su TXT automáticamente.':'No hay candidatos. Carga el reproductor y vuelve a buscar.';
    panel.append(intro);
    const expectedRoute=route;
    for(const item of list.slice(0,20)){
      const choice=doc.createElement('button');
      choice.textContent='Obtener transcripción · '+item.id;
      choice.style.cssText='display:block;margin:10px 0;padding:8px;cursor:pointer';
      choice.addEventListener('click',()=>{void launch(item,expectedRoute);});
      panel.append(choice);
    }
    if(list.length>20){const p=doc.createElement('p');p.textContent='Hay más candidatos. Verifica el enlace desde el reproductor.';panel.append(p);}
    panel.hidden=false;
  });
  sync();schedule(sync,1000);
  }
  if(typeof module==='object'&&module.exports){module.exports={parse,candidates,mount};return;}
  if(window===window.top&&location.origin==='https://innovacien.com')globalThis.SICStudyVideo={mount};
})();
