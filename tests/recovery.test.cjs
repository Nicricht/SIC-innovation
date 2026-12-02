const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');
(async()=>{
for(const path of ['console/SIC_Prueba_Consola.js','extension/panel.js']){
 const code=fs.readFileSync(path,'utf8'), ctx=vm.createContext({Date,URL});
 vm.runInContext(code.slice(0,code.indexOf('})();')+5),ctx);
 const r=ctx.SICRecovery;
 assert.equal(r.VERSION,'0.4.0');
 assert.equal(r.compareVersion('0.10.0','0.4.0'),1);
 assert.equal(r.compareVersion('0.4.0','0.4.0'),0);
 assert.equal(r.compareVersion('bad','0.4.0'),null);
 assert.equal(r.retryDelay(403,0),null);
 assert.equal(r.retryDelay(401,0),null);
 assert.equal(r.retryDelay(429,0,true),null);
 assert.equal(r.retryDelay(429,0),65000);
 assert.equal(r.retryDelay(429,2),null);
 assert.equal(r.retryDelay(502,1),6000);
 assert.equal(r.retryDelay(0,1),null);
 const input={version:r.VERSION,classId:'test',stage:'extracting',dry:true,active:true,resumes:0,uncertain:false,at:Date.now(),secret:'should not persist'};
 const c=r.checkpoint(JSON.stringify(input),'test');
 assert.equal(r.canResume(c),true);
 assert.equal('secret' in c,false);
 assert.equal(r.checkpoint(input,'other'),null);
 assert.equal(r.checkpoint({...input,at:Date.now()-90000000},'test'),null);
 assert.equal(r.canResume({...c,resumes:1}),false);
 assert.equal(r.canResume({...c,dry:false}),false);
 assert.equal(r.canResume({...c,uncertain:true}),false);
 assert.equal(r.canSubmit({...c,stage:'submit-pending'}),false);
 assert.equal(r.canSubmit({...c,uncertain:true}),false);
 assert.equal(r.canSubmit(c),true);
 const e=r.event('private course title','private API error',500);
 assert.equal(e.stage,'error');assert.equal(e.code,'UNKNOWN');assert.equal(e.count,100);
 assert.ok(code.includes("if(!saved()?.uncertain)"));
 assert.ok(code.includes("$('consent').disabled=true"));
}
console.log('Recovery tests: OK (both entrypoints)');
})().catch(e=>{console.error(e);process.exitCode=1;});
