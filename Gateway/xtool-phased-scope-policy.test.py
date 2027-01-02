"""Phase and scope guards, plus actual OpenCode freshness shell regression."""
from pathlib import Path
import tempfile, subprocess, os
root=Path(__file__).resolve().parents[1]
def read(name):return (root/name).read_text()
coordinator=read("Sources/App/XtoolImportCoordinator.swift")
control=read("Sources/Views/XtoolImportControl.swift")
settings=read("Sources/Views/XtoolSettingsView.swift")
gateway=read("Gateway/server.mjs")
installer=read("Gateway/install.sh")
openclient=read("Sources/Network/OpenCodeClient.swift")
assert 'xtoolPhasedSetup:!!setupScript' in gateway
assert gateway.count("if(!setup.toolsReady||!nativeXtoolReady())throw Error('Install Swift and xtool first')")==2
assert gateway.index('previous?.requestId===params.requestId') < gateway.index("if(!setup.toolsReady||!nativeXtoolReady())throw Error('Install Swift and xtool first')")
assert 'setInterval(checkArchive' not in gateway
assert "if (setupScript && automationEnabled() && !backgroundImportBusy()) setupTools(true)" in gateway
assert "check?'check':phase" in gateway
assert 'if [[ "$phase" == tools ]]; then' in installer and installer.index('if [[ "$phase" == tools ]]; then') < installer.index('xtool sdk install "$archive"')
assert 'if [[ "$phase" == sdk ]]; then' in installer
assert 'Dir::State::status "$apt/status";' in installer and 'Dir::State::extended_states "$apt/extended_states";' in installer
assert 'private var parked: [String: Record]' in coordinator
assert 'parked[value.scope] = value' in coordinator and 'parked.removeValue(forKey: scope)' in coordinator
assert 'parked[target] == nil' in coordinator and 'activateParked(scope: scope)' in coordinator
assert 'record.map { $0.scope != scope && operation != nil }' in coordinator
reconnect=coordinator.split('func reconnect(host:',1)[1].split('func resume(scope:',1)[0]
assert 'resume(scope:' not in reconnect
assert 'next.backgroundAttempt = attempt' in coordinator and 'upload.taskDescription = attempt.uuidString' in coordinator
assert coordinator.count('activeTaskIdentifier == identifier')==2
assert 'activeTaskIdentifier == nil ||' not in coordinator
assert 'api.xtoolTransferCertificatePin == next.certificatePin' in coordinator
assert 'session.upload(for: request, fromFile: uploadFile)' in coordinator
assert 'delegate: NoRedirect(pin: value.certificatePin)' in coordinator
assert 'snapshot?.restartsFromZero == true' in control
assert 'archiveAvailable = lines.contains("@archiveAvailable")\n' in settings
assert '|| !archiveAvailable)' in settings
assert 'if importing || (!installing && !sdkReady && toolsReady)' in settings
assert 'if !archiveAvailable || importing' in settings
assert 'if !importing && !sdkReady && !toolsReady' in settings
assert 'if !importing {\n                    statusRow' in settings
assert '.onChange(of: importing)' in settings
active=control.split('if let snapshot, activeTransfer {',1)[1].split('} else if let candidate {',1)[0]
assert active.count('coordinator.cancel(scope: importScope)')==1
assert active.index('coordinator.cancel(scope: importScope)') < active.index('ProgressView(value:')
assert 'minHeight: 44' in active
idle=control.split('} else if let candidate {',1)[1]
assert idle.index('Button { start() }') < idle.index('candidate.lastPathComponent')
assert idle.index('openPicker()') < idle.index('if let snapshot {')
assert 'if !importing && archiveAvailable {' in settings
assert 'if !importing && installing {' in settings
assert 'XtoolInstallProgressLabel(progress: installProgress)' in settings
assert 'installProgress = progressParser.progress' in settings
card=read("Sources/Views/XtoolChatCard.swift")
assert 'if !importing && running && operation == .setup {' in card
assert 'XtoolInstallProgressLabel(progress: installProgress)' in card
assert 'installProgress = progressParser.progress' in card
label=read("Sources/Views/XtoolInstallProgressLabel.swift")
assert 'if let progress {' in label and 'progress.percent' in label


assert 'Server import expired. Choose the archive again.' in coordinator
assert 'if position == "EXPIRED" { throw GatewayError("Import expired or unavailable") }' in openclient
assert "-mtime +1" in openclient
assert '48*60*60*1000' in gateway

# Run the emitted OpenCode import-start shell without actual Swift or network:
# fresh stages unavailable until Swift & xtool check succeeds.
source=openclient.split('func beginXcodeArchive(size:',1)[1].split('let begin = #"""',1)[1].split('"""#',1)[0].replace('SIZE_KB','4')
with tempfile.TemporaryDirectory(prefix='xtool-phase-') as folder:
    home=Path(folder)
    binpath=home/'bin';binpath.mkdir()
    env={**os.environ,'HOME':folder, 'PATH':str(binpath)+':'+os.environ['PATH']}
    def command(name,body):
        p=binpath/name;p.write_text('#!/bin/sh\n'+body);p.chmod(0o700)
    def run():
        return subprocess.run(['bash','-c',source],env=env,capture_output=True,text=True)
    command('swift','exit 1')
    command('xtool','echo 1.26.0')
    assert run().returncode!=0
    assert not (home/'Downloads').exists()
    command('swift',"echo 'Swift version 6.4.4'")
    assert run().returncode!=0 # version alone is not native readiness
    checker=home/'.opened-chat/personal/ios/bin/opened-native-check'
    checker.parent.mkdir(parents=True);checker.write_text('#!/bin/sh\nexit 0\n');checker.chmod(0o700)
    ok=run();assert ok.returncode==0,ok.stderr
    stage=Path(ok.stdout.strip())
    assert stage.parent==home/'Downloads' and (stage/'archive.part').is_file()
    assert not (stage/'Xcode.xip').exists()
print('xtool: phases, all fresh-import readiness gates, parked scopes, exact attempt fences, pinned resumable upload and actual OpenCode fresh-stage check passed')
