(async () => {
    const copiar = copy;
    const inicio = performance.now();
    const resultado = {prueba: "sic-lote-26"};
    const datos = {
        contexto: "En el planeta ficticio Nuba hay siete lunas. Su bandera es violeta.",
        preguntas: [
            {id: 1, pregunta: "Cuantas lunas tiene Nuba?", opciones: ["Cinco", "Siete", "Nueve"]},
            {id: 2, pregunta: "De que color es su bandera?", opciones: ["Verde", "Roja", "Violeta"]},
            {id: 3, pregunta: "Cual es su temperatura?", opciones: ["10 C", "20 C", "30 C"]}
        ]
    };
    try {
        const r = await fetch("http://127.0.0.1:8765/analizar", {
            method: "POST",
            targetAddressSpace: "loopback",
            headers: {"Content-Type": "application/json"},
            credentials: "omit",
            body: JSON.stringify({
                prompt: `Laboratorio ficticio.
                    Responde usando exclusivamente el contexto.
                    Devuelve solo JSON:
                    {"respuestas":[{"id":1,"opcion":2}]}
                    Las opciones empiezan en 1.
                    Si falta evidencia, usa null.
                    Datos: ${JSON.stringify(datos)}`,
                max_completion_tokens: 800
            }),
            signal: AbortSignal.timeout(115000)
        });
        resultado.http = r.status;
        if (r.ok) {
            const data = await r.json();
            const json = JSON.parse(data.respuesta);
            resultado.respuestas = json.respuestas;
            resultado.validado =
                json.respuestas.length === 3 &&
                json.respuestas.find(x => x.id === 1)?.opcion === 2 &&
                json.respuestas.find(x => x.id === 2)?.opcion === 3 &&
                json.respuestas.find(x => x.id === 3)?.opcion === null;
            resultado.tokens = data.usage?.total_tokens ?? null;
        }
    } catch (e) {
        resultado.error = e.message;
    }
    resultado.tiempoMs = Math.round(performance.now() - inicio);
    console.log(resultado);
    copiar(JSON.stringify(resultado, null, 2));
})();
