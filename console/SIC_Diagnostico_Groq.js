(async () => {
    const copiar = copy;
    const r = {prueba: 'sic-groq-19', conectado: false};
    let token, usage = null, status = 0;
    const enviar = m => chrome.runtime.sendMessage(m);
    const url = 'http://127.0.0.1:8765/analizar';
    try {
        if (location.origin !== 'https://innovacien.com' ||
            !location.pathname.startsWith('/cursos/') ||
            !chrome.runtime?.id) throw Error('Selecciona el contexto SIC en Innovacien.');
        const salud = await fetch(url, {
            method: 'OPTIONS',
            credentials: 'omit',
            signal: AbortSignal.timeout(5000)
        });
        r.conectado = salud.ok;
        r.httpPuente = salud.status;
        if (!salud.ok) throw Error('Puente no disponible');
        const prompt = 'Prueba tecnica sintetica. Devuelve solo JSON: {"ok":true}';
        const reserva = await enviar({
            type: 'sic-groq-reserve',
            inputBytes: new TextEncoder().encode(prompt).length,
            outputCap: 512
        });
        r.cuotaAutorizada = reserva?.ok === true;
        if (!r.cuotaAutorizada) throw Error('Cuota: ' + (reserva?.reason || 'no disponible'));
        token = reserva.token;
        const inicio = performance.now();
        const respuesta = await fetch(url, {
            method: 'POST',
            headers: {'Content-Type': 'application/json'},
            body: JSON.stringify({prompt, max_completion_tokens: 512}),
            credentials: 'omit',
            cache: 'no-store',
            redirect: 'error',
            signal: AbortSignal.timeout(115000)
        });
        status = respuesta.status;
        r.httpGroq = status;
        if (respuesta.ok) {
            const data = await respuesta.json();
            usage = data.usage || null;
            r.modeloCorrecto = data.modelo === 'openai/gpt-oss-120b';
            r.respuestaValida = JSON.parse(data.respuesta).ok === true;
            r.tokens = Number.isInteger(usage?.total_tokens) ? usage.total_tokens : null;
        }
        r.tiempoMs = Math.round(performance.now() - inicio);
    } catch (e) {
        r.error = e.message;
    } finally {
        if (token) {
            try {
                const cierre = await enviar({type: 'sic-groq-settle', token, usage, status});
                r.consumoRegistrado = cierre?.ok === true;
            } catch {
                r.consumoRegistrado = false;
            }
        }
        console.log(r);
        copiar(JSON.stringify(r, null, 2));
    }
})();
