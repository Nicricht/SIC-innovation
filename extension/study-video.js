// Independent study-only video discovery; no quiz, bridge, or network requests.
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
  if(typeof module==='object'&&module.exports){module.exports={parse,candidates};return;}
  if(window!==window.top||location.origin!=='https://innovacien.com')return;
  const host=document.createElement('div');
  host.style.cssText='position:fixed;bottom:18px;right:18px;z-index:2147483646;font:14px system-ui';
  const root=host.attachShadow({mode:'closed'});
  const button=document.createElement('button');
  button.textContent='SIC · Video de estudio';
  button.style.cssText='background:#26364c;color:white;border:1px solid #91abc8;border-radius:8px;padding:10px 14px;cursor:pointer';
  const panel=document.createElement('section');
  panel.hidden=true;
  panel.style.cssText='background:#17253a;color:white;border:1px solid #91abc8;border-radius:8px;padding:12px;max-width:320px;max-height:50vh;overflow:auto;margin-bottom:6px';
  let route=location.href, since=0;
  function sync(){
    if(route!==location.href){route=location.href;since=performance.now();panel.hidden=true;panel.replaceChildren();}
    if(location.pathname.startsWith('/cursos/')){if(!host.isConnected)document.body.append(host);}
    else host.remove();
  }
  button.addEventListener('click',()=>{
    sync();
    if(!panel.hidden){panel.hidden=true;return;}
    panel.replaceChildren();
    const intro=document.createElement('p');
    intro.textContent='Confirma el video de esta clase antes de abrirlo. Los recursos del navegador pueden pertenecer a otra clase.';
    panel.append(intro);
    const list=candidates(document,performance,route,since);
    if(!list.length){
      const msg=document.createElement('p');msg.textContent='No hay enlaces candidatos. Carga el reproductor de la clase y vuelve a buscar.';panel.append(msg);
    }
    for(const item of list.slice(0,20)){
      const a=document.createElement('a');
      a.href='https://www.youtube.com/watch?v='+item.id;
      a.target='_blank';a.rel='noopener noreferrer';
      a.textContent='Abrir video '+item.id+' en YouTube';
      a.style.cssText='display:block;color:#b9deff;margin:10px 0;overflow-wrap:anywhere';
      a.addEventListener('click',e=>{if(route!==location.href||!confirm('¿Abrir este candidato para comprobar que corresponde a la clase y estudiar su transcripción?'))e.preventDefault();});
      const label=document.createElement('small');
      label.textContent=item.sources.includes('page:link')?'Enlace en la página; comprobar identidad.':'Candidato de imagen o recurso; no verificado.';
      panel.append(label,a);
    }
    if(list.length>20){const p=document.createElement('p');p.textContent='Hay más candidatos. Verifica el enlace desde el reproductor.';panel.append(p);}
    panel.hidden=false;
  });
  root.append(panel,button);sync();setInterval(sync,1000);
})();
