// Read-only diagnostic in the normal YouTube player frame. Do not record raw IDs.
(() => {
    const p = document.querySelector('#movie_player, .html5-video-player');
    const idValido = id => /^[\w-]{11}$/.test(id || '');
    let enlace = false, datos = false, coinciden = null;
    let idEnlace = null, idDatos = null;
    try {
        if (typeof p?.getVideoUrl === 'function') {
            const u = new URL(p.getVideoUrl(), location.href);
            if (['www.youtube.com','youtube.com','m.youtube.com','www.youtube-nocookie.com'].includes(u.hostname))
                idEnlace = u.searchParams.get('v');
            else if (u.hostname === 'youtu.be') idEnlace = u.pathname.slice(1);
            enlace = idValido(idEnlace);
        }
    } catch {}
    try {
        if (typeof p?.getVideoData === 'function') {
            idDatos = p.getVideoData()?.video_id;
            datos = idValido(idDatos);
        }
    } catch {}
    if (enlace && datos) coinciden = idEnlace === idDatos;
    const resultado = {
        prueba: 'sic-player-api-08',
        dominio: location.hostname,
        reproductor: !!p,
        metodoURL: typeof p?.getVideoUrl === 'function',
        metodoDatos: typeof p?.getVideoData === 'function',
        idDesdeURL: enlace,
        idDesdeDatos: datos,
        coinciden,
        duracion: Number.isFinite(document.querySelector('video')?.duration) ?
            Math.round(document.querySelector('video').duration) : null
    };
    console.log(resultado);
    copy(JSON.stringify(resultado, null, 2));
    console.log('Resultado copiado');
})();
