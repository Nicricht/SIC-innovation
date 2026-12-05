// Read-only bridge in the YouTube embed's MAIN world. No network or playback.
(()=>{
'use strict';
const hosts=['www.youtube.com','youtube.com','m.youtube.com','www.youtube-nocookie.com','youtube-nocookie.com'];
if(location.protocol!=='https:'||!hosts.includes(location.hostname)||!/^\/embed(?:\/(?:videoseries|live_stream))?\/?$/.test(location.pathname))return;
const valid=id=>typeof id==='string'&&/^[\w-]{11}$/.test(id)&&!['videoseries','live_stream'].includes(id);
function urlId(raw){
 try{
   const u=new URL(raw,location.href);
   if(u.protocol!=='https:'||u.username||u.password||u.port)return null;
   let id=null;
   if(hosts.includes(u.hostname)){
     if(u.pathname==='/watch')id=u.searchParams.get('v');
     else id=u.pathname.match(/^\/embed\/([\w-]{11})\/?$/)?.[1];
   }else if(u.hostname==='youtu.be')id=u.pathname.match(/^\/([\w-]{11})\/?$/)?.[1];
   return valid(id)?id:null;
 }catch{return null;}
}
document.addEventListener('sic-player-id-request-v2',event=>{
 const nonce=event.detail;
 if(typeof nonce!=='string'||!/^[-\w]{1,100}$/.test(nonce))return;
 let fromURL=null,fromData=null;
 const p=document.querySelector('#movie_player, .html5-video-player');
 try{if(typeof p?.getVideoUrl==='function')fromURL=urlId(p.getVideoUrl());}catch{}
 try{if(typeof p?.getVideoData==='function'){const id=p.getVideoData()?.video_id;if(valid(id))fromData=id;}}catch{}
 const ids=fromURL&&fromData?[...new Set([fromURL,fromData])]:[];
 // Both methods must agree; disagreement returns both candidates to fail closed.
 document.dispatchEvent(new CustomEvent('sic-player-id-response-v2',{detail:JSON.stringify({nonce,ids})}));
});
})();
