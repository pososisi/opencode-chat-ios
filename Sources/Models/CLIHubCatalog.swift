import Foundation

/// Read-only snapshot of the public upstream registry at the pinned source revision.
/// Descriptions never become shell input. Only reviewed monorepo Python packages
/// with an explicit sourcePath can be installed in the first catalog release.
struct CLIHubTool: Identifiable, Hashable {
    enum Compatibility: String, Hashable { case cpu, heavy, service, manual, platform }
    let id: String
    let name: String
    let version: String
    let detail: String
    let requirements: String
    let category: String
    let executable: String
    let sourcePath: String
    let compatibility: Compatibility
    let dependencies: [String]
    let packages: [String]
    var isReverseAPIEngineer: Bool { id == "reverse-api-engineer" && version == "0.20.0" && executable == "reverse-api-engineer" && sourcePath.isEmpty }
    var pypiWheel: String? {
        guard isReverseAPIEngineer else { return nil }
        return "https://files.pythonhosted.org/packages/cc/d2/7f707bbeccc5f22acbcd04b30e6d71a5e9005eb84d4d91e46d71ec54255c/reverse_api_engineer-0.20.0-py3-none-any.whl#sha256=be3438ec3e0f8fe1f57ce4df9a1f3fc3e21da1a1b32761685f45a0ffbfdbd8bd"
    }
    var canInstall: Bool { (!sourcePath.isEmpty || pypiWheel != nil) && compatibility != .platform }
    var relativeExecutable: String { ".local/share/openedchat/cli-hub/" + id + "/bin/" + executable }
}

enum CLIHubCatalog {
    static let revision = "34f519533bc175d2fe287ab8316b0dd99bb9cc43"
    static let registryDate = "2026-06-19"
    static let tools: [CLIHubTool] = [
        CLIHubTool(id: "reverse-api-engineer", name: "Reverse API Engineer", version: "0.20.0", detail: "Generate API clients from authorized test browser traffic; setup and inspection only until the owner approves capture.", requirements: "Python 3.11+ with venv; Node.js 20.19+ and npm/npx for agent browser mode; separately configured supported SDK and isolated test browser", category: "web", executable: "reverse-api-engineer", sourcePath: "", compatibility: .manual, dependencies: ["npm", "npx"], packages: []),
        CLIHubTool(id: "jumpserver", name: "JumpServer", version: "0.1.0", detail: "Bastion host management — manage assets, users, permissions, sessions, accounts, and audit logs via JumpServer REST API", requirements: "JumpServer v3.0+ instance", category: "devops", executable: "cli-anything-jumpserver", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "openrefine", name: "OpenRefine", version: "1.0.1", detail: "Agent-native CLI for OpenRefine import, operation-history cleaning, row inspection, export, and session undo/redo through the real local HTTP API.", requirements: "OpenRefine 3.10.x or newer running as a local web server", category: "database", executable: "cli-anything-openrefine", sourcePath: "openrefine/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "cc-switch", name: "CC Switch", version: "1.0.0", detail: "Manage AI coding tool configurations - inspect providers, skills, MCP servers, usage stats, and proxy settings", requirements: "CC Switch installed with active database", category: "devops", executable: "cli-anything-ccswitch", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "wiremock", name: "WireMock", version: "0.1.0", detail: "HTTP mock server management — create stubs, inspect requests, record traffic, and manage scenarios via WireMock REST API", requirements: "WireMock server running (java -jar wiremock-standalone.jar)", category: "testing", executable: "cli-anything-wiremock", sourcePath: "wiremock/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "nslogger", name: "NSLogger", version: "0.1.0", detail: "Capture, parse, filter, export, and mirror NSLogger iOS/macOS logs from the CLI", requirements: "macOS for native Bonjour live capture; Python 3.10+", category: "devops", executable: "cli-anything-nslogger", sourcePath: "", compatibility: .platform, dependencies: [], packages: []),
        CLIHubTool(id: "anygen", name: "AnyGen", version: "1.0.0", detail: "Generate docs, slides, websites and more via AnyGen cloud API", requirements: "ANYGEN_API_KEY", category: "generation", executable: "cli-anything-anygen", sourcePath: "anygen/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "adguardhome", name: "AdGuardHome", version: "1.0.1", detail: "DNS ad-blocking and network infrastructure management via AdGuardHome REST API", requirements: "AdGuardHome instance running", category: "network", executable: "cli-anything-adguardhome", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "audacity", name: "Audacity", version: "1.0.0", detail: "Audio editing and processing via sox", requirements: "sox (apt install sox)", category: "audio", executable: "cli-anything-audacity", sourcePath: "audacity/agent-harness", compatibility: .cpu, dependencies: ["sox"], packages: ["sox"]),
        CLIHubTool(id: "wavetone", name: "WaveTone", version: "1.0.0", detail: "Prepare WaveTone 2.61 audio transcription manifests, probe audio files, and launch the real Windows WaveTone executable", requirements: "WaveTone 2.61 extracted on Windows; set WAVETONE_EXE or WAVETONE_HOME", category: "audio", executable: "cli-anything-wavetone", sourcePath: "", compatibility: .platform, dependencies: [], packages: []),
        CLIHubTool(id: "blender", name: "Blender", version: "1.0.0", detail: "3D modeling, animation, and rendering via blender --background --python", requirements: "blender >= 4.2", category: "3d", executable: "cli-anything-blender", sourcePath: "blender/agent-harness", compatibility: .heavy, dependencies: ["blender"], packages: ["blender"]),
        CLIHubTool(id: "browser", name: "Browser", version: "1.0.0", detail: "Browser automation via DOMShell MCP server. Maps Chrome's Accessibility Tree to a virtual filesystem for agent-native navigation.", requirements: "Node.js, npx, Chrome + DOMShell extension", category: "web", executable: "cli-anything-browser", sourcePath: "browser/agent-harness", compatibility: .manual, dependencies: ["node", "npx"], packages: ["nodejs", "npm"]),
        CLIHubTool(id: "web-yu-pri", name: "Web Yu-pri", version: "0.1.0", detail: "Japan Post Web Yu-pri browser workflow automation for login, inspection, screenshots, dry-run planning, and contents-form filling", requirements: "Japan Post Web Yu-pri account, Playwright, Microsoft Edge/Chrome or Playwright Chromium", category: "web", executable: "cli-anything-web-yu-pri", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "comfyui", name: "ComfyUI", version: "1.0.0", detail: "AI image generation workflow management via ComfyUI REST API", requirements: "ComfyUI running at http://localhost:8188", category: "ai", executable: "cli-anything-comfyui", sourcePath: "comfyui/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "drawio", name: "Draw.io", version: "1.0.0", detail: "Diagram creation and export via draw.io CLI", requirements: "draw.io desktop app", category: "diagrams", executable: "cli-anything-drawio", sourcePath: "drawio/agent-harness", compatibility: .manual, dependencies: ["drawio"], packages: []),
        CLIHubTool(id: "eez-studio", name: "EEZ Studio", version: "0.1.0", detail: "EEZ Studio project, LVGL UI, and SCPI command automation via native .eez-project JSON and real EEZ Studio backend hooks", requirements: "EEZ Studio source checkout built with npm run build; Docker for full LVGL simulator builds", category: "automation", executable: "cli-anything-eez-studio", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "eth2-quickstart", name: "ETH2 QuickStart", version: "1.0.0", detail: "Hardened Ethereum node deployment and operations via the eth2-quickstart automation scripts", requirements: "local eth2-quickstart checkout with scripts/eth2qs.sh; Linux host required for real install workflows", category: "devops", executable: "cli-anything-eth2-quickstart", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "firefly-iii", name: "Firefly III", version: "1.0.0", detail: "Personal finance management via the Firefly III REST API", requirements: "Firefly III instance and personal access token", category: "finance", executable: "cli-anything-firefly-iii", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "gimp", name: "GIMP", version: "1.0.0", detail: "Raster image processing via gimp -i -b (batch mode)", requirements: "gimp (apt install gimp)", category: "image", executable: "cli-anything-gimp", sourcePath: "gimp/agent-harness", compatibility: .cpu, dependencies: ["gimp"], packages: ["gimp"]),
        CLIHubTool(id: "inkscape", name: "Inkscape", version: "1.0.1", detail: "SVG vector graphics with export via inkscape --export-filename", requirements: "inkscape (apt install inkscape)", category: "image", executable: "cli-anything-inkscape", sourcePath: "inkscape/agent-harness", compatibility: .cpu, dependencies: ["inkscape"], packages: ["inkscape"]),
        CLIHubTool(id: "kdenlive", name: "Kdenlive", version: "1.0.0", detail: "Video editing and rendering via melt", requirements: "melt (apt install melt)", category: "video", executable: "cli-anything-kdenlive", sourcePath: "kdenlive/agent-harness", compatibility: .heavy, dependencies: ["melt"], packages: ["melt"]),
        CLIHubTool(id: "krita", name: "Krita", version: "1.0.0", detail: "Digital painting and raster image editing via Krita CLI export pipeline", requirements: "krita (krita.org)", category: "image", executable: "cli-anything-krita", sourcePath: "krita/agent-harness", compatibility: .heavy, dependencies: ["krita"], packages: ["krita"]),
        CLIHubTool(id: "calibre", name: "Calibre", version: "1.0.0", detail: "E-book library management — list, search, metadata editing, format conversion via calibredb, ebook-convert, ebook-meta", requirements: "Calibre (apt install calibre, brew install --cask calibre)", category: "office", executable: "cli-anything-calibre", sourcePath: "calibre/agent-harness", compatibility: .cpu, dependencies: ["ebook-convert"], packages: ["calibre"]),
        CLIHubTool(id: "libreoffice", name: "LibreOffice", version: "1.0.1", detail: "Create and manipulate ODF documents, export to PDF/DOCX/XLSX/PPTX via headless mode", requirements: "libreoffice", category: "office", executable: "cli-anything-libreoffice", sourcePath: "libreoffice/agent-harness", compatibility: .cpu, dependencies: ["libreoffice"], packages: ["libreoffice"]),
        CLIHubTool(id: "lldb", name: "LLDB", version: "1.0.0", detail: "Stateful native debugging via LLDB with JSON CLI workflows and a stdio Debug Adapter Protocol server", requirements: "LLDB installation with Python bindings available (for example LLVM.LLVM on Windows)", category: "debugging", executable: "cli-anything-lldb", sourcePath: "lldb/agent-harness", compatibility: .manual, dependencies: ["lldb"], packages: []),
        CLIHubTool(id: "zotero", name: "Zotero", version: "0.4.1", detail: "CLI & MCP server for Zotero 7/8 — 52 MCP tools + 70+ CLI commands for search, import, PDF, BibTeX, notes, and more", requirements: "Zotero 7/8 desktop app (running), Python 3.10+", category: "office", executable: "cli-anything-zotero", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "mubu", name: "Mubu", version: "0.1.1", detail: "Knowledge management and outlining via local Mubu desktop data", requirements: "Mubu desktop app", category: "office", executable: "cli-anything-mubu", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "mermaid", name: "Mermaid", version: "1.0.0", detail: "Mermaid Live Editor state files and renderer URLs", requirements: "", category: "diagrams", executable: "cli-anything-mermaid", sourcePath: "mermaid/agent-harness", compatibility: .cpu, dependencies: [], packages: []),
        CLIHubTool(id: "notebooklm", name: "NotebookLM", version: "0.1.0", detail: "Experimental NotebookLM harness scaffold wrapping the installed notebooklm CLI for notebook, source, chat, artifact, download, and sharing workflows", requirements: "notebooklm CLI from notebooklm-py + valid local NotebookLM login session", category: "ai", executable: "cli-anything-notebooklm", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "ollama", name: "Ollama", version: "1.0.1", detail: "Local LLM inference and model management via Ollama REST API", requirements: "Ollama running at http://localhost:11434", category: "ai", executable: "cli-anything-ollama", sourcePath: "ollama/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "openwebui", name: "OpenWebUI", version: "1.0.0", detail: "Operate a running OpenWebUI backend through an agent-friendly CLI", requirements: "OpenWebUI instance running", category: "ai", executable: "cli-anything-openwebui", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "obs-studio", name: "OBS Studio", version: "1.0.0", detail: "Create and manage streaming/recording scenes via command line", requirements: "obs-studio", category: "streaming", executable: "cli-anything-obs-studio", sourcePath: "obs-studio/agent-harness", compatibility: .heavy, dependencies: ["obs"], packages: []),
        CLIHubTool(id: "shotcut", name: "Shotcut", version: "1.0.0", detail: "Video editing and rendering via melt/ffmpeg", requirements: "melt (apt install melt), ffmpeg (apt install ffmpeg)", category: "video", executable: "cli-anything-shotcut", sourcePath: "shotcut/agent-harness", compatibility: .heavy, dependencies: ["melt", "ffmpeg"], packages: ["melt", "ffmpeg"]),
        CLIHubTool(id: "openscreen", name: "Openscreen", version: "1.0.0", detail: "Screen recording editor — zoom, speed ramps, trim, crop, annotations, backgrounds, and polished exports via ffmpeg", requirements: "ffmpeg (apt install ffmpeg)", category: "video", executable: "cli-anything-openscreen", sourcePath: "openscreen/agent-harness", compatibility: .cpu, dependencies: ["ffmpeg"], packages: ["ffmpeg"]),
        CLIHubTool(id: "zoom", name: "Zoom", version: "1.0.1", detail: "Meeting management via Zoom REST API (OAuth2)", requirements: "Zoom account + OAuth app credentials", category: "communication", executable: "cli-anything-zoom", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "novita", name: "Novita", version: "1.0.0", detail: "Access AI models via Novita's OpenAI-compatible API (DeepSeek, GLM, MiniMax)", requirements: "NOVITA_API_KEY", category: "ai", executable: "cli-anything-novita", sourcePath: "novita/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "seaclip", name: "SeaClip", version: "1.0.0", detail: "Kanban board, 6-agent AI pipeline, and issue management via SeaClip-Lite FastAPI + SQLite", requirements: "SeaClip-Lite running at localhost:5200", category: "project-management", executable: "cli-anything-seaclip", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "pm2", name: "PM2", version: "1.0.0", detail: "Node.js process management — list, start, stop, restart, logs, and metrics via PM2 CLI", requirements: "PM2 (npm install -g pm2)", category: "devops", executable: "cli-anything-pm2", sourcePath: "pm2/agent-harness", compatibility: .manual, dependencies: ["pm2"], packages: []),
        CLIHubTool(id: "qgis", name: "QGIS", version: "1.0.0", detail: "Geospatial project authoring, layout export, and processing via PyQGIS and qgis_process", requirements: "QGIS with qgis_process on PATH, PyQGIS importable", category: "scientific", executable: "cli-anything-qgis", sourcePath: "QGIS/agent-harness", compatibility: .heavy, dependencies: ["qgis_process"], packages: ["qgis"]),
        CLIHubTool(id: "chromadb", name: "ChromaDB", version: "1.0.0", detail: "Vector database operations — collections, documents, semantic search via ChromaDB HTTP API", requirements: "ChromaDB server running at localhost:8000", category: "database", executable: "cli-anything-chromadb", sourcePath: "chromadb/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "musescore", name: "MuseScore", version: "1.0.0", detail: "CLI for music notation — transpose, export PDF/audio/MIDI, extract parts, manage instruments", requirements: "MuseScore 4 (musescore.org)", category: "music", executable: "cli-anything-musescore", sourcePath: "musescore/agent-harness", compatibility: .manual, dependencies: ["mscore"], packages: []),
        CLIHubTool(id: "sketch", name: "Sketch", version: "1.0.0", detail: "Generate Sketch design files (.sketch) from JSON design specifications via sketch-constructor", requirements: "Node.js >= 16.0.0", category: "design", executable: "sketch-cli", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "freecad", name: "FreeCAD", version: "1.1.0", detail: "Parametric 3D CAD modeling via FreeCAD CLI (258 commands: Part, Sketcher, PartDesign, Assembly, Mesh, TechDraw, Draft, FEM, CAM, and more)", requirements: "FreeCAD >= 1.1 (freecad.org)", category: "3d", executable: "cli-anything-freecad", sourcePath: "freecad/agent-harness", compatibility: .heavy, dependencies: ["freecad"], packages: []),
        CLIHubTool(id: "iterm2", name: "iTerm2", version: "1.0.0", detail: "Control a running iTerm2 instance — manage windows, tabs, split panes, send text, read output, run tmux -CC, broadcast keystrokes, and configure preferences.", requirements: "iTerm2.app (macOS only)", category: "devops", executable: "cli-anything-iterm2", sourcePath: "", compatibility: .platform, dependencies: [], packages: []),
        CLIHubTool(id: "slay_the_spire_ii", name: "Slay the Spire 2", version: "1.0.0", detail: "Control the real Slay the Spire 2 game via local STS2_Bridge HTTP API", requirements: "Slay the Spire 2 (Steam) with STS2_Bridge mod enabled", category: "game", executable: "cli-anything-sts2", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "rms", name: "Teltonika RMS", version: "1.0.0", detail: "Device management and monitoring via Teltonika RMS REST API", requirements: "RMS_API_TOKEN", category: "network", executable: "cli-anything-rms", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "renderdoc", name: "RenderDoc", version: "0.1.0", detail: "GPU frame capture analysis: pipeline state, shader export, texture inspection, draw call browsing", requirements: "renderdoc (Python bindings from RenderDoc installation)", category: "graphics", executable: "cli-anything-renderdoc", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "unrealinsights", name: "Unreal Insights", version: "0.1.0", detail: "Windows-first Unreal trace capture, background session control, engine-matched UnrealInsights builds, and headless Timing Insights export workflows", requirements: "Windows + Unreal Engine source or installed build with UnrealEditor and Unreal trace support", category: "debugging", executable: "cli-anything-unrealinsights", sourcePath: "", compatibility: .platform, dependencies: [], packages: []),
        CLIHubTool(id: "ueatelier", name: "UEAtelier", version: "0.23.1", detail: "Unreal Editor 5.6/5.7 MCP self-extension workbench - editor automation, build diagnostics, Task Atlas workflows, PIE smoke verification, scaffold pipeline", requirements: "Unreal Engine 5.6 or 5.7 with the UEAtelier plugin extracted into <YourProject>/", category: "gamedev", executable: "cli-anything-ueatelier", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "nsight-graphics", name: "Nsight Graphics CLI", version: "0.2.0", detail: "Windows-first Nsight Graphics CLI for Graphics/OpenGL capture, GPU Trace summary, Generate C++ Capture, and ngfx-replay analysis", requirements: "NVIDIA Nsight Graphics installation with ngfx.exe plus optional split capture/replay tools", category: "graphics", executable: "cli-anything-nsight-graphics", sourcePath: "", compatibility: .platform, dependencies: [], packages: []),
        CLIHubTool(id: "videocaptioner", name: "VideoCaptioner", version: "1.0.0", detail: "AI-powered video captioning — transcribe speech, optimize/translate subtitles, burn styled subtitles into video", requirements: "videocaptioner (pip install videocaptioner), ffmpeg", category: "video", executable: "cli-anything-videocaptioner", sourcePath: "videocaptioner/agent-harness", compatibility: .heavy, dependencies: ["ffmpeg"], packages: ["ffmpeg"]),
        CLIHubTool(id: "intelwatch", name: "Intelwatch", version: "1.0.0", detail: "Competitive intelligence, M&A due diligence, and OSINT directly from your terminal.", requirements: "Node.js >=18", category: "osint", executable: "cli-anything-intelwatch", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "clibrowser", name: "clibrowser", version: "0.1.0", detail: "Zero-dependency CLI browser for AI agents with search, extraction, forms, RSS, crawling, auth, and WebMCP support", requirements: "Rust toolchain (cargo) for source install, or manual binary download from GitHub Releases", category: "web", executable: "clibrowser", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "cloudcompare", name: "CloudCompare", version: "1.0.0", detail: "3D point cloud and mesh processing: load/save, color ops, normal estimation, Delaunay meshing, noise filtering, ICP registration, connected component segmentation", requirements: "cloudcompare (CloudCompare application installed, e.g. via Flatpak or package manager)", category: "graphics", executable: "cli-anything-cloudcompare", sourcePath: "cloudcompare/agent-harness", compatibility: .heavy, dependencies: ["CloudCompare"], packages: []),
        CLIHubTool(id: "exa", name: "Exa", version: "1.0.0", detail: "AI-powered web search and content extraction via the Exa API", requirements: "EXA_API_KEY (free tier at exa.ai)", category: "search", executable: "cli-anything-exa", sourcePath: "exa/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "godot", name: "Godot Engine", version: "1.0.0", detail: "Game engine project management, scene editing, export and GDScript execution via Godot 4 headless mode", requirements: "Godot 4.x (godotengine.org)", category: "gamedev", executable: "cli-anything-godot", sourcePath: "godot/agent-harness", compatibility: .heavy, dependencies: ["godot4"], packages: []),
        CLIHubTool(id: "sbox", name: "s&box", version: "1.0.0", detail: "Game engine project management for s&box (Source 2): scenes, prefabs, materials, sounds, codegen, asset graph, project validation", requirements: "s&box installed via Steam (sbox.game)", category: "gamedev", executable: "cli-anything-sbox", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "dify-workflow", name: "Dify Workflow", version: "0.1.0", detail: "CLI-Anything wrapper for the Dify workflow DSL editor covering create, inspect, validate, edit, export, and layout operations", requirements: "Upstream dify-workflow CLI installed from https://github.com/Akabane71/dify-workflow-cli", category: "ai", executable: "cli-anything-dify-workflow", sourcePath: "dify-workflow/agent-harness", compatibility: .manual, dependencies: ["dify-workflow"], packages: []),
        CLIHubTool(id: "n8n", name: "n8n", version: "2.4.7", detail: "Workflow automation via n8n REST API — 55+ commands", requirements: "n8n >= 1.0.0", category: "automation", executable: "cli-anything-n8n", sourcePath: "n8n/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "cloudanalyzer", name: "CloudAnalyzer", version: "1.0.0", detail: "Point cloud and trajectory QA: Chamfer/AUC/F1, ATE/RPE/drift, ground segmentation metrics, config-driven quality gates, baseline evolution — harness wraps the CloudAnalyzer Python API", requirements: "Python 3.10+; cloudanalyzer (`pip install cloudanalyzer`), Open3D for full IO/viewer paths", category: "graphics", executable: "cli-anything-cloudanalyzer", sourcePath: "cloudanalyzer/agent-harness", compatibility: .heavy, dependencies: [], packages: []),
        CLIHubTool(id: "obsidian", name: "Obsidian", version: "1.1.0", detail: "Knowledge management and note-taking — manage notes, search vault, execute commands via Obsidian Local REST API", requirements: "Obsidian desktop app with Local REST API plugin enabled", category: "knowledge", executable: "cli-anything-obsidian", sourcePath: "obsidian/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "joplin", name: "Joplin", version: "1.0.0", detail: "Note-taking and to-do automation — manage notebooks, notes, to-dos, tags, attachments, search, sync, and import/export via the Joplin terminal CLI", requirements: "Joplin terminal CLI installed and available in PATH as `joplin` (npm install -g joplin)", category: "knowledge", executable: "cli-anything-joplin", sourcePath: "joplin/agent-harness", compatibility: .manual, dependencies: ["joplin"], packages: []),
        CLIHubTool(id: "unimol_tools", name: "Uni-Mol Tools", version: "1.0.0", detail: "Molecular property prediction — train and predict with 5 task types (classification, regression, multiclass, multilabel) for drug discovery", requirements: "PyTorch 1.12+, Uni-Mol Tools backend", category: "science", executable: "cli-anything-unimol-tools", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "safari", name: "Safari", version: "1.0.0", detail: "Native macOS Safari browser automation via safari-mcp — 84 tools for navigation, DOM, forms, network capture, and screenshots", requirements: "macOS, Safari, safari-mcp (npm install -g safari-mcp)", category: "web", executable: "cli-anything-safari", sourcePath: "", compatibility: .platform, dependencies: [], packages: []),
        CLIHubTool(id: "macrocli", name: "MacroCLI", version: "1.0.0", detail: "Layered macro runtime that converts GUI workflows into parameterized, agent-callable macros — record once, run anywhere via CLI with backend routing across native APIs, file transforms, accessibility controls, and visual template matching", requirements: "", category: "automation", executable: "cli-anything-macrocli", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "ve-twini", name: "VE Twini", version: "1.0.0", detail: "Unified Twitter/X CLI bridging bird (GraphQL API) and opencli (browser automation)", requirements: "Python 3.10+, bird (Twitter API), opencli", category: "communication", executable: "cli-anything-ve-twini", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "quietshrink", name: "QuietShrink", version: "1.0.0", detail: "Compress macOS screen recordings on Apple Silicon — 70-90% smaller files at visually lossless quality, hardware-encoded, computer stays silent", requirements: "ffmpeg with hevc_videotoolbox + the quietshrink bash CLI (curl -fsSL https://raw.githubusercontent.com/achiya-automation/quietshrink/main/install.sh | bash)", category: "video", executable: "cli-anything-quietshrink", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "stata", name: "Stata", version: "0.1.0", detail: "Run Stata do-files, batch jobs, and reproducible econometric projects from the terminal with JSON output, log parsing, project scaffolding, and security guard", requirements: "Licensed Stata installation (StataMP/SE/BE 15+), Python 3.10+", category: "science", executable: "cli-anything-stata", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "inkstitch", name: "Ink/Stitch", version: "0.1.1", detail: "Machine-embroidery digitization — set stitch params, validate, preview, and export to DST/PES/JEF/VP3 via Ink/Stitch", requirements: "Ink/Stitch extension installed (https://inkstitch.org/docs/install/)", category: "design", executable: "cli-anything-inkstitch", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "hacker-feeds-cli", name: "Hacker Feeds CLI", version: "1.0.0", detail: "CLI for GitHub Trending, Hacker News, Reddit, Product Hunt, DEV.to, Lobsters, EchoJS, and V2EX feeds", requirements: "Python 3.10+, Node.js (hf CLI)", category: "search", executable: "cli-anything-hacker-feeds-cli", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "mailchimp", name: "Mailchimp", version: "0.1.0", detail: "Mailchimp Marketing API v3.0 — manage audiences, campaigns, reports, automations, ecommerce, templates, and more from an agent-native CLI", requirements: "MAILCHIMP_API_KEY", category: "web", executable: "cli-anything-mailchimp", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "3mf", name: "3MF", version: "1.0.0", detail: "Mesh geometry editor for 3D printing files — detect and resize cylindrical holes, repair meshes, compare 3MF files", requirements: "Python 3.10+; numpy, scipy, trimesh", category: "graphics", executable: "cli-anything-3mf", sourcePath: "3MF/agent-harness", compatibility: .cpu, dependencies: [], packages: []),
        CLIHubTool(id: "minimax", name: "MiniMax", version: "1.1.0", detail: "Chat and TTS via MiniMax AI API — MiniMax-M3 and MiniMax-M2.7 chat models and speech-2.x TTS", requirements: "MINIMAX_API_KEY", category: "ai", executable: "cli-anything-minimax", sourcePath: "minimax/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "siyuan", name: "SiYuan CLI", version: "1.0.0", detail: "Knowledge management and note-taking via SiYuan HTTP API — manage notebooks, documents, blocks, and search content from the command line", requirements: "SiYuan running with HTTP API enabled (default http://127.0.0.1:6806)", category: "knowledge-management", executable: "cli-anything-siyuan", sourcePath: "siyuan/agent-harness", compatibility: .service, dependencies: [], packages: []),
        CLIHubTool(id: "live2d", name: "Live2D Cubism", version: "0.3.0", detail: "Inspect, validate, edit, lint, diff, batch-manage, and deploy Live2D Cubism models (.model3.json, .moc3, .motion3.json, .exp3.json) from the command line — 42 commands covering the full model lifecycle", requirements: "Python 3.10+", category: "graphics", executable: "cli-anything-live2d", sourcePath: "live2d/agent-harness", compatibility: .cpu, dependencies: [], packages: []),
        CLIHubTool(id: "tigris", name: "Tigris", version: "1.0.0", detail: "Object storage management — buckets, objects, presigned URLs, snapshots, IAM, scoped access keys. Wraps the official `tigris` CLI (S3-compatible, globally distributed, no egress fees)", requirements: "Tigris CLI on PATH (`npm install -g @tigrisdata/cli` or `brew install tigrisdata/tap/tigris`) + `tigris login`", category: "storage", executable: "cli-anything-tigris", sourcePath: "tigris/agent-harness", compatibility: .manual, dependencies: ["tigris"], packages: []),
        CLIHubTool(id: "tinyfish", name: "TinyFish Web Agent", version: "0.1.1", detail: "All four TinyFish products from the terminal: web search, clean page extraction, natural-language browser automation, and remote CDP browser sessions — via the REST APIs.", requirements: "TinyFish API key (free at https://agent.tinyfish.ai/api-keys)", category: "web", executable: "cli-anything-tinyfish", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "meerk40t", name: "MeerK40t", version: "1.3.0", detail: "Laser cutting/engraving via the real MeerK40t kernel — elements, operations, SVG/G-code export with placement guard, and real GRBL hardware control (detect, preflight check, jog, frame) with machine profiles and --json output", requirements: "MeerK40t (installed automatically)", category: "3d", executable: "cli-anything-meerk40t", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "palmier", name: "Palmier Pro", version: "0.1.0", detail: "Agent-native CLI harness for the Palmier Pro local MCP video editor — drive timeline editing, media, captions, and AI generation from the command line", requirements: "Palmier Pro desktop app running its local MCP server at 127.0.0.1:19789, Python 3.10+", category: "video", executable: "cli-anything-palmier", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
        CLIHubTool(id: "magnific", name: "Magnific", version: "0.1.0", detail: "Agent-native CLI harness for Magnific's remote MCP media-generation server — generate and upscale images and video via mcpc OAuth without loading the full MCP schema each turn", requirements: "Node.js + npm (for the mcpc transport), Python 3.10+, Magnific account (OAuth)", category: "ai", executable: "cli-anything-magnific", sourcePath: "", compatibility: .manual, dependencies: [], packages: []),
    ]
    static func tool(_ id: String) -> CLIHubTool? { tools.first { $0.id == id } }

    /// Quote for a POSIX shell. Only app-owned catalog identifiers are passed.
    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func shell(_ script: String) -> String { "sh -c " + quote(script) }

    static func inventory(engine: String) -> String {
        guard ManagedCLIHubInventory.engines.contains(engine) else { return shell("exit 1") }
        let items = tools.filter(\.canInstall).map { quote($0.id + ":" + $0.executable) }.joined(separator: " ")
        return shell("""
        base="$HOME/.local/share/openedchat/cli-hub"
        /usr/bin/python3 -I "$HOME/.local/share/openedchat/integration-isolator.py" status \(engine) agent-skills >/dev/null || exit 1
        for item in \(items); do
          slug=${item%%:*}; executable=${item#*:}
          result=unverified
          if [ ! -e "$base/$slug" ] && [ ! -L "$base/$slug" ]; then
            result=not-installed
          elif [ -f "$base/$slug/.opened-ready" ]; then
            state=$(/usr/bin/python3 -I "$HOME/.local/share/openedchat/integration-isolator.py" status \(engine) "cli-hub:$slug") || state=""
            if printf '%s\\n' "$state" | grep -Fxq OPENED_INTEGRATION_INSTALLED=1; then
              printf 'OPENED_CLI_FOUND=%s\\n' "$slug"
              if printf '%s\\n' "$state" | grep -Fxq OPENED_INTEGRATION_ENABLED=0; then result=disabled
              elif printf '%s\\n' "$state" | grep -Fxq OPENED_INTEGRATION_ENABLED=1; then
                if printf '%s\\n' "$state" | grep -Fxq OPENED_ISOLATION=ready; then result=installed
                elif printf '%s\\n' "$state" | grep -Fxq OPENED_ISOLATION=network-shared; then result=network-shared
                else result=unavailable; fi
              fi
            fi
          fi
          printf 'OPENED_CLI_STATE=%s=%s\\n' "$slug" "$result"
        done
        echo OPENED_CLI_INVENTORY_OK
        """)
    }

    static func check(_ tool: CLIHubTool, engine: String) -> String {
        let deps = tool.dependencies.map(quote).joined(separator: " ")
        return shell("""
        profile="$HOME/.local/share/openedchat/host-profile.py"
        for field in os arch cores distro version package_manager; do
          value=$(/usr/bin/python3 -I "$profile" field "$field") || value=unknown
          printf 'OPENED_CLI_%s=%s\\n' "$(printf '%s' "$field" | tr a-z A-Z)" "$value"
        done
        if [ -r /proc/meminfo ]; then awk '$1=="MemTotal:" {printf "OPENED_CLI_RAM=%s\\n",$2}' /proc/meminfo; fi
        if [ \(quote(tool.id)) = reverse-api-engineer ]; then
          kind=reverse
          if /usr/bin/python3 -I "$profile" node reverse \(engine) >/dev/null; then echo OPENED_CLI_RAE_NODE=1; else echo OPENED_CLI_RAE_NODE=0; fi
        else
          kind=cli-hub
        fi
        if /usr/bin/python3 -I "$profile" python "$kind" >/dev/null; then echo OPENED_CLI_PYTHON=1; fi
        if command -v git >/dev/null 2>&1; then echo OPENED_CLI_GIT=1; fi
        hint=$(/usr/bin/python3 -I "$profile" hint python3 python3-venv git) || hint=""
        printf 'OPENED_CLI_NATIVE_HINT=%s\\n' "$hint"
        for dep in \(deps.isEmpty ? "''" : deps); do
          [ -z "$dep" ] || command -v "$dep" >/dev/null 2>&1 || printf 'OPENED_CLI_MISSING=%s\\n' "$dep"
        done
        if [ \(quote(tool.id)) = browser ]; then
          browser=0
          for app in google-chrome google-chrome-stable chromium chromium-browser chrome; do
            if command -v "$app" >/dev/null 2>&1; then browser=1; break; fi
          done
          printf 'OPENED_CLI_BROWSER=%s\\n' "$browser"
        fi
        if [ "$(/usr/bin/python3 -I "$profile" field apt_supported || true)" = 1 ] && [ -x /usr/bin/apt-get ] && { [ "$(id -u)" = 0 ] || { command -v sudo >/dev/null && sudo -n true >/dev/null 2>&1; }; }; then echo OPENED_CLI_APT=1; fi
        if [ \(quote(tool.canInstall ? "yes" : "no")) = yes ]; then
        state=$(/usr/bin/python3 -I "$HOME/.local/share/openedchat/integration-isolator.py" status \(engine) \(quote("cli-hub:" + tool.id))) || exit 1
        printf '%s\\n' "$state"
        if printf '%s\\n' "$state" | grep -Fxq OPENED_INTEGRATION_INSTALLED=1; then echo OPENED_CLI_INSTALLED=1; fi
        fi
        echo OPENED_CLI_CHECK_OK
        """)
    }

    private static func validPackages(_ packages: [String], for tool: CLIHubTool) -> Bool {
        tool.canInstall && self.tool(tool.id) == tool
            && (!tool.isReverseAPIEngineer || packages.isEmpty)
            && Set(packages).count == packages.count
            && Set(packages).isSubset(of: Set(["python3", "python3-venv", "git"] + tool.packages))
    }

    /// Read only: resolve against the server's current APT indexes, not the
    /// network, and measure the archives that APT would fetch. No sudo/update,
    /// install or Python build occurs until the user accepts the preview.
    static func plan(_ tool: CLIHubTool, packages: [String]) -> String? {
        guard !packages.isEmpty, validPackages(packages, for: tool) else { return nil }
        let args = packages.map(quote).joined(separator: " ")
        return shell("""
        set -eu
        unset APT_CONFIG
        profile="$HOME/.local/share/openedchat/host-profile.py"
        [ "$(/usr/bin/python3 -I "$profile" field apt_supported)" = 1 ] || exit 1
        export LC_ALL=C
        plan=$(/usr/bin/apt-get -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false -s -o Debug::NoLocking=1 --no-remove --no-upgrade --no-install-recommends install -- \(args))
        changes=$(printf '%s\\n' "$plan" | awk '/^Inst / || /^Remv / {print}')
        if printf '%s\\n' "$changes" | awk '$1=="Remv" || ($1=="Inst" && substr($3,1,1)=="[") {bad=1} END{exit !bad}'; then
          echo 'APT would upgrade or remove existing packages; manual setup required.'; exit 1
        fi
        printf '%s\\n' "$changes" | awk '/^Inst / { print "OPENED_CLI_APT_PACKAGE=" $2 }'
        printf '%s\\n' "$changes" | awk '/^Inst / {n++} END {printf "OPENED_CLI_APT_COUNT=%d\\n",n}'
        fingerprint=$(printf '%s\\n' "$changes" | sha256sum | cut -d ' ' -f 1)
        printf 'OPENED_CLI_APT_HASH=%s\\n' "$fingerprint"
        if uris=$(/usr/bin/apt-get -o Acquire::AllowInsecureRepositories=false --print-uris --yes --download-only -o Debug::NoLocking=1 --no-remove --no-upgrade --no-install-recommends install -- \(args)); then
          printf '%s\\n' "$uris" | awk 'substr($1,1,1)==sprintf("%c",39) && $3 ~ /^[0-9]+$/ {sum+=$3} END {printf "OPENED_CLI_APT_BYTES=%.0f\\n",sum}'
        fi
        echo OPENED_CLI_PLAN_OK
        """)
    }

    static func install(_ tool: CLIHubTool, engine: String, packages: [String] = [], approvedPlanHash: String? = nil) -> String? {
        guard validPackages(packages, for: tool) else { return nil }
        if !packages.isEmpty {
            guard let approvedPlanHash, approvedPlanHash.count == 64,
                  approvedPlanHash.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        }
        let source = tool.pypiWheel ?? ("git+https://github.com/HKUDS/CLI-Anything.git@" + revision + "#subdirectory=" + tool.sourcePath)
        let args = packages.map(quote).joined(separator: " ")
        let prepare = packages.isEmpty ? "" : """
        unset APT_CONFIG
        [ "$(/usr/bin/python3 -I "$profile" verified-field apt_supported)" = 1 ] || exit 1
        export LC_ALL=C
        plan=$(/usr/bin/apt-get -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false -s -o Debug::NoLocking=1 --no-remove --no-upgrade --no-install-recommends install -- \(args))
        changes=$(printf '%s\\n' "$plan" | awk '/^Inst / || /^Remv / {print}')
        if printf '%s\\n' "$changes" | awk '$1=="Remv" || ($1=="Inst" && substr($3,1,1)=="[") {bad=1} END{exit !bad}'; then
          echo 'APT would upgrade or remove existing packages; manual setup required.'; exit 1
        fi
        hash=$(printf '%s\\n' "$changes" | sha256sum | cut -d ' ' -f 1)
        [ "$hash" = \(quote(approvedPlanHash ?? "")) ] || { echo 'The planned packages changed; reopen installation and confirm again.'; exit 1; }
        if [ "$(id -u)" = 0 ]; then /usr/bin/apt-get -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false install -y --no-remove --no-upgrade --no-install-recommends -- \(args)
        else sudo -n /usr/bin/apt-get -o Acquire::AllowInsecureRepositories=false -o Acquire::AllowDowngradeToInsecureRepositories=false install -y --no-remove --no-upgrade --no-install-recommends -- \(args); fi
        """
        return shell("""
        set -eu
        profile="$HOME/.local/share/openedchat/host-profile.py"
        /usr/bin/python3 -I "$profile" verify >/dev/null
        manager="$HOME/.local/share/openedchat/integration-isolator.py"
        /usr/bin/python3 -I "$manager" status \(engine) \(quote("cli-hub:" + tool.id)) >/dev/null
        \(prepare)
        if [ \(quote(tool.id)) = reverse-api-engineer ]; then
          kind=reverse
        else
          kind=cli-hub
          command -v git >/dev/null
        fi
        python=$(/usr/bin/python3 -I "$profile" python "$kind" --verify)
        umask 077
        base="$HOME/.local/share/openedchat/cli-hub"
        mkdir -p -- "$base"
        [ ! -L "$base" ] || exit 1
        target="$base/\(tool.id)"
        lock="$base/.\(tool.id).lock"
        mkdir -- "$lock" || { echo 'Installation already running; check its status.'; exit 1; }
        trap 'rmdir -- "$lock"' EXIT
        trap 'exit 130' INT TERM
        [ ! -L "$target" ] || exit 1
        [ ! -e "$target/bin/\(tool.executable).opened-disabled" ] && [ ! -L "$target/bin/\(tool.executable).opened-disabled" ] || { echo 'Enable the installed CLI before reinstalling'; exit 1; }
        if [ \(quote(tool.id)) = reverse-api-engineer ]; then
          [ -O "$base" ] && [ "$(realpath -e -- "$base")" = "$base" ] || { echo 'Invalid CLI storage folder'; exit 1; }
          if [ -e "$target" ]; then
            [ -d "$target" ] && [ -O "$target" ] && [ "$(realpath -e -- "$target")" = "$target" ] && [ -f "$target/.opened-managed" ] && [ ! -L "$target/.opened-managed" ] && [ "$(cat "$target/.opened-managed")" = reverse-api-engineer-0.20.0 ] || { echo 'Existing unmanaged CLI folder; review it manually before installing.'; exit 1; }
          else
            mkdir -- "$target"
            (set -C; printf '%s\\n' reverse-api-engineer-0.20.0 > "$target/.opened-managed")
          fi
          rm -f -- "$target/.opened-ready"
          # Rebuild only this explicitly confirmed, app-managed environment. Never
          # reuse arbitrary installed Python packages or project-local imports.
          /usr/bin/python3 -I "$manager" stage \(engine) \(quote("cli-hub:" + tool.id)) --stage "$target" -- "$python" -I -m venv --clear "$target" || { printf '%s\\n' reverse-api-engineer-0.20.0 > "$target/.opened-managed"; exit 1; }
          printf '%s\\n' reverse-api-engineer-0.20.0 > "$target/.opened-managed"
        else
          mkdir -p -- "$target"
          rm -f -- "$target/.opened-ready"
          /usr/bin/python3 -I "$manager" stage \(engine) \(quote("cli-hub:" + tool.id)) --stage "$target" -- "$python" -I -m venv "$target"
        fi
        if [ \(quote(tool.id)) = reverse-api-engineer ]; then
          /usr/bin/python3 -I "$manager" stage \(engine) \(quote("cli-hub:" + tool.id)) --stage "$target" -- "$target/bin/python" -I -m pip --isolated --disable-pip-version-check --no-input install --index-url https://pypi.org/simple --only-binary=:all: \(quote(source))
          test -x "$target/bin/\(tool.executable)"
          /usr/bin/python3 -I "$manager" stage \(engine) \(quote("cli-hub:" + tool.id)) --stage "$target" -- "$target/bin/python" -I -c 'import importlib.metadata as m; d=m.distribution("reverse-api-engineer"); assert d.version == "0.20.0" and any(x.group == "console_scripts" and x.name == "reverse-api-engineer" for x in d.entry_points)'
        else
          /usr/bin/python3 -I "$manager" stage \(engine) \(quote("cli-hub:" + tool.id)) --stage "$target" -- "$target/bin/python" -I -m pip --isolated --disable-pip-version-check install \(quote(source))
          test -x "$target/bin/\(tool.executable)"
          /usr/bin/python3 -I "$manager" stage \(engine) \(quote("cli-hub:" + tool.id)) --stage "$target" -- "$target/bin/\(tool.executable)" --help >/dev/null
        fi
        if [ \(quote(tool.id)) = reverse-api-engineer ]; then
          if pair=$(/usr/bin/python3 -I "$profile" node reverse \(engine) --verify 2>/dev/null); then
            tmpnode=$(mktemp "$target/.node-path.XXXXXXXX")
            printf '%s\\n' "$pair" | sed -n '1p' > "$tmpnode"
            mv -Tf -- "$tmpnode" "$target/.opened-node-path"
          else
            rm -f -- "$target/.opened-node-path"
          fi
        fi
        printf '%s\\n' \(quote(revision)) > "$target/.opened-ready"
        du -sk "$target" 2>/dev/null | awk '{print "OPENED_CLI_INSTALLED_KIB=" $1}' || true
        echo OPENED_CLI_INSTALL_OK
        """)
    }
}


enum ManagedCLIHubInventory {
    static let engines = ["opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"]
    enum State: String, CaseIterable {
        case installed, disabled, unavailable, unverified
        case notInstalled = "not-installed"
        case networkShared = "network-shared"

        var verifiedInstalled: Bool {
            [.installed, .networkShared, .disabled, .unavailable].contains(self)
        }
    }

    static func parse(_ output: String) -> [String: State]? {
        let known = Set(CLIHubCatalog.tools.filter(\.canInstall).map(\.id))
        let lines = output.components(separatedBy: .newlines)
        guard lines.filter({ $0 == "OPENED_CLI_INVENTORY_OK" }).count == 1 else { return nil }
        var results: [String: State] = [:]
        for line in lines where line.hasPrefix("OPENED_CLI_STATE=") {
            let parts = line.dropFirst("OPENED_CLI_STATE=".count).split(separator: "=", omittingEmptySubsequences: false)
            guard parts.count == 2, known.contains(String(parts[0])),
                  results[String(parts[0])] == nil, let state = State(rawValue: String(parts[1])) else { return nil }
            results[String(parts[0])] = state
        }
        return Set(results.keys) == known ? results : nil
    }
}
