(async () => {
    const copiar = copy;
    const inicio = performance.now();
    const clave = "sic-sintetico-28";
    const normalizar = v => {
        if (Array.isArray(v)) return v.map(normalizar);
        if (v !== null && typeof v === "object")
            return Object.fromEntries(Object.keys(v).sort().map(k => [k, normalizar(v[k])]));
        return v;
    };
    const datos = {
        modelo: "openai/gpt-oss-120b",
        respuestas: [{id: 1, opcion: 2}, {id: 2, opcion: 3}, {id: 3, opcion: null}]
    };
    const r = {prueba: "sic-integridad-28"};
    try {
        await chrome.storage.local.set({[clave]: datos});
        const almacenado = (await chrome.storage.local.get(clave))[clave];
        r.comparacionDirecta = JSON.stringify(datos) === JSON.stringify(almacenado);
        r.integridad = JSON.stringify(normalizar(datos)) === JSON.stringify(normalizar(almacenado));
        r.respuestas = almacenado.respuestas;
        r.reutilizable = r.integridad;
    } catch (e) {
        r.error = e.message;
    } finally {
        await chrome.storage.local.remove(clave);
    }
    r.consultasGroq = 0;
    r.tiempoMs = Math.round(performance.now() - inicio);
    console.log(r);
    copiar(JSON.stringify(r, null, 2));
})();
