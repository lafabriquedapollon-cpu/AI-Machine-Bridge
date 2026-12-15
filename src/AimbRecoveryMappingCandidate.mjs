// R14-B5-C contract candidate. Pure byte adapter, no filesystem, scheduler,
// privilege changes, network, credential extraction or actual Windows paths.
import {createHash} from 'node:crypto';
import {seal,open} from './AimbPortableRecovery.mjs';
export const slots=Object.freeze([
 ...Array.from({length:33},(_,i)=>'file-'+String(i+1).padStart(2,'0')),
 'dependency-01',
 ...Array.from({length:6},(_,i)=>'task-'+String(i+1).padStart(2,'0'))
]);
const sha=b=>createHash('sha256').update(b).digest('hex');
const hex=s=>typeof s==='string'&&/^[a-f0-9]{64}$/.test(s);
const exact=(o,k)=>o&&typeof o==='object'&&!Array.isArray(o)&&Object.keys(o).sort().join(',')===k;
const label=s=>typeof s==='string'&&/^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/.test(s)&&!s.endsWith('.')&&!/^(con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)/i.test(s);
const bounded=s=>typeof s==='string'&&s.length>0&&s.length<=16384;
const sid=s=>typeof s==='string'&&/^S-1-(?:[0-9]+-){1,14}[0-9]+$/.test(s)&&s.length<=184;
function normalize(m){
 if(!exact(m,'entries,referenceSha256')||!hex(m.referenceSha256)||!Array.isArray(m.entries)||m.entries.length!==40)throw Error('invalid_reference');
 const seen=new Set();
 const entries=m.entries.map((e,i)=>{
  const kind=i<33?'agent-file':i===33?'external-dependency':'task-xml';
  if(!exact(e,'access,attributes,group,id,kind,name,owner,sacl,sha256,size')||e.id!==slots[i]||e.kind!==kind||!label(e.name)||!hex(e.sha256)||!Number.isSafeInteger(e.size)||e.size<0||e.size>1024*1024||(e.size===0&&(kind!=='agent-file'||e.sha256!==sha(Buffer.alloc(0))))||!Number.isInteger(e.attributes)||e.attributes<0||e.attributes>0xffffffff||!bounded(e.access)||!sid(e.owner)||!sid(e.group)||!(e.sacl===null||bounded(e.sacl)))throw Error('invalid_mapping');
  // Identity is a typed flat label; the single external dependency has its own namespace.
  // This does not authorize paths or bind a real location; local admission must do so.
  const name=kind+':'+e.name.toLowerCase();
  if(seen.has(name))throw Error('duplicate_mapping');
  seen.add(name);
  return {id:e.id,kind:e.kind,name:e.name,size:e.size,sha256:e.sha256,attributes:e.attributes,access:e.access,owner:e.owner,group:e.group,sacl:e.sacl};
 });
 return {referenceSha256:m.referenceSha256,entries};
}
function binding(referenceBytes,expectedReferenceHash,expectedMapping,expectedMappingHash){
 if(!Buffer.isBuffer(referenceBytes)||!hex(expectedReferenceHash)||sha(referenceBytes)!==expectedReferenceHash)throw Error('reference_pin_mismatch');
 const m=normalize(expectedMapping);
 if(m.referenceSha256!==expectedReferenceHash||!hex(expectedMappingHash)||sha(Buffer.from(JSON.stringify(m),'utf8'))!==expectedMappingHash)throw Error('mapping_pin_mismatch');
 return m;
}
export function mappingDigest(mapping){return sha(Buffer.from(JSON.stringify(normalize(mapping)),'utf8'));}
function verify(wire,m){
 if(!exact(wire,'entries,mapping,version')||wire.version!==3)throw Error('invalid_format');
 if(JSON.stringify(normalize(wire.mapping))!==JSON.stringify(m))throw Error('mapping_mismatch');
 if(!Array.isArray(wire.entries)||wire.entries.length!==40)throw Error('inventory_mismatch');
 const entries=wire.entries.map((e,i)=>{
  const pin=m.entries[i];
  if(!exact(e,'data,id')||e.id!==pin.id||typeof e.data!=='string')throw Error('slot_mismatch');
  const bytes=Buffer.from(e.data,'base64');
  if(bytes.toString('base64')!==e.data||bytes.length!==pin.size||sha(bytes)!==pin.sha256)throw Error('content_mismatch');
  return {...pin,bytes};
 });
 return {entries,metadataComplete:entries.every(e=>e.sacl!==null),physicalAdmission:false};
}
export function packCandidate(entries,referenceBytes,referenceHash,mapping,mappingHash,key){
 const m=binding(referenceBytes,referenceHash,mapping,mappingHash);
 if(!Array.isArray(entries)||entries.some(e=>!e||!Buffer.isBuffer(e.bytes)))throw Error('invalid_entry');
 const wire={version:3,mapping:m,entries:entries.map(e=>({id:e.id,data:e.bytes.toString('base64')}))};
 verify(wire,m);
 return seal(Buffer.from(JSON.stringify(wire),'utf8'),key);
}
export function unpackCandidate(envelope,referenceBytes,referenceHash,mapping,mappingHash,key){
 const m=binding(referenceBytes,referenceHash,mapping,mappingHash);
 const raw=open(envelope,key);
 try{return verify(JSON.parse(raw.toString('utf8')),m);}
 finally{raw.fill(0);}
}
