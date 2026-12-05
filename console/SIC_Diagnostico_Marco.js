// Run in the top Innovacien context, then in the YouTube iframe context.
// No playback or navigation; no raw video IDs, tokens, query values or course data.
(async () => {
  const copiar = copy;
  const thumbs = new Set(), players = new Set();
  const hosts = ['www.youtube.com','youtube.com','m.youtube.com','www.youtube-nocookie.com','youtube-nocookie.com'];
  function id(raw, base, kind) {
    if (!raw) return null;
    try {
      const u = new URL(raw, base);
      if (u.protocol !== 'https:') return null;
      let v = null;
      if (kind === 'thumbnail' && ['img.youtube.com','i.ytimg.com'].includes(u.hostname))
        v = u.pathname.match(/^\/vi(?:_webp)?\/([\w-]{11})\//)?.[1];
      if (kind === 'player' && hosts.includes(u.hostname))
        v = u.pathname === '/watch' ? u.searchParams.get('v') : u.pathname.match(/^\/embed\/([\w-]{11})\/?$/)?.[1];
      if (kind === 'player' && u.hostname === 'youtu.be')
        v = u.pathname.match(/^\/([\w-]{11})\/?$/)?.[1];
      return /^[\w-]{11}$/.test(v || '') && !['videoseries','live_stream'].includes(v) ? v : null;
    } catch { return null; }
  }
  function add(set, value) { if(value) set.add(value); }
  const roots = [document], seen = new Set(roots), frames = [];
  for (const r of performance.getEntriesByType('resource'))
    add(thumbs, id(r.name, location.href, 'thumbnail'));
  add(players,id(location.href,location.href,'player'));
  for (let i=0;i<roots.length;i++) {
    for (const el of roots[i].querySelectorAll('*')) {
      if (el.shadowRoot && !seen.has(el.shadowRoot)) { seen.add(el.shadowRoot); roots.push(el.shadowRoot); }
      if (el.localName === 'iframe') {
        const src=el.getAttribute('src');
        let u; try { u=new URL(src||'about:blank',el.ownerDocument.baseURI); } catch {}
        add(players,id(src,el.ownerDocument.baseURI,'player'));
        let child; try { child=el.contentDocument; } catch {}
        frames.push({dominio:u?.hostname||null,tipo:el.hasAttribute('srcdoc')?'srcdoc':u?.pathname.startsWith('/embed')?'embed':u?.protocol||'sin-src',accesible:!!child});
        if(child&&!seen.has(child)){seen.add(child);roots.push(child);}
      }
    }
  }
  for(const a of document.querySelectorAll('a.ytp-title-link[href],.ytp-title a[href],a.ytp-youtube-button[href]'))
    add(players,id(a.href,location.href,'player'));
  async function huella(v) {
    const b=await crypto.subtle.digest('SHA-256',new TextEncoder().encode(v));
    return [...new Uint8Array(b)].slice(0,8).map(n=>n.toString(16).padStart(2,'0')).join('');
  }
  const report={prueba:'sic-marco-06',dominio:location.hostname,principal:window===window.top,
    miniaturas:await Promise.all([...thumbs].map(huella)),reproductores:await Promise.all([...players].map(huella)),marcos:frames};
  console.log(report);copiar(JSON.stringify(report,null,2));console.log('Resultado copiado');
})();
