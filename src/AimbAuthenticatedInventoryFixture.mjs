// R14-B5-A: byte-only authenticated metadata contract, not a filesystem collector.
// Opaque slots must be mapped to an independently admitted local inventory later.
import {createHash} from 'node:crypto';
import {seal,open} from './AimbPortableRecovery.mjs';
export const slots=Object.freeze([
 ...Array.from({length:33},(_,i)=>'file-'+String(i+1).padStart(2,'0')),
 ...Array.from({length:6},(_,i)=>'task-'+String(i+1).padStart(2,'0'))
]);
const sha=b=>createHash('sha256').update(b).digest('hex');
const exact=(o,keys)=>o&&typeof o==='object'&&!Array.isArray(o)&&Object.keys(o).sort().join(',')===keys;
const pinPattern=/^[a-f0-9]{64}$/;
function normalizeManifest(m){
 if(!Array.isArray(m)||m.length!==39)throw Error('inventory_mismatch');
 return m.map((p,i)=>{
  if(!exact(p,'access,attributes,id,sha256,size')||p.id!==slots[i]||
     !Number.isSafeInteger(p.size)||p.size<1||p.size>1024*1024||
     typeof p.sha256!=='string'||!pinPattern.test(p.sha256)||
     !Number.isInteger(p.attributes)||p.attributes<0||p.attributes>0xffffffff||
     typeof p.access!=='string'||p.access.length<1||p.access.length>16384)
    throw Error('invalid_manifest_entry');
  // SDDL is opaque here; native ACL semantics and path admission belong to the local adapter.
  return {id:p.id,size:p.size,sha256:p.sha256,attributes:p.attributes,access:p.access};
 });
}
function verify(wire,pins){
 if(!exact(wire,'entries,manifest,version')||wire.version!==2)throw Error('invalid_format');
 const actual=normalizeManifest(wire.manifest);
 if(JSON.stringify(actual)!==JSON.stringify(pins))throw Error('manifest_mismatch');
 if(!Array.isArray(wire.entries)||wire.entries.length!==39)throw Error('inventory_mismatch');
 return wire.entries.map((e,i)=>{
  const p=pins[i];
  if(!exact(e,'data,id')||e.id!==p.id||typeof e.data!=='string')throw Error('invalid_entry');
  const b=Buffer.from(e.data,'base64');
  if(b.toString('base64')!==e.data||b.length!==p.size||sha(b)!==p.sha256)throw Error('content_mismatch');
  return {...p,bytes:b};
 });
}
export function packMetadataFixture(entries,expected,key){
 const pins=normalizeManifest(expected);
 if(!Array.isArray(entries)||entries.some(e=>!e||!Buffer.isBuffer(e.bytes)))throw Error('invalid_entry');
 const wire={version:2,manifest:pins,entries:entries.map(e=>({id:e.id,data:e.bytes.toString('base64')}))};
 verify(wire,pins);
 return seal(Buffer.from(JSON.stringify(wire),'utf8'),key);
}
export function unpackMetadataFixture(envelope,expected,key){
 const pins=normalizeManifest(expected);
 const raw=open(envelope,key);
 try{return verify(JSON.parse(raw.toString('utf8')),pins);}
 finally{raw.fill(0);}
}
