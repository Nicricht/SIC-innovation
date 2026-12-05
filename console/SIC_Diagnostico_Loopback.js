(async () => {
    const copiar = copy;
    const r = {prueba: 'sic-loopback-23'};
    try {
        r.permiso = (await navigator.permissions.query({name:'loopback-network'})).state;
    } catch {
        r.permiso = 'no reconocido';
    }
    try {
        const res = await fetch('http://127.0.0.1:8765/analizar', {
            method: 'OPTIONS',
            targetAddressSpace: 'loopback',
            credentials: 'omit',
            signal: AbortSignal.timeout(5000)
        });
        r.http = res.status;
        r.conectado = res.ok;
    } catch(e) {
        r.conectado = false;
        r.error = e.message;
    }
    console.log(r);
    copiar(JSON.stringify(r,null,2));
})();
