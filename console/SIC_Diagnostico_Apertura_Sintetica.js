(() => {
    const inicio = performance.now();
    const laboratorio = document.createElement("div");
    let aperturas = 0;
    laboratorio.innerHTML = '<button>Cuestionario</button>';
    const boton = laboratorio.querySelector("button");
    boton.addEventListener("click", () => {
        aperturas++;
        laboratorio.innerHTML = '<button>Comenzar</button>';
    }, {once: true});
    boton.click();
    boton.click();
    const comenzar = [...laboratorio.querySelectorAll("button")]
        .find(e => e.textContent.trim() === "Comenzar");
    const r = {
        prueba: "sic-apertura-37",
        entorno: "laboratorio-aislado",
        aperturaCorrecta: aperturas === 1,
        comenzarDetectado: !!comenzar,
        clicsDuplicados: aperturas > 1,
        aprobado: aperturas === 1 && !!comenzar,
        tiempoMs: Math.round(performance.now() - inicio)
    };
    console.log(r);
    copy(JSON.stringify(r, null, 2));
})();
