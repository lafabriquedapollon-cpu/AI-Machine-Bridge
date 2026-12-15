// R15-S: authenticated complementary observations; byte-only, no Windows I/O.
import {createHash} from 'node:crypto';
import {seal,open} from './AimbPortableRecovery.mjs';
import {unpackThreeJournalDelta} from './AimbThreeJournalDelta.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const exact=(o,k)=>o&&typeof o==='object'&&!Array.isArray(o)&&Object.keys(o).sort().join(',')===k;
const hex=s=>typeof s==='string'&&/^[a-f0-9]{64}$/.test(s);
const sid=s=>typeof s==='string'&&/^S-1-(?:[0-9]+-){1,14}[0-9]+$/.test(s)&&s.length<=184;
const sddl=(s,p)=>typeof s==='string'&&s.startsWith(p)&&s.length<=16384&&!/[\x00-\x1f]/.test(s);
function meta(m){
 if(!sid(m.owner)||!sid(m.group)||!sddl(m.access,'D:')||!sddl(m.sacl,'S:')||!Number.isInteger(m.attributes)||m.attributes<0||m.attributes>0xffffffff)throw Error('metadata_incomplete');
 // Native interpretation/validity of SDDL is a separate mandatory prerequisite.
 return {owner:m.owner,group:m.group,access:m.access,sacl:m.sacl,attributes:m.attributes};
}
function normalize(s,c){
 if(!exact(s,'baselinePin,capturePin,entries,locationPin,referencePin,root,version')||s.version!==1||s.referencePin!==c.refPin||s.baselinePin!==c.baselinePin||s.capturePin!==c.capturePin||s.locationPin!==c.locationPin||![s.referencePin,s.baselinePin,s.capturePin,s.locationPin].every(hex)||!Array.isArray(s.entries)||s.entries.length!==40)throw Error('supplement_binding_mismatch');
 const entries=s.entries.map((e,i)=>{
  const p=c.capture.entries[i];
  if(!exact(e,'access,attributes,group,id,kind,name,owner,representation,sacl')||e.id!==p.id||e.kind!==p.kind||e.name!==p.name||e.representation!==(p.kind==='task-xml'?'scheduler-backing-file-metadata':'file-metadata'))throw Error('supplement_identity_mismatch');
  const m=meta(e);
  for(const k of ['owner','group','access','attributes'])if(m[k]!==p[k])throw Error('known_metadata_changed');
  if(p.sacl!==null&&m.sacl!==p.sacl)throw Error('known_sacl_changed');
  return {id:e.id,kind:e.kind,name:e.name,representation:e.representation,...m};
 });
 if(!exact(s.root,'access,attributes,group,id,owner,sacl')||s.root.id!=='agent-root'||!(s.root.attributes&16))throw Error('root_metadata_incomplete');
 return {version:1,referencePin:s.referencePin,baselinePin:s.baselinePin,capturePin:s.capturePin,locationPin:s.locationPin,entries,root:{id:s.root.id,...meta(s.root)}};
}
export function supplementDigest(s,c){return sha(Buffer.from(JSON.stringify(normalize(s,c)),'utf8'));}
function pinned(s,c,pin){
 const m=normalize(s,c);
 if(!hex(pin)||sha(Buffer.from(JSON.stringify(m),'utf8'))!==pin)throw Error('supplement_pin_mismatch');
 return m;
}
export function packSaclSupplement(archive,c,before,after,expectedPin,key){
 unpackThreeJournalDelta(archive,c,key);
 const m=pinned(before,c,expectedPin);
 if(JSON.stringify(m)!==JSON.stringify(normalize(after,c)))throw Error('metadata_observation_changed');
 return seal(Buffer.from(JSON.stringify({type:'aimb-r15-sacl-supplement-v1',archiveSha256:sha(archive),supplement:m}),'utf8'),key);
}
export function unpackSaclSupplement(archive,envelope,c,expectedPin,key){
 const recovered=unpackThreeJournalDelta(archive,c,key);
 const raw=open(envelope,key);
 try{
  const w=JSON.parse(raw.toString('utf8'));
  if(!exact(w,'archiveSha256,supplement,type')||w.type!=='aimb-r15-sacl-supplement-v1'||w.archiveSha256!==sha(archive))throw Error('archive_binding_mismatch');
  const supplement=pinned(w.supplement,c,expectedPin);
  return {entries:recovered.entries,supplement,observationsCovered:41,nativeMetadataVerified:false,physicalAdmission:false};
 }finally{raw.fill(0);}
}
