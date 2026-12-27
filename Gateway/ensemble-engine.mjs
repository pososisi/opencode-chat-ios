import { advisoryPlanInstruction, nativeAccessMode } from './agent-instructions.mjs'
import { randomUUID } from 'node:crypto'
import { realpathSync, statSync, readFileSync, writeFileSync, renameSync, accessSync, constants } from 'node:fs'
import { resolve } from 'node:path'
import { execFile } from 'node:child_process'

const titles={codex:'Codex',claude:'Claude Code',opencode:'OpenCode'}
const finished=new Set(['completed','disbanded','failed'])
const identifier=value=>typeof value==='string'&&/^[A-Za-z0-9_-]{1,100}$/.test(value)
const stamp=()=>Math.floor(Date.now()/1000)

export function createEnsembleEngine({cwd,stateDir,env=process.env,toolInstructions}={}){
  const root=realpathSync(cwd),file=resolve(stateDir,'ensemble-threads.json')
  const configured=String(env.OPENED_ENSEMBLE_PROGRAMS||'codex,claude').split(',').map(x=>x.trim())
  const programs=[...new Set(configured)].filter(x=>Object.hasOwn(titles,x))
  const native=env.OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS==='1'
  const url='http://127.0.0.1:23000'
  let threads={}
  try{threads=JSON.parse(readFileSync(file,'utf8'))}catch(e){if(e.code!=='ENOENT')throw e}
  function save(){writeFileSync(file+'.tmp',JSON.stringify(threads),{mode:0o600});renameSync(file+'.tmp',file)}
  function directory(path){
    const dir=realpathSync(path||root)
    if((dir!==root&&!dir.startsWith(root+'/'))||!statSync(dir).isDirectory())throw Error('Select a project inside the workspace')
    return dir
  }
  function lookup(id){if(!identifier(id)||!Object.hasOwn(threads,id))throw Error('Unknown Ensemble chat');return threads[id]}
  const teams=[]
  for(const lead of programs)for(const worker of programs)if(lead!==worker)teams.push({
    model:lead+'+'+worker,displayName:titles[lead]+' + '+titles[worker],
    supportedReasoningEfforts:[],openedEnsembleMembers:[lead,worker]
  })
  const validModel=id=>teams.find(t=>t.model===id)
  // Do not confuse installed team definitions with authenticated CLI accounts.
  // These probes read local auth state only, never trigger a model request.
  const managed=env.OPENED_ENSEMBLE_MANAGED==='1'
  function executable(program){
    for(const dir of String(env.PATH||'').split(':').filter(x=>x.startsWith('/'))){
      const path=resolve(dir,program)
      try{accessSync(path,constants.X_OK);if(statSync(path).isFile())return path}catch{}
    }
    return null
  }
  async function memberStatus(program) {
    if(!programs.includes(program))return {program,state:'notConfigured'}
    if(!managed)return {program,state:'unverified'}
    const bin=executable(program)
    if(!bin)return {program,state:'missingCLI'}
    if(program==='opencode')return {program,state:'unverified'}
    const args=program==='codex'?['login','status']:['auth','status']
    const clean=Object.fromEntries(Object.entries(env).filter(([k])=>['HOME','PATH','USER','LOGNAME','LANG','LC_ALL','CODEX_HOME','XDG_CONFIG_HOME','XDG_DATA_HOME','CLAUDE_CONFIG_DIR','ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','CLAUDE_CODE_OAUTH_TOKEN'].includes(k)))
    return new Promise(ok=>execFile(bin,args,{env:clean,cwd:root,timeout:7000,maxBuffer:128000},(error,output)=>{
      if(program==='claude'){
        try{const data=JSON.parse(output);if(typeof data.loggedIn==='boolean')return ok({program,state:data.loggedIn&&!error?'authenticated':'loginRequired'})}catch{}
      }else if(!error)return ok({program,state:'authenticated'})
      else if(error.code===1&&!error.killed)return ok({program,state:'loginRequired'})
      ok({program,state:'unverified'})
    }))
  }
  async function roster(){return Promise.all(Object.keys(titles).map(memberStatus))}

  async function request(path,method='GET',body){
    const response=await fetch(url+path,{method,redirect:'error',signal:AbortSignal.timeout(method==='POST'?60000:10000),
      headers:body?{'content-type':'application/json'}:undefined,body:body?JSON.stringify(body):undefined})
    if(!response.ok)throw Error('Ensemble HTTP '+response.status)
    const parts=[];let size=0
    for await(const chunk of response.body){size+=chunk.length;if(size>8*1024*1024)throw Error('Ensemble response too large');parts.push(chunk)}
    return JSON.parse(Buffer.concat(parts).toString('utf8'))
  }
  let healthAt=0,healthy=false
  async function check(){
    if(Date.now()-healthAt<5000)return healthy
    try{healthy=(await request('/api/v1/health')).status==='healthy'}catch{healthy=false}
    healthAt=Date.now();return healthy
  }
  function publicThread(t,includeTurns=false){
    return {id:t.id,cwd:t.cwd,name:t.name,preview:t.preview,model:t.model,createdAt:t.createdAt,updatedAt:t.updatedAt,...(includeTurns?{turns:t.turns}: {})}
  }
  async function update(t){
    const turn=t.turns.at(-1)
    if(!turn?.teamId||turn.status!=='inProgress')return
    const details=await request('/api/ensemble/teams/'+encodeURIComponent(turn.teamId))
    if(details.team?.id!==turn.teamId||!Array.isArray(details.messages))throw Error('Invalid Ensemble team details')
    const messages=details.messages.slice(-200).filter(m=>identifier(m.id)&&typeof m.content==='string'&&typeof m.from==='string'&&m.from!=='user'&&m.from!=='opened-chat')
    const agentItems=messages.map(m=>({id:m.id,type:'agentMessage',text:m.content.slice(0,48000),model:m.from.slice(0,80)}))
    turn.items=[...turn.items.filter(i=>i.type==='userMessage'||i.type==='teamStart'),...agentItems]
    if(finished.has(details.team.status)){
      const summary=details.team.result?.summary
      if(typeof summary==='string'&&summary.trim())turn.items.push({id:turn.id+'-summary',type:'agentMessage',model:'Ensemble',text:summary.slice(0,48000)})
      turn.status=details.team.status==='failed'?'failed':'completed'
    }
    t.updatedAt=stamp();save()
  }
  async function rpc(method,params={}){
    switch(method){
      case 'account/read':return{account:await check()?{type:'ensemble'}:null}
      case 'model/list':return{data:teams,nextCursor:null}
      case 'ensemble/memberStatus':return {managed,members:await roster()}
      case 'thread/list':return{data:Object.values(threads).filter(t=>!t.archived).sort((a,b)=>b.updatedAt-a.updatedAt).map(t=>publicThread(t)),nextCursor:null}
      case 'thread/start':{
        const model=validModel(params.model);if(!model)throw Error('Select a configured Ensemble team')
        const t={id:randomUUID(),cwd:directory(params.cwd),name:'',preview:'',model:model.model,createdAt:stamp(),updatedAt:stamp(),turns:[]}
        threads[t.id]=t;save();return{thread:publicThread(t,true)}
      }
      case 'thread/name/set':{
        const t=lookup(params.threadId);if(t.archived||t.turns.some(x=>x.status==='inProgress'))throw Error('Chat is archived or running')
        t.name=params.name;save();return {}
      }
      case 'thread/archive':{
        const t=lookup(params.threadId);if(t.turns.some(x=>x.status==='inProgress'||x.uncertain))throw Error('Check the current team run before archiving')
        t.archived=true;save();return {}
      }
      case 'thread/resume':case 'thread/read':{
        const t=lookup(params.threadId);if(params.cwd&&directory(params.cwd)!==t.cwd)throw Error('Ensemble project does not match chat')
        await update(t);return{thread:publicThread(t,true)}
      }
      case 'turn/start':{
        const {planning}=nativeAccessMode(params.sandboxPolicy,native)
        const t=lookup(params.threadId)
        if(t.archived)throw Error('Chat is archived')
        if(directory(params.cwd||t.cwd)!==t.cwd)throw Error('Ensemble project does not match chat')
        await update(t)
        const prior=t.turns.at(-1)
        if(prior?.status==='inProgress'||prior?.uncertain)throw Error('Check the previous Ensemble run before starting another')
        const model=validModel(params.model||t.model);if(!model)throw Error('Select a configured Ensemble team')
        if(managed){
          const blocked=(await Promise.all(model.openedEnsembleMembers.map(memberStatus))).find(x=>['missingCLI','loginRequired'].includes(x.state))
          if(blocked)throw Error(titles[blocked.program]+(blocked.state==='missingCLI'?': install the CLI on the Ensemble server.':': sign in on the Ensemble server before launching this team.'))
        }
        if(!Array.isArray(params.input)||params.input.some(b=>b?.type!=='text'||typeof b.text!=='string'))throw Error('Use project file attachments, not inline images')
        const prompt=params.input.map(b=>b.text).join('\n').trim()
        if(!prompt||prompt.length>120000)throw Error('Invalid Ensemble prompt')
        const turn={id:randomUUID(),status:'inProgress',startedAt:stamp(),model:model.model,
          items:[{id:randomUUID(),type:'userMessage',content:[{type:'text',text:prompt}]}],uncertain:true}
        const history=prior?.items?.filter(i=>i.type==='agentMessage').slice(-3).map(i=>i.text).join('\n').slice(-6000)
        const instructions=await toolInstructions?.({threadId:t.id,writable:!planning})||''
        const description=[prompt,history?'Previous team findings (context only):\n'+history:'',instructions,
          params.openedClientReceiptContext||'',
          'Work only in the chosen project, do not commit, publish, merge or share attachments without owner instruction. Native terminal approvals must not be bypassed. Send final findings to the team feed.',planning?advisoryPlanInstruction:''].filter(Boolean).join('\n\n')
        t.turns.push(turn);t.model=model.model;t.preview=t.preview||prompt.slice(0,120);t.name=t.name||prompt.slice(0,80);t.updatedAt=stamp();save()
        try{
          const teamName='opened-chat-'+turn.id
          const result=await request('/api/ensemble/teams','POST',{name:teamName,description,
            agents:model.openedEnsembleMembers.map((program,i)=>({program,role:i===0?'lead':'worker',hostId:'local'})),
            workingDirectory:t.cwd,feedMode:'live',useWorktrees:false,staged:false})
          if(!identifier(result.team?.id))throw Error('Invalid team receipt')
          turn.teamId=result.team.id;turn.uncertain=false
          turn.items.push({id:turn.id+'-team',type:'teamStart',tool:'Ensemble',members:model.openedEnsembleMembers,status:'completed'})
          save()
          return{turn:{id:turn.id,status:turn.status,items:turn.items}}
        }catch(e){turn.status='failed';turn.error={message:'Ensemble launch outcome is uncertain; inspect the local Ensemble teams before retrying.'};save();throw e}
      }
      case 'turn/interrupt':{
        const t=lookup(params.threadId),turn=t.turns.find(x=>x.id===params.turnId)
        if(!turn?.teamId||turn.status!=='inProgress')throw Error('No active Ensemble team')
        const result=await request('/api/ensemble/teams/'+encodeURIComponent(turn.teamId)+'/disband','POST',{})
        if(result.team?.id!==turn.teamId||!finished.has(result.team.status))throw Error('Ensemble stop was not confirmed')
        const summary=result.team.result?.summary
        if(typeof summary==='string'&&summary.trim())turn.items.push({id:turn.id+'-summary',type:'agentMessage',model:'Ensemble',text:summary.slice(0,48000)})
        turn.status=result.team.status==='failed'?'failed':result.team.status==='disbanded'?'interrupted':'completed';t.updatedAt=stamp();save();return{}
      }
      default:throw Error('Operation unavailable in Ensemble')
    }
  }
  return{rpc}
}
