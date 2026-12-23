import SwiftUI

struct CodexAgentIntegrationSettings: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var api: CodexGateway
    let name: String
    let title: String
    @State private var key = ""
    @State private var account = ""
    @State private var connected = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let _ = paletteRevision
        Form {
            Section {
                IntegrationDetailHeader(title: title, detail: CatalogLanguage.text("Инструмент агента", "Agent tool", "Інструмент агента"), symbol: name == "exa" ? "globe" : (name == "juice" ? "paintpalette.fill" : "photo.stack"), tags: [name == "juice" ? "api.tryjuice.ai" : (name == "exa" ? "api.exa.ai" : (name == "cloudflare" ? "api.cloudflare.com" : "api.openai.com")), "API"])
            }
            Section {
                Label(connected ? "Ключ сохранён" : "Не подключено", systemImage: connected ? "checkmark.circle.fill" : "key")
                    .foregroundStyle(connected ? AppTheme.accent : .secondary)
                HStack(spacing: 12) {
                    Image(systemName: "key.fill").foregroundStyle(AppTheme.accent).frame(width: 24)
                    SecureField("API-ключ", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                if name == "cloudflare" {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle").foregroundStyle(AppTheme.accent).frame(width: 24)
                        TextField("Account ID", text: $account).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                Button {
                    let secret = key, accountID = account
                    key = ""
                    perform {
                        try await api.call("integration/save", ["name": name, "key": secret, "account": accountID])
                    }
                } label: { Label("Подключить", systemImage: "link").foregroundStyle(AppTheme.accent) }.disabled(saving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if connected {
                    Button("Отключить", role: .destructive) {
                        perform { try await api.call("integration/delete", ["name": name]) }
                    }.disabled(saving)
                }
            }
            Section {
                Text("Ключ хранится на вашем сервере отдельно от ChatGPT. При включении агент может делать платные запросы по вашим задачам. Начните новый чат после изменения интеграций; интеграция требует обновлённого сервера.")
                    .font(.footnote).foregroundStyle(.secondary)
                if name == "openai" || name == "cloudflare" {
                    Text("Агент сохраняет результат как файл проекта. Скрытый предпросмотр не скрывает статус и расходы.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .integrationSurface().navigationTitle(title)
        .task { await refresh() }
    }

    private func refresh() async {
        do {
            let state = try await api.call("integration/configuration")[name] as? CodexJSON
            connected = state?["configured"] as? Bool == true
        }
        catch { self.error = L10n.error(error) }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> CodexJSON) {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do { connected = try await action()[name] as? Bool == true }
            catch { self.error = L10n.error(error) }
        }
    }
}

struct OpenCodeImageToolsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @State private var key = ""
    @State private var connected = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let _ = paletteRevision
        Form {
            Section {
                IntegrationDetailHeader(title: "OpenAI", detail: CatalogLanguage.text("Генерация изображений в проекте", "Generate project images", "Генерація зображень у проєкті"), symbol: "photo.badge.plus", tags: ["api.openai.com", "API"])
            }
            Section {
                Label(connected ? "Инструмент подключён" : "Не подключено", systemImage: connected ? "checkmark.circle.fill" : "key")
                HStack(spacing: 12) {
                    Image(systemName: "key.fill").foregroundStyle(AppTheme.accent).frame(width: 24)
                    SecureField("OpenAI API-ключ", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Button {
                    let secret = key
                    key = ""
                    configure(secret)
                } label: { Label("Подключить инструмент", systemImage: "link").foregroundStyle(AppTheme.accent) }.disabled(saving || key.isEmpty)
                if connected {
                    Button("Отключить", role: .destructive) { configure(nil) }.disabled(saving)
                }
            }
            Section {
                Text("Отдельный ключ OpenAI сохраняется в конфигурации вашего OpenCode-сервера. Агент отправляет платные запросы на создание файлов в текущем проекте; hide скрывает только предпросмотр. Требуется установленный Node.js.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .integrationSurface().navigationTitle(Text("OpenAI · изображения"))
        .task {
            if let states = try? await store.catalogMCPActivations() {
                connected = states["opened_images"]?.configured == true
            } else { connected = await store.openCodeImageToolConnected() }
        }
    }

    private func configure(_ key: String?) {
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do { connected = try await store.configureOpenCodeImageTool(key: key) }
            catch { self.error = L10n.error(error) }
        }
    }
}

enum OpenCodeImageToolScript {
    static let source = #"""
    import { createInterface } from 'node:readline';
    import { realpathSync, statSync, openSync, closeSync, writeFileSync, constants } from 'node:fs';
    import { resolve } from 'node:path';
    const root = realpathSync(process.cwd());
    const tool = {name:'generate_image',description:'Generate one paid OpenAI project image for the user-requested task. Save PNG at a new relative path. hide=true suppresses inline preview; status and cost still apply.',inputSchema:{type:'object',properties:{prompt:{type:'string'},path:{type:'string'},hide:{type:'boolean'}},required:['prompt','path','hide'],additionalProperties:false}};
    function target(path) {
      if(typeof path!=='string'||path.length>512||!path.endsWith('.png')||path.startsWith('/')||path.includes('\\')||path.split('/').some(p=>!p||p==='.'||p==='..'))throw Error('Use a new relative .png path');
      const parent=realpathSync(resolve(root,path,'..'));
      if(parent!==root&&!parent.startsWith(root+'/'))throw Error('Path escapes current project');
      return resolve(parent,path.split('/').at(-1));
    }
    let requests=0;
    async function generate(a){
      if(typeof a.prompt!=='string'||!a.prompt.trim()||a.prompt.length>12000||typeof a.hide!=='boolean')throw Error('Invalid prompt or hide value');
      const dst=target(a.path);
      try{statSync(dst);throw Error('Output already exists')}catch(e){if(e.code!=='ENOENT')throw e}
      if(++requests>20)throw Error('Integration call limit reached; reconnect the integration');
      const r=await fetch('https://api.openai.com/v1/images/generations',{method:'POST',headers:{Authorization:'Bearer '+process.env.OPENED_IMAGE_KEY,'Content-Type':'application/json'},body:JSON.stringify({model:'gpt-image-2.6-sunburst',prompt:a.prompt,n:1,output_format:'png',quality:'medium',size:'1024x1024'}),redirect:'error',signal:AbortSignal.timeout(150000)});
      if(!r.ok)throw Error('OpenAI HTTP '+r.status);
      const b=Buffer.from((await r.json()).data?.[0]?.b64_json||'','base64');
      if(b[0]!==0x89||b[1]!==0x50||b.length>25*1024*1024)throw Error('Invalid PNG');
      if(dst!==target(a.path))throw Error('Output directory changed');
      const fd=openSync(dst,constants.O_WRONLY|constants.O_CREAT|constants.O_EXCL|constants.O_NOFOLLOW,0o644);
      try{writeFileSync(fd,b)}finally{closeSync(fd)}
      return 'Saved project asset: '+a.path+(a.hide?' (preview hidden)':'');
    }
    async function dispatch(m){
      switch(m.method){
        case 'initialize':return {protocolVersion:'2025-03-26',capabilities:{tools:{}},serverInfo:{name:'Opened Chat Images',version:'1.0'}};
        case 'ping':return {};
        case 'tools/list':return {tools:[tool]};
        case 'tools/call':
          if(m.params?.name!==tool.name)throw Error('Unknown tool');
          try {return {content:[{type:'text',text:await generate(m.params.arguments||{})}]}}
          catch(e){return {isError:true,content:[{type:'text',text:String(e.message).slice(0,200)}]}}
        default:throw Error('Unsupported method');
      }
    }
    createInterface({input:process.stdin}).on('line',async line=>{
      let m;try{m=JSON.parse(line)}catch{return}
      if(m.id==null)return;
      let response;try{response={jsonrpc:'2.0',id:m.id,result:await dispatch(m)}}
      catch(e){response={jsonrpc:'2.0',id:m.id,error:{code:-32601,message:String(e.message)} }}
      process.stdout.write(JSON.stringify(response)+'\n');
    });
    """#
}
