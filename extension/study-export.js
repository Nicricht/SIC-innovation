// Local study-only export. No network, course interaction, or assessment actions.
'use strict';
function collectStudyRows(doc) {
  const selector = 'transcript-segment-view-model, yt-transcript-segment-view-model, ytd-transcript-segment-renderer';
  const nodes = Array.from(doc.querySelectorAll(selector)).filter(node => !node.closest('[hidden],[aria-hidden="true"]') && !node.parentElement?.closest(selector));
  const rows = [], seen = new Set();
  let skipped = 0;
  for (const node of nodes) {
    const time = node.querySelector('.ytwTranscriptSegmentViewModelTimestamp,.ytTranscriptSegmentViewModelTimestamp,.segment-timestamp,#segment-timestamp')?.textContent?.trim();
    const caption = node.querySelector('span[role="text"],.segment-text,#segment-text,.ytTranscriptSegmentViewModelSegmentText')?.textContent?.trim();
    if (!time || !caption || !/^\d{1,4}:\d{2}(?::\d{2})?$/.test(time)) { skipped++; continue; }
    const parts = time.split(':').map(Number);
    if (parts.slice(1).some(n=>n>=60)) { skipped++; continue; }
    const sec = parts.reduce((n,p)=>n*60+p,0);
    const key = sec + '\n' + caption;
    if (!seen.has(key)) { seen.add(key); rows.push({sec,text:caption}); }
  }
  rows.sort((a,b)=>a.sec-b.sec);
  return {observed:nodes.length, skipped, rows, text:rows.map(r=>r.text).join('\n')};
}
if(typeof module==='object'&&module.exports) module.exports={collectStudyRows};
else if(location.hostname==='www.youtube.com'&&window===window.top){
  const button=document.createElement('button');
  button.textContent='SIC · Exportar transcripción TXT';
  button.style.cssText='position:fixed;bottom:18px;left:18px;z-index:2147483647;background:#26364c;color:white;border:1px solid #91abc8;border-radius:8px;padding:10px 14px;font:14px system-ui;cursor:pointer';
  button.addEventListener('click',async()=>{
    if(location.pathname!=='/watch') return;
    const id=new URL(location.href).searchParams.get('v');
    const flex=document.querySelector('ytd-watch-flexy[video-id]');
    if(!/^[A-Za-z0-9_-]{11}$/.test(id||'')||(flex&&flex.getAttribute('video-id')!==id)){alert('El video está cambiando. Vuelve a intentarlo.');return;}
    const result=collectStudyRows(document);
    if(!result.rows.length){alert('Abre Mostrar transcripción en YouTube y vuelve a pulsar el botón.');return;}
    const duration=Number(document.querySelector('video.html5-main-video,video')?.duration);
    const first=result.rows[0].sec,last=result.rows.at(-1).sec;
    const message='Exportar '+result.rows.length+' segmentos visibles ('+result.text.length+' caracteres).\nInicio: '+first+' s; último segmento: '+last+' s.\n'+(Number.isFinite(duration)?'Duración del video: '+Math.round(duration)+' s.\n':'')+'Segmentos no interpretados: '+result.skipped+'. La exportación no garantiza cobertura completa. ¿Guardar TXT local?';
    if(!confirm(message))return;
    let granted=false;
    try{
      const state=await chrome.runtime.sendMessage({type:'sic-study-export-begin'});
      if(state?.ok!==true){alert('SIC se está actualizando. Intenta nuevamente después de refrescar esta página.');return;}
      granted=true;
      if(new URL(location.href).searchParams.get('v')!==id){alert('Cambió el video. Vuelve a exportar.');return;}
      const url=URL.createObjectURL(new Blob([result.text],{type:'text/plain;charset=utf-8'}));
      const a=document.createElement('a');a.href=url;a.download='SIC-transcripcion-'+id+'.txt';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
    }catch{alert('No se pudo exportar. Comprueba la versión de SIC y refresca esta página.');}
    finally{if(granted)try{await chrome.runtime.sendMessage({type:'sic-study-export-end'});}catch{}}

  });
  const sync=()=>{if(location.pathname==='/watch'){if(!button.isConnected)document.body.append(button);}else button.remove();};
  document.addEventListener('yt-navigate-finish',sync);sync();
}
