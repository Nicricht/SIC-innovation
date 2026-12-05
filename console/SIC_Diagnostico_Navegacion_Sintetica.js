(() => {
    const inicio = performance.now();
    const lab = document.createElement("div");
    const preguntas = [
        {texto: "¿Cuántas ruedas tiene Zeta?", opciones: ["Dos", "Cuatro", "Seis"]},
        {texto: "¿De qué color es su batería?", opciones: ["Azul", "Roja", "Verde"]},
        {texto: "¿Cuánto pesa Zeta?", opciones: ["10 kg", "20 kg", "30 kg"]}
    ];
    let indice = 0;
    const capturadas = [];
    function mostrar() {
        const p = preguntas[indice];
        lab.innerHTML = `<h3>${p.texto}</h3>
            ${p.opciones.map(o => `<label><input type="radio" name="respuesta">${o}</label>`).join("")}
            <button>Siguiente</button>`;
        lab.querySelector("button").onclick = () => {
            indice++;
            if (indice < preguntas.length) mostrar();
            else lab.innerHTML = "<h3>Finalizado</h3>";
        };
    }
    lab.innerHTML = "<button>Cuestionario</button>";
    lab.querySelector("button").onclick = () => {
        lab.innerHTML = "<button>Comenzar</button>";
        lab.querySelector("button").onclick = mostrar;
    };
    lab.querySelector("button").click();
    lab.querySelector("button").click();
    while (indice < preguntas.length) {
        capturadas.push({
            id: indice + 1,
            pregunta: lab.querySelector("h3").textContent,
            alternativas: [...lab.querySelectorAll("label")].map(e => e.textContent.trim())
        });
        lab.querySelector("button").click();
    }
    const r = {
        prueba: "sic-navegacion-38",
        entorno: "laboratorio-aislado",
        preguntasCapturadas: capturadas.length,
        alternativasCapturadas: capturadas.reduce((n, p) => n + p.alternativas.length, 0),
        preguntas: capturadas,
        finalizado: lab.textContent === "Finalizado",
        aprobado: capturadas.length === 3 && capturadas.every(p => p.alternativas.length === 3),
        consultasGroq: 0,
        tiempoMs: Math.round(performance.now() - inicio)
    };
    console.log(r);
    copy(JSON.stringify(r, null, 2));
})();
