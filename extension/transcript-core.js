// SIC: pure helpers for reading the visible YouTube transcript.
(()=>{
  'use strict';
  function seconds(t){
    t=String(t||'').trim();
    if(!/^\d{1,3}:\d{2}(?::\d{2})?$/.test(t))return null;
    const p=t.split(':').map(Number);
    if(p.slice(1).some(n=>n>=60))return null;
    return p.reduce((v,n)=>v*60+n,0);
  }
  function videoId(url){
    try{const u=new URL(url);const id=u.searchParams.get('v');return u.hostname==='www.youtube.com'&&u.pathname==='/watch'&&/^[\w-]{11}$/.test(id||'')?id:null;}catch{return null;}
  }
  function merge(map,rows){
    for(const row of rows){
      if(!Number.isFinite(row.sec)||row.sec<0||typeof row.text!=='string')continue;
      const t=row.text.replace(/\s+/g,' ').trim();
      if(t)map.set(row.sec+'\n'+t,{sec:row.sec,text:t});
    }
    return [...map.values()].sort((a,b)=>a.sec-b.sec);
  }
  function inspect(rows,duration){
    if(!rows.length||!Number.isFinite(duration)||duration<=0)return {complete:false};
    const first=rows[0].sec,last=rows[rows.length-1].sec;
    const tolerance=Math.min(120,Math.max(15,duration*.05));
    const chars=rows.reduce((n,x)=>n+x.text.length,0);
    const maxGap=rows.reduce((g,x,i)=>i?Math.max(g,x.sec-rows[i-1].sec):g,0);
    const complete=rows.length>=4&&chars>=300&&first<=tolerance&&last>=duration-tolerance&&last<=duration+5&&maxGap<=Math.max(120,tolerance*2);
    return {complete,first,last,chars,maxGap};
  }
  globalThis.SICTranscript={seconds,videoId,merge,inspect};
})();
