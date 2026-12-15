// Structured recovery format for the isolated R14-B fixture only.
// No production paths, DPAPI, ACL changes, task imports or key storage.
import {createHash} from 'node:crypto';
import {seal,open} from './AimbPortableRecovery.mjs';
const names=[...Array.from({length:33},(_,i)=>'file-'+String(i+1).padStart(2,'0')+'.bin'),...Array.from({length:6},(_,i)=>'task-'+String(i+1).padStart(2,'0')+'.xml')];
export const fixtureNames=Object.freeze(names);
const digest=b=>createHash('sha256').update(b).digest('hex');
function validManifest(pins){
 if(!Array.isArray(pins)||pins.length!==names.length)throw Error('inventory_mismatch');
 for(let i=0;i<names.length;i++){
  const p=pins[i];
  if(!p||Object.keys(p).sort().join(',')!=='name,sha256,size'||p.name!==names[i]||!Number.isSafeInteger(p.size)||p.size<1||p.size>1024*1024||typeof p.sha256!=='string'||!/^[a-f0-9]{64}$/.test(p.sha256))throw Error('invalid_pin');
 }
}
function validate(entries,pins){
 validManifest(pins);
 if(!Array.isArray(entries)||entries.length!==names.length)throw Error('inventory_mismatch');
 return entries.map((e,i)=>{
  const p=pins[i];
  if(!e||Object.keys(e).sort().join(',')!=='data,name'||e.name!==p.name||typeof e.data!=='string')throw Error('invalid_entry');
  const b=Buffer.from(e.data,'base64');
  if(b.toString('base64')!==e.data||b.length!==p.size||digest(b)!==p.sha256)throw Error('pin_mismatch');
  return {name:e.name,bytes:b};
 });
}
export function packFixture(entries,pins,key){
 if(!Array.isArray(entries)||entries.some(e=>!e||!Buffer.isBuffer(e.bytes)))throw Error('invalid_entry');
 const wire=entries.map(e=>({name:e.name,data:e.bytes.toString('base64')}));
 validate(wire,pins);
 return seal(Buffer.from(JSON.stringify({version:1,entries:wire}),'utf8'),key);
}
export function unpackFixture(envelope,pins,key){
 const bytes=open(envelope,key);
 try{
  const doc=JSON.parse(bytes.toString('utf8'));
  if(!doc||Object.keys(doc).sort().join(',')!=='entries,version'||doc.version!==1)throw Error('invalid_format');
  return validate(doc.entries,pins);
 }finally{bytes.fill(0);}
}
