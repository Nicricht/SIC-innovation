(() => {
    const inicio = performance.now();
    const lab = document.createElement("div");
    const respuestas = [{id: 1, opcion: 2}, {id: 2, opcion: 1}, {id: 3, opcion: null}];
    lab.innerHTML = `
        <section data-id="1">
            <label><input type="radio" name="p1">Dos</label>
            <label><input type="radio" name="p1">Cuatro</label>
            <label><input type="radio" name="p1">Seis</label>
        </section>
        <section data-id="2">
            <label><input type="radio" name="p2">Azul</label>
            <label><input type="radio" name="p2">Roja</label>
            <label><input type="radio" name="p2">Verde</label>
        </section>
        <section data-id="3">
            <label><input type="radio" name="p3">10 kg</label>
            <label><input type="radio" name="p3">20 kg</label>
            <label><input type="radio" name="p3">30 kg</label>
        </section>
        <button>Enviar prueba ficticia</button>
    `;
    let envios = 0;
    for (const respuesta of respuestas) {
        if (respuesta.opcion === null) continue;
        const pregunta = lab.querySelector(`section[data-id="${respuesta.id}"]`);
        pregunta.querySelectorAll("input")[respuesta.opcion - 1].click();
    }
    const seleccionadas = [...lab.querySelectorAll("section")].map(e => {
        const indice = [...e.querySelectorAll("input")].findIndex(o => o.checked);
        return {id: Number(e.dataset.id), opcion: indice === -1 ? null : indice + 1};
    });
    const correctas = seleccionadas.filter((s, i) => s.id === respuestas[i].id && s.opcion === respuestas[i].opcion).length;
    const boton = lab.querySelector("button");
    boton.addEventListener("click", () => {
        envios++;
        boton.disabled = true;
        boton.textContent = "Enviado";
    }, {once: true});
    boton.click();
    boton.click();
    const r = {
        prueba: "sic-seleccion-40",
        entorno: "laboratorio-aislado",
        seleccionadas,
        coincidencias: correctas,
        abstenciones: seleccionadas.filter(s => s.opcion === null).length,
        enviosSimulados: envios,
        envioDuplicado: envios > 1,
        consultasGroq: 0,
        aprobado: correctas === 3 && envios === 1,
        tiempoMs: Math.round(performance.now() - inicio)
    };
    console.log(r);
    copy(JSON.stringify(r, null, 2));
})();
