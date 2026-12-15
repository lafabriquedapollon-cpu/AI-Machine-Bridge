// Byte-only portable recovery envelope. No filesystem access or DPAPI.
import {createCipheriv,createDecipheriv,randomBytes} from 'node:crypto';
const MAGIC=Buffer.from('AIMB-RECOVERY-1\0','ascii');
const MAX=8*1024*1024;
function checkKey(key){if(!Buffer.isBuffer(key)||key.length!==32)throw Error('invalid_recovery_key');}
export function seal(bytes,key){
 checkKey(key);
 if(!Buffer.isBuffer(bytes)||bytes.length<1||bytes.length>MAX)throw Error('invalid_payload_size');
 const nonce=randomBytes(12);
 const cipher=createCipheriv('aes-256-gcm',key,nonce,{authTagLength:16});
 cipher.setAAD(MAGIC);
 const ciphertext=Buffer.concat([cipher.update(bytes),cipher.final()]);
 return Buffer.concat([MAGIC,nonce,cipher.getAuthTag(),ciphertext]);
}
export function open(envelope,key){
 checkKey(key);
 if(!Buffer.isBuffer(envelope)||envelope.length<=MAGIC.length+28||envelope.length>MAGIC.length+28+MAX||!envelope.subarray(0,MAGIC.length).equals(MAGIC))throw Error('invalid_envelope');
 const p=MAGIC.length;
 const decipher=createDecipheriv('aes-256-gcm',key,envelope.subarray(p,p+12),{authTagLength:16});
 decipher.setAAD(MAGIC);
 decipher.setAuthTag(envelope.subarray(p+12,p+28));
 try{return Buffer.concat([decipher.update(envelope.subarray(p+28)),decipher.final()]);}
 catch{throw Error('recovery_authentication_failed');}
}
