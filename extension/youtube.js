chrome.runtime.onMessage.addListener((m,s,reply)=>{
  if(m?.type!=='sic-read')return;
  const seg=[...document.querySelectorAll('ytd-transcript-segment-renderer .segment-text')].map(e=>e.textContent.trim()).filter(Boolean);
  if(seg.length>3){reply({text:seg.join('\n')});return;}
  const btn=[...document.querySelectorAll('button,[role=button],tp-yt-paper-button')].find(e=>/^(mostrar transcripci[oó]n|show transcript)$/i.test((e.getAttribute('aria-label')||e.innerText||'').trim()));
  if(btn){btn.click();reply({pending:true});return;}
  const more=document.querySelector('ytd-watch-metadata #expand');if(more&&more.getBoundingClientRect().height)more.click();
  reply({pending:true});
});
