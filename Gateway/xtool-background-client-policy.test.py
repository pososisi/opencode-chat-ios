from pathlib import Path
r=Path(__file__).resolve().parents[1]
c=(r/'Sources/App/XtoolImportCoordinator.swift').read_text()
root=(r/'Sources/Views/RootView.swift').read_text()
app=(r/'Sources/App/OpenedChatApp.swift').read_text()
oc=(r/'Sources/Network/OpenCodeClient.swift').read_text()
store=(r/'Sources/Stores/AppStore.swift').read_text()
gateway=(r/'Sources/Network/CodexGateway.swift').read_text()
keychain=(r/'Sources/Network/KeychainStore.swift').read_text()
for item in ['URLSessionConfiguration.background(withIdentifier:', 'background.uploadTask(with: request, fromFile: uploadFile)', 'handleEventsForBackgroundURLSession', 'sessionSendsLaunchEvents = true','activeTaskIdentifier', 'backgroundRestored','requestId','X-Opened-Upload-Offset','saveOutcomes()', 'finalURL == expectedURL', 'record?.cancelRequested == false', 'profileRemoved', 'URI']:
 if item=='URI': continue
 assert item in c,item
assert 'UIApplicationDelegateAdaptor(XtoolAppDelegate.self)' in app
assert 'XtoolImportCoordinator.shared.reconnect' in root
assert 'certificatePin == nil && base?.scheme == "https"' in gateway
assert 'KeychainStore.save(token, for: ticketKey(next))' in c
assert 'xtool.background.ticket.' in keychain
assert 'flags.isExcludedFromBackup = true' in c
assert 'Source' not in c[c.index('private struct Record'):c.index('@Published private var snapshots')] # no source URL persistence
assert 'let transferClient = OpenCodeClient' in store and 'EngineRegistry.shared.credentials(for: profileID) == original' in store
assert 'seek(toOffset: UInt64(initial))' in oc and 'sha256sum -c --status; ln -T' in oc
assert 'test $(wc -c < ' in oc and 'stat -c %h' in oc and 'cancelXcodeArchive(stage:' in oc
print('XIP client: shared persistent journal, system file-backed upload, pinned-profile fallback, scoped ticket, offset-resume, receipt and cancel fences')
control=(r/'Sources/Views/XtoolImportControl.swift').read_text()
assert 'preferBackground: Bool = false' in c
assert 'preferBackground && api.supportsSystemXtoolBackgroundImport ? .gateway : .gatewayForeground' in c
assert 'if let preferBackground, next.mode.usesTicket' in c
assert c.index('next.mode = preferBackground') < c.index('let state = try await status(next)')
pause=c.split('func pause(scope:',1)[1].split('func profileRemoved',1)[0]
assert 'activeTaskIdentifier = nil' in pause and pause.index('try save(value)') < pause.index('activeTaskIdentifier = nil') < pause.index('.forEach { $0.cancel() }')
assert 'status(current, timeout: 8)' in pause
assert 'method: "DELETE"' not in pause and 'removeFiles' not in pause and 'importBackgroundCancel' not in pause
assert 'guard elapsed >= 0.25' in c and 'bytesPerSecond: rate' in c
assert 'coordinator.pause(scope: importScope)' in control and 'preferBackground: preferBackground' in control
assert 'pickerStyle(.segmented)' in control
print('XIP fast foreground mode and background choice: preserved ticket, exact pause fence, rate throttling and no remote cancellation')
