(async () => {
    const copiar = copy;
    const inicio = performance.now();
    const clave = "sic-lab-41-" + crypto.randomUUID();
    const r = {prueba:"sic-integral-41",entorno:"laboratorio-aislado",etapas:{},consultasGroq:0,enviosSimulados:0};
    const lab = document.createElement("div");
    const normalizar = v => Array.isArray(v) ? v.map(normalizar) : v !== null && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map(k=>[k,normalizar(v[k])])) : v;
    const iguales = (a,b) => JSON.stringify(normalizar(a)) === JSON.stringify(normalizar(b));
    try {
        lab.innerHTML = `<button>Cuestionario</button><template>
          <section data-id="1"><h3>Cuantas ruedas tiene Zeta?</h3><label><input type="radio" name="p1">Dos</label><label><input type="radio" name="p1">Cuatro</label><label><input type="radio" name="p1">Seis</label></section>
          <section data-id="2"><h3>De que color es su bateria?</h3><label><input type="radio" name="p2">Azul</label><label><input type="radio" name="p2">Roja</label><label><input type="radio" name="p2">Verde</label></section>
          <section data-id="3"><h3>Cuanto pesa Zeta?</h3><label><input type="radio" name="p3">10 kg</label><label><input type="radio" name="p3">20 kg</label><label><input type="radio" name="p3">30 kg</label></section>
          <button>Enviar prueba ficticia</button></template>`;
        const plantilla = lab.querySelector("template");
        const acceso = lab.querySelector("button");
        acceso.onclick = () => {
            acceso.textContent = "Comenzar";
            acceso.onclick = () => lab.replaceChildren(plantilla.content.cloneNode(true));
        };
        acceso.click();
        r.etapas.apertura = acceso.textContent === "Comenzar";
        acceso.click();
        const preguntas = [...lab.querySelectorAll("section")].map(e=>({id:Number(e.dataset.id),pregunta:e.querySelector("h3").textContent,opciones:[...e.querySelectorAll("label")].map(o=>o.textContent.trim())}));
        r.etapas.inicio = preguntas.length > 0;
        r.etapas.captura = preguntas.length === 3 && preguntas.every(p=>p.opciones.length===3);
        if(!r.etapas.captura) throw Error("Captura incompleta");
        const esperado = [{id:1,opcion:2},{id:2,opcion:1},{id:3,opcion:null}];
        const procesar = async () => {
            const previo = (await chrome.storage.local.get(clave))[clave];
            if(previo){
                if(!iguales(previo.respuestas,esperado)) throw Error("Cache alterada");
                return {registro:previo,cache:true};
            }
            r.consultasGroq++;
            const response = await fetch("http://127.0.0.1:8765/analizar",{
                method:"POST",targetAddressSpace:"loopback",credentials:"omit",headers:{"Content-Type":"application/json"},
                body:JSON.stringify({prompt:`Laboratorio ficticio.
                        Contexto: Zeta tiene cuatro ruedas
                        y una bateria azul.
                        Usa solo el contexto.
                        Opciones numeradas desde 1.
                        Si falta informacion, usa null.
                        Devuelve exclusivamente JSON:
                        {"respuestas":[{"id":1,"opcion":2}]}
                        Preguntas: ${JSON.stringify(preguntas)}`,max_completion_tokens:800}),
                signal:AbortSignal.timeout(115000)
            });
            r.http=response.status;
            if(!response.ok)throw Error("HTTP "+response.status);
            const data=await response.json();
            if(data.modelo!=="openai/gpt-oss-120b")throw Error("Modelo inesperado");
            const json=JSON.parse(data.respuesta);
            const respuestas=[...json.respuestas].sort((a,b)=>a.id-b.id);
            r.etapas.validacion=iguales(respuestas,esperado);
            if(!r.etapas.validacion)throw Error("Respuestas no validadas");
            const registro={respuestas,modelo:data.modelo,tokens:data.usage?.total_tokens??null,enviado:false};
            await chrome.storage.local.set({[clave]:registro});
            r.etapas.almacenamiento=iguales(registro,(await chrome.storage.local.get(clave))[clave]);
            if(!r.etapas.almacenamiento)throw Error("Integridad incorrecta");
            return {registro,cache:false};
        };
        const primera=await procesar();
        for(const a of primera.registro.respuestas){
            if(a.opcion===null)continue;
            lab.querySelector(`section[data-id="${a.id}"]`).querySelectorAll("input")[a.opcion-1].click();
        }
        const seleccionadas=[...lab.querySelectorAll("section")].map(e=>{
            const i=[...e.querySelectorAll("input")].findIndex(o=>o.checked);
            return {id:Number(e.dataset.id),opcion:i===-1?null:i+1};
        });
        r.etapas.seleccion=iguales(seleccionadas,esperado);
        if(!r.etapas.seleccion)throw Error("Seleccion incorrecta");
        const enviar=async()=>{
            const registro=(await chrome.storage.local.get(clave))[clave];
            if(registro.enviado)return false;
            registro.enviado=true;
            await chrome.storage.local.set({[clave]:registro});
            r.enviosSimulados++;
            lab.querySelector("button").disabled=true;
            lab.querySelector("button").textContent="Enviado";
            return true;
        };
        r.etapas.envioSimulado=await enviar();
        const segunda=await procesar();
        r.etapas.recuperacion=segunda.cache;
        r.etapas.sinEnvioDuplicado=!(await enviar());
        r.etapas.resultadoVerificado=segunda.registro.enviado===true&&iguales(seleccionadas,esperado);
        r.respuestas=seleccionadas;
        r.tokens=segunda.registro.tokens;
        r.aprobado=Object.values(r.etapas).every(Boolean)&&r.consultasGroq===1&&r.enviosSimulados===1;
    }catch(e){r.aprobado=false;r.error=e.message;}
    finally{
        try{await chrome.storage.local.remove(clave);r.limpieza=!(await chrome.storage.local.get(clave))[clave];}
        catch{r.limpieza=false;}
        r.tiempoMs=Math.round(performance.now()-inicio);
        console.log(r);
        copiar(JSON.stringify(r,null,2));
    }
})();
