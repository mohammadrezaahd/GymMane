import { readFileSync, existsSync } from 'node:fs';
import { copyFile, chmod, mkdtemp } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { tmpdir } from 'node:os';
import { spawn } from 'node:child_process';
const dirs=[resolve(process.cwd(),'runtime'),fileURLToPath(new URL('../runtime',import.meta.url))];
const runtime=dirs.find(p=>existsSync(join(p,'tools.json')))??dirs[0];
export const toolList=JSON.parse(readFileSync(join(runtime,'tools.json'),'utf8'));
if(!Array.isArray(toolList)||toolList.length!==27)throw Error('Missing native training tool catalog');
let executable;
async function binary(){
  // Copy to writable ephemeral disk to avoid packaging mode differences.
  executable??=(async()=>{
    const d=await mkdtemp(join(tmpdir(),'coahos-engine-'));
    const p=join(d,'training-engine');
    await copyFile(join(runtime,'training-engine'),p);
    await chmod(p,0o700);
    return p;
  })();
  return executable;
}
export async function nativeEngine(input,args=[]){
  const p=await binary();
  return new Promise((ok,fail)=>{
    const child=spawn(p,args,{stdio:['pipe','pipe','pipe'],shell:false,
      env:{PATH:'/usr/bin:/bin',LANG:'C.UTF-8',TZ:'UTC',TMPDIR:tmpdir()}});
    const chunks=[];let size=0,done=false;
    const finish=(err,value)=>{if(done)return;done=true;clearTimeout(timer);err?fail(err):ok(value);};
    const timer=setTimeout(()=>{child.kill('SIGKILL');finish(Error('Native operation timed out'));},15000);
    child.on('error',()=>finish(Error('Native engine could not start')));
    child.stdout.on('data',chunk=>{
      size+=chunk.length;
      if(size>9*1024*1024){child.kill('SIGKILL');finish(Error('Native response exceeds limit'));return;}
      chunks.push(chunk);
    });
    // Do not log stdout/stderr: they may contain private training data.
    child.stderr.resume();
    child.stdin.on('error',()=>{});
    child.on('close',code=>{
      if(code!==0)return finish(Error('Native engine failed'));
      try{finish(null,JSON.parse(Buffer.concat(chunks).toString('utf8')));}catch{finish(Error('Invalid native response'));}
    });
    child.stdin.end(input===null?'':JSON.stringify(input));
  });
}
