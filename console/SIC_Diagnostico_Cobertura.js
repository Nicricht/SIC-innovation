(() => {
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
function coverageDetails(rows,duration){
  const tolerance=Math.min(120,Math.max(15,duration*.05));
  const chars=rows.reduce((n,r)=>n+r.text.length,0);
  const gaps=rows.slice(1).map((r,i)=>r.sec-rows[i].sec);
  const maxGap=gaps.reduce((n,g)=>Math.max(n,g),0);
  const endpoints=Number.isFinite(duration)&&duration>0&&rows.length>=4&&chars>=300&&rows[0].sec<=tolerance&&rows.at(-1).sec>=duration-tolerance&&rows.at(-1).sec<=duration+5;
  // Caption gaps can reflect silence or absent source captions. Keep all
  // available rows, flag gaps, and never label the result as complete.
  return {endpoints,maxGap,longGaps:gaps.filter(g=>g>Math.max(120,tolerance*2)).length};
}
function coverage(rows,duration){return coverageDetails(rows,duration).endpoints;}
function readDuration(doc){
  const video=doc.querySelector('video.html5-main-video,video');
  const d=Number(video?.duration);
  if(Number.isFinite(d)&&d>0)return d;
  const label=doc.querySelector('.ytp-time-duration')?.textContent?.trim()||'';
  if(!/^\d{1,4}:\d{2}(?::\d{2})?$/.test(label))return NaN;
  const p=label.split(':').map(Number);
  if(p.slice(1).some(n=>n>=60))return NaN;
  return p.reduce((n,x)=>n*60+x,0);
}

  const inicio = performance.now();
  const r = collectStudyRows(document);
  const duration = readDuration(document);
  const d = coverageDetails(r.rows, duration);
  const resultado = {
    prueba: 'sic-cobertura-11',
    filasDOM: r.observed,
    segmentosUnicos: r.rows.length,
    filasOmitidas: r.skipped,
    duplicados: r.observed - r.skipped - r.rows.length,
    caracteresTexto: r.text.length,
    duracion: Number.isFinite(duration) ? Math.round(duration) : null,
    primerSegundo: r.rows[0]?.sec ?? null,
    ultimoSegundo: r.rows.at(-1)?.sec ?? null,
    extremosVerificados: d.endpoints,
    saltosLargos: d.longGaps,
    mayorSalto: d.maxGap,
    tiempoMs: Math.round(performance.now() - inicio)
  };
  console.log(resultado);
  copy(JSON.stringify(resultado, null, 2));
})();
