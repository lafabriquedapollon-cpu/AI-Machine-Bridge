// Synthetic-only B3/B4 driver. The PowerShell harness owns the temporary root.
import assert from 'node:assert/strict';
import {randomBytes,createHash} from 'node:crypto';
import {mkdirSync,writeFileSync,readFileSync,readdirSync} from 'node:fs';
import {join} from 'node:path';
import {fixtureNames,packFixture,unpackFixture} from './AimbStructuredRecoveryFixture.mjs';
const [mode,root]=process.argv.slice(2);
if(process.platform!=='win32'||!root||!/^aimb-r14bc-[a-f0-9]{32}$/.test(root.split(/[\\/]/).at(-1)))throw Error('fixture_only');
const input=join(root,'input'),source=join(root,'source'),target=join(root,'out','restored');
const hash=b=>createHash('sha256').update(b).digest('hex');
if(mode==='prepare'){
 mkdirSync(source);
 for(const [i,name] of fixtureNames.entries()){
  const b=i<33?Buffer.concat([Buffer.from('synthetic '+i+'\r\n'),randomBytes(128+i)]):Buffer.from('<FixtureTask><Index>'+i+'</Index></FixtureTask>');
  writeFileSync(join(source,name),b,{flag:'wx'});
 }
 const pins=readdirSync(source).sort().map(name=>{const b=readFileSync(join(source,name));return {name,size:b.length,sha256:hash(b)};});
 const entries=pins.map(p=>({name:p.name,bytes:readFileSync(join(source,p.name))}));
 const key=randomBytes(32);
 try{
  writeFileSync(join(input,'archive.bin'),packFixture(entries,pins,key),{flag:'wx'});
  writeFileSync(join(input,'key.bin'),key,{flag:'wx'});
  writeFileSync(join(input,'pins.json'),JSON.stringify(pins),{flag:'wx'});
 }finally{key.fill(0);}
}else if(mode==='restore'){
 const key=readFileSync(join(input,'key.bin'));
 try{
  const pins=JSON.parse(readFileSync(join(input,'pins.json'),'utf8'));
  const entries=unpackFixture(readFileSync(join(input,'archive.bin')),pins,key);
  mkdirSync(target);
  for(const e of entries)writeFileSync(join(target,e.name),e.bytes,{flag:'wx'});
  assert.deepEqual(readdirSync(target).sort(),fixtureNames);
  for(const p of pins){const b=readFileSync(join(target,p.name));assert.equal(b.length,p.size);assert.equal(hash(b),p.sha256);}
 }finally{key.fill(0);}
}else throw Error('invalid_mode');
