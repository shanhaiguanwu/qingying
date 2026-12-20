const fs=require('fs'),path=require('path'),crypto=require('crypto');
const base=process.argv[2];
const plan=JSON.parse(fs.readFileSync(path.join(base,'jinying_plan.json'),'utf8'));
const out=path.join(base,'jinying_frames');fs.mkdirSync(out,{recursive:true});
const UA='Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36';
async function get(u,what){const r=await fetch(u,{headers:{'user-agent':UA,'accept':'*/*'},signal:AbortSignal.timeout(60000)});if(!r.ok)throw new Error(what+' '+r.status+' '+u);return Buffer.from(await r.arrayBuffer());}
(async()=>{
 for(const s of plan){
  let key;
  try{key=await get(s.keyUrl,'key');if(key.length!==16)throw new Error('key len '+key.length);}catch(e){console.log('KEYERR',s.vid,String(e));continue;}
  for(const p of s.picks){
   const name=`${s.vid}_${p.pos}.ts`;
   try{
    const enc=await get(p.url,'seg');
    let plain;
    try{const d=crypto.createDecipheriv('aes-128-cbc',key,Buffer.from(s.iv,'hex'));plain=Buffer.concat([d.update(enc),d.final()]);}catch(e){plain=null;}
    if(!plain||plain[0]!==0x47){const d=crypto.createDecipheriv('aes-128-cbc',key,Buffer.from(s.iv,'hex'));d.setAutoPadding(false);plain=Buffer.concat([d.update(enc),d.final()]);}
    fs.writeFileSync(path.join(out,name),plain);
    console.log('OK',name,'enc',enc.length,'plain',plain.length,'sync',plain[0].toString(16),'segIdx',p.index,'start',p.start.toFixed(2),'dur',p.dur.toFixed(2),p.url.replace(/plist\\d+\\.ts.*/,'…'));
   }catch(e){console.log('ERR',name,String(e));}
  }
 }
})();
