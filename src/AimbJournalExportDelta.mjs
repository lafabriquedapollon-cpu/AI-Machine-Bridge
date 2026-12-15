// B5-CN-R: byte-only delta guard for the one named journal and UTF-8 export transport.
// Observations are supplied by a trusted local collector; this module performs no I/O.
import {createHash} from 'node:crypto';
import {TextDecoder} from 'node:util';
import {mappingDigest,packCandidate,unpackCandidate} from './AimbRecoveryMappingCandidate.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const exact=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
function fields(e){const {size,sha256,...rest}=e;return rest;}
function validateDelta(reference,refPin,baseline,baselinePin,capture,capturePin,before,after){
 if(!Buffer.isBuffer(reference)||sha(reference)!==refPin||baseline.referenceSha256!==refPin||capture.referenceSha256!==refPin)throw Error('reference_pin_mismatch');
 if(mappingDigest(baseline)!==baselinePin||mappingDigest(capture)!==capturePin)throw Error('mapping_pin_mismatch');
 const candidates=baseline.entries.filter(e=>e.kind==='agent-file'&&e.name==='workspace-agent.log');
 if(candidates.length!==1)throw Error('journal_identity_mismatch');
 const old=candidates[0],index=baseline.entries.indexOf(old),next=capture.entries[index];
 for(let i=0;i<40;i++){
  const a=baseline.entries[i],b=capture.entries[i];
  if(i===index){if(!exact(fields(a),fields(b)))throw Error('journal_metadata_changed');}
  else if(!exact(a,b))throw Error('static_slot_changed');
 }
 if(!Buffer.isBuffer(before)||!Buffer.isBuffer(after)||!before.equals(after))throw Error('journal_unstable');
 if(before.length<old.size||sha(before.subarray(0,old.size))!==old.sha256)throw Error('journal_prefix_mismatch');
 if(before.length!==next.size||sha(before)!==next.sha256)throw Error('journal_capture_pin_mismatch');
 return {id:old.id,oldSize:old.size,newSize:next.size};
}
export function validateSchedulerExport(bytes){
 if(!Buffer.isBuffer(bytes)||bytes.length===0)throw Error('invalid_export_bytes');
 let text;
 try{text=new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(bytes);}
 catch{throw Error('invalid_export_utf8');}
 if(text.includes('\0')||!text.replace(/^\uFEFF/,'').trimStart().startsWith('<?xml'))throw Error('invalid_export_representation');
 // Transport is UTF-8 bytes of exported XML text, not the backing file on disk.
 // Declaration is preserved verbatim; no conversion or XML parsing/import here.
 return {sha256:sha(bytes),size:bytes.length,representation:'scheduler-export-text-utf8'};
}
export function packDelta(entries,reference,refPin,baseline,baselinePin,capture,capturePin,before,after,key){
 const journal=validateDelta(reference,refPin,baseline,baselinePin,capture,capturePin,before,after);
 const item=entries.find(e=>e.id===journal.id);
 if(!item||!Buffer.isBuffer(item.bytes)||!item.bytes.equals(before))throw Error('journal_payload_mismatch');
 for(const slot of capture.entries.filter(e=>e.kind==='task-xml')){
  const e=entries.find(v=>v.id===slot.id);if(!e)throw Error('missing_export');
  validateSchedulerExport(e.bytes);
 }
 return packCandidate(entries,reference,refPin,capture,capturePin,key);
}
export function unpackDelta(envelope,reference,refPin,baseline,baselinePin,capture,capturePin,key){
 const decoded=unpackCandidate(envelope,reference,refPin,capture,capturePin,key);
 const journal=decoded.entries.find(e=>e.kind==='agent-file'&&e.name==='workspace-agent.log');
 if(!journal)throw Error('journal_identity_mismatch');
 validateDelta(reference,refPin,baseline,baselinePin,capture,capturePin,journal.bytes,journal.bytes);
 for(const e of decoded.entries.filter(e=>e.kind==='task-xml'))validateSchedulerExport(e.bytes);
 return {...decoded,physicalAdmission:false};
}
