// Owner-authorized native OAuth only. No token handling, generic URLs,
// inference, or account credential export. Native member scope is supplied
// by Ensemble, not by an RPC caller.
import {spawn} from 'node:child_process'
import {randomBytes,randomUUID} from 'node:crypto'
import {isIP} from 'node:net'
import {setTimeout as wait} from 'node:timers/promises'
const idOK=x=>typeof x==='string'&&/^[A-Za-z0-9][A-Za-z0-9_.-]{0,79}$/.test(x)&&!['constructor','prototype','__proto__'].includes(x.toLowerCase())
const labelOK=x=>typeof x==='string'&&x.length>0&&x.length<=100&&!/[\x00-\x1f\x7f]/.test(x)
function oauthURL(x){
  try{if(typeof x!=='string'||x.length>8192||/[\x00-\x20\x7f]/.test(x))return null;const u=new URL(x);if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||isIP(u.hostname)||!/^([a-z0-9-]+\.)+[a-z]{2,}$/i.test(u.hostname)||/\.(?:local|internal|localhost)$/i.test(u.hostname))return null;return u.href}catch{return null}
}
function submittedCode(x,paste,authorizationURL){
  if(typeof x!=='string'||x.length<1||x.length>8192||/[\x00-\x20\x7f]/.test(x))throw Error('Invalid authorization code')
  if(paste){let u;try{u=new URL(x)}catch{throw Error('Paste the native loopback callback URL')};if(!['http:','https:'].includes(u.protocol)||!['localhost','127.0.0.1','[::1]'].includes(u.hostname)||u.username||u.password||u.hash||u.searchParams.getAll('code').length!==1||!u.searchParams.get('code')||u.searchParams.getAll('state').length!==1||!u.searchParams.get('state'))throw Error('Paste the native loopback callback URL')
    const redirect=new URL(authorizationURL).searchParams.get('redirect_uri')
    if(redirect){let target;try{target=new URL(redirect)}catch{throw Error('Invalid native callback target')};if(target.origin!==u.origin||target.pathname!==u.pathname)throw Error('Paste the exact native callback URL')}
  }
  return x
}
async function nativeServer({bin,cwd,env,version}){
  const v=/^([12])\.\d+\.\d+(?:[-+].*)?$/.exec(version)?.[1]
  if(!v)throw Error('Unsupported native OpenCode OAuth version')
  const password=randomBytes(32).toString('hex')
  const authorization='Basic '+Buffer.from('opencode:'+password).toString('base64')
  const child=spawn(bin,['serve','--hostname','127.0.0.1','--port','0'],{cwd,env:{...env,OPENCODE_DISABLE_AUTOUPDATE:'1',OPENCODE_SERVER_USERNAME:'opencode',OPENCODE_SERVER_PASSWORD:password,OPENCODE_PASSWORD:password},stdio:['ignore','pipe','ignore'],detached:true})
  let stopped=false,port
  const lifetime=new AbortController()
  function stop(){if(stopped)return;stopped=true;lifetime.abort();if(child.pid&&child.exitCode===null&&child.signalCode===null){try{process.kill(-child.pid,'SIGTERM')}catch{};const t=setTimeout(()=>{try{process.kill(-child.pid,'SIGKILL')}catch{}},1500);t.unref();child.once('exit',()=>clearTimeout(t))}}
  child.on('error',stop);child.on('exit',stop)
  async function request(path,method='GET',body,timeout=15000,auth=true){
    if(stopped)throw Error('Native OpenCode authentication process unavailable')
    const res=await fetch('http://127.0.0.1:'+port+path,{method,headers:{...(auth?{Authorization:authorization}:{}),...(body===undefined?{}:{'Content-Type':'application/json'})},...(body===undefined?{}:{body:JSON.stringify(body)}),redirect:'error',signal:AbortSignal.any([lifetime.signal,AbortSignal.timeout(timeout)])})
    if(!auth){await res.body?.cancel();if(![401,403].includes(res.status))throw Error('Native OpenCode server is not protected');return}
    if(!res.ok){await res.body?.cancel();throw Error('Native OpenCode OAuth request failed')}
    if(res.status===204)return null
    const chunks=[];let size=0
    for await(const chunk of res.body){size+=chunk.length;if(size>32*1024*1024)throw Error('Native response too large');chunks.push(chunk)}
    return JSON.parse(Buffer.concat(chunks,size).toString('utf8'))
  }
  try{
    port=await new Promise((ok,fail)=>{
      let buffer='';const t=setTimeout(()=>finish(Error('Native OpenCode startup timeout')),12000)
      const finish=(err,n)=>{clearTimeout(t);child.stdout.off('data',data);child.off('exit',ended);if(err)fail(err);else ok(n)}
      const ended=()=>finish(Error('Native OpenCode startup failed'))
      const data=chunk=>{buffer+=chunk;if(buffer.length>65536)return ended();const m=buffer.match(/(?:^|\n)(?:opencode )?server listening on http:\/\/127\.0\.0\.1:(\d{1,5})\/?(?:[ \t\r]|\n)/);if(m&&+m[1]>0&&+m[1]<=65535)finish(null,+m[1])}
      child.stdout.setEncoding('utf8');child.stdout.on('data',data);child.once('exit',ended);child.once('error',ended)
    })
    child.stdout.resume()
    await request(v==='1'?'/provider':'/api/integration','GET',undefined,15000,false)
    return {version:+v,request,stop,alive:()=>!stopped}
  }catch{stop();throw Error('Native OpenCode OAuth server unavailable')}
}
const providerModels=row=>row&&((Array.isArray(row.models)&&row.models.length>0)||(row.models&&typeof row.models==='object'&&Object.keys(row.models).length>0))
function v2Providers(payload){const r=payload?.data;return Array.isArray(r)?r:Array.isArray(r?.all)?r.all:[]}
function v2Integration(row){return row?.integrationID??row?.integrationId??row?.integration?.id??row?.id}
function v2Connected(row){return Array.isArray(row?.connections)&&row.connections.some(x=>x?.type==='credential'&&x.method==='oauth'&&!x.status)}
const formFree=m=>!m.form||(Array.isArray(m.form)&&m.form.every(f=>f?.hidden===true&&(!f.required||typeof f.default==='string')))
async function catalog(s,credentialType){
  if(s.version===1){
    const [p,a]=await Promise.all([s.request('/provider'),s.request('/provider/auth')]);if(!Array.isArray(p?.all)||!Array.isArray(p.connected)||!a||typeof a!=='object')throw Error('Unexpected native OAuth catalogue')
    return p.all.filter(r=>idOK(r.id)&&labelOK(r.name)&&providerModels(r)&&(!p.connected.includes(r.id)&&!credentialType(r.id)||p.connected.includes(r.id)&&credentialType(r.id)==='oauth')).flatMap(r=>(Array.isArray(a[r.id])?a[r.id]:[]).flatMap((m,i)=>m?.type==='oauth'&&labelOK(m.label)&&(!m.prompts||Array.isArray(m.prompts)&&m.prompts.length===0)?[{providerID:r.id,name:r.name,methodID:String(i),label:m.label,connected:p.connected.includes(r.id)&&credentialType(r.id)==='oauth'}]:[]))
  }
  const [a,p]=await Promise.all([s.request('/api/integration'),s.request('/api/provider')])
  if(!Array.isArray(a?.data))throw Error('Unexpected native OAuth catalogue')
  const providerIDs=new Set(v2Providers(p).filter(r=>idOK(r.id)&&r.activation!=='disabled'&&idOK(r.integrationID)).map(v2Integration))
  return a.data.filter(r=>idOK(r.id)&&labelOK(r.name)&&providerIDs.has(r.id)&&(!Array.isArray(r.connections)||r.connections.length===0||v2Connected(r))).flatMap(r=>(Array.isArray(r.methods)?r.methods:[]).flatMap(m=>m?.type==='oauth'&&idOK(m.id)&&labelOK(m.label)&&formFree(m)?[{providerID:r.id,name:r.name,methodID:m.id,label:m.label,connected:v2Connected(r)}]:[]))
}
async function connected(s,providerID,credentialType){
  if(s.version===1){const p=await s.request('/provider');return credentialType(providerID)==='oauth'&&p?.connected?.includes(providerID)&&p.all?.some(r=>r.id===providerID&&providerModels(r))}
  const [a,p,m]=await Promise.all([s.request('/api/integration/'+encodeURIComponent(providerID)),s.request('/api/provider'),s.request('/api/model')])
  const ids=new Set(v2Providers(p).filter(r=>v2Integration(r)===providerID&&r.activation!=='disabled').map(r=>r.id))
  return a?.data?.id===providerID&&v2Connected(a.data)&&Array.isArray(m?.data)&&m.data.some(r=>ids.has(r?.providerID)&&typeof r?.modelID==='string'&&r.modelID.length>0)
}
export function createEnsembleOpenCodeOAuth({native,prepare,credentialType}){
  let attempt=null,closed=false,cancelling=false,starting=false
  const busy=()=>starting||cancelling||attempt?.stage==='pending'
  const view=a=>({id:a.id,stage:a.stage,...(a.stage==='pending'?{authorizationURL:a.url,needsCode:a.mode==='code'||a.paste,paste:!!a.paste,...(a.instructions?{instructions:a.instructions}:{})}:{})})
  const current=id=>{if(typeof id!=='string'||!attempt||attempt.id!==id)throw Error('Unknown OAuth attempt');return attempt}
  function finish(a,stage){if(a.stage!=='pending')return;a.stage=stage;clearTimeout(a.timer);a.server.stop();delete a.url;delete a.nativeID;delete a.instructions}
  async function verify(a){
    if(a.stage!=='pending')return
    let ok=false
    try{ok=!!await connected(a.server,a.providerID,credentialType)}catch{}
    if(!ok&&a.stage==='pending'){
      // The native provider/model catalogue may retain an old instance cache.
      // Refresh with a new process in the same exact member storage; do not
      // issue another authorization mutation or touch its saved credentials.
      let fresh
      try{fresh=await nativeServer(await native());for(let i=0;i<3&&a.stage==='pending';i++){if(i)await wait(300);if(await connected(fresh,a.providerID,credentialType)){ok=true;break}}}catch{}finally{fresh?.stop()}
    }
    if(a.stage==='pending')finish(a,ok?'connected':'failed')
  }
  async function v1Callback(a,code){try{const r=await a.server.request(a.base+'/callback','POST',{method:Number(a.methodID),...(code?{code}:{})},600000);if(r!==true)throw Error('Native callback failed');await verify(a)}catch{finish(a,'failed')}}
  return {busy,close(){closed=true;if(attempt)finish(attempt,'cancelled')},async catalog(){const s=await nativeServer(await native());try{return {providers:await catalog(s,credentialType)}}finally{s.stop()}},async connectedProviders(){
    const s=await nativeServer(await native());try{if(s.version!==2)return [];const [a,p]=await Promise.all([s.request('/api/integration'),s.request('/api/provider')]);const connectedIDs=new Set((Array.isArray(a?.data)?a.data:[]).filter(v2Connected).map(x=>x.id));return v2Providers(p).filter(r=>connectedIDs.has(r.integrationID)&&r.activation!=='disabled'&&idOK(r.id)).map(r=>r.id)}finally{s.stop()}
  },async start({providerID,methodID}){
    if(closed||busy())throw Error('Finish current native OAuth attempt')
    starting=true;let s,a
    try{
      s=await nativeServer(await native());
      const rows=await catalog(s,credentialType),selected=rows.find(x=>x.providerID===providerID&&x.methodID===methodID)
      if(!selected)throw Error('Native OAuth method is unavailable')
      if(selected.connected)throw Error('Provider is already connected')
      if(closed)throw Error('Authentication process closed')
      await prepare()
      const base=s.version===1?'/provider/'+encodeURIComponent(providerID)+'/oauth':'/api/integration/'+encodeURIComponent(providerID)+'/connect/oauth'
      const r=await s.request(base+(s.version===1?'/authorize':''),'POST',s.version===1?{method:Number(methodID)}:{methodID})
      const data=s.version===1?r:r?.data,mode=s.version===1?data?.method:data?.mode,url=oauthURL(data?.url)
      if(!url||!['auto','code'].includes(mode)||s.version===2&&!idOK(data?.attemptID))throw Error('Unsupported native OAuth authorization response')
      if(mode==='auto'&&!(s.version===2&&data.paste===true)){
        const redirect=new URL(url).searchParams.get('redirect_uri')
        if(redirect){
          let target;try{target=new URL(redirect)}catch{throw Error('Unsupported native OAuth authorization response')}
          if(['localhost','127.0.0.1','[::1]'].includes(target.hostname))throw Error('Remote member needs the provider device or code login method')
        }
      }
      if(closed)throw Error('Authentication process closed')
      a={id:randomUUID(),server:s,base,providerID,methodID,nativeID:data.attemptID,mode,url,instructions:typeof data.instructions==='string'&&Buffer.byteLength(data.instructions)<=2000&&!/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(data.instructions)?data.instructions:undefined,paste:s.version===2&&data.paste===true,stage:'pending',submitting:false}
      attempt=a;a.timer=setTimeout(()=>finish(a,'expired'),600000);a.timer.unref()
      if(s.version===1&&mode==='auto')void v1Callback(a)
      return view(a)
    }catch(e){s?.stop();throw Error(e.message==='Native OAuth method is unavailable'||e.message==='Provider is already connected'||e.message==='Remote member needs the provider device or code login method'?e.message:'Native OpenCode OAuth could not start')}finally{starting=false}
  },async status(id){
    const a=current(id)
    if(a.stage==='pending'&&a.server.version===2&&!a.submitting){try{
      const status=(await a.server.request(a.base+'/'+encodeURIComponent(a.nativeID)))?.data?.status
      if(status==='complete')await verify(a)
      else if(status==='expired'||status==='failed')finish(a,status)
      else if(status!=='pending')finish(a,'failed')
    }catch{finish(a,'failed')}}
    if(a.stage==='pending'&&!a.server.alive())finish(a,'failed')
    return view(a)
  },async submit(id,code){
    const a=current(id);if(a.stage!=='pending'||a.submitting||!(a.mode==='code'||a.paste))throw Error('No native authorization code requested')
    code=submittedCode(code,a.paste,a.url);a.submitting=true
    try{if(a.server.version===1)await v1Callback(a,code);else{await a.server.request(a.base+'/'+encodeURIComponent(a.nativeID)+'/complete','POST',{code},60000);if(a.stage==='pending')await verify(a)}}catch{finish(a,'failed')}finally{a.submitting=false}
    return view(a)
  },async cancel(id){const a=current(id);if(a.stage==='pending'){
    // Fence stale in-flight callbacks before native cancellation.
    const path=a.server.version===2?a.base+'/'+encodeURIComponent(a.nativeID):null
    cancelling=true;a.stage='cancelled';clearTimeout(a.timer);delete a.url;delete a.nativeID;delete a.instructions
    try{if(path)await a.server.request(path,'DELETE',undefined,5000)}catch{}finally{a.server.stop();cancelling=false}
    }return view(a)
  }}
}
