import Foundation

enum OpenCodeSteelTool {
    static func source() throws -> String {
        guard let url = Bundle.main.url(forResource: "steel-browser", withExtension: "mjs") else {
            throw GatewayError("Steel browser resource is missing")
        }
        let module = try String(contentsOf: url, encoding: .utf8)
        return module + "\n" + #"""
        import { createInterface } from 'node:readline'
        import { fileURLToPath } from 'node:url'
        import { writeFileSync, unlinkSync, readFileSync, renameSync } from 'node:fs'
        const scope='opencode'
        const recordPath=id=>fileURLToPath(new URL('opened-steel-'+id+'.json',import.meta.url))
        const controlPath=id=>fileURLToPath(new URL('opened-steel-owner-'+id+'.json',import.meta.url))
        const readOwner=id=>{
          try{return JSON.parse(readFileSync(controlPath(id),'utf8'))}
          catch(e){if(e.code==='ENOENT')return null;return {controller:'owner',version:'invalid'}}
        }
        const writeOwner=(id,state)=>{
          const path=controlPath(id),temp=path+'.'+randomUUID()+'.tmp'
          try{writeFileSync(temp,JSON.stringify(state),{flag:'wx',mode:0o600});renameSync(temp,path)}
          finally{try{unlinkSync(temp)}catch{}}
        }
        const cleanupTimers=new Map()
        const browser=new SteelBrowser({
          readControl:readOwner,writeControl:writeOwner,
          restore:id=>{try{return JSON.parse(readFileSync(recordPath(id),'utf8'))}catch{return null}},
          onRecord:(record,debugUrl,progress)=>{
            const id=record.sessionId,path=recordPath(id),temp=path+'.'+randomUUID()+'.tmp'
            const previous=cleanupTimers.get(id)
            if(previous)clearTimeout(previous)
            // A short-lived terminal tombstone informs the existing iPhone
            // card without keeping any viewer/owner capability or page data.
            const saved=record.status==='live'
              ? {...record,debugUrl,...progress,controlProtocol:1}
              : {sessionId:id,status:record.status,expiresAt:record.expiresAt,createdAt:record.createdAt,controller:'agent',handoffReason:'',busy:false,controlProtocol:1}
            try{writeFileSync(temp,JSON.stringify(saved),{flag:'wx',mode:0o600});renameSync(temp,path)}
            finally{try{unlinkSync(temp)}catch{}}
            if(record.status!=='live'){try{unlinkSync(controlPath(id))}catch{}}
            const delay=record.status==='live'?Math.max(0,record.expiresAt-Date.now()+100):120000
            const timer=setTimeout(()=>{
              cleanupTimers.delete(id)
              try{unlinkSync(path)}catch{}
              try{unlinkSync(controlPath(id))}catch{}
            },delay);timer.unref?.();cleanupTimers.set(id,timer)
          }
        })
        const key=process.env.OPENED_SEARCH_KEY
        const tool={name:'opened_browser',description:steelBrowserDescription,inputSchema:steelBrowserSchema}
        async function dispatch(m){
          if(m.method==='initialize')return {protocolVersion:'2025-03-26',capabilities:{tools:{}},serverInfo:{name:'Opened Chat Steel',version:'1.0'}}
          if(m.method==='ping')return {}
          if(m.method==='tools/list')return {tools:[tool]}
          if(m.method!=='tools/call'||m.params?.name!==tool.name)throw Error('Unknown tool')
          try {
            const result=await browser.run(scope,key,m.params.arguments)
            return {isError:result.ok===false,content:[{type:'text',text:JSON.stringify(result)}]}
          }catch(e){return {isError:true,content:[{type:'text',text:String(e.message).slice(0,200)}]}}
        }
        createInterface({input:process.stdin}).on('line',async line=>{
          let m;try{m=JSON.parse(line)}catch{return}
          if(m.id==null)return
          let response;try{response={jsonrpc:'2.0',id:m.id,result:await dispatch(m)}}
          catch(e){response={jsonrpc:'2.0',id:m.id,error:{code:-32601,message:String(e.message).slice(0,200)}}}
          process.stdout.write(JSON.stringify(response)+'\n')
        })
        """#
    }
}
