import SwiftUI
import UIKit

/// Lightweight, dependency-free syntax colouring for fenced code blocks.
///
/// The app renders code inside the chat list, so a real editor grammar would
/// be overkill. This scanner colours the things a reader actually needs to
/// separate at a glance — comments, strings, numbers, keywords, definitions
/// and calls — and leaves everything else in the label colour.
enum CodeSyntaxHighlighter {
    private final class Box: NSObject {
        let value: AttributedString

        init(_ value: AttributedString) {
            self.value = value
        }
    }

    private static let cache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 64
        cache.totalCostLimit = 4 * 1024 * 1024
        return cache
    }()

    private static let regexCache: NSCache<NSString, NSRegularExpression> = {
        let cache = NSCache<NSString, NSRegularExpression>()
        cache.countLimit = 32
        return cache
    }()

    static func highlighted(_ code: String, language: String) -> AttributedString {
        let profile = Profile(language: language)
        let key = "\(profile.id)|\(code)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.value
        }

        let value = build(code: code, profile: profile)
        let cost = key.length * 8 + 64
        if cost <= 512 * 1024 { cache.setObject(Box(value), forKey: key, cost: cost) }
        return value
    }

    // MARK: - Scanner

    private static func build(code: String, profile: Profile) -> AttributedString {
        var result = AttributedString(code)
        result.font = .system(size: 12.5, design: .monospaced)
        result.foregroundColor = .primary

        guard !code.isEmpty, code.utf16.count <= 6_000, let regex = expression(for: profile) else {
            return result
        }

        let ns = code as NSString
        let full = NSRange(location: 0, length: ns.length)
        var previousWord: String?
        var lastEnd = 0

        func paint(_ range: NSRange, _ color: Color) {
            guard let stringRange = Range(range, in: code),
                  let lower = AttributedString.Index(stringRange.lowerBound, within: result),
                  let upper = AttributedString.Index(stringRange.upperBound, within: result) else {
                return
            }
            result[lower..<upper].foregroundColor = color
        }

        for match in regex.matches(in: code, range: full) {
            // A definition word only colours the identifier right after it.
            if match.range.location > lastEnd {
                let gap = ns.substring(
                    with: NSRange(location: lastEnd, length: match.range.location - lastEnd)
                )
                if gap.contains(where: { !$0.isWhitespace }) {
                    previousWord = nil
                }
            }
            lastEnd = NSMaxRange(match.range)

            if match.range(at: 1).location != NSNotFound {
                paint(match.range, Palette.comment)
                previousWord = nil
                continue
            }

            if match.range(at: 2).location != NSNotFound
                || match.range(at: 3).location != NSNotFound {
                paint(match.range, Palette.string)
                previousWord = nil
                continue
            }

            if match.range(at: 4).location != NSNotFound {
                paint(match.range, Palette.number)
                previousWord = nil
                continue
            }

            if match.range(at: 5).location == NSNotFound {
                previousWord = nil
                continue
            }

            let word = ns.substring(with: match.range)
            let lower = word.lowercased()
            let after = NSMaxRange(match.range)
            let nextIsCall = nextNonSpace(in: ns, from: after) == "("

            if profile.keywords.contains(lower) {
                paint(match.range, Palette.keyword)
            } else if let previousWord,
                      profile.definitionWords.contains(previousWord.lowercased()) {
                let isType = profile.typeWords.contains(previousWord.lowercased())
                paint(match.range, isType ? Palette.type : Palette.function)
            } else if nextIsCall {
                paint(match.range, Palette.function)
            } else if profile.highlightsTypes,
                      word.first?.isUppercase == true,
                      word.dropFirst().contains(where: { $0.isLowercase }) {
                paint(match.range, Palette.type)
            }

            previousWord = word
        }

        return result
    }

    private static func nextNonSpace(in text: NSString, from index: Int) -> Character? {
        guard index < text.length else { return nil }
        var cursor = index
        while cursor < text.length {
            let character = text.character(at: cursor)
            if character == 32 || character == 9 {
                cursor += 1
                continue
            }
            guard let scalar = UnicodeScalar(UInt32(character)) else { return nil }
            return Character(scalar)
        }
        return nil
    }

    // MARK: - Patterns

    private static func expression(for profile: Profile) -> NSRegularExpression? {
        let key = profile.id as NSString
        if let cached = regexCache.object(forKey: key) {
            return cached
        }

        var commentAlternatives = profile.lineCommentMarkers.map {
            NSRegularExpression.escapedPattern(for: $0) + "[^\\n]*"
        }
        if profile.supportsBlockComments {
            commentAlternatives.append("/\\*[\\s\\S]*?\\*/")
        }
        let comment = commentAlternatives.isEmpty
            ? "(?!)"
            : commentAlternatives.joined(separator: "|")

        let pattern = #"(\#(comment))|("""[\s\S]*?"""|'''[\s\S]*?'''|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)|('(?:\\.|[^'\\\n]){1,4}')|(\b(?:0[xX][0-9a-fA-F]+|0[bB][01]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)\b)|([A-Za-z_][A-Za-z0-9_]*)"#

        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        regexCache.setObject(regex, forKey: key)
        return regex
    }

    // MARK: - Language profile

    private struct Profile {
        let id: String
        let lineCommentMarkers: [String]
        let supportsBlockComments: Bool
        let keywords: Set<String>
        let definitionWords: Set<String>
        let typeWords: Set<String>
        let highlightsTypes: Bool

        init(language: String) {
            let raw = language
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let normalized: String
            switch raw {
            case "py", "python3": normalized = "python"
            case "js", "jsx", "node": normalized = "javascript"
            case "ts", "tsx": normalized = "typescript"
            case "sh", "bash", "zsh", "shell", "console": normalized = "shell"
            case "yml": normalized = "yaml"
            case "rb": normalized = "ruby"
            case "c++", "cc", "cpp", "cxx", "hpp": normalized = "cpp"
            case "objc", "objective-c": normalized = "objectivec"
            case "kt", "kotlin": normalized = "kotlin"
            case "rs", "rust": normalized = "rust"
            case "sql", "json", "swift", "c", "go", "java", "html", "css",
                 "xml", "php", "dart", "lua", "toml", "ini":
                normalized = raw
            default: normalized = "generic"
            }
            id = normalized

            switch normalized {
            case "python":
                lineCommentMarkers = ["#"]
                supportsBlockComments = false
                keywords = CodeSyntaxHighlighter.pythonKeywords
                definitionWords = ["def", "class", "async"]
                typeWords = ["class"]
                highlightsTypes = false
            case "swift":
                lineCommentMarkers = ["//"]
                supportsBlockComments = true
                keywords = CodeSyntaxHighlighter.swiftKeywords
                definitionWords = ["func", "class", "struct", "enum", "protocol",
                                   "extension", "typealias", "actor", "init", "subscript"]
                typeWords = ["class", "struct", "enum", "protocol", "extension",
                             "typealias", "actor"]
                highlightsTypes = true
            case "javascript", "typescript":
                lineCommentMarkers = ["//"]
                supportsBlockComments = true
                keywords = normalized == "typescript" ? CodeSyntaxHighlighter.typescriptKeywords : CodeSyntaxHighlighter.javascriptKeywords
                definitionWords = ["function", "class", "interface", "type", "enum"]
                typeWords = ["class", "interface", "type", "enum"]
                highlightsTypes = true
            case "shell":
                lineCommentMarkers = ["#"]
                supportsBlockComments = false
                keywords = CodeSyntaxHighlighter.shellKeywords
                definitionWords = ["function"]
                typeWords = []
                highlightsTypes = false
            case "yaml":
                lineCommentMarkers = ["#"]
                supportsBlockComments = false
                keywords = CodeSyntaxHighlighter.yamlKeywords
                definitionWords = []
                typeWords = []
                highlightsTypes = false
            case "json":
                lineCommentMarkers = []
                supportsBlockComments = false
                keywords = CodeSyntaxHighlighter.jsonKeywords
                definitionWords = []
                typeWords = []
                highlightsTypes = false
            case "sql", "lua":
                lineCommentMarkers = ["--"]
                supportsBlockComments = normalized == "sql"
                keywords = CodeSyntaxHighlighter.sqlKeywords
                definitionWords = ["create", "function", "table"]
                typeWords = ["table"]
                highlightsTypes = false
            case "ruby":
                lineCommentMarkers = ["#"]
                supportsBlockComments = false
                keywords = CodeSyntaxHighlighter.rubyKeywords
                definitionWords = ["def", "class", "module"]
                typeWords = ["class", "module"]
                highlightsTypes = true
            case "go":
                lineCommentMarkers = ["//"]
                supportsBlockComments = true
                keywords = CodeSyntaxHighlighter.goKeywords
                definitionWords = ["func", "type"]
                typeWords = ["type"]
                highlightsTypes = true
            case "rust":
                lineCommentMarkers = ["//"]
                supportsBlockComments = true
                keywords = CodeSyntaxHighlighter.rustKeywords
                definitionWords = ["fn", "struct", "enum", "trait", "impl"]
                typeWords = ["struct", "enum", "trait"]
                highlightsTypes = true
            case "kotlin", "java", "c", "cpp", "objectivec":
                lineCommentMarkers = ["//"]
                supportsBlockComments = true
                keywords = CodeSyntaxHighlighter.cFamilyKeywords
                definitionWords = ["class", "struct", "enum", "interface", "fun"]
                typeWords = ["class", "struct", "enum", "interface"]
                highlightsTypes = true
            case "html", "xml":
                lineCommentMarkers = []
                supportsBlockComments = true
                keywords = []
                definitionWords = []
                typeWords = []
                highlightsTypes = false
            default:
                lineCommentMarkers = ["//", "#"]
                supportsBlockComments = true
                keywords = CodeSyntaxHighlighter.genericKeywords
                definitionWords = ["def", "func", "function", "class", "struct"]
                typeWords = ["class", "struct"]
                highlightsTypes = true
            }
        }
    }

    // MARK: - Keyword sets

    private static let pythonKeywords: Set<String> = [
        "and", "as", "assert", "async", "await", "break", "class", "continue",
        "def", "del", "elif", "else", "except", "false", "finally", "for",
        "from", "global", "if", "import", "in", "is", "lambda", "none",
        "nonlocal", "not", "or", "pass", "raise", "return", "true", "try",
        "while", "with", "yield", "match", "case", "self", "cls"
    ]

    private static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate",
        "func", "import", "init", "inout", "internal", "let", "open", "operator",
        "private", "protocol", "public", "static", "struct", "subscript",
        "typealias", "var", "break", "case", "continue", "default", "defer",
        "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat",
        "return", "switch", "where", "while", "as", "catch", "false", "is",
        "nil", "rethrows", "super", "self", "throw", "throws", "true",
        "try", "any", "some", "async", "await", "actor", "mutating", "nonmutating",
        "override", "final", "lazy", "weak", "unowned", "indirect", "convenience",
        "required", "dynamic", "optional"
    ]

    private static let javascriptKeywords: Set<String> = [
        "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "finally",
        "for", "function", "if", "import", "in", "instanceof", "let", "new",
        "return", "super", "switch", "this", "throw", "try", "typeof", "var",
        "void", "while", "with", "yield", "async", "await", "of", "null",
        "undefined", "true", "false", "static", "get", "set"
    ]

    private static let typescriptKeywords: Set<String> = javascriptKeywords.union([
        "interface", "type", "enum", "implements", "namespace", "abstract",
        "as", "declare", "keyof", "readonly", "private", "protected", "public",
        "infer", "is", "satisfies", "unknown", "never", "any", "string",
        "number", "boolean", "symbol", "bigint", "object"
    ])

    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "while", "until", "do",
        "done", "case", "esac", "function", "in", "select", "time", "coproc",
        "return", "exit", "export", "local", "readonly", "declare", "unset",
        "shift", "source", "alias", "echo", "printf", "cd", "pwd", "mkdir",
        "rm", "cp", "mv", "cat", "grep", "sed", "awk", "sudo", "git", "npm",
        "yarn", "brew", "curl", "wget", "chmod", "chown", "true", "false"
    ]

    private static let yamlKeywords: Set<String> = [
        "true", "false", "null", "yes", "no", "on", "off"
    ]

    private static let jsonKeywords: Set<String> = [
        "true", "false", "null"
    ]

    private static let sqlKeywords: Set<String> = [
        "select", "from", "where", "insert", "into", "values", "update", "set",
        "delete", "create", "table", "drop", "alter", "join", "left", "right",
        "inner", "outer", "on", "group", "by", "order", "having", "limit",
        "offset", "and", "or", "not", "null", "is", "in", "as", "distinct",
        "case", "when", "then", "else", "end", "union", "all", "primary", "key",
        "foreign", "references", "index", "default", "unique", "check"
    ]

    private static let rubyKeywords: Set<String> = [
        "def", "end", "class", "module", "if", "elsif", "else", "unless",
        "while", "until", "for", "in", "do", "begin", "rescue", "ensure",
        "raise", "return", "yield", "self", "nil", "true", "false", "and",
        "or", "not", "then", "case", "when", "break", "next", "redo", "retry",
        "require", "include", "extend", "attr_accessor", "attr_reader"
    ]

    private static let goKeywords: Set<String> = [
        "break", "case", "chan", "const", "continue", "default", "defer",
        "else", "fallthrough", "for", "func", "go", "goto", "if", "import",
        "interface", "map", "package", "range", "return", "select", "struct",
        "switch", "type", "var", "nil", "true", "false", "iota"
    ]

    private static let rustKeywords: Set<String> = [
        "as", "break", "const", "continue", "crate", "else", "enum", "extern",
        "false", "fn", "for", "if", "impl", "in", "let", "loop", "match",
        "mod", "move", "mut", "pub", "ref", "return", "self", "static",
        "struct", "super", "trait", "true", "type", "unsafe", "use", "where",
        "while", "async", "await", "dyn"
    ]

    private static let cFamilyKeywords: Set<String> = [
        "auto", "break", "case", "char", "const", "continue", "default", "do",
        "double", "else", "enum", "extern", "float", "for", "goto", "if",
        "inline", "int", "long", "register", "restrict", "return", "short",
        "signed", "sizeof", "static", "struct", "switch", "typedef", "union",
        "unsigned", "void", "volatile", "while", "class", "namespace", "new",
        "delete", "public", "private", "protected", "virtual", "override",
        "template", "typename", "using", "try", "catch", "throw", "nullptr",
        "true", "false", "interface", "extends", "implements", "package",
        "import", "fun", "val", "var", "when", "object", "data", "sealed"
    ]

    private static let genericKeywords: Set<String> = pythonKeywords
        .union(swiftKeywords)
        .union(javascriptKeywords)
        .union(["echo", "export", "then", "fi", "done", "esac"])

    // MARK: - Colours

    private enum Palette {
        static let keyword = dynamic(light: 0x9B2393, dark: 0xFC5FA3)
        static let string = dynamic(light: 0xC41A16, dark: 0xFC6A5D)
        static let number = dynamic(light: 0x1C00CF, dark: 0xD0BF69)
        static let comment = dynamic(light: 0x5D6C79, dark: 0x7F8C98)
        static let function = dynamic(light: 0x326D74, dark: 0x67B7A4)
        static let type = dynamic(light: 0x0F68A0, dark: 0x5DD8FF)

        private static func dynamic(light: UInt32, dark: UInt32) -> Color {
            Color(uiColor: UIColor { traits in
                color(hex: traits.userInterfaceStyle == .dark ? dark : light)
            })
        }

        private static func color(hex: UInt32) -> UIColor {
            UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}
