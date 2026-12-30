from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
desk=read('Sources/Views/CodexDesk.swift')
chat=read('Sources/Views/ChatView.swift')
card=read('Sources/Views/SteelBrowserCard.swift')
model=read('Sources/Models/Models.swift')
assert 'if isBrowserItem(item) { appendBrowser(); continue }' in desk
assert 'case "opened_browser", "mcp__steel__opened_browser": label' not in desk
assert 'guard !browserInserted, let activity' in desk
assert 'shownSessions.formUnion' in desk and 'referenced.isDisjoint(with: shownSessions)' in desk
assert 'grouping.group(for: turnID, session: reference)' in chat
assert 'sortedBrowserRevision != browserRevision' in chat
assert 'SteelBrowserCard(activity:' in chat and 'SteelBrowserCard(activity:' in desk
assert 'isSteelBrowserTool' in model and 'isSteelBrowserStart' not in model
assert '.fullScreenCover(isPresented: $expanded, onDismiss:' in card
assert 'SteelLiveView(url: viewer' in card and '.allowsHitTesting(false)' in card
assert 'if let viewer, let session, !expanded' in card
assert 'Link(destination:' not in card and 'app.steel.dev' not in card and 'Открыть в Steel' not in card
assert 'interactive", value: "false"' in card and '.nonPersistent()' in card
assert 'requestGeneration == generation' in card
assert 'integration/browserView' in card and 'integration/browserStop' in card
manual=read('Sources/Views/SteelManualBrowser.swift')
geometry=read('Sources/Models/SteelGestureGeometry.swift')
gateway=read('Gateway/steel-browser.mjs')
server=read('Gateway/server.mjs')
mcp=read('Sources/Views/OpenCodeSteelTool.swift')
store=read('Sources/Stores/AppStore.swift')
assert 'Взять управление на себя' in card and 'Вернуть управление' in card
assert 'Агент просит вмешаться' in card and 'SteelRemoteKeyboard' in card
assert 'manual.copySelection()' in card and 'manual.paste()' in card
assert 'SteelManualSurface(image:' in card
assert 'right.numberOfTouchesRequired = 2' in manual
assert 'wheel.minimumNumberOfTouches = 2' in manual and 'UIPinchGestureRecognizer' in manual
assert 'SteelGestureGeometry.point' in manual and 'SteelGestureGeometry.wheel' in manual
assert 'Page.startScreencast' in manual and 'Page.screencastFrameAck' in manual
assert 'Input.dispatchMouseEvent' in manual and 'Input.insertText' in manual
assert 'c.host == "connect.steel.dev"' in manual and 'items.count == 2' in manual
assert 'systemCursor:false' in gateway and 'interactive:false' in gateway
assert 'integration/browserControlState' in server and 'integration/browserControl' in server
assert 'opened-steel-owner-' in mcp and 'opened-steel-owner-' in store
client=read('Sources/Network/OpenCodeClient.swift')
assert 'readSteelSessionFile(folder:' in client and 'readSteelSessionFile(folder:' in store
assert '(name, folder), (encoded, "/"), ("/" + encoded, nil)' in client
assert 'document.type == "directory"' in store
assert "if(record.status==='live')" in mcp
assert 'refreshMissingViewer' in gateway and '/live-details' in gateway
assert 'viewFailure' in card and 'navigationResponse.isForMainFrame' in card
assert 's.viewerRefreshing)return s.viewerRefreshing' in gateway
assert 'viewer == nil' in card and 'SteelBrowserSession.viewerURL(link, id: id)' in card
assert 'controlError = false; unavailable = false; viewFailure = nil' in card
assert 'ownerMode && attemptedTakeover && (!manual.connected' in card
assert 'An invalid Steel viewer address was blocked.' in card
assert 'this.control(s).controller' in gateway and 'fresh snapshot' in gateway
assert 'SteelGestureGeometry.swift Support/steel-gesture-geometry.test.swift' in read('codemagic.yaml')
print('Steel live card: shared session ownership, native direct gestures, keyboard and no agent control link')
# Same-session token recovery reaches the configured account only, never as a
# public URL or an agent action. The OpenCode owner fence is checked again.
refresh=store.split('private func freshOpenCodeSteelControl',1)[1].split('func steelBrowserControl(',1)[0]
assert 'client.steelConfigurationSnapshot(folder:folder)' in refresh
assert 'https://api.steel.dev/v1/sessions/' in refresh
assert 'request.setValue(key, forHTTPHeaderField:"steel-api-key")' in refresh
assert 'ProjectVideoNoRedirect()' in refresh and 'http.url == url' in refresh
assert 'current["id"] as? String == sessionID' in refresh
assert 'SteelManualBrowser.controlURL(candidate, sessionID:sessionID)' in refresh
control=store.split('func steelBrowserControl(sessionID:',1)[1].split('func updateOpenCodeSteelTool()',1)[0]
assert control.index('let endpoint = try await freshOpenCodeSteelControl') < control.index('finalOwner["lease"]')
assert 'finalRecord["busy"]' in control and '["controlProtocol"] as? Int == 1' in control
assert 'steelConfigurationSnapshot(folder:' in client
assert 'Browser.setWindowBounds' in manual and 'Browser.getWindowForTarget' in manual
assert 'Emulation.setDeviceMetricsOverride' in manual and '"mobile":false' in manual
assert '"screenOrientation":["type":"portraitPrimary","angle":0]' in manual
assert 'Page.getLayoutMetrics' in manual and 'SteelGestureGeometry.sameAspect' in manual
assert 'Page.captureScreenshot' in manual
assert 'if attemptedTakeover { await takeControl() }' in card
assert 'dimensions:{width:900,height:1600}' in gateway
print('Steel scoped token recovery and genuine portrait remote viewport policy passed')

# Cached URL recovery is limited to known unavailable/transient failures.
assert 'try Task.checkCancellation()' in refresh
assert 'if [408, 429, 500, 502, 503, 504].contains(http.statusCode)' in refresh
assert 'guard (200..<300).contains(http.statusCode)' in refresh
assert 'guard transient(error) else { throw GatewayError' in refresh
assert 'try? await read("/live-details")' not in refresh
assert 'identity as? String != sessionID' in refresh
assert 'status as? String != "live"' in refresh
assert 'Steel session scope changed' in refresh
assert 'SteelManualBrowser.controlURL(cached, sessionID:sessionID)' in refresh
assert 'finalRecord["controlProtocol"] as? Int == 1' in control
assert 'guard !Task.isCancelled, isNetworkActive, finalScope == scope' in control
print('Steel cached takeover capability: transient-only fallback and final owner/scope verification')
