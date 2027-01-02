import Foundation

@main
struct XtoolInstallProgressTest {
    static func main() {
        typealias Progress = XtoolInstallProgress
        var parser = Progress.LogParser()
        parser.append("@swiftDownload\n")
        parser.append("### 42.")
        assert(parser.progress == nil)
        parser.append("7%\r")
        assert(parser.progress == Progress(stage: .swiftDownload, percent: 42))
        parser.append("@verify\n")
        assert(parser.progress == nil)
        parser.append("100%\n")
        assert(parser.progress == nil, "Verification is not a measured phase.")
        parser.append("@xtoolDownload\n\u{001B}[2K#### 24.9%\r\n")
        assert(parser.progress == Progress(stage: .xtoolDownload, percent: 24))
        parser.append("@xtoolInstall\n@toolsReady\n@import\n")
        assert(parser.progress == nil)
        let screenshotLine = "[Extracting XIP] 66%\n"
        parser.append("[Extrac")
        parser.append("ting XIP] 66")
        assert(parser.progress == nil)
        parser.append("%\n")
        assert(parser.progress == Progress(stage: .extractingXIP, percent: 66))
        parser.append(String(repeating: screenshotLine, count: 1_000))
        assert(parser.progress == Progress(stage: .extractingXIP, percent: 66))
        parser.append("\u{001B}[?25l\u{001B}[2K[Extracting XIP] 67%\r")
        assert(parser.progress == Progress(stage: .extractingXIP, percent: 67))
        parser.append("[Extracting XIP] 999%\n")
        assert(parser.progress == Progress(stage: .extractingXIP, percent: 67))
        parser.append("[Installing SDK]\n99%\n")
        assert(parser.progress == nil)
        parser.append("@ready\n[Extracting XIP] 99%\n")
        assert(parser.progress == nil)

        var resumed = Progress.LogParser()
        resumed.append(screenshotLine)
        assert(resumed.progress == Progress(stage: .extractingXIP, percent: 66))
        resumed.append(String(repeating: "x", count: 5_000) + "[Extracting XIP] 100%\n")
        assert(resumed.progress == Progress(stage: .extractingXIP, percent: 66))
        resumed.append("@import\n[Extracting XIP] 0%\n")
        assert(resumed.progress == Progress(stage: .extractingXIP, percent: 0))

        assert(Progress.gateway(stage: "import", percent: 66) == Progress(stage: .extractingXIP, percent: 66))
        assert(Progress.gateway(stage: "swiftDownload", percent: 42) == Progress(stage: .swiftDownload, percent: 42))
        assert(Progress.gateway(stage: "verify", percent: 100) == nil)
        assert(Progress.gateway(stage: "import", percent: 101) == nil)
        assert(Progress.gateway(stage: "import", percent: nil) == nil)
        assert(Progress.gateway(stage: nil, percent: 66) == nil)
        print("xtool stage progress parsing and gateway mapping passed")
    }
}
