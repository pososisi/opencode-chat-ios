import SwiftUI

struct CodexAgentIntegrationSettings: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var api: CodexGateway
    let name: String
    let title: String
    @State private var key = ""
    @State private var account = ""
    @State private var connected = false
    @State private var confirmation: IntegrationConfirmation?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: title, detail: CatalogLanguage.text("Инструмент агента", "Agent tool", "Інструмент агента"), symbol: name == "exa" ? "globe" : (name == "juice" ? "paintpalette.fill" : "photo.stack"), metadata: .service(name), confirmation: connected ? confirmation : nil)
            }
            Section {
                IntegrationCredentialStatus(configured: connected)
                IntegrationCredentialField(text: $key, token: name == "cloudflare", saved: connected)
                if !connected, let saved = SharedIntegrationCredentials.key(name) {
                    Button { key = saved; account = SharedIntegrationCredentials.account(name) ?? account } label: {
                        Label(CatalogLanguage.text("Использовать ключ из Keychain", "Use key from Keychain", "Використати ключ із Keychain"), systemImage: "key.icloud")
                    }
                }
                if name == "cloudflare" {
                    IntegrationCredentialTextField(title: "Account ID", symbol: "person.text.rectangle", text: $account)
                }
                Button {
                    let secret = key, accountID = account
                    key = ""
                    perform(enabling: true) {
                        try await api.call("integration/save", ["name": name, "key": secret, "account": accountID])
                    }
                } label: {
                    IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.save, busy: saving)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    .disabled(saving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              (name == "cloudflare" && account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                if connected {
                    Button("Отключить", role: .destructive) {
                        perform { try await api.call("integration/delete", ["name": name]) }
                    }.disabled(saving)
                }
            } header: {
                Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .deviceAndServer, note: CatalogLanguage.text("Запросы могут быть платными. После настройки может потребоваться новый чат.", "Requests may be billed. A new chat may be needed after setup.", "Запити можуть бути платними. Після налаштування може знадобитися новий чат."))
            }
            if let docs = documentationURL {
                Section {
                    IntegrationDocumentationLink(title: CatalogLanguage.text("Документация и ключи", "Documentation and keys", "Документація та ключі"), destination: docs)
                } header: {
                    Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .integrationSurface().navigationTitle(title)
        .task { await refresh() }
    }

    private var documentationURL: URL? {
        let urls = ["exa": "https://exa.ai/docs", "juice": "https://tryjuice.ai/platform/docs",
                    "cloudflare": "https://developers.cloudflare.com/workers-ai/models/",
                    "openai": "https://platform.openai.com/docs"]
        return urls[name].flatMap { URL(string: $0) }
    }

    private func refresh() async {
        do {
            let state = try await api.call("integration/configuration")[name] as? CodexJSON
            connected = state?["configured"] as? Bool == true
        }
        catch { self.error = L10n.error(error) }
    }

    private func perform(enabling: Bool = false, _ action: @escaping @MainActor () async throws -> CodexJSON) {
        confirmation = nil
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                connected = try await action()[name] as? Bool == true
                if enabling && connected { confirmation = .init(kind: .enabled) }
            }
            catch { self.error = L10n.error(error) }
        }
    }
}

struct OpenCodeImageToolsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @EnvironmentObject private var store: AppStore
    @State private var key = ""
    @State private var connected = false
    @State private var confirmation: IntegrationConfirmation?
    @State private var saving = false
    @State private var error: String?
    @StateObject private var dependency = IntegrationDependencyGate()

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                IntegrationDetailHeader(title: "OpenAI", detail: CatalogLanguage.text("Генерация изображений в проекте", "Generate project images", "Генерація зображень у проєкті"), symbol: "photo.badge.plus", metadata: .service("openai"), confirmation: connected ? confirmation : nil)
            }
            Section {
                IntegrationCredentialStatus(configured: connected)
                IntegrationCredentialField(text: $key, saved: connected)
                if !connected, let saved = SharedIntegrationCredentials.key("openai") {
                    Button { key = saved } label: { Label(CatalogLanguage.text("Использовать ключ из Keychain", "Use key from Keychain", "Використати ключ із Keychain"), systemImage: "key.icloud") }
                }
                Button {
                    let secret = key
                    dependency.request(store: store, name: "OpenAI · " + L10n.text("Изображения")) {
                        key = ""
                        configure(secret)
                    }
                } label: {
                    IntegrationCredentialActionLabel(title: IntegrationCredentialActionLabel.save, busy: saving)
                }.buttonStyle(.borderedProminent).tint(AppTheme.accent)
                    .disabled(saving || dependency.busy || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if connected {
                    Button("Отключить", role: .destructive) { configure(nil) }.disabled(saving)
                }
            } header: {
                Text(verbatim: CatalogLanguage.text("Подключение", "Connection", "Підключення"))
            } footer: {
                IntegrationCredentialHint(storage: .deviceAndServer, note: CatalogLanguage.text("Генерация файлов может быть платной. Требуется Node.js; скрытие превью не скрывает расходы.", "File generation may be billed. Node.js is required; hiding previews does not hide costs.", "Генерація файлів може бути платною. Потрібен Node.js; приховування прев’ю не приховує витрати."))
            }
            Section {
                IntegrationDocumentationLink(title: CatalogLanguage.text("Документация и ключи", "Documentation and keys", "Документація та ключі"), destination: URL(string: "https://platform.openai.com/docs")!)
            } header: {
                Text(verbatim: CatalogLanguage.text("Документация", "Documentation", "Документація"))
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .integrationSurface().navigationTitle(Text("OpenAI · изображения"))
        .integrationDependencyCard(dependency)
        .task {
            if let states = try? await store.catalogMCPActivations() {
                connected = states["opened_images"]?.configured == true
            } else { connected = await store.openCodeImageToolConnected() }
        }
    }

    private func configure(_ key: String?) {
        confirmation = nil
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                connected = try await store.configureOpenCodeImageTool(key: key)
                if key != nil && connected { confirmation = .init(kind: .connected) }
            }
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
