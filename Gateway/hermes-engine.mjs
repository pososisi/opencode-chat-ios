// Official Hermes Agent API: https://github.com/NousResearch/hermes-agent/blob/main/apps/docs/content/en/user-guide/features/api-server.md
// The native API runs with Hermes' configured tool permissions, NOT a Codex sandbox.
import { mkdirSync, readFileSync, writeFileSync, renameSync, realpathSync, statSync } from 'node:fs'
import { resolve, sep } from 'node:path'
import { randomUUID } from 'node:crypto'
import { safeProcessPreview, processSensitivePath } from './agent-instructions.mjs'

const uuid = () => randomUUID()
const now = () => Math.floor(Date.now()/1000)
const active = new Set(['inProgress','stopping'])
const clean = (thread, includeTurns = false) => {
  const { id, cwd, name, preview, createdAt, updatedAt, turns } = thread
  return {id,cwd,name,preview,createdAt,updatedAt,...(includeTurns?{turns:turns.map(({runId,submissionKey,...turn})=>({...turn,status:turn.status==='stopping'?'inProgress':turn.status}))}:{})}
}
export async function createHermesEngine({cwd,stateDir,env=process.env,toolInstructions='',redactProcess=String}) {
  const root=realpathSync(cwd)
  const base=new URL(env.OPENED_HERMES_API_URL||'http://127.0.0.1:8642')
  if(base.protocol!=='http:'||!['127.0.0.1','[::1]'].includes(base.hostname)||base.username||base.password||base.pathname!=='/'||base.search||base.hash)
    throw Error('Hermes API must be a local loopback HTTP origin')
  const key=env.OPENED_HERMES_API_KEY||env.API_SERVER_KEY
  const nativeTools=env.OPENED_HERMES_ALLOW_NATIVE_TOOLS==='1'
  mkdirSync(stateDir,{recursive:true,mode:0o700})
  const file=resolve(stateDir,'hermes-threads.json')
  let threads={}
  try{threads=JSON.parse(readFileSync(file,'utf8'))}catch(e){if(e.code!=='ENOENT')throw e}
  function safe(text){return String(text??'').split(key||'\u0000').join('[REDACTED]')}
  function save(){writeFileSync(file+'.tmp',JSON.stringify(threads),{mode:0o600});renameSync(file+'.tmp',file)}
  function directory(path){const folder=realpathSync(path||root);if((folder!==root&&!folder.startsWith(root+sep))||!statSync(folder).isDirectory())throw Error('Project outside workspace');return folder}
  function get(id){if(typeof id!=='string'||!Object.hasOwn(threads,id))throw Error('Hermes chat not found');return threads[id]}
  async function request(path,body,timeout=12000,extra={}){
    if(!key)throw Error('Configure OPENED_HERMES_API_KEY on the server')
    let response
    try{response=await fetch(new URL(path,base),{method:body===undefined?'GET':'POST',headers:{Authorization:`Bearer ${key}`,'Content-Type':'application/json',...extra},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(timeout),redirect:'error'})}catch{throw Error('Hermes API is unavailable on the configured local port')}
    if(!response.ok){const e=Error(`Hermes API returned HTTP ${response.status}`);e.status=response.status;throw e}
    return response.json()
  }
  async function capabilities(){const cap=await request('/v1/capabilities',undefined,5000);if(cap.platform!=='hermes-agent'||!cap.features?.run_submission||!cap.features?.run_status||!cap.features?.run_stop)throw Error('Update Hermes Agent: run submission, status and stop API required');return cap}
  async function status(){try{const cap=await capabilities();return {loggedIn:true,account:{type:'hermes'},engine:'hermes',nativeTools,nativeAccessRequired:true,capabilities:{models:true,reasoning:catalog.some(x=>x.supportedReasoningEfforts.length),fast:catalog.some(x=>x.additionalSpeedTiers?.includes('fast')),interrupt:true,workspaceSandbox:false,readOnly:false,tools:nativeTools,runEvents:!!cap.features.run_events_sse}}}catch(e){return {loggedIn:false,account:null,engine:'hermes',nativeTools,nativeAccessRequired:true,error:safe(e.message)}}}
  // Hermes model inventory uses provider slug, model IDs and per-model capability
  // metadata. Export only sanitized names/flags, never provider credentials or URLs.
  // https://github.com/NousResearch/hermes-agent/blob/main/hermes_cli/inventory.py
  let catalog=[],catalogAt=0
  async function models(){
    if(catalog.length&&Date.now()-catalogAt<30000)return catalog
    const rows=[]
    try{
      const payload=await request('/api/model/options',undefined,8000)
      for(const provider of (Array.isArray(payload.providers)?payload.providers:[])){
        if(typeof provider.slug!=='string'||!provider.slug||!Array.isArray(provider.models))continue
        for(const model of provider.models){
          if(typeof model!=='string'||!model)continue
          const caps=provider.capabilities?.[model]||{}
          const levels=caps.reasoning===true&&Array.isArray(caps.reasoning_efforts)?caps.reasoning_efforts.filter(x=>typeof x==='string'&&['none','minimal','low','medium','high','xhigh','max','ultra'].includes(x)&&!(x==='none'&&caps.can_disable_reasoning===false)):[]
          const id=`${provider.slug}/${model}`
          if(rows.some(x=>x.model===id))continue
          rows.push({model:id,displayName:`${model} · ${provider.slug}`,provider:provider.slug,providerModel:model,supportedReasoningEfforts:[...new Set(levels)].map(reasoningEffort=>({reasoningEffort})),...(caps.fast===true?{additionalSpeedTiers:['fast']}:{}),...(typeof caps.default_reasoning_effort==='string'&&levels.includes(caps.default_reasoning_effort)?{defaultReasoningEffort:caps.default_reasoning_effort}:{})})
        }
      }
    }catch{} // older installations expose only the standard agent alias
    if(!rows.length){const result=await request('/v1/models');for(const x of (Array.isArray(result.data)?result.data:[]))if(typeof x.id==='string'&&x.id)rows.push({model:x.id,displayName:x.id,supportedReasoningEfforts:[]})}
    catalog=rows;catalogAt=Date.now();return rows
  }
  function item(turn,text,type='agentMessage'){turn.items.push({id:uuid(),type,text:safe(text)})}
  function settle(thread,turn,result){
    const status=result.status
    if(status==='completed'){if(typeof result.output==='string'&&result.output) item(turn,result.output);if(typeof result.runtime?.model==='string')turn.model=safe(result.runtime.model);turn.status='completed'}
    else if(status==='failed'){turn.error={message:safe(result.error?.message||result.error||'Hermes run failed')};turn.status='failed'}
    else if(['cancelled','interrupted'].includes(status))turn.status='interrupted'
    else if(status==='unknown'){turn.error={message:'Hermes cannot confirm this run after a restart. Check the Hermes server before retrying.'};turn.status='failed';thread.uncertain=true}
    else if(status==='stopping')turn.status='stopping'
    if(!active.has(turn.status)){thread.updatedAt=now();for(const item of turn.items)if(item.type==='dynamicToolCall'&&item.status==='inProgress')item.status='unknown'}
    save()
  }
  const eventReaders=new Map()
  async function observe(thread,turn){
    if(!turn.runId||eventReaders.has(turn.id))return
    const controller=new AbortController();eventReaders.set(turn.id,controller)
    try{
      const cap=await capabilities();if(!cap.features.run_events_sse)return
      const res=await fetch(new URL(`/v1/runs/${encodeURIComponent(turn.runId)}/events`,base),{headers:{Authorization:`Bearer ${key}`,Accept:'text/event-stream'},redirect:'error',signal:controller.signal})
      if(!res.ok||!res.body)return
      let buf='';const decoder=new TextDecoder()
      for await(const chunk of res.body){
        buf+=decoder.decode(chunk,{stream:true});if(buf.length>128000){controller.abort();break}
        let match
        while((match=/\r?\n\r?\n/.exec(buf))){
          const frame=buf.slice(0,match.index);buf=buf.slice(match.index+match[0].length)
          const lines=frame.split(/\r?\n/);const raw=lines.filter(x=>x.startsWith('data:')).map(x=>x.slice(5).trimStart()).join('\n');if(!raw)continue
          let e;try{e=JSON.parse(raw)}catch{continue}
          const type=lines.find(x=>x.startsWith('event:'))?.slice(6).trim()||e.type||e.event
          if(type==='message.interim'&&typeof e.text==='string'){
            const preview=safeProcessPreview(e.text,x=>redactProcess(safe(x)),1200)
            if(preview){
              const id=typeof e.seq==='number'?'interim-'+String(e.seq):'interim-'+uuid()
              if(!turn.items.some(i=>i.id===id||i.type==='agentCommentary'&&i.text===preview)){
                turn.items.push({id,type:'agentCommentary',text:preview,status:'completed'});save()
              }
            }
            continue
          }
          if(!['tool.started','tool.completed','tool.failed'].includes(type))continue
          if(typeof e.tool!=='string')continue
          const id=typeof e.tool_call_id==='string'?`hermes-${e.tool_call_id}`:null
          let target=id?turn.items.find(i=>i.id===id):null
          if(type!=='tool.started'&&!target&&!id)target=turn.items.find(i=>i.type==='dynamicToolCall'&&i.tool===safe(e.tool)&&i.status==='inProgress')
          if(!target){target={id:id||uuid(),type:'dynamicToolCall',tool:safe(e.tool).slice(0,128),status:'inProgress'};turn.items.push(target)}
          const trace=target.openedTrace??{}
          if(type==='tool.started'){
            if(typeof e.preview==='string'&&processSensitivePath(e.preview))trace.sensitive=true
            const preview=trace.sensitive?undefined:safeProcessPreview(e.preview,x=>redactProcess(safe(x)),500)
            if(preview)trace.request=preview
          }else{
            target.status=type==='tool.failed'||e.error?'failed':'completed'
            const preview=trace.sensitive?undefined:safeProcessPreview(e.preview,x=>redactProcess(safe(x)),500)
            if(preview)trace[target.status==='failed'?'errorPreview':'resultPreview']=preview
            delete trace.sensitive
          }
          target.openedTrace=trace
          // Do not retain raw arguments or unbounded tool results.
          save()
        }
      }
    }catch{}finally{eventReaders.delete(turn.id)}
  }
  const updating=new Map()
  async function update(thread){
    const turn=thread.turns.at(-1);if(!turn||!active.has(turn.status)||!turn.runId)return
    if(updating.has(turn.id))return updating.get(turn.id)
    const poll=(async()=>{try{settle(thread,turn,await request(`/v1/runs/${encodeURIComponent(turn.runId)}`,undefined,5000))}catch(e){if(e.status===404){turn.error={message:'Hermes no longer retains this run. Check the server before submitting again.'};turn.status='failed';thread.uncertain=true;save()}else throw e}})()
    updating.set(turn.id,poll);try{return await poll}finally{updating.delete(turn.id)}
  }
  // Reconcile final results while the owner is away, before Hermes' run cache expires.
  // A restarted gateway resumes persisted run IDs, never resubmits them.
  const reconcile=setInterval(()=>{for(const t of Object.values(threads))update(t).catch(()=>{})},2000);reconcile.unref()
  for(const t of Object.values(threads)){if(t.turns.some(x=>active.has(x.status)&&!x.runId)){t.uncertain=true;save()}const turn=t.turns.at(-1);if(turn&&active.has(turn.status)&&turn.runId)void observe(t,turn)}

  return {status,close(){clearInterval(reconcile);for(const controller of eventReaders.values())controller.abort()},async rpc(method,params={},timeout=12000){
    switch(method){
      case 'status':case 'account/read':return status()
      case 'model/list':return {data:(await models()).map(({providerModel,provider,...item})=>item),nextCursor:null}
      case 'thread/list':{const data=Object.values(threads).filter(t=>!t.archived).sort((a,b)=>b.updatedAt-a.updatedAt).filter(t=>!params.cwd||t.cwd===directory(params.cwd)).map(t=>clean(t));return {data,nextCursor:null}}
      case 'thread/start':{const t={id:uuid(),cwd:directory(params.cwd),name:'',preview:'',createdAt:now(),updatedAt:now(),turns:[]};threads[t.id]=t;save();return {thread:clean(t,true)}}
      case 'thread/name/set':{const t=get(params.threadId);if(t.archived||t.turns.some(x=>active.has(x.status)))throw Error('Chat is archived or running');t.name=safe(params.name);save();return {}}
      case 'thread/archive':{const t=get(params.threadId);if(t.uncertain||t.turns.some(x=>active.has(x.status)))throw Error('Check the current run before archiving');t.archived=true;save();return {}}
      case 'thread/resume':case 'thread/read':{const t=get(params.threadId);if(params.cwd&&directory(params.cwd)!==t.cwd)throw Error('Hermes project does not match chat');await update(t);return {thread:clean(t,true)}}
      case 'turn/start':{
        const t=get(params.threadId)
        if(t.archived)throw Error('Chat is archived')
        if(directory(params.cwd||t.cwd)!==t.cwd)throw Error('Hermes project does not match chat')
        if(!nativeTools||params.sandboxPolicy?.type!=='dangerFullAccess')throw Error('Hermes requires explicit native tool access; Codex read-only/workspace sandbox is not supported')
        if(t.uncertain)throw Error('A previous Hermes execution is uncertain. Confirm its outcome directly in Hermes before starting another chat.');if(t.turns.some(x=>active.has(x.status)))throw Error('An existing Hermes turn is still active')
        if(!Array.isArray(params.input)||!params.input.length||params.input.some(x=>x.type!=='text'||typeof x.text!=='string'))throw Error('Hermes adapter currently supports text input only')
        const input=params.input.map(x=>x.text).join('\n');if(!input.trim())throw Error('Empty Hermes input')
        const advertised=await models();const selected=advertised.find(x=>x.model===params.model)
        if(params.model&&!selected)throw Error('Model is not advertised by the Hermes server')
        const effort=params.effort||params.reasoningEffort
        if(effort&&!selected?.supportedReasoningEfforts.some(x=>x.reasoningEffort===effort))throw Error('The Hermes server has not advertised this reasoning setting')
        const tier=params.serviceTierForTurn||params.serviceTier
        if(tier&&(!['fast','default'].includes(tier)||!selected?.additionalSpeedTiers?.includes('fast')))throw Error('The Hermes server has not advertised this speed setting')
        const modelOptions={...(effort?{reasoning_effort:effort}:{}),...(tier?{service_tier:tier==='fast'?'priority':'default'}:{})}
        const routing=selected?.provider?{model:selected.providerModel,provider:selected.provider}:{}

        const instructions=typeof toolInstructions==='function'?await toolInstructions({threadId:t.id,cwd:t.cwd,writable:true}):toolInstructions
        const turn={id:uuid(),status:'inProgress',startedAt:now(),items:[{id:uuid(),type:'userMessage',content:[{type:'text',text:safe(input)}]}]}
        turn.submissionKey=turn.id;t.turns.push(turn);if(!t.preview)t.preview=safe(input.slice(0,120));t.updatedAt=now();save()
        // /v1/models exposes the agent alias, not a provider model ID. Omitting
        // model preserves the owner's configured Hermes default rather than
        // sending that alias to the underlying inference provider.
        try{const r=await request('/v1/runs',{input,session_id:t.id,...routing,...(Object.keys(modelOptions).length?{model_options:modelOptions}:{}),instructions:`The selected project directory is ${t.cwd}. Work primarily in this directory; native Hermes tool permissions apply.\n${instructions}\n${params.openedClientReceiptContext||''}`},timeout,{'Idempotency-Key':turn.submissionKey});if(typeof r.run_id!=='string'||!r.run_id)throw Error('Hermes returned no run identifier');turn.runId=r.run_id;save();void observe(t,turn);return {turn:{id:turn.id,status:turn.status,items:turn.items}}}catch(e){turn.status='failed';turn.error={message:safe(`Hermes submission status is uncertain: ${e.message}. Check the server before retrying.`)};t.uncertain=true;save();throw e}
      }
      case 'turn/interrupt':{const t=get(params.threadId);const turn=t.turns.find(x=>x.id===params.turnId);if(!turn?.runId||!active.has(turn.status))throw Error('No active Hermes turn');await request(`/v1/runs/${encodeURIComponent(turn.runId)}/stop`,{},timeout);turn.status='stopping';save();return {}}
      case 'account/logout':return {} // Local Hermes credentials are managed by the owner, never deleted by this adapter.
      default:throw Error(`Hermes does not support RPC ${method}`)
    }
  }}
}
