'use strict';
// Offline fixture only: no real course, browser navigation, network, answers or submissions.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const source=fs.readFileSync('extension/panel.js','utf8');
const boundary=source.indexOf('// Study runtime:');
assert.ok(boundary>0);
const ctx=vm.createContext({URL,Date});
vm.runInContext(source.slice(0,boundary),ctx);
const C=ctx.SICCore,R=ctx.SICRecovery;
function fixture(count=20){
 let started=false,clicks=0;
 const groups=Array.from({length:count},(_,i)=>[String(i+1)+'. ¿Pregunta ficticia número '+(i+1)+'?',...['A','B','C','D'].map(x=>'Alternativa ficticia '+(i+1)+' '+x)]);
 return {
  button:{label:'Comenzar cuestionario',click(){clicks++;started=true;}},
  labels:()=>started?groups.flat().concat('Enviar respuestas'):['Cuestionario',count+' preguntas','Comenzar cuestionario'],
  windows:()=>started?groups.map((g,i)=>g.concat(i+1<count?[groups[i+1][0]]:['Enviar respuestas'])):[],
  clicks:()=>clicks
 };
}
function runPracticeFixture(f,{authorized=true}={}){
 if(!authorized)throw Error('Práctica no autorizada');
 if(!R.quizSignal(f.labels(),false,false,false,true)){
   assert.equal(f.button.label,'Comenzar cuestionario');
   f.button.click();
 }
 const ledger=C.newLedger();
 for(const labels of f.windows())C.observeLedger(ledger,labels,'visible');
 const result=C.ledgerStatus(ledger);
 if(result.conflicts.length||!C.validate(result.questions,20))throw Error('Captura incompleta');
 return result.questions;
}
const unopened=fixture();
assert.equal(R.quizSignal(unopened.labels(),false,false,false,true),false);
assert.throws(()=>runPracticeFixture(unopened,{authorized:false}),/no autorizada/);
assert.equal(unopened.clicks(),0);
const result=runPracticeFixture(unopened);
assert.equal(unopened.clicks(),1);
assert.equal(result.length,20);
assert.equal(result[19].n,20);
assert.ok(result.every(q=>q.opciones.length===4));
assert.equal(runPracticeFixture(unopened).length,20);
assert.equal(unopened.clicks(),1,'no iniciar dos veces');
assert.throws(()=>runPracticeFixture(fixture(19)),/incompleta/);
console.log('Offline practice fixture: start once, 20 questions, four options, no consent, incomplete capture');
