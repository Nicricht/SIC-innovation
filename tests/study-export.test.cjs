'use strict';
const {collectStudyRows}=require('../extension/study-export.js');
const assert=require('node:assert/strict');
function runTests(collect, assert) {
  const modern='transcript-segment-view-model', old='ytd-transcript-segment-renderer';
  function node(tag,time,caption,hidden=false,nested=false) {
    return {tag,parentElement:{closest:()=>nested?{}:null},closest:()=>hidden?{}:null,
      querySelector(s) { if(s.includes('Timestamp')||s.includes('segment-timestamp')) return time===null?null:{textContent:time}; if(s.includes('role="text"')) return caption===null?null:{textContent:caption}; return null; }};
  }
  const doc=(...nodes)=>({querySelectorAll:s=>nodes.filter(n=>s.split(',').map(t=>t.trim()).includes(n.tag))});
  const cases=[
    ['modern',doc(node(modern,'0:00','Hola'),node(modern,'0:07','Mundo')),2,0,'Hola\nMundo'],
    ['legacy',doc(node(old,'1:00','Texto anterior')),1,0,'Texto anterior'],
    ['deduplication and ordering',doc(node(modern,'0:09','B'),node(old,'0:01','A'),node(modern,'0:01','A')),3,0,'A\nB'],
    ['hidden and nested',doc(node(modern,'0:00','visible'),node(modern,'0:00','hidden',true),node(old,'0:00','nested',false,true)),1,0,'visible'],
    ['empty',doc(),0,0,''],
    ['malformed',doc(node(modern,'0:99','bad'),node(modern,'0:00',null),node(modern,null,'missing')),3,3,''],
    ['hour and accents',doc(node(modern,'3:35:10','  Última frase\nsegunda línea  ')),1,0,'Última frase\nsegunda línea']
  ];
  for(const [name,d,n,skipped,expected] of cases){const result=collect(d);assert(result.observed===n&&result.skipped===skipped&&result.text===expected,name);}
  assert(collect(cases[6][1]).rows[0].sec===12910,'hour parsing');
  return cases.length+1;
}
console.log(runTests(collectStudyRows,(ok,name)=>assert.ok(ok,name))+' study export assertions passed');
