import AppKit
import PDFKit
import UniformTypeIdentifiers

/// Reads a script out of whatever file the user hands us.
enum FileLoader {
    struct LoadError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static var allowedTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .rtf, .rtfd, .pdf, .html]
        for ext in ["md", "markdown", "docx", "doc", "odt", "fountain", "srt", "vtt"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        return types
    }

    static func loadText(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        var text: String
        switch ext {
        case "pdf":
            guard let doc = PDFDocument(url: url), let s = doc.string, !s.isEmpty else {
                throw LoadError(message: "This PDF has no selectable text (it may be a scanned image).")
            }
            text = s
        case "rtf", "rtfd", "doc", "docx", "odt", "html", "htm", "webarchive", "wordml":
            let attributed = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
            text = attributed.string
        case "pages", "key", "numbers":
            throw LoadError(message: "Pages files can't be read directly. In Pages, choose File ▸ Export To ▸ Word or Plain Text, or just copy and paste the text.")
        default:
            text = try readPlainText(url)
            if ["md", "markdown", "mdown", "mkd"].contains(ext) { text = stripMarkdown(text) }
        }
        return normalize(text)
    }

    private static func readPlainText(_ url: URL) throws -> String {
        var encoding = String.Encoding.utf8
        if let s = try? String(contentsOf: url, usedEncoding: &encoding) { return s }
        let data = try Data(contentsOf: url)
        for enc in [String.Encoding.utf8, .utf16, .windowsCP1252, .isoLatin1] {
            if let s = String(data: data, encoding: enc) { return s }
        }
        throw LoadError(message: "This file isn't readable as text.")
    }

    static func normalize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n\n")
            .replacingOccurrences(of: "\u{000C}", with: "\n")
        t = replace(t, "[ \\t]+\\n", "\n")
        t = replace(t, "\\n{3,}", "\n\n")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Removes Markdown syntax so the prompter shows only the words.
    static func stripMarkdown(_ s: String) -> String {
        var t = s
        t = replace(t, "<!--[\\s\\S]*?-->", "", [])
        t = replace(t, "^\\s*```.*$", "")
        t = replace(t, "^\\s{0,3}#{1,6}\\s+", "")
        t = replace(t, "!\\[([^\\]]*)\\]\\([^)]*\\)", "")
        t = replace(t, "\\[([^\\]]+)\\]\\([^)]*\\)", "$1")
        t = replace(t, "(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1", "$2")
        t = replace(t, "(?<![\\w*])\\*(?=\\S)([^*\\n]+?)(?<=\\S)\\*(?![\\w*])", "$1")
        t = replace(t, "(?<![\\w_])_(?=\\S)([^_\\n]+?)(?<=\\S)_(?![\\w_])", "$1")
        t = replace(t, "`([^`]+)`", "$1")
        t = replace(t, "^\\s{0,3}>\\s?", "")
        t = replace(t, "^\\s*([-*_])(\\s*\\1){2,}\\s*$", "")
        t = replace(t, "^(\\s*)[-*+]\\s+", "$1• ")
        return t
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String,
                                _ options: NSRegularExpression.Options = [.anchorsMatchLines]) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
}
