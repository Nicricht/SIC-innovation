// Read-only diagnostic: inspect accessible open shadow roots, without
// exposing class URLs, credentials, text of lessons, or video IDs.
(() => {
  const roots = [document], seen = new Set(roots);
  const frames = [], hosts = {};
  let videos = 0, flutter = 0;
  for (let i = 0; i < roots.length; i++) {
    for (const el of roots[i].querySelectorAll('*')) {
      if (el.shadowRoot && !seen.has(el.shadowRoot)) {
        seen.add(el.shadowRoot);
        roots.push(el.shadowRoot);
        hosts[el.localName] = (hosts[el.localName] || 0) + 1;
      }
      if (el.localName.startsWith('flt-')) flutter++;
      if (el.localName === 'video') videos++;
      if (el.localName === 'iframe') {
        let tipo = 'sin-src', dominio = null;
        try {
          const u = new URL(el.getAttribute('src') || 'about:blank', location.href);
          dominio = u.hostname || null;
          tipo = u.pathname.startsWith('/embed') ? 'embed' : u.protocol === 'about:' ? 'about' : 'otro';
        } catch {}
        frames.push({ profundidad: i === 0 ? 'principal' : 'shadow', dominio, tipo });
      }
    }
  }
  const resultado = {
    prueba: 'sic-shadow-02',
    dominio: location.hostname,
    contextoPrincipal: window === window.top,
    shadowRoots: roots.length - 1,
    hosts,
    elementosFlutter: flutter,
    iframes: frames,
    videos,
    marcosHijos: window.frames.length
  };
  console.log(resultado);
  copy(JSON.stringify(resultado, null, 2));
  console.log('Resultado copiado');
})();
