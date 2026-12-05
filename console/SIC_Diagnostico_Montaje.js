// Read-only diagnostic of player mounting after the user's normal Play click.
(() => {
  const copiar = copy;
  function medir() {
    const roots = [document], vistos = new Set(roots);
    const frames = [];
    let videos = 0;
    for (let i = 0; i < roots.length; i++) {
      for (const el of roots[i].querySelectorAll('*')) {
        if (el.shadowRoot && !vistos.has(el.shadowRoot)) {
          vistos.add(el.shadowRoot);
          roots.push(el.shadowRoot);
        }
        if (el.localName === 'video') videos++;
        if (el.localName === 'iframe') {
          try {
            const u = new URL(el.getAttribute('src') || 'about:blank', location.href);
            frames.push({
              dominio: u.hostname || null,
              embed: u.pathname.startsWith('/embed')
            });
          } catch {}
        }
      }
    }
    const recursos = [...new Set(performance.getEntriesByType('resource')
      .map(r => { try { return new URL(r.name).hostname; } catch { return ''; } })
      .filter(h => /(^|\.)(youtube\.com|youtube-nocookie\.com|ytimg\.com|googlevideo\.com)$/.test(h)))];
    return { iframes: frames, videos, marcos: window.frames.length, recursos };
  }
  const antes = medir(), cambios = [], inicio = Date.now();
  let anterior = JSON.stringify(antes);
  console.log('Presiona reproducir en el video de la clase.');
  const timer = setInterval(() => {
    const ahora = medir(), firma = JSON.stringify(ahora);
    if (firma !== anterior) {
      cambios.push({ segundo: Math.round((Date.now()-inicio)/1000), ...ahora });
      anterior = firma;
    }
    if (Date.now()-inicio >= 15000) {
      clearInterval(timer);
      const resultado = { prueba: 'sic-montaje-03', antes, cambios, final: ahora };
      console.log(resultado);
      copiar(JSON.stringify(resultado, null, 2));
      console.log('Resultado copiado');
    }
  }, 500);
})();
