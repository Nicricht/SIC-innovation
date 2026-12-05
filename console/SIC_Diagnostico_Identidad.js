// Read-only: compare a thumbnail candidate with current accessible player frames.
// No cross-origin access, no playback, no IDs or private URLs in report.
(() => {
  const thumbs = new Set(), players = new Set(), images = new Set();
  const roots = [{root: document, depth: 0}];
  const seen = new Set([document]), frames = [];
  function identify(raw, target, thumbnail = false) {
    try {
      const u = new URL(raw, location.href);
      if (u.protocol !== 'https:') return;
      let id;
      if (thumbnail && ['img.youtube.com','i.ytimg.com'].includes(u.hostname)) {
        id = u.pathname.match(/^\/vi(?:_webp)?\/([\w-]{11})\//)?.[1];
      } else if (!thumbnail && ['www.youtube.com','youtube.com','m.youtube.com','www.youtube-nocookie.com','youtube-nocookie.com'].includes(u.hostname)) {
        id = u.pathname === '/watch' ? u.searchParams.get('v') : u.pathname.match(/^\/embed\/([\w-]{11})(?:\/|$)/)?.[1];
      }
      if (/^[\w-]{11}$/.test(id || '') && !['videoseries','live_stream'].includes(id)) target.add(id);
    } catch {}
  }
  for (const r of performance.getEntriesByType('resource')) identify(r.name, thumbs, true);
  for (let i = 0; i < roots.length; i++) {
    const {root,depth} = roots[i];
    for (const el of root.querySelectorAll('*')) {
      if (el.shadowRoot && !seen.has(el.shadowRoot)) {
        seen.add(el.shadowRoot); roots.push({root:el.shadowRoot,depth});
      }
      if (el.localName === 'img' && el.getBoundingClientRect().width > 0 && el.getBoundingClientRect().height > 0) identify(el.currentSrc || el.src, images, true);
      if (el.localName !== 'iframe') continue;
      const src = el.getAttribute('src');
      let u; try { u = new URL(src || 'about:blank', location.href); } catch {}
      identify(src, players);
      let child = null;
      try { child = el.contentDocument; if (child) identify(child.URL, players); } catch {}
      frames.push({nivel:depth+1, dominio:u?.hostname||null, srcdoc:el.hasAttribute('srcdoc'), documentoAccesible:!!child});
      if (child && !seen.has(child)) {
        seen.add(child); roots.push({root:child,depth:depth+1});
      }
    }
  }
  const resultado = {
    prueba:'sic-identidad-05', candidatosMiniatura:thumbs.size,
    miniaturasVisibles:images.size, candidatosReproductor:players.size,
    coincidencias:[...players].filter(id=>thumbs.has(id)).length,
    coincidenciasVisibles:[...images].filter(id=>thumbs.has(id)).length,
    marcos:frames
  };
  console.log(resultado);
  copy(JSON.stringify(resultado,null,2));
  console.log('Resultado copiado');
})();
