const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
for(const path of ['console/SIC_Prueba_Consola.js','extension/panel.js']){
 const code=fs.readFileSync(path,'utf8');
 const coreStart=code.indexOf('(() => {');
 const end=code.indexOf('})();',coreStart);
 assert.ok(end>0);
 const ctx=vm.createContext({URL});
 vm.runInContext(code.slice(0,end+5),ctx);
 const c=ctx.SICCore;
 assert.equal(c.norm('  ÁRBOL  '),'arbol');
 const qs=[...c.parse(['1','¿Qué es una prueba?','A','B','C','D']).values()];
 assert.equal(c.validate(qs,1),true);
 assert.equal(c.validate(qs,2),false);
 assert.equal(c.videoId('https://www.youtube.com/watch?v=abcdefghijk'),'abcdefghijk');
 assert.equal(c.videoId('https://example.org/watch?v=abcdefghijk'),null);
 assert.ok(c.context('prueba de ejemplo',qs[0]).includes('prueba'));
}
console.log('Pruebas de funciones puras: OK');
