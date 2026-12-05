// Read-only thumbnail discovery; anonymize IDs in the copied report.
(() => {
  const ids = new Map();
  const other = new Set();
  function add(raw, source, time) {
    try {
      const u = new URL(raw, location.href);
      if (u.protocol !== 'https:' || !['img.youtube.com','i.ytimg.com'].includes(u.hostname)) return;
      const id = u.pathname.match(/^\/vi(?:_webp)?\/([\w-]{11})\/[^/]+$/)?.[1];
      if (!id) { other.add(u.pathname.split('/')[1] || '/'); return; }
      if (!ids.has(id)) ids.set(id, { candidato: ids.size+1, fuentes: new Set(), tiemposMs: [] });
      const c = ids.get(id);
      c.fuentes.add(source);
      if (Number.isFinite(time)) c.tiemposMs.push(Math.round(time));
    } catch {}
  }
  for (const r of performance.getEntriesByType('resource')) add(r.name,'recurso',r.startTime);
  const roots=[document], seen=new Set(roots);
  for (let i=0;i<roots.length;i++) {
    for (const el of roots[i].querySelectorAll('*')) {
      if (el.shadowRoot && !seen.has(el.shadowRoot)) { seen.add(el.shadowRoot); roots.push(el.shadowRoot); }
      if (el.getBoundingClientRect().width<=0 || el.getBoundingClientRect().height<=0) continue;
      for (const raw of [el.getAttribute('src'),el.getAttribute('poster'),el.currentSrc]) if(raw) add(raw,'elemento-visible');
      for (const m of (el.style?.backgroundImage||'').matchAll(/url\(["']?([^"')]+)["']?\)/g)) add(m[1],'fondo-visible');
    }
  }
  const resultado={prueba:'sic-miniatura-04',candidatos:ids.size,detalle:[...ids.values()].map(c=>({...c,fuentes:[...c.fuentes]})),otrasRutas:[...other],marcos:window.frames.length};
  console.log(resultado);
  copy(JSON.stringify(resultado,null,2));
})();
