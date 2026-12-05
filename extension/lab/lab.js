'use strict';
(() => {
  const button=document.getElementById('run'), status=document.getElementById('status'), output=document.getElementById('output'), stages=document.getElementById('stages');
  let active=null, completed=null, runs=0, submissions=0;
  const expected=Object.freeze([2,1,null]);
  const fixture=Object.freeze([
    Object.freeze({question:'¿Cuántas ruedas tiene Zeta?',options:Object.freeze(['Dos','Cuatro','Seis'])}),
    Object.freeze({question:'¿De qué color es su batería?',options:Object.freeze(['Azul','Roja','Verde'])}),
    Object.freeze({question:'¿Cuánto pesa Zeta?',options:Object.freeze(['10 kg','20 kg','30 kg'])})
  ]);
  function record(text){const li=document.createElement('li');li.textContent=text;stages.append(li);}
  function check(value,message){if(!value)throw Error(message);}
  function render(data){output.hidden=false;output.textContent=JSON.stringify(data,null,2);status.textContent=data.aprobado?'Laboratorio aprobado.':'Error en laboratorio.';}
  async function execute(){
    if(active)return active;
    if(completed){const reused={...completed,reutilizado:true};render(reused);return reused;}
    button.disabled=true;status.textContent='Ejecutando…';stages.replaceChildren();
    const task=(async()=>{
      const lab=document.createElement('div');
      const start=performance.now();
      lab.innerHTML='<button>Cuestionario</button>';
      const access=lab.querySelector('button');
      access.onclick=()=>{access.textContent='Comenzar';access.onclick=()=>{
        lab.replaceChildren();
      };};
      let cursor=0, capture=[], selected=[], simulatedReceipt=null;
      function showQuestion(index,phase){
        check(index>=0&&index<fixture.length,'Índice fuera de rango');
        lab.replaceChildren();
        const q=fixture[index], section=document.createElement('section'), h=document.createElement('h3');
        section.dataset.index=String(index);h.textContent=q.question;section.append(h);
        q.options.forEach(text=>{
          const label=document.createElement('label'), input=document.createElement('input');
          input.type='radio';input.name='fixture-'+index;label.append(input,text);section.append(label);
        });
        const next=document.createElement('button');
        next.textContent=index===fixture.length-1?'Finalizar fase':'Siguiente';
        next.addEventListener('click',()=>{
          if(cursor!==index)return;
          cursor++;
          if(cursor<fixture.length)showQuestion(cursor,phase);
          else lab.replaceChildren();
        },{once:true});
        lab.append(section,next);
      }
      access.click();check(access.textContent==='Comenzar','Apertura incorrecta');record('Apertura simulada');
      access.click();showQuestion(0,'capture');
      for(let i=0;i<fixture.length;i++){
        const section=lab.querySelector('section');
        check(lab.querySelectorAll('section').length===1&&Number(section.dataset.index)===i,'Pantalla inesperada');
        capture.push({question:section.querySelector('h3').textContent,options:[...section.querySelectorAll('label')].map(l=>l.textContent)});
        lab.querySelector('button').click();
      }
      check(cursor===fixture.length&&capture.every((q,i)=>q.question===fixture[i].question&&q.options.join('|')===fixture[i].options.join('|')),'Captura incorrecta');
      record('3 pantallas recorridas y 9 alternativas capturadas');
      runs++;await new Promise(resolve=>setTimeout(resolve,100));
      // Fixed synthetic provider. No real inputs, DOM adapter or network.
      const simulated=[2,1,null];check(simulated.length===fixture.length&&simulated.every((v,i)=>v===null||(Number.isInteger(v)&&v>=1&&v<=capture[i].options.length)),'Respuesta inválida');
      record('Proveedor simulado: 2 respuestas y una abstención');
      cursor=0;showQuestion(0,'selection');
      for(let i=0;i<fixture.length;i++){
        const section=lab.querySelector('section'), options=[...section.querySelectorAll('input')];
        check(Number(section.dataset.index)===i,'Pantalla de selección inesperada');
        if(simulated[i]!==null)options[simulated[i]-1].click();
        const n=options.findIndex(e=>e.checked);selected.push(n<0?null:n+1);
        lab.querySelector('button').click();
      }
      check(cursor===fixture.length&&selected.every((v,i)=>v===expected[i]),'Selección inválida');
      record('Selección secuencial y abstención verificadas');
      const submit=document.createElement('button');submit.textContent='Enviar simulación';
      submit.addEventListener('click',()=>{
        submissions++;submit.disabled=true;
        simulatedReceipt=Object.freeze({fixture:'synthetic-zeta-v1',score:selected.filter((v,i)=>v===expected[i]).length,total:fixture.length});
      },{once:true});
      lab.append(submit);submit.click();submit.click();
      check(submissions===1&&simulatedReceipt?.score===fixture.length,'Resultado simulado inválido');
      record('Envío simulado único y resultado verificado');
      completed=Object.freeze({aprobado:true,entorno:'laboratorio-aislado',proveedor:'simulado',preguntas:3,alternativas:9,pantallasCapturadas:capture.length,pantallasSeleccionadas:selected.length,resultadoSimulado:simulatedReceipt,respuestas:Object.freeze(selected),consultasGroq:0,ejecuciones:runs,enviosSimulados:submissions,reutilizado:false,tiempoMs:Math.round(performance.now()-start)});
      render(completed);return completed;
    })();
    active=task;
    try{return await task;}catch(e){status.textContent='Error: '+e.message;throw e;}finally{active=null;button.disabled=false;}
  }
  button.addEventListener('click',()=>{execute().catch(()=>{});});
  // Only this isolated page exposes the fixed-fixture test entry point.
  Object.defineProperty(window,'sicLabRun',{value:execute,writable:false});
})();
