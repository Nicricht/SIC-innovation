(async () => {
    const copiar = copy;
    const inicio = performance.now();
    const clave = "sic-lab-39-" + crypto.randomUUID();
    const r = {prueba: "sic-integracion-39", entorno: "laboratorio-aislado", etapas: {}, consultasGroq: 0};
    const lab = document.createElement("div");
    const normalizar = v =>
        Array.isArray(v) ? v.map(normalizar) :
        v !== null && typeof v === "object" ?
            Object.fromEntries(Object.keys(v).sort().map(k => [k, normalizar(v[k])])) : v;
    try {
        lab.innerHTML = `
            <button>Cuestionario</button>
            <template>
                <section><h3>Cuantas ruedas tiene Zeta?</h3><label>Dos</label><label>Cuatro</label><label>Seis</label></section>
                <section><h3>De que color es su bateria?</h3><label>Azul</label><label>Roja</label><label>Verde</label></section>
                <section><h3>Cuanto pesa Zeta?</h3><label>10 kg</label><label>20 kg</label><label>30 kg</label></section>
            </template>
        `;
        const plantilla = lab.querySelector("template");
        lab.querySelector("button").onclick = () => {
            lab.querySelector("button").textContent = "Comenzar";
            lab.querySelector("button").onclick = () => {
                lab.replaceChildren(plantilla.content.cloneNode(true));
            };
        };
        lab.querySelector("button").click();
        r.etapas.apertura = true;
        lab.querySelector("button").click();
        const preguntas = [...lab.querySelectorAll("section")].map((e, i) => ({
            id: i + 1,
            pregunta: e.querySelector("h3").textContent,
            opciones: [...e.querySelectorAll("label")].map(o => o.textContent)
        }));
        r.preguntasCapturadas = preguntas.length;
        r.etapas.captura = preguntas.length === 3;
        if (!r.etapas.captura) throw Error("Captura incompleta");
        const contexto = "El robot ficticio Zeta tiene cuatro ruedas y una bateria azul.";
        r.consultasGroq++;
        const response = await fetch("http://127.0.0.1:8765/analizar", {
            method: "POST",
            targetAddressSpace: "loopback",
            credentials: "omit",
            headers: {"Content-Type": "application/json"},
            body: JSON.stringify({
                prompt: `Laboratorio ficticio.
                    Usa exclusivamente el contexto.
                    Devuelve solo JSON:
                    {"respuestas":[{"id":1,"opcion":2}]}
                    Opciones numeradas desde 1.
                    Si falta evidencia, usa null.
                    Contexto: ${contexto}
                    Preguntas: ${JSON.stringify(preguntas)}`,
                max_completion_tokens: 800
            }),
            signal: AbortSignal.timeout(115000)
        });
        r.http = response.status;
        if (!response.ok) throw Error("HTTP " + response.status);
        const data = await response.json();
        if (data.modelo !== "openai/gpt-oss-120b") throw Error("Modelo inesperado");
        const json = JSON.parse(data.respuesta);
        const esperado = [{id: 1, opcion: 2}, {id: 2, opcion: 1}, {id: 3, opcion: null}];
        const respuestas = [...json.respuestas].sort((a, b) => a.id - b.id);
        const iguales = (a, b) => JSON.stringify(normalizar(a)) === JSON.stringify(normalizar(b));
        r.etapas.validacion = iguales(respuestas, esperado);
        if (!r.etapas.validacion) throw Error("Respuestas incorrectas");
        const registro = {preguntas, respuestas, modelo: data.modelo};
        await chrome.storage.local.set({[clave]: registro});
        const recuperado = (await chrome.storage.local.get(clave))[clave];
        r.etapas.almacenamiento = iguales(registro, recuperado);
        r.respuestas = respuestas;
        r.tokens = data.usage?.total_tokens ?? null;
        r.aprobado = Object.values(r.etapas).every(Boolean) && r.consultasGroq === 1;
    } catch (e) {
        r.aprobado = false;
        r.error = e.message;
    } finally {
        await chrome.storage.local.remove(clave);
        r.tiempoMs = Math.round(performance.now() - inicio);
        console.log(r);
        copiar(JSON.stringify(r, null, 2));
    }
})();
