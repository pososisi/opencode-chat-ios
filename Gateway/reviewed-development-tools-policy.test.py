from pathlib import Path
r=Path(__file__).resolve().parents[1]
read=lambda n:(r/n).read_text()
context=read('Sources/Views/Context7Settings.swift')
model=read('Sources/Models/BrowserDevelopmentCLI.swift')
view=read('Sources/Views/BrowserDevelopmentCLISettings.swift')
settings=read('Sources/Views/CodexIntegrations.swift')
assert 'https://mcp.context7.com/mcp' in context
assert 'custom/context7/save' in context and 'custom/list' in context and 'store.updateAgentMemory(operation: "context7/save"' in context
assert 'SecureField' in context and 'confirmationDialog' in context
assert 'mcp_list' not in context and 'query-docs' not in context
assert 'context7/save' in read('Sources/Stores/AppStore.swift') and 'context7/save' in read('Sources/Network/CodexGateway.swift')
assert 'OPENED_CATALOG_REVISION"] = "19"' in read('Sources/Stores/AppStore.swift')
for v in ('0.1.27','1.17.0','sha512-DME+yOl1','sha512-ak40ip3','--ignore-scripts','--no-audit','--no-fund',r'stage \(engine)','--registry https://registry.npmjs.org','realpathSync','--package-lock=false'):
    assert v in model,v
assert 'npm install -g' not in model and 'playwright install' not in model
assert 'confirmationDialog' in view and 'confirmationScope == scope' in view
assert 'terminal/start' in view and 'terminal/status' in view and 'UserDefaults.standard.set(id' in view
assert 'MCP server and runtime have not been tested' in view
for slug in ('context7','playwright-cli','chrome-devtools'):
    assert f'case "{slug}"' in settings
print('Reviewed development presets: fixed remote endpoint, explicit owner and scoped npm package-only installation, no automatic browser or docs requests')
