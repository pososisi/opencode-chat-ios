import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,rmSync,existsSync,unlinkSync,readdirSync,statSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {spawn} from 'node:child_process'
import {createInterface} from 'node:readline'
import {request} from 'node:http'
import {generateKeyPairSync,sign,createHash,randomUUID} from 'node:crypto'
import {once} from 'node:events'
const sleep=ms=>new Promise(r=>setTimeout(r,ms)),sha=x=>createHash('sha256').update(x).digest('hex')
async function fixture(t){
 const home=mkdtempSync(join(tmpdir(),'opened-xip-bg-')),state=join(home,'state'),work=join(home,'work'),binary=join(home,'claude'),setup=join(home,'setup.sh')
 mkdirSync(state,{mode:0o700});mkdirSync(work,{mode:0o700})
 mkdirSync(join(home,'.opened-chat/personal/ios/bin'),{recursive:true});writeFileSync(join(home,'.opened-chat/personal/ios/bin/opened-native-check'),'#!/bin/sh\nexit 0\n',{mode:0o700})
 writeFileSync(binary,`#!/usr/bin/env node\nif(process.argv[2]==='auth')console.log(JSON.stringify({loggedIn:true,authMethod:'claude.ai'}));`,{mode:0o700})
 writeFileSync(setup,'#!/bin/sh\necho @toolsReady\necho @missing\n',{mode:0o700})
 const pair='a'.repeat(64),{privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'prime256v1'}),keyId=publicKey.export({format:'der',type:'spki'}).toString('base64')
 let child,base
 async function start(){
   child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{PATH:process.env.PATH,HOME:home,OPENED_MODE:'personal',OPENED_ENGINE:'claude',PAIR_SECRET:pair,WORKSPACE:work,DEVICE_FILE:join(state,'device.json'),GATEWAY_PORT:'0',OPENED_CLAUDE_BIN:binary,OPENED_SETUP:setup},stdio:['ignore','pipe','inherit']})
   for await(const line of createInterface({input:child.stdout})){const m=line.match(/Opened Chat listening on 127\.0\.0\.1:(\d+)/);if(m){base='http://127.0.0.1:'+m[1];return}}
   throw Error('Fixture gateway did not start')
 }
 async function stop(){if(child&&child.exitCode===null){child.kill();await once(child,'exit')}}
 t.after(async()=>{await stop();rmSync(home,{recursive:true,force:true})})
 await start()
 async function post(path,body='',assertion=''){const r=await fetch(base+path,{method:'POST',headers:{Authorization:'Bearer '+pair,'X-Assertion':assertion},body:typeof body==='string'?body:JSON.stringify(body)});return {status:r.status,...await r.json()}}
 const challenge=async()=>(await post('/challenge')).challenge
 const nonce=await challenge();assert.equal((await post('/pair',{challenge:nonce,keyId,attestation:sign('sha256',Buffer.from(nonce),privateKey).toString('base64')})).status,200)
 async function call(method,params={}){const data=JSON.stringify({challenge:await challenge(),keyId,method,params});return post('/rpc',data,sign('sha256',Buffer.from(data),privateKey).toString('base64'))}
 function raw(job,method='GET',data,offset=0,extras={}){return new Promise((resolve,reject)=>{const req=request(base+job.path,{method,headers:{Authorization:'Bearer '+job.token,...(method==='POST'?{'Content-Length':data.length,'X-Opened-Upload-Offset':offset}:{}),...extras}},res=>{let body='';res.on('data',x=>body+=x);res.on('end',()=>resolve({status:res.statusCode,...JSON.parse(body)}))});req.on('error',reject);req.end(data)})}
 function partial(job,data){const req=request(base+job.path,{method:'POST',headers:{Authorization:'Bearer '+job.token,'Content-Length':job.size,'X-Opened-Upload-Offset':'0'}});req.on('error',()=>{});req.write(data);return req}
 return {home,state,work,call,raw,partial,restart:async()=>{if(child&&child.exitCode===null){child.kill('SIGKILL');await once(child,'exit')}await start()}}
}
async function until(read,predicate){for(let i=0;i<100;i++){const value=await read();if(predicate(value))return value;await sleep(20)}throw Error('Timed out waiting for import state')}
test('signed background XIP job scope, persist, resume, exact content, atomic publication and idempotent receipts', {timeout:30000},async t=>{
 const f=await fixture(t),archive=Buffer.concat([Buffer.from('xar!'),Buffer.alloc(500000,0xa5)]),size=archive.length,hash=sha(archive),requestId=randomUUID(),target=join(f.home,'Downloads','Xcode.xip')
 assert.equal((await f.call('status')).xtoolBackgroundImport,true)
 assert.equal((await f.call('status')).xtoolPhasedSetup,true)
 assert.equal((await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId})).status,400)
 assert.equal((await f.call('xtool/importStart',{size,confirmed:true})).status,400)
 await f.call('xtool/setup',{phase:'tools'})
 await until(()=>f.call('xtool/setupStatus'),r=>r.state==='missing'&&r.toolsReady)
 assert.equal((await f.call('xtool/importBackgroundStart',{size,sha256:hash})).status,400)
 const job=await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId});assert.equal(job.status,200);assert.equal(job.offset,0);assert.match(job.token,/^[a-f0-9]{64}$/);assert.match(job.path,/^\/xtool\/importBackground\/[a-f0-9]{48}$/)
 const stored=readFileSync(join(f.state,'xtool-background','job.json'),'utf8');assert.ok(!stored.includes(job.token));assert.equal(statSync(join(f.state,'xtool-background','job.json')).mode&0o777,0o600)
 assert.equal((await f.raw({...job,token:'b'.repeat(64)})).status,403)
 assert.equal((await f.raw(job,'POST',archive,1)).status,409)
 assert.equal((await f.raw(job,'POST',archive.subarray(0,4))).status,400)
 assert.equal((await f.call('xtool/importStart',{size,confirmed:true})).status,400)
 const reissued=await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId});assert.equal(reissued.id,job.id);assert.notEqual(reissued.token,job.token);assert.equal((await f.raw(job)).status,403)
 const active=f.partial(reissued,archive.subarray(0,175000));await until(()=>f.raw(reissued),r=>r.offset===175000&&r.state==='receiving')
 assert.equal((await f.raw(reissued,'POST',archive,0)).status,409)
 assert.equal((await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId})).status,400)
 assert.equal(existsSync(target),false)
 await f.restart();active.destroy()
 const resumable=await f.raw(reissued);assert.equal(resumable.offset,175000);assert.equal(resumable.state,'paused')
 assert.equal((await f.raw(reissued,'POST',archive,0)).status,409)
 const completed=await f.raw(reissued,'POST',archive.subarray(resumable.offset),resumable.offset);assert.equal(completed.status,200);assert.equal(completed.imported,true);assert.equal(completed.offset,size)
 assert.deepEqual(readFileSync(target),archive);assert.deepEqual(readdirSync(join(f.home,'Downloads')),['Xcode.xip'])
 assert.equal((await f.raw(reissued,'GET')).imported,true);assert.equal((await f.raw(reissued,'DELETE')).canceled,false);assert.ok(existsSync(target))
 assert.equal((await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId:randomUUID()})).status,400)
 unlinkSync(target)
 const checker=join(f.home,'.opened-chat/personal/ios/bin/opened-native-check')
 writeFileSync(checker,'#!/bin/sh\nexit 1\n',{mode:0o700})
 assert.equal((await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId:randomUUID()})).status,400)
 writeFileSync(checker,'#!/bin/sh\nexit 0\n',{mode:0o700})
 // The prior receipt remains usable after restart without tools verification;
 // a fresh job needs a new read-only check.
 await f.call('xtool/setupStatus',{refresh:true})
 await until(()=>f.call('xtool/setupStatus'),r=>r.state==='missing'&&r.toolsReady)
 const bad=await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId:randomUUID()});const corrupted=Buffer.from(archive);corrupted[42]^=0xff
 assert.equal((await f.raw(bad,'POST',corrupted)).status,400);assert.equal((await f.raw(bad)).offset,0);assert.equal(existsSync(target),false)
 assert.equal((await f.raw(bad,'POST',Buffer.alloc(size))).status,400);assert.equal((await f.raw(bad)).offset,0)
 assert.equal((await f.call('xtool/importBackgroundCancel',{id:bad.id,confirmed:true})).canceled,true);assert.equal(existsSync(target),false)
 const requestCancelID=randomUUID();const lost=await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId:requestCancelID})
 assert.equal((await f.call('xtool/importBackgroundCancel',{requestId:randomUUID(),confirmed:true})).status,400)
 assert.equal((await f.call('xtool/importBackgroundStatus',{requestId:requestCancelID})).id,lost.id)
 assert.equal((await f.call('xtool/importBackgroundCancel',{requestId:requestCancelID,confirmed:true})).canceled,true)
 const pending=await f.call('xtool/importBackgroundStart',{size,sha256:hash,confirmed:true,requestId:randomUUID()});const stream=f.partial(pending,archive.subarray(0,1024));await until(()=>f.raw(pending),r=>r.offset===1024)
 assert.equal((await f.raw(pending,'DELETE')).canceled,true);stream.destroy();await until(()=>f.raw(pending),r=>r.state==='canceled'&&r.offset===0);assert.deepEqual(readdirSync(join(f.home,'Downloads')),[])
})

test('switching upload transports retains the same job and confirmed prefix without cancellation RPC', {timeout:30000},async t=>{
 const f=await fixture(t)
 await f.call('xtool/setup',{phase:'tools'})
 await until(()=>f.call('xtool/setupStatus'),r=>r.state==='missing'&&r.toolsReady)
 const archive=Buffer.concat([Buffer.from('xar!'),Buffer.alloc(3*1024*1024,0x71)])
 const job=await f.call('xtool/importBackgroundStart',{size:archive.length,sha256:sha(archive),confirmed:true,requestId:randomUUID()})
 const prefix=710123
 const active=f.partial(job,archive.subarray(0,prefix))
 await until(()=>f.raw(job),r=>r.state==='receiving'&&r.offset===prefix)
 // Like cancelling a URLSession task, close only the socket: never send
 // DELETE / importBackgroundCancel. The job and ticket must remain valid.
 active.destroy()
 const paused=await until(()=>f.raw(job),r=>r.state==='paused')
 assert.equal(paused.id,job.id);assert.equal(paused.offset,prefix)
 assert.equal((await f.raw(job,'POST',archive.subarray(0,4),0)).status,409)
 const complete=await f.raw(job,'POST',archive.subarray(paused.offset),paused.offset)
 assert.equal(complete.imported,true)
 assert.deepEqual(readFileSync(join(f.home,'Downloads','Xcode.xip')),archive)
})
