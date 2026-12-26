// Where a selection saved from Safari comes from: the extension writes the page's title and address here at the right click
// (selection.js), the Services helper, which gets the text alone, takes them when it saves that text. One record, the
// last right click's, in the app group; gone once used, or two minutes later. Opus 5.6, 2026-12-26.
import Foundation

struct PageSource: Codable {
    let id: String, title: String, url: String
    /// The first and the last forty letters of the selection, in small ones.
    let head: String, tail: String
    let at: Date

    static let life: TimeInterval = 120
    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Settings.suite)?.appendingPathComponent("selection.json")
    }

    // MARK: the extension's side

    static func hand(_ m: [String: Any]) throws {
        guard let file, let url = m["url"] as? String, let title = m["title"] as? String else { return }
        let s = PageSource(id: m["id"] as? String ?? "", title: title, url: url, head: m["head"] as? String ?? "", tail: m["tail"] as? String ?? "", at: Date())
        try JSONEncoder().encode(s).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Two minutes after a right click nobody saved from, or with its page; a later one's record stays.
    static func forget(_ id: String) {
        guard let file, let s = read(), s.id == id else { return }
        try? FileManager.default.removeItem(at: file)
    }

    private static func read() -> PageSource? {
        file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(PageSource.self, from: $0) }
    }

    // MARK: the helper's side

    /// The page this text was selected on, nil when the extension told of none (it is off, or not allowed on the site): no
    /// address then, never a guessed one. Waits a moment: Safari may still be starting the extension. Not on the main thread.
    static func take(for text: String) -> PageSource? {
        let head = Self.head(text), tail = Self.tail(text)
        for _ in 0..<15 {
            if let s = read(), abs(s.at.timeIntervalSinceNow) < life, s.matches(head: head, tail: tail) {
                if let file { try? FileManager.default.removeItem(at: file) }
                return s
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    /// One end is enough: a list's letter («a.») or a word a page keeps out of its text spoils the other.
    private func matches(head h: String, tail t: String) -> Bool {
        if head.isEmpty && tail.isEmpty { return h.isEmpty && t.isEmpty }
        return head == h || tail == t
    }

    // As selection.js picks them, number for number.
    private static let count = 40, enough = 4000
    static func head(_ t: String) -> String {
        let s = t as NSString
        return String(String.UnicodeScalarView(letters(s.substring(to: min(enough, s.length))).prefix(count)))
    }
    static func tail(_ t: String) -> String {
        let s = t as NSString
        return String(String.UnicodeScalarView(letters(s.substring(from: max(0, s.length - enough))).suffix(count)))
    }
    private static func letters(_ t: String) -> [Unicode.Scalar] {
        t.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
            default: return false
            }
        }
    }

    // MARK: the header

    /// The same three lines a whole page's file begins with (extract.js, `header`): title, address, the moment of the save.
    var header: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        let name = Self.asText(title)
        return (name.isEmpty ? "" : "# \(name)\n\n") + "\(Self.readable(url))  \n\(f.string(from: Date()))\n\n"
    }

    /// A tag, a picture or a link in a title is its text, not something a Markdown viewer loads; a title is one line.
    private static func asText(_ s: String) -> String {
        s.replacingOccurrences(of: #"[\x{E0000}-\x{E007F}]"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: #"\\(?=[\\<!\]])|<(?=[A-Za-z/!?])|!(?=\[)|\](?=\()"#, with: #"\\$0"#, options: .regularExpression)
    }

    /// The address in letters; what is no letter in it, a space or a line break, stays encoded. One that decodes to no text
    /// (a lone «%») stays as it is.
    private static func readable(_ url: String) -> String {
        // The signs with a meaning of their own in an address stay encoded, as JavaScript's decodeURI leaves them.
        var kept = url
        for sign in ["23", "24", "26", "2B", "2C", "2F", "3A", "3B", "3D", "3F", "40"] {
            kept = kept.replacingOccurrences(of: "%" + sign, with: "%25" + sign, options: .caseInsensitive)
        }
        guard let plain = kept.removingPercentEncoding else { return url }
        return plain.unicodeScalars.map { c -> String in
            let k = c.properties.generalCategory
            guard c.properties.isWhitespace || k == .control || k == .format else { return String(Character(c)) }
            return String(c).utf8.map { String(format: "%%%02X", $0) }.joined()
        }.joined()
    }
}
