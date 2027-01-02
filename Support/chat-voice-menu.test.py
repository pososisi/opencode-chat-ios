"""Compile the shared menu builder with native value tree and real speech/Groq
model enums. Linux fixture substitutes platform speech/Keychain and AppStore
boundaries; no network, actual credentials, or audio generation."""
from pathlib import Path
import os, tempfile, subprocess
root = Path(__file__).resolve().parents[1]
source = (root/"Sources/Views/ChatVoiceModelMenu.swift").read_text().replace("import AVFoundation\n", "").replace("import SwiftUI\n", "import Foundation\n")
stubs = '''
import Foundation

enum CatalogLanguage { static func text(_ ru:String,_ en:String,_ uk:String)->String { en } }
func menuNameOrder(_ a:String,_ ai:String,_ b:String,_ bi:String)->Bool { a == b ? ai < bi : a < b }

final class AVSpeechSynthesisVoice {
    let identifier: String; let name: String; let language: String
    private init(_ identifier:String,_ name:String,_ language:String) { self.identifier=identifier; self.name=name; self.language=language }
    convenience init?(identifier:String) { guard let v=Self.speechVoices().first(where:{$0.identifier == identifier}) else {return nil}; self.init(v.identifier,v.name,v.language) }
    static var lookups = 0
    static func speechVoices()->[AVSpeechSynthesisVoice] { lookups += 1; return [ .init("ru1","Russian Voice","ru-RU"), .init("en1","English Voice","en-US") ] }
}
enum SystemVoicePreferences {
    static let languages = ["ru-RU","uk-UA","en-US"]
    static func voiceKey(_ language:String)->String { "test.voice."+language }
    static func voice(language:String)->AVSpeechSynthesisVoice? { AVSpeechSynthesisVoice(identifier:UserDefaults.standard.string(forKey:voiceKey(language)) ?? (language=="ru-RU" ? "ru1":"en1")) }
}
enum SupertonicVoiceClient { static var isInstalled=false; static var selectedVoice="F1"; static let voices=["F1","M1"]; static let voiceStorageKey="test.supertonic"; static func supports(language:String)->Bool { ["en","ru","uk"].contains(language) } }
enum OpenAIVoiceClient { static var hasKey=true; static let voices=["marin","cedar"] }
struct ElevenLabsVoice { let voiceID:String; let name:String }
enum ElevenLabsVoiceClient { static var hasKey=true; static let modelID="eleven_flash_v2_5"; static func validVoiceID(_ id:String)->Bool { !id.isEmpty } }
struct AzureSpeechVoice { let shortName:String; let name:String; let locale:String; var language:String { String(locale.prefix(2)) } }
enum AzureSpeechVoiceClient { static var hasKey=true; static func voiceID(_ id:String,matches language:String)->Bool { id.hasPrefix(language+"-") } }
enum VoiceStudioPreferences {
    struct Choice:Equatable { let id:String; let name:String; var languages:[String]? = nil }
    struct Configuration:Equatable { var ttsModel:String?; var voiceID:String?; var sttModel:String? }
    struct Snapshot:Equatable {
        var configuration:Configuration
        let credentialFingerprint:String; let ttsModels:[Choice]; let voicesByModel:[String:[Choice]]; var ttsAuthorized:Bool
        func voices(for model:String)->[Choice] { voicesByModel[model] ?? [] }
    }
    static var snapshot:Snapshot?
    static func isCurrent(_ expected:Snapshot)->Bool { expected == snapshot }
    static func select(ttsModel:String?,voiceID:String?,sttModel:String?,expected:Snapshot)throws->Snapshot {
        guard expected == snapshot else { throw CocoaError(.fileNoSuchFile) }
        var next=expected; next.configuration = .init(ttsModel:ttsModel,voiceID:voiceID,sttModel:sttModel); snapshot=next; return next
    }
}
@MainActor final class AppStore {
    var effectiveAgentVoiceProvider:SpeechProvider = .system
    var automaticAgentVoice=true
    var manualAgentVoiceProvider:SpeechProvider? { automaticAgentVoice ? nil : effectiveAgentVoiceProvider }
    var voiceStudioRuntimeScope="engine"
    var disabledAgentVoiceProviders = SpeechProvider.initialAgentVoiceDisabled(saved: nil, explicitlySelected: nil)
    func agentVoiceReady(_ provider:SpeechProvider)->Bool {
        guard !disabledAgentVoiceProviders.contains(provider) else { return false }
        switch provider {
        case .system: return true
        case .supertonic: return SupertonicVoiceClient.isInstalled
        case .voiceStudio: return VoiceStudioPreferences.snapshot?.ttsAuthorized == true && VoiceStudioPreferences.snapshot?.configuration.ttsModel != nil && VoiceStudioPreferences.snapshot?.configuration.voiceID != nil
        case .openAI: return openAIVoiceKeyPresent
        case .groq: return groqKeyPresent
        case .deepgram: return deepgramKeyPresent
        case .speechmatics: return speechmaticsKeyPresent
        case .elevenLabs: return elevenLabsKeyPresent
        case .azureSpeech: return azureSpeechKeyPresent
        }
    }
    func setAgentVoiceEnabled(_ provider:SpeechProvider, enabled:Bool) {
        disabledAgentVoiceProviders = SpeechProvider.changingAgentVoiceDisabled(disabledAgentVoiceProviders,provider:provider,enabled:enabled)
    }
    var openAIVoiceKeyPresent=true; var groqKeyPresent=true; var speechmaticsKeyPresent=true; var deepgramKeyPresent=true
    var elevenLabsKeyPresent=true; var azureSpeechKeyPresent=true
    var elevenLabsVoiceCatalogFingerprint:String? = "key1"; var azureSpeechVoiceCatalogFingerprint:String? = "key1"
    var groqModels:[GroqModelInfo]=[]
    var openAIVoice="marin", groqTTSModel="", groqTTSVoice="", elevenLabsVoiceID=""
    var speechmaticsVoice=SpeechmaticsVoice.sarah
    var deepgramRussianVoice=DeepgramVoice.olga, deepgramEnglishVoice=DeepgramVoice.sienna
    var elevenLabsVoices=[ElevenLabsVoice(voiceID:"real11", name:"Real Eleven")]
    var azureSpeechVoices=[AzureSpeechVoice(shortName:"ru-RU-RealNeural",name:"Real Azure",locale:"ru-RU")]
    var azureSpeechVoiceIDs:[String:String]=[:]
    var revision="key1"; var selectionCount=0; var refreshCount=0; var fingerprintReads=0
    func agentVoiceCredentialFingerprint(for provider:SpeechProvider)->String? { fingerprintReads += 1; return revision }
    func selectAgentVoice(_ provider:SpeechProvider) { effectiveAgentVoiceProvider=provider; automaticAgentVoice=false; selectionCount+=1 }
    func selectAutomaticAgentVoice() { automaticAgentVoice=true }
    func refreshElevenLabsVoices() async throws { refreshCount+=1 }
    func refreshAzureSpeechVoices() async throws { refreshCount+=1 }
}
'''
test = '''
import Foundation
@main struct Test {
    @MainActor static func main() async {
        let store=AppStore()
        var scope="chat", consented=false, available=true
        func make(enabled:Bool=true)->NativeMenuTree {
            var tree=NativeMenuTree()
            ChatVoiceModelMenu(store:store,scope:scope,currentScope:{scope},canAct:{available},onVoiceStudioConsent:{ snapshot,model,voice in
                precondition(!snapshot.ttsAuthorized && model=="local-tts" && voice=="valid-voice")
                consented=true
            }).append(to:&tree,enabled:enabled)
            return tree
        }
        VoiceStudioPreferences.snapshot = .init(configuration:.init(ttsModel:nil,voiceID:nil,sttModel:"existing-stt"),
            credentialFingerprint:"studio",ttsModels:[.init(id:"local-tts",name:"Actual local",languages:["ru-RU","en","unknown-lang"])],
            voicesByModel:["local-tts":[.init(id:"valid-voice",name:"Verified voice")]],ttsAuthorized:false)
        for _ in 0..<1000 { precondition(make(enabled:false).actions.isEmpty) }
        precondition(store.fingerprintReads==0 && AVSpeechSynthesisVoice.lookups==0)
        let initial=make()
        precondition(store.fingerprintReads>0 && AVSpeechSynthesisVoice.lookups==0)
        precondition(initial.actions["voice.system.default"] == nil)
        precondition(initial.actions["voice.voiceStudio.9:local-ttsvalid-voice"] == nil)
        store.setAgentVoiceEnabled(.system,enabled:true)
        let tree=make()
        precondition(AVSpeechSynthesisVoice.lookups>0)
        precondition(store.refreshCount==0 && store.selectionCount==0)
        precondition(tree.actions["voice.auto"] != nil)
        precondition(tree.actions["voice.system.default"] != nil)
        precondition(tree.actions["voice.supertonic.F1"] == nil)
        precondition(tree.actions["voice.openAI.marin"] != nil)
        precondition(tree.actions["voice.groq.canopylabs/orpheus-v1-english|hannah"] != nil)
        precondition(tree.actions["voice.groq.canopylabs/orpheus-arabic-saudi|hannah"] == nil)
        precondition(tree.actions["voice.elevenLabs.real11"] != nil)
        precondition(tree.actions["voice.azureSpeech.ru-RU-RealNeural"] != nil)
        precondition(tree.actions["voice.speechmatics.sarah"] != nil)
        precondition(tree.actions["voice.deepgram.flux-olga-ru"] != nil)
        func title(_ id:String, nodes:[NativeMenuNode])->String? {
            for node in nodes {
                switch node {
                case .action(let action, let title, _, _, _, _): if action == id { return title }
                case .submenu(_, _, _, let children), .section(_, let children):
                    if let result = title(id,nodes:children) { return result }
                case .text: break
                }
            }
            return nil
        }
        precondition(title("voice.system.ru-RU|ru1",nodes:tree.nodes)?.hasSuffix("#Russia") == true)
        precondition(title("voice.groq.canopylabs/orpheus-v1-english|hannah",nodes:tree.nodes)?.hasSuffix("#english") == true)
        precondition(title("voice.groq.canopylabs/orpheus-arabic-saudi|abdullah",nodes:tree.nodes)?.hasSuffix("#arabic") == true)
        precondition(title("voice.speechmatics.sarah",nodes:tree.nodes)?.hasSuffix("#english") == true)
        precondition(title("voice.deepgram.flux-olga-ru",nodes:tree.nodes)?.hasSuffix("#Russia") == true)
        precondition(title("voice.elevenLabs.real11",nodes:tree.nodes)?.hasSuffix("#english #Russia #Ukraine #arabic") == true)
        precondition(title("voice.azureSpeech.ru-RU-RealNeural",nodes:tree.nodes)?.hasSuffix("#Russia") == true)
        precondition(title("voice.voiceStudio.9:local-ttsvalid-voice",nodes:tree.nodes) == nil)
        precondition(title("voice.openAI.marin",nodes:tree.nodes)?.contains("#multilingual") == true)
        precondition(VoiceLanguageTags.tags(for:["UK_ua","RU-ru","EN-us","عربية","bogus","eng","Arabic","uk","#english"]) == ["#english","#Russia","#Ukraine","#arabic"])
        precondition(VoiceLanguageTags.tags(for:["xx-YY","unknown","", "custom-profile","english-ish"]).isEmpty)
        SupertonicVoiceClient.isInstalled=true
        precondition(title("voice.supertonic.F1",nodes:make().nodes)?.hasSuffix("#english #Russia #Ukraine") == true)
        SupertonicVoiceClient.isInstalled=false
        tree.actions["voice.groq.canopylabs/orpheus-v1-english|hannah"]?()
        precondition(store.groqTTSModel=="canopylabs/orpheus-v1-english" && store.groqTTSVoice=="hannah" && store.effectiveAgentVoiceProvider == .groq)
        tree.actions["voice.voiceStudio.9:local-ttsvalid-voice"]?()
        precondition(!consented && store.effectiveAgentVoiceProvider == .groq)
        let before=store.selectionCount
        available=false; tree.actions["voice.openAI.cedar"]?(); tree.actions["voice.refresh.elevenLabs"]?()
        precondition(store.selectionCount==before && store.refreshCount==0)
        available=true
        store.revision="replaced"; tree.actions["voice.openAI.cedar"]?()
        precondition(store.selectionCount==before)
        precondition(make().actions["voice.elevenLabs.real11"]==nil && make().actions["voice.azureSpeech.ru-RU-RealNeural"]==nil)
        precondition(make().actions["voice.refresh.elevenLabs"] == nil)
        store.revision="key1"; scope="other"; tree.actions["voice.openAI.cedar"]?()
        precondition(store.selectionCount==before)
        scope="chat"; store.openAIVoiceKeyPresent=false; tree.actions["voice.openAI.cedar"]?()
        precondition(store.selectionCount==before && make().actions["voice.openAI.cedar"]==nil)
        store.elevenLabsVoices=[]; tree.actions["voice.elevenLabs.real11"]?()
        precondition(store.selectionCount==before && make().actions["voice.elevenLabs.real11"]==nil)
        precondition(make().actions["voice.refresh.elevenLabs"] == nil)
        VoiceStudioPreferences.snapshot?.ttsAuthorized=true
        VoiceStudioPreferences.snapshot?.configuration.ttsModel="local-tts"
        VoiceStudioPreferences.snapshot?.configuration.voiceID="valid-voice"
        tree.actions["voice.voiceStudio.9:local-ttsvalid-voice"]?()
        precondition(store.selectionCount==before)
        let authorized=make()
        precondition(title("voice.voiceStudio.9:local-ttsvalid-voice",nodes:authorized.nodes)?.hasSuffix("#english #Russia") == true)
        authorized.actions["voice.voiceStudio.9:local-ttsvalid-voice"]?()
        precondition(store.effectiveAgentVoiceProvider == .voiceStudio && VoiceStudioPreferences.snapshot?.configuration.sttModel=="existing-stt")
        precondition(store.manualAgentVoiceProvider == .voiceStudio)
        store.setAgentVoiceEnabled(.voiceStudio,enabled:false)
        precondition(!store.automaticAgentVoice && store.manualAgentVoiceProvider == .voiceStudio)
        precondition(make().actions["voice.voiceStudio.9:local-ttsvalid-voice"] == nil)
        precondition(make().actions["voice.groq.canopylabs/orpheus-v1-english|hannah"] != nil)
        authorized.actions["voice.voiceStudio.9:local-ttsvalid-voice"]?()
        precondition(store.manualAgentVoiceProvider == .voiceStudio)
        store.setAgentVoiceEnabled(.voiceStudio,enabled:true)
        precondition(make().actions["voice.voiceStudio.9:local-ttsvalid-voice"] != nil)
        store.setAgentVoiceEnabled(.groq,enabled:false)
        precondition(make().actions["voice.groq.canopylabs/orpheus-v1-english|hannah"] == nil)
        precondition(make().actions["voice.voiceStudio.9:local-ttsvalid-voice"] != nil)
        store.setAgentVoiceEnabled(.azureSpeech,enabled:false)
        precondition(make().actions["voice.refresh.azureSpeech"] == nil)
        precondition(make().actions["voice.refresh.elevenLabs"] == nil)
        store.setAgentVoiceEnabled(.groq,enabled:true)
        precondition(make().actions["voice.groq.canopylabs/orpheus-v1-english|hannah"] != nil)
        precondition(make().actions["voice.refresh.azureSpeech"] == nil)
        precondition(SpeechProvider.migratedAgentVoicePreference(automatic:nil,remembered:nil,legacy:"supertonic") == .supertonic)
        precondition(SpeechProvider.migratedAgentVoicePreference(automatic:nil,remembered:nil,legacy:"system") == nil)
        precondition(SpeechProvider.migratedAgentVoicePreference(automatic:false,remembered:"groq",legacy:"system") == .groq)
        precondition(SpeechProvider.migratedAgentVoicePreference(automatic:true,remembered:"groq",legacy:"groq") == nil)
        precondition(SpeechProvider.initialAgentVoiceDisabled(saved:nil,explicitlySelected:nil)==[.system])
        precondition(SpeechProvider.initialAgentVoiceDisabled(saved:nil,explicitlySelected:.system).isEmpty)
        precondition(SpeechProvider.initialAgentVoiceDisabled(saved:["groq","invalid","openAI"],explicitlySelected:nil)==[.groq,.openAI])
        make().actions["voice.auto"]?()
        precondition(store.automaticAgentVoice && store.manualAgentVoiceProvider == nil)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.system,.supertonic,.openAI], manual:nil,preferred:nil){ _,_ in true } == .supertonic)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.system], manual:nil,preferred:nil){ _,_ in true } == .system)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.voiceStudio,.supertonic,.openAI],manual:nil,preferred:nil){ p,_ in p != .voiceStudio } == .supertonic)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.supertonic,.openAI],manual:.openAI,preferred:nil){ _,_ in true } == .openAI)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.supertonic,.openAI],manual:.openAI,preferred:.supertonic){ _,_ in true } == .supertonic)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.supertonic],manual:.openAI,preferred:nil){ _,_ in true } == .supertonic)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.supertonic,.openAI],manual:nil,preferred:.openAI){ _,_ in true } == .openAI)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.supertonic,.openAI],manual:nil,preferred:.openAI){ _,_ in false } == nil)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.system],manual:.system,preferred:nil){ _,_ in true } == .system)
        precondition(SpeechProvider.chooseAgentVoice(ready:[],manual:nil,preferred:nil){ _,_ in true } == nil)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.voiceStudio,.supertonic],manual:.supertonic,preferred:nil){ p,_ in p != .supertonic } == .voiceStudio)
        precondition(SpeechProvider.chooseAgentVoice(ready:[.voiceStudio,.supertonic],manual:.supertonic,preferred:.openAI){ _,_ in true } == nil)
        print("Shared native voice menu: catalog-only rows, disconnected and stale fences, exact selections, VoiceStudio consent passed")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="voice-menu-") as temp:
    temp=Path(temp); (temp/"Builder.swift").write_text(source); (temp/"Stubs.swift").write_text(stubs); (temp/"Test.swift").write_text(test)
    exe=temp/"fixture"
    subprocess.run([os.environ.get("SWIFTC","swiftc"), "-module-cache-path", str(temp/"cache"), str(root/"Sources/Models/NativeMenuTree.swift"), str(root/"Sources/Models/SpeechModels.swift"), str(root/"Sources/Models/GroqModels.swift"), str(root/"Sources/Models/VoiceLanguageTags.swift"), str(temp/"Builder.swift"), str(temp/"Stubs.swift"), str(temp/"Test.swift"), "-o", str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
