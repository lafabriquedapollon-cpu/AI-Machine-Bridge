// R15-R: closed three-journal delta, byte-only; no native I/O or admission.
import {createHash} from 'node:crypto';
import {mappingDigest,packCandidate,unpackCandidate} from './AimbRecoveryMappingCandidate.mjs';
import {validateSchedulerExport} from './AimbJournalExportDelta.mjs';
export const journalSlots=Object.freeze([
 Object.freeze({id:'file-09',name:'command-agent.log'}),
 Object.freeze({id:'file-13',name:'file-agent.log'}),
 Object.freeze({id:'file-31',name:'workspace-agent.log'})
]);
const sha=b=>createHash('sha256').update(b).digest('hex');
const equalFields=(a,b,skip=[])=>Object.keys(a).every(k=>skip.includes(k)||a[k]===b[k]);
function bind(c){
 const {reference,refPin,baseline,baselinePin,capture,capturePin,locationBytes,locationPin}=c;
 if(!Buffer.isBuffer(reference)||sha(reference)!==refPin||baseline.referenceSha256!==refPin||capture.referenceSha256!==refPin)throw Error('reference_pin_mismatch');
 if(!Buffer.isBuffer(locationBytes)||!locationBytes.length||sha(locationBytes)!==locationPin)throw Error('location_pin_mismatch');
 // Location document is independently pinned, not parsed or bound to native paths by this module.
 if(mappingDigest(baseline)!==baselinePin||mappingDigest(capture)!==capturePin)throw Error('mapping_pin_mismatch');
 for(let i=0;i<40;i++){
  const a=baseline.entries[i],b=capture.entries[i],j=journalSlots.find(j=>j.id===a.id);
  if(j){
   if(a.kind!=='agent-file'||a.name!==j.name||b.kind!==a.kind||b.name!==j.name)throw Error('journal_identity_mismatch');
   if(!equalFields(a,b,['size','sha256']))throw Error('journal_metadata_changed');
  }else if(!equalFields(a,b))throw Error('static_slot_changed');
 }
}
function verifyObservation(c,id,before,after){
 const old=c.baseline.entries.find(e=>e.id===id),next=c.capture.entries.find(e=>e.id===id);
 if(!Buffer.isBuffer(before)||!Buffer.isBuffer(after)||!before.equals(after))throw Error('journal_unstable');
 if(before.length<old.size||sha(before.subarray(0,old.size))!==old.sha256)throw Error('journal_prefix_mismatch');
 if(before.length!==next.size||sha(before)!==next.sha256)throw Error('journal_capture_pin_mismatch');
}
function checkExports(entries,c){
 for(const s of c.capture.entries.filter(e=>e.kind==='task-xml')){
  const e=entries.find(e=>e.id===s.id);
  if(!e)throw Error('missing_export');
  validateSchedulerExport(e.bytes);
 }
}
export function packThreeJournalDelta(entries,c,observations,key){
 bind(c);
 if(!Array.isArray(entries)||!Array.isArray(observations)||observations.length!==3||new Set(observations.map(o=>o?.id)).size!==3)throw Error('journal_observation_inventory');
 for(const j of journalSlots){
  const o=observations.find(o=>o?.id===j.id);
  if(!o)throw Error('journal_observation_inventory');
  verifyObservation(c,j.id,o.before,o.after);
  const e=entries.find(e=>e?.id===j.id);
  if(!e||!Buffer.isBuffer(e.bytes)||!e.bytes.equals(o.before))throw Error('journal_payload_mismatch');
 }
 checkExports(entries,c);
 return packCandidate(entries,c.reference,c.refPin,c.capture,c.capturePin,key);
}
export function unpackThreeJournalDelta(envelope,c,key){
 bind(c);
 const result=unpackCandidate(envelope,c.reference,c.refPin,c.capture,c.capturePin,key);
 for(const j of journalSlots){
  const e=result.entries.find(e=>e.id===j.id);
  // Archive verifies prefix and capture pin; it cannot re-prove past observation stability.
  verifyObservation(c,j.id,e.bytes,e.bytes);
 }
 checkExports(result.entries,c);
 return {...result,physicalAdmission:false};
}
