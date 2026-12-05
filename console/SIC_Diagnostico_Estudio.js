// SIC diagnostic: read only, does not play, download or modify anything.
// Run in the YouTube watch tab opened by SIC, in the top-page F12 console.
(() => {
  const url = new URL(location.href);
  const player = document.querySelector('ytd-watch-flexy[video-id]');
  const video = document.querySelector('video.html5-main-video,video');
  const selector = 'transcript-segment-view-model,yt-transcript-segment-view-model,ytd-transcript-segment-renderer';
  const rows = [...document.querySelectorAll(selector)].filter(n =>
    !n.closest('[hidden],[aria-hidden="true"]') && !n.parentElement?.closest(selector)
  );
  const seconds = rows.map(n => {
    const t = n.querySelector('.ytwTranscriptSegmentViewModelTimestamp,.ytTranscriptSegmentViewModelTimestamp,.segment-timestamp,#segment-timestamp')?.textContent?.trim();
    if (!/^\d{1,4}:\d{2}(?::\d{2})?$/.test(t || '')) return null;
    return t.split(':').map(Number).reduce((a,b) => a*60+b,0);
  }).filter(n => n !== null);
  const control = [...document.querySelectorAll('button,[role="button"],tp-yt-paper-button')].some(e =>
    /^(mostrar transcripci[oó]n|show transcript)$/i.test((e.getAttribute('aria-label')||e.innerText||e.textContent||'').trim())
  );
  const sic = [...document.querySelectorAll('button')].map(b => b.textContent.trim()).filter(t => t.startsWith('SIC ·'));
  const report = {
    prueba: 'sic-youtube-01',
    youtube: url.origin === 'https://www.youtube.com' && url.pathname === '/watch',
    modo: url.hash.startsWith('#sic-store=') ? 'guardar' : url.hash.startsWith('#sic-study=') ? 'study' : 'sin-marca',
    reproductorCoincide: !!player && player.getAttribute('video-id') === url.searchParams.get('v'),
    duracionSegundos: Number.isFinite(video?.duration) ? Math.round(video.duration) : null,
    botonTranscripcion: control,
    filasDOM: rows.length,
    marcasTiempo: seconds.length,
    primeraMarca: seconds.length ? Math.min(...seconds) : null,
    ultimaMarca: seconds.length ? Math.max(...seconds) : null,
    botonesSIC: sic.length,
    estadoSIC: sic.some(t=>/Guardado en Chrome/i.test(t))?'guardado':sic.some(t=>/TXT solicitado/i.test(t))?'txt-solicitado':sic.some(t=>/Buscando transcripci/i.test(t))?'buscando':sic.length?'otro':'ausente'
  };
  console.log(JSON.stringify(report,null,2));
})();
