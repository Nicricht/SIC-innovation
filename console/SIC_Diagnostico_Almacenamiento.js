// Run in SIC Asistente local isolated console context in the YouTube tab.
// Test an equivalent-size synthetic transcript, not actual lesson text.
(async () => {
  const copiar = copy;
  const r = { prueba: 'sic-almacenamiento-12', extensionSIC: false, escritura: false, lectura: false, limpieza: false };
  let storage, key;
  try {
    r.extensionSIC = globalThis.chrome?.runtime?.id === 'lflhmapnehihaaihccjhbnfjcpbaoecn';
    if (!r.extensionSIC || !chrome.storage?.local) throw Error('Selecciona SIC Asistente local en el contexto de la consola.');
    storage = chrome.storage.local;
    key = 'sic-diagnostic:'+crypto.randomUUID();
    const datos = Array.from({length:1288},(_,i)=>({sec:i*10,text:'Texto sintetico de prueba. '.repeat(3)}));
    const inicio = performance.now();
    await storage.set({[key]:datos});
    r.escritura = true;
    const recuperado = (await storage.get(key))[key];
    r.lectura = JSON.stringify(recuperado) === JSON.stringify(datos);
    r.segmentos = recuperado?.length || 0;
    r.bytes = await storage.getBytesInUse(key);
    r.tiempoMs = Math.round(performance.now()-inicio);
  } catch (e) {r.error = e.message;}
  finally {
    if (storage && key) {
      try {await storage.remove(key);r.limpieza = !Object.hasOwn(await storage.get(key),key);}
      catch {r.limpieza = false;}
    }
    console.log(r); copiar(JSON.stringify(r,null,2));
  }
})();
