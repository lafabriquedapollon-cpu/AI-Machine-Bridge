// Test-only recovery subprocess. Key is received through stdin, never argv or logs.
import {readFileSync} from 'node:fs';
import {open} from '../../src/AimbPortableRecovery.mjs';
if(process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted'||process.platform!=='win32')process.exit(2);
const key=readFileSync(0);
try{const plaintext=open(readFileSync(process.argv[2]),key);process.stdout.write(plaintext);}
catch{process.exitCode=1;}
finally{key.fill(0);}
