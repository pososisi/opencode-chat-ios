from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
desk=read('Sources/Views/CodexDesk.swift')
chat=read('Sources/Views/ChatView.swift')
card=read('Sources/Views/SteelBrowserCard.swift')
model=read('Sources/Models/Models.swift')
assert 'if isBrowserItem(item) {' in desk and 'appendBrowser(reference: reference' in desk
assert 'case "opened_browser", "mcp__steel__opened_browser": label' not in desk
assert 'guard shownGroups.insert(groupID).inserted' in desk
assert 'referencedSessions' in desk and 'for record in bestSessions.values.sorted' in desk
assert 'grouping.group(for: turnID, session: reference, pendingOperation: operation)' in chat
assert 'sortedBrowserRevision != browserRevision' in chat
assert 'SteelBrowserCard(activity:' in chat and 'SteelBrowserCard(activity:' in desk
assert 'isSteelBrowserTool' in model and 'isSteelBrowserStart' not in model
assert '.fullScreenCover(isPresented: $expanded, onDismiss:' in card
assert 'SteelLiveView(url: viewer' in card and '.allowsHitTesting(false)' in card
assert 'if let previewURL, let session, cardVisible, !expanded, scenePhase == .active, !previewFailed' in card
assert 'SteelLiveView(url: previewURL' in card
assert card.count('Button(action: openBrowser)') == 2
assert 'if !buttonLabel.isEmpty' in card and 'Text(verbatim: buttonLabel)' in card
assert 'Смотреть браузер' not in card
assert 'Link(destination:' not in card and 'app.steel.dev' not in card and 'Открыть в Steel' not in card
assert 'interactive", value: "false"' in card and '.nonPersistent()' in card
assert 'requestGeneration == generation' in card and 'controlGeneration == controlStamp' in card
assert 'integration/browserView' in card and 'integration/browserStop' not in card
assert 'Остановить браузер' not in card
assert 'Task { await stop() }' not in card
manual=read('Sources/Views/SteelManualBrowser.swift')
geometry=read('Sources/Models/SteelGestureGeometry.swift')
gateway=read('Gateway/steel-browser.mjs')
server=read('Gateway/server.mjs')
mcp=read('Sources/Views/OpenCodeSteelTool.swift')
store=read('Sources/Stores/AppStore.swift')
assert 'Взять управление на себя' in card and 'Вернуть управление' in card
assert 'Агент просит вмешаться' in card and 'SteelRemoteKeyboard' in card
assert 'freezeVisiblePage()' in card and 'manual.copySelection()' not in card and 'manual.paste()' in card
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
assert "record.status==='live'" in mcp and 'terminal tombstone' in mcp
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
assert 'Browser.setWindowBounds' not in manual and 'Emulation.setDeviceMetricsOverride' not in manual
assert 'SteelPageSelection.select(tabs' in manual and 'tabs.last' not in manual
assert 'preferredTargetID:result["targetID"]' in card
assert 'controlTargetHint' in card and 'controlPageHint' in card
assert 'targetID:s.targetID' in gateway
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

# Restore the session UUID contract and sticky terminal records. A second start
# in the same turn must get its own card, while tabs/steps never add cards.
grouping = read('Sources/Models/SteelBrowserGrouping.swift')
assert 'return "steel:" + session' in grouping and 'steel-pending:' in grouping
assert 'byTurn' not in grouping and 'bySession' not in grouping
assert 'SteelBrowserGrouping.mayReplace(' in chat and 'SteelBrowserGrouping.mayReplace(' in desk
assert 'shownGroups.insert(groupID)' in desk and 'for record in records' in desk
assert 'allowTerminal:true' in store and 'if raw["status"] as? String != "live" { return raw }' in store
assert 'this.sessions.has(data.id)' in gateway and "if(s.status!=='live')return" in gateway
assert 'controlGeneration == stamp' in card and 'terminateSession(status)' in card
assert 'guard released else' in card and 'await manual.finish()' in card

# Bounded noVNC-like gestures: only verified CSS viewport, ordered down/up,
# coalesced wheel/motion, explicit teardown and no synthetic cursor overlay.
assert 'SteelInputBuffer' in manual and 'SteelInputBuffer' in geometry
assert 'case (.dragMove, .dragMove)' in geometry and 'case (.wheel(' in geometry
assert 'inputTail' not in manual and 'inputWorker' in manual
assert 'releaseHeldMouse(page:' in manual and 'heldTarget == activeTab' in manual
assert 'viewport = frame.size' not in manual and 'viewport = screenshot.size' not in manual
assert 'refreshViewport(session:' in manual and 'Page.getLayoutMetrics' in manual
assert 'twoFingerMode == .scroll' in manual and 'twoFingerMode == .pinch' in manual
assert 'dismantleUIView(_ uiView: SteelTouchSurface' in manual
assert 'dot.backgroundColor' not in manual
assert 'SteelGestureGeometry.validPoint' in manual and 'SteelGestureGeometry.clamp' in manual
print('Steel UUID identity, terminal monotonicity, bounded input and confirmed pointer release passed')

# OpenCode gets its verified native MCP session record; managed engines get
# the same viewer fields from the owner-authenticated gateway. Both drive
# the exact shared card, not the model or a separate browser.
assert 'api.call("integration/browserControlState"' in card
assert 'store.steelBrowserControlState(sessionID:id)' in card
assert 'let checked = SteelBrowserSession.viewerURL(link, id: id), checked != previewURL' in card
assert "debugUrl:s.status==='live'?s.debugUrl:''" in gateway
assert 'var result = raw' in store and 'result.removeValue(forKey: "controlURL")' in store
assert 'timeout:300000,inactivityTimeout:120000' in gateway
assert "args.action==='stop'" in gateway
print("Steel preview parity: owner-authenticated gateway and native MCP, no visible stop button")
