import Foundation

enum OpenCodeAgentMemoryTool {
    static func source() throws -> String {
        let modules = try ["agent-memory", "agent-skills", "agent-instructions"].map { name -> String in
            guard let url = Bundle.main.url(forResource: name, withExtension: "mjs") else {
                throw GatewayError("Agent catalog resource is missing")
            }
            let source = try String(contentsOf: url, encoding: .utf8)
            return source.replacingOccurrences(of: "import { agentSkillsLookup, obsidianSkillsLookup, referenceIntegrationDisabled, projectBookGuidance } from './agent-skills.mjs'\n", with: "")
        }
        return modules.joined(separator: "\n") + "\n" + #"""
        import { createInterface } from 'node:readline'
        import { fileURLToPath } from 'node:url'
        const currentMemory=()=>{
          // Consult disk for each call so a previously initialized MCP process
          // cannot keep using an older approval preference after the owner changes it.
          const root=JSON.parse(readFileSync(process.env.OPENED_CATALOG_CONFIG,'utf8'))
          const raw=root.mcp?.servers?.opened_agent_memory?.environment?.OPENED_CUSTOM_VAULT
          if(typeof raw!=='string')throw Error('Owner MCP settings unavailable')
          return JSON.parse(raw)
        }
        const configured=()=>{
          const flags=JSON.parse(process.env.OPENED_CATALOG_FLAGS||'{}')
          try{
            const root=JSON.parse(readFileSync(process.env.OPENED_CATALOG_CONFIG,'utf8'))
            const servers=root.mcp?.servers||{}
            for(const name of Object.keys(servers)){
              const server=servers[name];if(!server||server.enabled===false)continue
              if(name==='openedchat-exa')flags.exa=true
              if(name==='opened_images')flags.openai=true
              if(name.startsWith('opened_search_'))flags[name.slice(14)]=true
              if(name.startsWith('opened_image_'))flags[name.slice(13)]=true
            }
          }catch{}
          return flags
        }
        const tools=[
          {name:'opened_list_actions',description:'Read available integration categories, a single category or a specific service and its commands. No credentials are included.',inputSchema:menuTools[0].inputSchema},
          {name:'opened_custom',description:customToolDescription,inputSchema:customToolSchema},
          {name:'opened_open_ui',description:openUIToolDescription,inputSchema:openUIToolSchema}
        ]
        let openUICalls=0,openUIWindow=Date.now()
        const canonical=value=>Array.isArray(value)?value.map(canonical):value&&typeof value==='object'?Object.fromEntries(Object.keys(value).sort().map(k=>[k,canonical(value[k])])):value
        async function dispatch(m){
          if(m.method==='initialize')return {protocolVersion:'2025-03-26',capabilities:{tools:{}},serverInfo:{name:'Opened Chat Catalog',version:'1.0'}}
          if(m.method==='ping')return {}
          if(m.method==='tools/list')return {tools}
          if(m.method!=='tools/call')throw Error('Unknown tool')
          try{
            const args=m.params.arguments||{}
            let result
            if(m.params.name==='opened_list_actions')result=await openedMenuCatalogLive('opencode',args,configured(),process.env.OPENED_ACCOUNT_ENGINE==='opencode-free'?'opencode-free':'opencode')
            else if(m.params.name==='opened_open_ui'){
              if(configured()['open-ui']!==true)throw Error('Enable Open UI in Settings first')
              if(Date.now()-openUIWindow>=600000){openUICalls=0;openUIWindow=Date.now()}
              if(openUICalls>=30)throw Error('Open UI lookup limit reached; try later')
              openUICalls++
              result=await openUIReference(args)
            }
            else if(m.params.name==='opened_custom'){
              const memory=currentMemory()
              let allowPost=false, allowMCP=false
              const post=args.action==='run'&&memory.commands?.[args.name]?.method==='POST'
              const mcp=args.action==='mcp_call'&&memory.mcpAlwaysAsk===true
              if(post||mcp){
                const approved=memory.approval
                if(!approved||Date.now()>approved.expires||JSON.stringify(canonical(approved.args))!==JSON.stringify(canonical(args))){
                  if(mcp){result=await useMemory(memory,args);return {isError:true,content:[{type:'text',text:JSON.stringify(result)}]}}
                  throw Error('Confirm this exact POST request in the app first')
                }
                if(!/^[a-f0-9-]{36}$/i.test(approved.id))throw Error('Invalid approval')
                const marker=fileURLToPath(new URL('opened-memory-used-'+approved.id,import.meta.url))
                try{writeFileSync(marker,'used',{flag:'wx',mode:0o600});allowPost=post;allowMCP=mcp}catch{throw Error('This approval has already been used')}
              }
              result=await useMemory(memory,args,{allowPost,allowMCP})
            }else throw Error('Unknown tool')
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
