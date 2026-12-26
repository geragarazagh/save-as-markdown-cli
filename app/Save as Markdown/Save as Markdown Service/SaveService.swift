// «Save as Markdown» in the Services of every app that offers its selection to the system (his wish 2026-11-29: any
// selected text, «хоть два символа, хоть 22 миллиона», into a .md file; official routes only). Native text views hand
// over RTF, WebKit HTML, Chromium and Electron plain text only; whatever rich text comes is turned into Markdown
// (headings, bold, italic, code, strikethrough, links, lists, tables), plain text is saved as it is. Opus 5.5, 2026-11-29.
import AppKit
import Compression
import UniformTypeIdentifiers

final class SaveService: NSObject {
    /// How long the helper stays after its last save, so a run of saves meets a running helper. A person's next save
    /// a few seconds later needs no new launch; ten idle seconds and it is gone (nothing of it runs in the background).
    static let idleAfterSave: TimeInterval = 10
    /// Saves accepted and not yet delivered (pasteboard copied, conversion or file still to come). Main thread only.
    private var inFlight = 0
    /// The helper leaves once nothing is in flight, no error is on screen and this moment has passed; every event sets
    /// it anew (the latest event wins: an empty selection right after the launch shortens the stay). It starts a minute
    /// ahead, for a stray launch with nothing asked. Set here, not in applicationDidFinishLaunching: AppKit hands over
    /// the request that launched the helper before that call, which then overwrote its stay (an empty selection kept
    /// the helper 60 s; monkey 2026-11-29). Main thread only.
    private var quitAt = Date().addingTimeInterval(60)
    /// RTF and plain text are converted here, off the main thread: on it a 25 M selection held every later caller for
    /// up to 48 s (monkey 2026-11-29, long-busy-past-60s). Two at a time: each big rich text takes ~1 GB while converted.
    private let work: OperationQueue = {
        let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated; return q
    }()
    private let errors = ErrorPanel()

    func stay(_ seconds: TimeInterval) { quitAt = Date().addingTimeInterval(seconds) }

    /// The only way the helper ends. Before, it quit the moment its last save was written and after a fixed minute,
    /// with NSApp.terminate: saves whose call had already returned in the other app were lost (47 of 48 parallel on
    /// macOS 27, 8 of 16 kept busy past the minute; 25 % under TSan even with a 3 s grace; monkey 2026-11-29). The
    /// likely path: terminate runs the run loop while it winds down, a request that arrived then was answered, and its
    /// queued conversion never ran. Here the check and exit(0) are one main-thread turn, so a request is either handled
    /// before it (and keeps the helper) or never answered by this process; with ten idle seconds a run of saves never
    /// meets an exit. Measured after: 400 calls at random moments against a 0.3 s idle (97 exits among them), none
    /// lost, failed or hung. Nothing needs terminate's teardown: files are written, settings go through cfprefsd, the
    /// pasteboard server holds its copy.
    func startIdleTimer() {
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.quitIfIdle() }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .default)
    }

    private func quitIfIdle() {
        guard inFlight == 0, !errors.isShown, Date() >= quitAt else { return }
        exit(0)
    }

    @objc func saveAsMarkdown(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        // Files picked in Finder (NSSendFileTypes in Info.plist). First, since an app that sends text never sends these:
        // a file's address is not among the send types it is asked for.
        if let files = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            save(files)
            return
        }
        // Only the copy out of the pasteboard happens while the other app waits; the conversion runs after it is free.
        let rtf = pboard.data(forType: .rtf)
        let html = rtf == nil ? pboard.data(forType: .html) : nil
        let plain = pboard.string(forType: .string)
        guard rtf != nil || html != nil || !(plain ?? "").isEmpty else {
            error.pointee = "No text was selected." as NSString
            stay(2)   // nothing to do: it used to wait out its minute (monkey 2026-11-29)
            return
        }
        inFlight += 1
        let safari = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.hasPrefix("com.apple.Safari") == true
        if let html {
            // The HTML import is WebKit's and must run on the main thread (Apple: from another thread it tries to sync
            // with the main one and times out); the Markdown is written off it.
            DispatchQueue.main.async { [self] in
                let s = try? NSAttributedString(data: HTMLScrub.scrub(html), options: [
                    .documentType: NSAttributedString.DocumentType.html,
                    // Pasteboard HTML often has no charset; without this Cyrillic arrives as Latin-1 mojibake.
                    .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
                work.addOperation { [self] in finish(Self.markdown(s, web: true, plain: plain), of: safari ? plain ?? s?.string : nil) }
            }
        } else {
            work.addOperation { [self] in
                let s = rtf.flatMap { try? RichTextMarks.read($0) }
                finish(Self.markdown(s, web: false, plain: plain), of: safari ? plain ?? s?.string : nil)
            }
        }
    }

    /// The files one after another off the main thread, then all of them delivered at once, so that the clipboard gets
    /// every one of them. A file that cannot be read does not hold up the others.
    private func save(_ files: [URL]) {
        inFlight += 1
        work.addOperation { [self] in
            let read = Self.read(files)
            DispatchQueue.main.async { [self] in
                let unsaved = MarkdownFile.deliver(read.docs).errors.map(\.localizedDescription)
                for reason in read.failed + unsaved { errors.add(reason, file: true) }
                inFlight -= 1
                stay(Self.idleAfterSave)
            }
        }
    }

    private static func read(_ files: [URL]) -> (docs: [(title: String, md: String)], failed: [String]) {
        var docs: [(title: String, md: String)] = [], failed: [String] = []
        for url in files {
            autoreleasepool {
                // Named by the file: that is what the person picked, and the date in front tells the two apart.
                do { docs.append((url.deletingPathExtension().lastPathComponent, try DocumentFile.markdown(url))) }
                catch { failed.append(error.localizedDescription) }
            }
        }
        return (docs, failed)
    }

    /// Off the main thread: the name, then the file and the copy on the main thread (deliver touches the general
    /// pasteboard, and the error panel is AppKit's), then the save is no longer in flight.
    /// `selection`: the text as Safari gave it, to find the page it was selected on; the page's title and address then stand
    /// above it, as in a whole page's file. The name stays the selection's own: two pieces of one page are told apart by it.
    private func finish(_ md: String, of selection: String? = nil) {
        let title = Self.title(md), empty = md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty   // a picture alone
        let md = empty ? md : (selection.flatMap { PageSource.take(for: $0) }?.header ?? "") + md
        DispatchQueue.main.async { [self] in
            do { if empty { throw MarkdownFile.Failure(message: "No text was selected.") }; try MarkdownFile.deliver(title: title, md: md) } catch { errors.add(error.localizedDescription) }
            inFlight -= 1
            stay(Self.idleAfterSave)
        }
    }

    /// The selection's Markdown: rich text converted (nil when there was none or it did not import), else the plain text.
    static func markdown(_ s: NSAttributedString?, web: Bool, plain: String?) -> String {
        var md = plain ?? ""
        if let s { md = MarkdownWriter.markdown(s, web: web) }
        // A rich copy that came out empty (an image-only selection) falls back to the plain text.
        if md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let plain { md = plain }
        // U+FFFC stands where a picture or a control was (Electron apps put one per icon: his T3 Code save
        // 2026-11-29 had dozens of «￼» lines); pictures are not kept, so they go, and the lines left empty with them.
        if md.contains("\u{FFFC}") {
            md = md.replacingOccurrences(of: "\u{FFFC}", with: "")
                .replacingOccurrences(of: #"(?m)^[ \t]+$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        }
        // Unicode's tag letters, which nobody sees and a model reads; the flags of England, Scotland and Wales use them (extract.js).
        if md.unicodeScalars.contains(where: { (0xE0000...0xE007F).contains($0.value) }) {
            md = md.replacingOccurrences(of: #"(\x{1F3F4}[\x{E0061}-\x{E007A}]{4,6}\x{E007F})|[\x{E0000}-\x{E007F}]"#, with: "$1", options: .regularExpression)
        }
        return md
    }

    /// The first line with letters or digits, as the person reads it: what they read first is what names the file.
    static func title(_ md: String) -> String {
        var found = ""
        md.enumerateLines { whole, stop in
            let line = String(whole.prefix(2000))   // a name takes 200; the expressions below crawl over a line of megabytes
            // visibleText only takes characters away, so a line with no letter or digit cannot name the file: skipped
            // before its dozen regular expressions (a 25 M selection of blank lines kept the helper busy ~7.5 min, and
            // every other save waited behind it; monkey 2026-11-29).
            guard line.rangeOfCharacter(from: .letters) != nil || line.rangeOfCharacter(from: .decimalDigits) != nil else { return }
            let t = visibleText(line)
            if t.rangeOfCharacter(from: .letters) != nil || t.rangeOfCharacter(from: .decimalDigits) != nil {
                found = t; stop = true
            }
        }
        if found.isEmpty, let line = md.split(whereSeparator: \.isNewline).first { found = String(line) }
        return String(found.prefix(200))
    }

    /// One line of Markdown as it reads on screen: pictures and footnote marks out, a link's text without its address,
    /// emphasis, code, heading, quote, list and table marks out. A Wikipedia selection was named «… Markdown[[11]](https
    /// en.wikipedia.org wiki.md» (2026-11-29). Only marks: digits stay («iPhone 17», «2004» lost theirs when the line's
    /// ends were trimmed of every digit and bracket).
    static func visibleText(_ line: String) -> String {
        var t = line
        func sub(_ pattern: String, _ with: String) {
            t = t.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        let text = #"((?:\\.|[^\]\\])*)"#, url = #"\((?:\\.|[^)\\])*\)"#
        sub(#"!\["# + text + #"\]"# + url, "")                      // pictures
        sub(#"\[\\?\[[0-9a-z]{1,4}\\?\]\]"# + url, "")              // footnote links «[[11]](…)», «[\[a\]](…)»
        sub(#"\["# + text + #"\]"# + url, "$1")                     // links: their text
        sub(#"<((?:https?|mailto):[^>\s]+)>"#, "$1")                 // autolinks: the address is the text
        sub(#"\[[0-9]{1,4}\]|\[[a-z]\]"#, "")                        // footnote marks left as plain text
        sub(#"^\s*(?:>\s*)+"#, "")                                    // quotes
        sub(#"^\s*#{1,6}\s+"#, "")                                    // headings
        sub(#"^\s*(?:[-*+]|[0-9]{1,9}[.)])\s+(?:\[[ xX]\]\s+)?"#, "")  // list items, tasks
        sub(#"`+([^`]*)`+"#, "$1")                                    // code
        sub(#"(\*\*|__|~~)(?=\S)(.+?)(?<=\S)\1"#, "$2")               // bold, strikethrough
        sub(#"(?<![\w*])\*(?=\S)(.+?)(?<=\S)\*(?![\w*])"#, "$1")      // italic *a*
        sub(#"(?<![\w_])_(?=\S)(.+?)(?<=\S)_(?![\w_])"#, "$1")        // italic _a_ (snake_case stays)
        sub(#"\\([\\`*_{}\[\]()#+\-.!|<>~])"#, "$1")                  // escapes
        if t.contains("|") { sub(#"\s*\|\s*"#, " ") }                // a table row: its cells
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "#>*-_`|~ \t"))
    }
}

/// A document from Finder as Markdown: Word, OpenDocument, rich text and saved web pages, read by the system's own
/// importers and written by the same MarkdownWriter as a selection. Opus 5.6, 2026-12-22.
enum DocumentFile {
    /// What Info.plist's NSSendFileTypes offers the item on, and the importer for each. The importer is named, never
    /// guessed from the content: a web page renamed to .doc must not reach the HTML import around HTMLScrub.
    static let types: [(id: String, type: NSAttributedString.DocumentType)] = [
        ("org.openxmlformats.wordprocessingml.document", .officeOpenXML),
        ("com.microsoft.word.doc", .docFormat),
        ("org.oasis-open.opendocument.text", .openDocument),
        ("com.apple.rtfd", .rtfd),
        ("public.rtf", .rtf),
        ("public.html", .html)]

    /// Not on the main thread: the HTML import has to run there and is waited for.
    static func markdown(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        let uti = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
        guard let type = types.first(where: { t in UTType(t.id).map { uti?.conforms(to: $0) ?? false } ?? false })?.type else {
            throw MarkdownFile.Failure(message: "“\(name)” is not a document Save as Markdown can read.")
        }
        let s: NSAttributedString
        do {
            if type == .html {
                let html = HTMLScrub.scrub(utf8(html: try Data(contentsOf: url)))
                s = try DispatchQueue.main.sync {
                    try NSAttributedString(data: html, options: [.documentType: NSAttributedString.DocumentType.html,
                        .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
                }
            } else if type == .rtf {
                s = try RichTextMarks.read(try Data(contentsOf: url))
            } else if type == .rtfd {
                s = try RichTextMarks.read(folder: url)
            } else {
                let read = try NSMutableAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
                if type == .officeOpenXML || type == .openDocument, let data = try? Data(contentsOf: url) { SourceStyles.mark(read, in: data) }
                s = read
            }
        } catch {
            throw MarkdownFile.Failure(message: "“\(name)” could not be read. \(error.localizedDescription)")
        }
        let md = SaveService.markdown(s, web: type == .html, plain: nil)
        guard !md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MarkdownFile.Failure(message: "“\(name)” has no text in it.")
        }
        return md
    }

    /// A saved page in whatever encoding it is, as UTF-8: the scrub reads ASCII tags and the import is told UTF-8, so
    /// both must see the same characters. The order is HTML's: a byte order mark, UTF-8 when it is valid UTF-8, the
    /// charset the page names in its first kilobyte, macOS's own guess when it names none.
    static func utf8(html data: Data) -> Data {
        let b = [UInt8](data.prefix(3))
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return Data(data.dropFirst(3)) }
        if b.starts(with: [0xFF, 0xFE]) || b.starts(with: [0xFE, 0xFF]), let s = String(data: data, encoding: .utf16) { return Data(s.utf8) }
        if String(data: data, encoding: .utf8) != nil { return data }
        let head = String(decoding: data.prefix(1024), as: UTF8.self)
        var encoding = String.Encoding.windowsCP1252, named = false
        if let r = head.range(of: #"(?<=charset=)["']?[A-Za-z0-9_:.\-]+"#, options: [.regularExpression, .caseInsensitive]) {
            let cf = CFStringConvertIANACharSetNameToEncoding(head[r].trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) as CFString)
            if cf != kCFStringEncodingInvalidId { encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)); named = true }
        }
        // One broken byte in a UTF-8 page is one «�», not the whole page read as Latin-1 («Ð¿Ñ€Ð¸Ð²ÐµÑ‚»). Told by what stands
        // around it: in UTF-8 text the other letters past ASCII read, in any other encoding nearly every one breaks.
        // Counted in bytes: «—» is three of them, which no other encoding writes by chance.
        let asUTF8 = String(decoding: data, as: UTF8.self)
        let broken = asUTF8.unicodeScalars.filter { $0 == "\u{FFFD}" }.count
        let good = asUTF8.unicodeScalars.reduce(0) { $0 + ($1.isASCII || $1 == "\u{FFFD}" ? 0 : String($1).utf8.count) }
        if good >= max(broken, 2) { return Data(asUTF8.utf8) }
        // Not UTF-8, and the page says it is or names nothing: what macOS makes of the bytes, for old Cyrillic pages are saved
        // under a wrong name too. Before, a Windows-1251 page that called itself UTF-8 came as nothing but «�» (2026-12-24).
        if encoding == .utf8 || !named {
            let guess = NSString.stringEncoding(for: data, encodingOptions: [.allowLossyKey: false], convertedString: nil, usedLossyConversion: nil)
            // Of two or three letters past ASCII the guess is a throw («£5» came as «Ģ5»): a Western page's then.
            let past = data.reduce(0) { $0 + ($1 > 0x7F ? 1 : 0) }
            encoding = past < 4 || guess == 0 || guess == String.Encoding.utf8.rawValue ? .windowsCP1252 : String.Encoding(rawValue: guess)
        }
        // A page that names one encoding and is written in another: read as Latin-1, where every byte is a character.
        let s = String(data: data, encoding: encoding) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return Data(s.utf8)
    }
}

/// Rich text carries each list mark as it is shown («2.1.», «(b)») for programs without lists, and macOS's importer drops it
/// and counts for itself: anew after every paragraph between two items, and 1, 2, 3 at every level. The marks are let through
/// as text between two private characters, then taken out again and kept as the paragraph's label. Opus 5.6, 2026-12-24.
enum RichTextMarks {
    static func read(_ rtf: Data) throws -> NSAttributedString {
        let kept = keep(rtf), s = try NSMutableAttributedString(data: kept ?? rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        if kept != nil { take(s) }
        return s
    }
    /// A folder with the same rich text in it and its pictures: TextEdit's, once a document has one.
    static func read(folder url: URL) throws -> NSAttributedString {
        let w = try FileWrapper(url: url)
        guard let text = w.fileWrappers?["TXT.rtf"], let rtf = text.regularFileContents, let kept = keep(rtf) else {
            return try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
        }
        w.removeFileWrapper(text)
        w.addRegularFile(withContents: kept, preferredFilename: "TXT.rtf")
        guard let s = NSMutableAttributedString(rtfdFileWrapper: w, documentAttributes: nil) else { throw CocoaError(.fileReadCorruptFile) }
        take(s)
        return s
    }

    /// Two characters for private use that no font of signs is known to use.
    private static let from = "\u{E7A3}", to = "\u{E7A4}"
    /// Nil when the text has no marks.
    private static func keep(_ rtf: Data) -> Data? {
        let names = ["{\\listtext", "{\\pntext"].map { Data($0.utf8) }
        guard names.contains(where: { rtf.range(of: $0) != nil }) else { return nil }
        let b = [UInt8](rtf), n = b.count
        var out = [UInt8](), i = 0, from = 0
        out.reserveCapacity(n + n / 8)
        while i < n {
            guard b[i] == 0x7B else { i += b[i] == 0x5C ? 2 : 1; continue }
            guard let name = names.first(where: { i + $0.count < n && b[i..<i + $0.count].elementsEqual($0) && (b[i + $0.count] | 0x20 < 0x61 || b[i + $0.count] | 0x20 > 0x7A) }) else { i += 1; continue }
            var end = i + name.count, depth = 1
            while end < n { if b[end] == 0x5C { end += 2; continue }; depth += b[end] == 0x7B ? 1 : b[end] == 0x7D ? -1 : 0; if depth == 0 { break }; end += 1 }
            guard end < n else { break }
            out += b[from..<i] + Array("{{\\uc0\\u-6237 }".utf8) + b[i + name.count..<end] + Array("{\\uc0\\u-6236 }}".utf8)
            i = end + 1; from = i
        }
        return Data(out + b[min(from, n)...])
    }

    private static func take(_ s: NSMutableAttributedString) {
        let text = NSString(string: s.string)   // one copy: read anew for every item, 20 000 of them took half a minute
        var marks: [NSRange] = [], at = 0
        while at < text.length {
            let a = text.range(of: from, range: NSRange(location: at, length: text.length - at))
            guard a.length > 0 else { break }
            let p = text.paragraphRange(for: a), z = text.range(of: to, range: NSRange(location: a.location, length: NSMaxRange(p) - a.location))
            at = NSMaxRange(z.length > 0 ? z : a)
            marks.append(NSRange(location: a.location, length: at - a.location))
            guard z.length > 0 else { continue }
            let mark = text.substring(with: NSRange(location: a.location + 1, length: z.location - a.location - 1)).trimmingCharacters(in: .whitespaces)
            let lists = (s.attribute(.paragraphStyle, at: a.location, effectiveRange: nil) as? NSParagraphStyle)?.textLists ?? []
            // Word's «o» is a bullet: the list says so. A list of an older Word is no list to the importer, and its mark must look like a number.
            let numbered = lists.last.map { MarkdownWriter.ordered($0) && mark.contains { $0.isLetter || $0.isNumber } }
                ?? (mark.range(of: #"\d|^\(?[A-Za-z]{1,5}[.)]$"#, options: .regularExpression) != nil)
            var said: [NSAttributedString.Key: Any] = [SourceStyles.depth: max(lists.count - 1, 0)]
            if numbered { said[SourceStyles.label] = mark; said[SourceStyles.ordinal] = Int(mark.prefix { $0.isASCII && $0.isNumber }) ?? 1 }
            s.addAttributes(said, range: p)
        }
        // From the end, so that what goes moves nothing still to go.
        s.beginEditing()
        for m in marks.reversed() { s.deleteCharacters(in: m) }
        s.endEditing()
    }
}

/// What a Word or OpenDocument file says of its paragraphs and macOS's importer drops (27.3: every heading of a Word file
/// comes as plain body text or a list item, every numbered list as bullets): headings and numbers, read in the file itself
/// and put on the paragraphs the importer made (of an OpenDocument file it begins every list anew with 1, and knows no «1.1»). Every paragraph is walked, not the headings alone: by its words alone
/// «Summary» in a list of contents was taken for the heading further down, which then stayed text. Opus 5.6, 2026-12-24.
enum SourceStyles {
    /// The number a paragraph shows («2.1», «(b)»), its place in its list, and the list's level: a paragraph numbered by its
    /// style («List Number», a contract's «Clause 2») comes from the importer as no list at all.
    static let label = NSAttributedString.Key("SaveAsMarkdown.label"), ordinal = NSAttributedString.Key("SaveAsMarkdown.ordinal"),
               depth = NSAttributedString.Key("SaveAsMarkdown.depth")
    /// In place of an ordinal: an item's second paragraph, or a list's heading line; the importer numbers both as items.
    static let goesOn = -1

    static func mark(_ s: NSMutableAttributedString, in file: Data) {
        guard let body = Zip.entry("word/document.xml", in: file) ?? Zip.entry("content.xml", in: file) else { return }
        let styles = Styles(Zip.entry("word/styles.xml", in: file)), numbers = Numbers(Zip.entry("word/numbering.xml", in: file)),
            outline = OpenLists(Zip.entry("styles.xml", in: file), body)
        let text = s.string as NSString
        var made: [(range: NSRange, text: String, mark: String)] = [], at = 0, blank: [Int: [NSRange]] = [:]   // the empty ones before each
        while at < text.length {
            let p = text.paragraphRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(p)
            var t = text.substring(with: p), mark = ""
            // The importer writes an item's mark into its text («\t•\tScope»).
            if let l = (s.attribute(.paragraphStyle, at: p.location, effectiveRange: nil) as? NSParagraphStyle)?.textLists, !l.isEmpty,
               let m = t.range(of: #"^\t[^\t]*\t"#, options: .regularExpression) { mark = String(t[m]); t.removeSubrange(m) }
            t = plain(t.replacingOccurrences(of: "\u{2011}", with: ""))   // an importer that keeps it (27.3 does not) must meet the same words
            if !t.isEmpty { made.append((p, t, mark)) } else { blank[made.count, default: []].append(p) }
        }
        let whole = plain(s.string)
        // What a tracked change moved away is taken out only when it stands in the text twice: the importer brings both places
        // (27.3), and one that brought only the new one would lose it.
        func twice(_ t: String) -> Bool { !t.isEmpty && whole.components(separatedBy: t).count > 2 }
        var from = 0, edits: [(range: NSRange, with: String, like: Int)] = [], empty: [Paragraph]? = []
        // A cell that holds a ticked box alone has no text to be known by: its place among the empty ones, when there are as many of them.
        func fill(_ n: Int) {
            guard let of = empty, of.contains(where: { !$0.lost.isEmpty }), let there = blank[n], there.count == of.count else { return }
            for (r, p) in zip(there, of) where !p.lost.isEmpty { edits.append((NSRange(location: r.location, length: 0), p.lost.map(\.sign).joined(), r.location)) }
        }
        for p in Paragraphs.all(body, styles, numbers, outline) {
            if p.text.isEmpty { empty?.append(p); continue }
            // A line the importer left out (a text box's, a note's) must not carry the walk to its like far below; a heading is worth a longer look.
            let end = min(from + (p.level == nil ? 30 : 400), made.count)
            guard from < end, let n = (from..<end).first(where: { made[$0].text == p.text || p.holdsBox && made[$0].text.hasPrefix(p.text) }) else { empty = nil; continue }
            if n == from { fill(n) }
            empty = []
            from = n + 1
            let r = made[n].range
            if p.moved { if twice(p.text) { edits.append((r, "", 0)) }; continue }
            /// Behind so many characters that are no spaces, and so many spaces after them.
            func place(_ characters: Int, _ spaces: Int) -> Int? {
                var left = characters, more = spaces, i = r.location + (made[n].mark as NSString).length
                while left > 0, i < NSMaxRange(r) { if !Self.isSpace(text.character(at: i)) { left -= 1 }; i += 1 }
                while more > 0, i < NSMaxRange(r), Self.isSpace(text.character(at: i)), text.character(at: i) != 10 { more -= 1; i += 1 }
                return left == 0 ? i : nil
            }
            for g in p.gone where g.sure || twice(g.text) { if let a = place(g.from, 9), var b = place(g.to, 0), a < b {
                if b < NSMaxRange(r), text.character(at: b) == 32, a > r.location, Self.isSpace(text.character(at: a - 1)) { b += 1 }   // one space stays of the two
                edits.append((NSRange(location: a, length: b - a), "", 0))
            } }
            // What the importer drops out of the middle of the text: «555-0199» with Word's no-break hyphen came as «5550199».
            if !text.substring(with: r).contains("\u{2011}") {
                for l in p.lost { if let i = place(l.after, l.spaces) {
                    // As the character it stands before, or after when that is a space: never as the paragraph above, whose heading or cell it would join.
                    let first = i <= r.location + (made[n].mark as NSString).length || i > r.location && Self.isSpace(text.character(at: i - 1))
                    edits.append((NSRange(location: i, length: 0), l.sign, i < NSMaxRange(r) && (first || !Self.isSpace(text.character(at: i))) ? i : max(i - 1, r.location)))
                } }
            }
            if let number = p.number {
                if let o = number.ordinal { s.addAttribute(ordinal, value: o, range: r) }
                s.addAttribute(depth, value: number.depth, range: r)
                if !number.label.isEmpty { s.addAttribute(label, value: number.label, range: r) }
            }
            if let level = p.level {
                let style = (s.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                style.headerLevel = level
                s.addAttribute(.paragraphStyle, value: style, range: r)
            }
        }
        fill(made.count)
        // From the end; at one place what goes goes first, or it would take the sign put there along.
        for e in edits.enumerated().sorted(by: { ($0.element.range.location, $0.element.with.isEmpty ? 1 : 0, $0.offset) > ($1.element.range.location, $1.element.with.isEmpty ? 1 : 0, $1.offset) }).map(\.element) {
            if e.with.isEmpty { s.deleteCharacters(in: e.range); continue }
            s.insert(NSAttributedString(string: e.with, attributes: s.length == 0 ? [:] : s.attributes(at: min(e.like, s.length - 1), effectiveRange: nil)), at: e.range.location)
        }
    }

    /// As `plain` counts it, in the importer's UTF-16.
    private static func isSpace(_ c: unichar) -> Bool { Unicode.Scalar(c).map { Character($0).isWhitespace } ?? false }
    private static func plain(_ t: String) -> String { t.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// Word's styles: a style's outline level and list, its own or those of the one it is based on; the title is a first level.
    private final class Styles: NSObject, XMLParserDelegate {
        private var level: [String: Int] = [:], list: [String: Int] = [:], depth: [String: Int] = [:], base: [String: String] = [:], id = ""
        init(_ xml: Data?) {
            super.init()
            guard let xml else { return }
            let p = XMLParser(data: xml); p.delegate = self; p.parse()
        }
        private func up<T>(_ id: String, _ value: (String) -> T?) -> T? {
            var id = id
            for _ in 0..<20 { if let v = value(id) { return v }; guard let b = base[id] else { return nil }; id = b }
            return nil
        }
        func heading(_ id: String) -> Int? { up(id) { level[$0] }.flatMap { $0 < 9 ? min($0 + 1, 6) : nil } }
        func numbering(_ id: String) -> (list: Int, depth: Int?, style: String)? { 
            // The level may stand in the style itself and the list in the one it is based on.
            up(id) { s in list[s].map { ($0, up(id) { depth[$0] }, s) } }
        }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            if e == "w:style" { id = a["w:type"] == "paragraph" ? a["w:styleId"] ?? "" : ""; return }
            guard !id.isEmpty else { return }
            switch e {
            case "w:name":
                // Word's own names are English in every language of Word; LibreOffice writes them without a level.
                let name = a["w:val"]?.lowercased() ?? ""
                if name == "title" { level[id] = 0 } else if name.hasPrefix("heading "), let n = Int(name.dropFirst(8)), n > 0 { level[id] = n - 1 }
            case "w:basedOn": base[id] = a["w:val"]
            case "w:outlineLvl": level[id] = a["w:val"].flatMap(Int.init)
            case "w:numId": list[id] = a["w:val"].flatMap(Int.init)
            case "w:ilvl": depth[id] = a["w:val"].flatMap(Int.init)
            default: break
            }
        }
    }

    /// Word's lists: how each level is numbered, and the count as the paragraphs go by.
    private final class Numbers: NSObject, XMLParserDelegate {
        private struct Level { var start = 1, format = "decimal", text = "", style = "", legal = false, after: Int? }
        private var levels: [String: [Int: Level]] = [:], kind: [Int: String] = [:], restart: [Int: [Int: Int]] = [:]
        private var own: [Int: [Int: Level]] = [:], named: [String: String] = [:], follows: [String: String] = [:]
        private var abstract = "", num: Int?, at = 0
        private var count: [String: [Int: Int]] = [:], begun: Set<[Int]> = []
        init(_ xml: Data?) {
            super.init()
            guard let xml else { return }
            let p = XMLParser(data: xml); p.delegate = self; p.parse()
        }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            let v = a["w:val"] ?? ""
            switch e {
            case "w:abstractNum": abstract = a["w:abstractNumId"] ?? ""; num = nil
            case "w:num": num = a["w:numId"].flatMap(Int.init)
            case "w:abstractNumId": if let num { kind[num] = v }
            case "w:lvlOverride": at = a["w:ilvl"].flatMap(Int.init) ?? 0
            case "w:lvl":
                at = a["w:ilvl"].flatMap(Int.init) ?? 0
                if let num { own[num, default: [:]][at] = Level() } else { levels[abstract, default: [:]][at] = Level() }
            case "w:startOverride": if let num { restart[num, default: [:]][at] = number(v) }
            case "w:start": change { $0.start = number(v) ?? 1 }
            case "w:numFmt": change { $0.format = v }
            case "w:lvlText": change { $0.text = v }
            case "w:pStyle": change { $0.style = v }
            case "w:lvlRestart": change { $0.after = Int(v) }
            case "w:isLgl": change { $0.legal = !["0", "false"].contains(v) }
            case "w:styleLink": named[v] = abstract       // a list made as a style, and the lists that only point to it
            case "w:numStyleLink": follows[abstract] = v
            default: break
            }
        }
        /// Bounded as Word bounds it: counting on from the largest number there is stopped the helper.
        private func number(_ v: String) -> Int? { Int(v).map { min(max($0, 0), 32_767) } }
        private func change(_ f: (inout Level) -> Void) {
            if let num { if var l = own[num]?[at] { f(&l); own[num]![at] = l } } else if var l = levels[abstract]?[at] { f(&l); levels[abstract]![at] = l }
        }
        /// The next number of a list, a bullet's or an unnumbered item's without one; nil for a list this file doesn't describe.
        func next(_ list: Int, _ depth: Int?, style: String) -> (label: String, ordinal: Int?, depth: Int)? {
            guard list > 0, let k = kind[list].map({ k in follows[k].flatMap { named[$0] } ?? k }), let made = levels[k] else { return nil }
            let all = made.merging(own[list] ?? [:]) { $1 }
            let d = depth ?? all.first { !style.isEmpty && $0.value.style == style }?.key ?? 0
            guard (0...8).contains(d), let l = all[d] else { return nil }   // Word has nine levels; a file may say anything
            var c = count[k] ?? [:]
            // A list's own start holds at its level's first item, and whenever that level begins again.
            let own = restart[list]?[d]
            if begun.insert([list, d]).inserted, let own { c[d] = own - 1 }
            c[d] = (c[d] ?? (own ?? l.start) - 1) + 1
            // A deeper level begins again after this one, but for one told to wait for a higher level or to count on for good
            // («Section 3» in the second article).
            c = c.filter { $0.key <= d || d + 1 > all[$0.key]?.after ?? $0.key }
            count[k] = c
            guard l.format != "none" else { return nil }
            guard l.format != "bullet", !l.text.isEmpty else { return ("", nil, d) }
            var t = l.text
            for i in 0...d where t.contains("%\(i + 1)") { t = t.replacingOccurrences(of: "%\(i + 1)", with: Self.written(c[i] ?? all[i]?.start ?? 1, l.legal ? "decimal" : all[i]?.format ?? "decimal")) }
            return (t.trimmingCharacters(in: .whitespaces), c[d]!, d)
        }
        static func written(_ n: Int, _ format: String) -> String {
            guard n > 0, n < 4000 else { return String(n) }
            switch format {
            case "lowerLetter", "upperLetter":
                // Word goes on after z with aa, bb.
                let c = String(repeating: String(UnicodeScalar(UInt8(97 + (n - 1) % 26))), count: (n - 1) / 26 + 1)
                return format == "upperLetter" ? c.uppercased() : c
            case "lowerRoman", "upperRoman":
                var left = n, c = ""
                for (v, r) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
                    while left >= v { c += r; left -= v }
                }
                return format == "upperRoman" ? c.uppercased() : c
            case "russianLower", "russianUpper", "ukrainianLower", "ukrainianUpper":
                let all = Array(format.hasPrefix("r") ? "абвгдежзиклмнопрстуфхцчшщыэюя" : "абвгґдеєжзиіїйклмнопрстуфхцчшщьюя"), c = String(repeating: String(all[(n - 1) % all.count]), count: (n - 1) / all.count + 1)
                return format.hasSuffix("Upper") ? c.uppercased() : c
            case "decimalZero": return n < 10 ? "0\(n)" : String(n)
            default: return String(n)
            }
        }
    }

    /// OpenDocument's lists: nested elements, whose numbering stands in list styles of the file and of its styles.xml; headings
    /// can be numbered with no list at all, by the outline.
    private final class OpenLists: NSObject, XMLParserDelegate {
        private struct Level { var format = "", before = "", after = "", shown = 1, start = 1, bullet = false }
        private typealias Count = [Int: Int]
        private var levels: [String: [Int: Level]] = [:], name = ""
        private var open: [(style: String, goesOn: Bool)] = [], items: [(fresh: Bool, start: Int?)] = []
        private var count: Count = [:], kept: [String: Count] = [:], id = "", last = "", outline: Count = [:]
        init(_ styles: Data?, _ body: Data) {
            super.init()
            for xml in [styles, body] { if let xml { let p = XMLParser(data: xml); p.delegate = self; p.parse() } }
        }
        /// Only the styles: the text itself is walked by `Paragraphs`.
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            switch e {
            case "text:list-style": name = a["style:name"] ?? ""
            case "text:outline-style": name = Self.outlineName
            case "text:list-level-style-number", "text:outline-level-style", "text:list-level-style-bullet", "text:list-level-style-image":
                guard let n = a["text:level"].flatMap(Int.init), (1...10).contains(n) else { return }
                levels[name, default: [:]][n] = Level(format: Self.format(a["style:num-format"] ?? ""), before: a["style:num-prefix"] ?? "", after: a["style:num-suffix"] ?? "",
                    shown: max(Self.number(a["text:display-levels"]) ?? 1, 1), start: Self.number(a["text:start-value"]) ?? 1, bullet: e.hasSuffix("bullet") || e.hasSuffix("image"))
            case "office:text": p.abortParsing()
            default: break
            }
        }
        /// LibreOffice names its Cyrillic letters by a sample: «а, б, .., аа, аб, ... (ru)».
        private static func format(_ s: String) -> String {
            if let f = ["1": "decimal", "a": "lowerLetter", "A": "upperLetter", "i": "lowerRoman", "I": "upperRoman"][s] { return f }
            let of = s.contains("(uk)") ? "ukrainian" : s.contains("(ru)") || !s.contains("(") ? "russian" : ""
            return of.isEmpty ? "" : s.hasPrefix("а") ? of + "Lower" : s.hasPrefix("А") ? of + "Upper" : ""
        }
        private static let outlineName = "\u{0}outline"
        private static func number(_ s: String?) -> Int? { s.flatMap(Int.init).map { min(max($0, 0), 32_767) } }

        func begin(_ e: String, _ a: [String: String]) {
            if e == "text:list" {
                let goesOn = a["text:continue-numbering"] == "true"
                let style = a["text:style-name"] ?? open.last?.style ?? ""
                if open.isEmpty {
                    kept[id] = count
                    if let of = a["text:continue-list"], let c = kept[of] { count = c } else if !(goesOn && style == last) { count = [:] }
                    id = a["xml:id"] ?? ""; last = style
                } else if !goesOn, items.last?.fresh == false { count = count.filter { $0.key <= open.count } }
                open.append((style, goesOn))
            } else { items.append((e == "text:list-item", Self.number(a["text:start-value"]))) }   // a list's header has no number
        }
        func end(_ e: String) { if e == "text:list" { _ = open.popLast() } else { _ = items.popLast() } }

        /// The number of a paragraph beginning here: an item's first one has it, another goes on with the item (`goesOn`).
        func next(heading level: Int?, _ a: [String: String]) -> (label: String, ordinal: Int?, depth: Int)? {
            if open.isEmpty {
                guard let level, a["text:is-list-header"] != "true", let l = levels[Self.outlineName]?[level], !l.format.isEmpty else { return nil }
                if a["text:restart-numbering"] == "true" { outline[level] = (Self.number(a["text:start-value"]) ?? l.start) - 1 }
                return take(&outline, level, Self.outlineName, nil)
            }
            guard let item = items.last, item.fresh else { return ("", SourceStyles.goesOn, open.count - 1) }
            items[items.count - 1].fresh = false
            return take(&count, open.count, open[open.count - 1].style, item.start)
        }
        private func take(_ c: inout Count, _ n: Int, _ style: String, _ start: Int?) -> (label: String, ordinal: Int?, depth: Int)? {
            guard let all = levels[style], let l = all[n] else { return nil }
            c[n] = start ?? (c[n] ?? l.start - 1) + 1
            c = c.filter { $0.key <= n }
            guard !l.bullet, !l.format.isEmpty else { return ("", nil, n - 1) }
            // «1.1»: as many levels as it shows, those without a number of their own left out.
            let parts = (max(1, n - l.shown + 1)...n).compactMap { i in all[i].flatMap { $0.format.isEmpty ? nil : Numbers.written(c[i] ?? $0.start, $0.format) } }
            return ((l.before + parts.joined(separator: ".") + l.after).trimmingCharacters(in: .whitespaces), c[n]!, n - 1)
        }
    }

    private struct Paragraph { var isWord = false, text = "", level: Int?, number: (label: String, ordinal: Int?, depth: Int)?, holdsBox = false, cut = false, stays = false, lost: [(after: Int, spaces: Int, sign: String)] = [], gone: [(from: Int, to: Int, text: String, sure: Bool)] = []; var moved: Bool { cut && !stays }; var style = "", list: Int?, depth: Int? }

    private final class Paragraphs: NSObject, XMLParserDelegate {
        private var out: [Paragraph] = [], open: [Paragraph] = []   // a text box's paragraphs stand inside the one it hangs on
        private var inText = false, before = 0, aside = 0, moving = 0, deleting = 0, movedAt = 0, titles: Set<String> = ["Title"], ticked: Bool?, apart: Int?
        private let styles: Styles, numbers: Numbers, lists: OpenLists
        private init(_ s: Styles, _ n: Numbers, _ l: OpenLists) { styles = s; numbers = n; lists = l }
        static func all(_ xml: Data, _ styles: Styles, _ numbers: Numbers, _ lists: OpenLists) -> [Paragraph] {
            let d = Paragraphs(styles, numbers, lists), p = XMLParser(data: xml)
            p.delegate = d; p.parse()
            return d.out
        }
        private static let besides: Set<String> = ["text:note-body", "office:annotation", "text:tracked-changes", "mc:Fallback"]
        private func begin(_ p: Paragraph) { if !open.isEmpty { open[open.count - 1].holdsBox = true }; open.append(p) }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            // Beside the text: an OpenDocument note, comment or deleted text, and Word's second copy of a text box, for old programs.
            if Self.besides.contains(e) { aside += 1 }
            guard aside == 0 else { return }
            // How the paragraph was before a tracked change stands inside how it is now, in the same words.
            if e == "w:pPrChange" { before += 1 }
            switch e {
            case "style:style": if a["style:parent-style-name"] == "Title", let n = a["style:name"] { titles.insert(n) }
            case "w:p": begin(Paragraph(isWord: true))
            case "text:list", "text:list-item", "text:list-header": lists.begin(e, a)
            case "text:p": begin(Paragraph(level: titles.contains(a["text:style-name"] ?? "") ? 1 : nil, number: lists.next(heading: nil, a)))
            case "text:h":
                let level = a["text:outline-level"].flatMap(Int.init) ?? 1
                begin(Paragraph(level: min(max(level, 1), 6), number: lists.next(heading: level, a)))
            case "w:t": inText = true
            default: break
            }
            guard !open.isEmpty, before == 0 else { return }
            let n = open.count - 1, v = a["w:val"]
            switch e {
            case "w:pStyle": open[n].style = v ?? ""; open[n].level = styles.heading(v ?? "")
            case "w:outlineLvl": if let l = v.flatMap(Int.init) { open[n].level = l < 9 ? min(l + 1, 6) : nil }
            case "w:numId": open[n].list = v.flatMap(Int.init)
            case "w:ilvl": open[n].depth = v.flatMap(Int.init)
            case "w:delText": open[n].cut = true
            case "w:moveFrom": open[n].cut = true; moving += 1; movedAt = open[n].text.endIndex.utf16Offset(in: open[n].text)
            case "w:del": deleting += 1
            // Signs the importer drops (27.3); its text has nothing in their place.
            case "w:sym": if let c = a["w:char"].flatMap({ Int($0, radix: 16) }), let sign = Self.sign(a["w:font"] ?? "", c & 0xFF) { lose(sign) }
            case "w:noBreakHyphen": lose("-")
            case "w:cr": lose("\u{2028}")
            case "w:ptab": lose("\t")
            case "w:tab" where a["w:pos"] != nil: break   // a stop set for the paragraph, no tab in it
            case "w:tab", "w:br", "text:tab", "text:line-break", "text:s": open[n].text += " "
            // A box to tick of an old form, which the importer drops with its state.
            case "w:checkBox": ticked = false
            case "w:default", "w:checked": if ticked != nil { ticked = !["0", "false", "off"].contains(v ?? "") }
            // What the importer runs into the words: a footnote's number («50» with note 3 came as «503»), a picture's description.
            case "text:note-citation", "svg:title", "svg:desc": apart = Self.count(open[n].text)
            default: break
            }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) {
            guard aside == 0, !open.isEmpty, inText || !open[open.count - 1].isWord else { return }
            open[open.count - 1].text += s
            if moving == 0 { open[open.count - 1].stays = true }
        }
        private func lose(_ sign: String) {
            guard deleting == 0, moving == 0 else { return }
            let n = open.count - 1, t = open[n].text
            open[n].lost.append((Self.count(t), t.reversed().prefix(while: \.isWhitespace).count, sign))
        }
        private static func count(_ t: String) -> Int { t.filter { !$0.isWhitespace }.utf16.count }
        /// Insert > Symbol in Word: a number in a font of signs. Symbol's whole alphabet and its signs, the boxes and marks of forms.
        private static let signs: [String: [Int: String]] = [
            "symbol": row(0x41, "ΑΒΧΔΕΦΓΗΙϑΚΛΜΝΟΠΘΡΣΤΥςΩΞΨΖ").merging(row(0x61, "αβχδεφγηιϕκλμνοπθρστυϖωξψζ")) { $1 }
                .merging(row(0xA2, "′≤⁄∞ƒ♣♦♥♠↔←↑→↓°±″≥×∝∂•÷≠≡≈…")) { $1 }.merging(row(0xC4, "⊗⊕∅∩∪⊃⊇⊄⊂⊆∈∉∠∇®©™∏√⋅¬∧∨⇔⇐⇑⇒⇓")) { $1 }
                .merging([0x2D: "−", 0x22: "∀", 0x24: "∃", 0x27: "∋", 0x40: "≅", 0x5C: "∴", 0x5E: "⊥", 0x7E: "∼", 0xE5: "∑", 0xF2: "∫"]) { $1 },
            "wingdings": [0x6F: "☐", 0xA8: "☐", 0x71: "☐", 0xFD: "☒", 0x78: "☒", 0xFE: "☑", 0xFB: "✗", 0xFC: "✓", 0xE0: "→", 0xDF: "←", 0xE8: "→", 0xD8: "➢", 0x6C: "●", 0x6E: "■", 0xA7: "▪", 0x28: "☎", 0x2A: "✉"],
            "wingdings 2": [0x4F: "✗", 0x50: "✓", 0x51: "☒", 0x52: "☑", 0x53: "☒", 0x54: "☒", 0xA3: "☐"]]
        private static func sign(_ font: String, _ c: Int) -> String? {
            let font = font.lowercased()
            // Figures and marks stand in Symbol where they stand everywhere.
            return signs[font]?[c] ?? (font == "symbol" && (0x25...0x3F).contains(c) ? String(UnicodeScalar(UInt8(c))) : nil)
        }
        private static func row(_ from: Int, _ s: String) -> [Int: String] { Dictionary(uniqueKeysWithValues: s.unicodeScalars.enumerated().map { (from + $0.offset, String($0.element)) }) }
        private func movedAway() {
            guard moving == 1, let p = open.last else { return }
            let i = String.Index(utf16Offset: min(movedAt, p.text.utf16.count), in: p.text), t = String(p.text[i...])
            if !SourceStyles.plain(t).isEmpty { open[open.count - 1].gone.append((Self.count(String(p.text[..<i])), Self.count(p.text), SourceStyles.plain(t), false)) }
        }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if Self.besides.contains(e) { aside -= 1; return }
            guard aside == 0 else { return }
            switch e {
            case "w:pPrChange": before -= 1
            case "w:moveFrom": movedAway(); moving = max(moving - 1, 0)
            case "w:del": deleting = max(deleting - 1, 0)
            case "w:t": inText = false
            case "w:checkBox": if let t = ticked, !open.isEmpty { lose(t ? "☒" : "☐") }; ticked = nil
            case "text:note-citation", "svg:title", "svg:desc":
                if let n = open.indices.last, let a = apart, Self.count(open[n].text) > a { open[n].gone.append((a, Self.count(open[n].text), "", true)) }
                apart = nil
            case "text:list", "text:list-item", "text:list-header": lists.end(e)
            case "w:p", "text:p", "text:h":
                guard var p = open.popLast() else { return }
                let own = p.style.isEmpty ? nil : styles.numbering(p.style)
                p.text = SourceStyles.plain(p.text)
                // A paragraph struck out or moved away as a whole by a tracked change takes no number.
                if let list = p.list ?? own?.list, !p.moved { p.number = numbers.next(list, p.depth ?? own?.depth, style: own?.style ?? p.style) }
                if !p.cut || !p.text.isEmpty { out.append(p) }
            default: break
            }
        }
    }

    /// One file out of a zip, stored or deflated: Foundation reads none.
    private enum Zip {
        static func entry(_ name: String, in d: Data) -> Data? {
            let d = Data(d)   // indices from 0
            func n(_ at: Int, _ bytes: Int) -> Int? {
                guard at >= 0, at + bytes <= d.count else { return nil }
                return (0..<bytes).reduce(0) { $0 | Int(d[at + $1]) << (8 * $1) }
            }
            // The directory's end stands at the file's end, before a comment of 64 KB at most.
            var end = d.count - 22
            while end >= max(0, d.count - 65_557), n(end, 4) != 0x0605_4B50 { end -= 1 }
            guard n(end, 4) == 0x0605_4B50, let count = n(end + 10, 2), var at = n(end + 16, 4) else { return nil }
            for _ in 0..<count {
                guard n(at, 4) == 0x0201_4B50, let method = n(at + 10, 2), let packed = n(at + 20, 4), let size = n(at + 24, 4),
                      let nameLength = n(at + 28, 2), let extra = n(at + 30, 2), let comment = n(at + 32, 2), let local = n(at + 42, 4),
                      at + 46 + nameLength <= d.count else { return nil }
                if d.subdata(in: at + 46..<at + 46 + nameLength) == Data(name.utf8) {
                    guard let a = n(local + 26, 2), let b = n(local + 28, 2), local + 30 + a + b + packed <= d.count else { return nil }
                    let raw = d.subdata(in: local + 30 + a + b..<local + 30 + a + b + packed)
                    guard packed > 0 else { return nil }
                    if method == 0 { return raw }
                    // 256 MB: a file made to swell without end is left without headings.
                    // Into a buffer of that size: the size is the file's own word, and a stream may hold any amount more.
                    guard method == 8, size > 0, size < 268_435_456 else { return nil }
                    var out = Data(count: size)
                    let n = out.withUnsafeMutableBytes { o in raw.withUnsafeBytes { i in
                        compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size, i.bindMemory(to: UInt8.self).baseAddress!, packed, nil, COMPRESSION_ZLIB) } }
                    return n == size ? out : nil
                }
                at += 46 + nameLength + extra + comment
            }
            return nil
        }
    }
}

/// NSAttributedString (as RTF or HTML imports it) to CommonMark with GitHub tables.
enum MarkdownWriter {
    /// `web`: the text came as HTML, i.e. from a web page, whose links may be anything the page's author wrote.
    static func markdown(_ s: NSAttributedString, web: Bool) -> String {
        let text = s.string as NSString
        let body = baseFontSize(s)
        var out: [String] = []
        var table: (id: ObjectIdentifier, rows: [Int: [Int: String]])? = nil
        var pos = 0
        var lastWasHeading = false, lastWasList = false, lastSpacing: CGFloat = 0
        var shallowest = 0   // of the list being written
        func flushTable() {
            guard let t = table else { return }
            if let last = out.last, !last.isEmpty { out.append("") }
            out.append(renderTable(t.rows))
            out.append("")
            table = nil
        }
        var code: [String] = [], inCode = false
        func flushCode() {
            guard inCode else { return }
            while code.last == "" { code.removeLast() }
            let longest = code.joined(separator: "\n").components(separatedBy: CharacterSet(charactersIn: "`").inverted).map(\.count).max() ?? 0
            let fence = String(repeating: "`", count: max(3, longest + 1))
            if let last = out.last, !last.isEmpty { out.append("") }
            out.append(contentsOf: [fence, code.joined(separator: "\n"), fence, ""])
            code = []; inCode = false; lastWasHeading = false; lastWasList = false; lastSpacing = 0
        }
        // The list mark the importer wrote into the text itself («\t•\t», «\t1.\t»).
        func withoutMark(_ line: String) -> String {
            guard let m = line.range(of: #"^\s*([0-9]+|[a-zA-Z]{1,4})?[.)]?\s*[•◦▪‣⁃∙·\-–—*]?\s*\t"#, options: .regularExpression) else { return line }
            return String(line[m.upperBound...])
        }
        while pos < text.length {
            let para = text.paragraphRange(for: NSRange(location: pos, length: 0))
            pos = NSMaxRange(para)
            var content = para
            while content.length > 0, let c = Unicode.Scalar(text.character(at: NSMaxRange(content) - 1)),
                  CharacterSet.newlines.contains(c) { content.length -= 1 }
            let style = content.length > 0 ? s.attribute(.paragraphStyle, at: content.location, effectiveRange: nil) as? NSParagraphStyle
                                           : (para.length > 0 ? s.attribute(.paragraphStyle, at: para.location, effectiveRange: nil) as? NSParagraphStyle : nil)
            // Tables: every cell is its own paragraph carrying an NSTextTableBlock.
            if let cell = style?.textBlocks.last as? NSTextTableBlock {
                let id = ObjectIdentifier(cell.table)
                flushCode()
                if table?.id != id { flushTable(); table = (id, [:]) }
                var inCell = inlineMarkdown(s, content, web: web)
                // A list cannot stand in a Markdown cell: the item keeps its number, Word's own instead of the importer's dot.
                if content.length > 0, let l = s.attribute(SourceStyles.label, at: content.location, effectiveRange: nil) as? String { inCell = l + " " + withoutMark(inCell) }
                else if !web, !(style?.textLists.isEmpty ?? true) { inCell = inCell.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " ") }
                let inline = inCell.replacingOccurrences(of: "|", with: "\\|")
                    .replacingOccurrences(of: "  \n", with: "<br>")   // a line break inside a cell cut the row in two
                let prev = table!.rows[cell.startingRow]?[cell.startingColumn]
                table!.rows[cell.startingRow, default: [:]][cell.startingColumn] = prev.map { $0 + "<br>" + inline } ?? inline
                continue
            }
            if table != nil { flushTable(); lastWasHeading = false; lastWasList = false; lastSpacing = 0 }
            if content.length == 0 {
                if inCode { code.append("") } else { out.append("") }
                continue
            }
            // Lines set wholly in a monospaced font are code: one block, spaces kept, not a span per line, which Markdown
            // runs together into one paragraph. One such line alone stays a span (a command quoted in a text).
            if style?.textLists.isEmpty ?? true, isCode(s, content), headingLevel(s, content, body) == nil, !hasLink(s, content),
               inCode || nextIsCode(s, text, pos) {
                inCode = true
                code.append(text.substring(with: content).replacingOccurrences(of: "\u{2028}", with: "\n")
                    .replacingOccurrences(of: "\u{00A0}", with: " "))   // pages indent code with no-break spaces, which no compiler takes
                continue
            }
            flushCode()
            var line = inlineMarkdown(s, content, web: web)
            var lead = "", alone = false
            func source(_ key: NSAttributedString.Key) -> Any? { s.attribute(key, at: content.location, effectiveRange: nil) }
            let isItem = !(style?.textLists.isEmpty ?? true)
            // A document's numbered heading comes as an item of a list: its style is the source's own word. In a web page the item holds the heading.
            if !web, let level = headingLevel(s, content, body), (style?.headerLevel ?? 0) > 0, isItem {
                let whole = inlineMarkdown(s, content, web: web, plain: true)
                // Without the file's own word (rich text) the number is the one in the text («\t1.1\tScope», «\tIV.\tScope»); a dot is none.
                let written = whole.range(of: #"^\t[^\t]*\t"#, options: .regularExpression)
                let mark = written.map { whole[$0].trimmingCharacters(in: .whitespaces) }.flatMap { m in m.contains { $0.isLetter || $0.isNumber } ? m : nil }
                line = (written.map { String(whole[$0.upperBound...]) } ?? withoutMark(whole)).trimmingCharacters(in: .whitespaces)
                lead = String(repeating: "#", count: min(level, 6)) + " " + ((source(SourceStyles.label) as? String ?? mark).map { $0 + " " } ?? "")
            } else if isItem || source(SourceStyles.depth) != nil && headingLevel(s, content, body) == nil {
                let lists = style?.textLists ?? [], level = isItem ? lists.count - 1 : source(SourceStyles.depth) as? Int ?? 0
                // From the level the list begins at: under a heading that is itself the first level («1. Scope», then «1.1»), an
                // item indented by its own level reads as code.
                shallowest = lastWasList ? min(shallowest, level) : level
                // At most 16 levels deep: 20 000 nested lists wrote 40 MB of indentation (monkey 2026-11-29); no document
                // a person reads nests deeper, and items further in stay items, at the 16th level.
                let depth = String(repeating: "    ", count: min(level - shallowest, 16))
                let ordered = lists.last.map(Self.ordered) ?? false
                if isItem { line = withoutMark(line) }
                let number = source(SourceStyles.ordinal) as? Int ?? (ordered ? lists.last.map { s.itemNumber(in: $0, at: content.location) } : nil)
                // «2.1», «(b)», «Article 3»: Markdown counts only 1, 2, 3, so such a number stays as the text it is.
                let shown = source(SourceStyles.label) as? String
                if number == SourceStyles.goesOn {
                    // Under no item it is a plain line: indented, it would be code.
                    lead = lastWasList ? depth + "    " : ""
                    alone = !lastWasList
                    if let last = out.last, !last.isEmpty { out.append("") }
                } else if let number, let shown, !["\(number)", "\(number).", "\(number))"].contains(shown) { lead = depth + "- \(shown) " }
                else { lead = depth + (number.map { "\($0). " } ?? "- ") }
            } else if let level = headingLevel(s, content, body) {
                line = inlineMarkdown(s, content, web: web, plain: true).trimmingCharacters(in: .whitespaces)   // its links stay, its weight is the heading's
                lead = String(repeating: "#", count: level) + " " + ((source(SourceStyles.label) as? String).map { $0 + " " } ?? "")
            }
            // A blank line where the source keeps paragraphs apart (HTML <p>, RTF space after) and around headings,
            // so Markdown does not run them together; lines of plain text set close (Notes, TextEdit) stay one per line.
            let isList = isItem && !alone || !lead.isEmpty && !lead.hasPrefix("#"), isHeading = lead.hasPrefix("#")
            if let last = out.last, !last.isEmpty,
               isHeading || lastWasHeading || isList != lastWasList || (!isList && (lastSpacing > 0 || (style?.paragraphSpacingBefore ?? 0) > 0)) {
                out.append("")
            }
            out.append(lead + line)
            lastWasHeading = isHeading; lastWasList = isList && !isHeading; lastSpacing = style?.paragraphSpacing ?? 0
        }
        flushTable(); flushCode()
        // At most one blank line in a row; none at the ends.
        // A code block is one item of `out`, so its own blank lines stay.
        let md = out.enumerated().filter { $0.offset == 0 || !$0.element.isEmpty || !out[$0.offset - 1].isEmpty }.map(\.element).joined(separator: "\n")
        return md.trimmingCharacters(in: .newlines) + "\n"
    }

    /// A page set in a monospaced font throughout has links and headings, and code has not: with them a line stays text.
    static func hasLink(_ s: NSAttributedString, _ r: NSRange) -> Bool {
        var found = false
        s.enumerateAttribute(.link, in: r) { v, _, stop in if v != nil { found = true; stop.pointee = true } }
        return found
    }

    static func ordered(_ l: NSTextList) -> Bool { ["decimal", "roman", "alpha", "latin"].contains(where: l.markerFormat.rawValue.contains) }

    /// A numbered clause or a struck word is no code: contracts are set in Courier too.
    static func isCode(_ s: NSAttributedString, _ r: NSRange) -> Bool {
        monospaced(s, r) && s.attribute(SourceStyles.depth, at: r.location, effectiveRange: nil) == nil && !struck(s, r)
    }

    static func struck(_ s: NSAttributedString, _ r: NSRange) -> Bool {
        var found = false
        s.enumerateAttribute(.strikethroughStyle, in: r) { v, _, stop in if (v as? Int ?? 0) != 0 { found = true; stop.pointee = true } }
        return found
    }

    static func monospaced(_ s: NSAttributedString, _ r: NSRange) -> Bool {
        var all = true
        s.enumerateAttribute(.font, in: r) { v, _, stop in
            if !((v as? NSFont)?.fontDescriptor.symbolicTraits.contains(.monoSpace) ?? false) { all = false; stop.pointee = true }
        }
        return all
    }

    /// The next line that is not empty is code as well.
    static func nextIsCode(_ s: NSAttributedString, _ text: NSString, _ from: Int) -> Bool {
        var pos = from
        while pos < text.length {
            let p = text.paragraphRange(for: NSRange(location: pos, length: 0))
            pos = NSMaxRange(p)
            guard !text.substring(with: p).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let style = s.attribute(.paragraphStyle, at: p.location, effectiveRange: nil) as? NSParagraphStyle
            return (style?.textLists.isEmpty ?? true) && !(style?.textBlocks.last is NSTextTableBlock) && isCode(s, p) && !hasLink(s, p)
        }
        return false
    }

    /// The size most of the characters are set in: the body text, against which headings are measured.
    static func baseFontSize(_ s: NSAttributedString) -> CGFloat {
        var count: [CGFloat: Int] = [:]
        s.enumerateAttribute(.font, in: NSRange(location: 0, length: s.length)) { v, r, _ in
            if let f = v as? NSFont { count[f.pointSize.rounded(), default: 0] += r.length }
        }
        return count.max { $0.value < $1.value }?.key ?? 13
    }

    /// A short paragraph set wholly bigger than the body text is a heading; bold at body size stays emphasis.
    static func headingLevel(_ s: NSAttributedString, _ r: NSRange, _ body: CGFloat) -> Int? {
        // Longer than a heading is read: a clause a contract set in a heading's style, whose bold and struck words count.
        guard r.length <= 200, body > 0 else { return nil }
        // The source's own word for it (a web page's h1, a document's style) before any guess by size.
        if r.length > 0, let l = (s.attribute(.paragraphStyle, at: r.location, effectiveRange: nil) as? NSParagraphStyle)?.headerLevel, l > 0 { return min(l, 6) }
        var size: CGFloat = .greatestFiniteMagnitude
        s.enumerateAttribute(.font, in: r) { v, _, _ in size = min(size, (v as? NSFont)?.pointSize ?? body) }
        let k = size / body
        // Steps of the HTML default sizes (h1 2em, h2 1.5em, h3 1.17em) and Notes' Title, Heading, Subheading.
        if k >= 1.75 { return 1 }
        if k >= 1.35 { return 2 }
        if k >= 1.12 { return 3 }
        return nil
    }

    /// Runs of one style become one span (neighbouring runs of the same style are joined first, so a word split into
    /// two runs by the source app does not read «**a****b**»); the marks go outside the span's spaces, as CommonMark needs.
    static func inlineMarkdown(_ s: NSAttributedString, _ r: NSRange, web: Bool, plain: Bool = false) -> String {
        let text = s.string as NSString
        var runs: [(open: String, close: String, link: String, text: String)] = []
        s.enumerateAttributes(in: r) { a, run, _ in
            var t = text.substring(with: run).replacingOccurrences(of: "\u{2028}", with: plain ? " " : "  \n")   // a heading is one line
            t = t.replacingOccurrences(of: "\u{FFFC}", with: "")  // attachment placeholders: pictures are not kept
            guard !t.isEmpty else { return }
            let traits = (a[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            var open = "", close = ""
            if let l = a[.superscript] as? Int, l != 0 { t = raised(t, up: l > 0) }
            let crossed = (a[.strikethroughStyle] as? Int ?? 0) != 0
            if plain {} else if traits.contains(.monoSpace) { open = crossed ? "~~`" : "`"; close = crossed ? "`~~" : "`" } else {
                if traits.contains(.bold) { open += "**"; close = "**" + close }
                if traits.contains(.italic) || (a[.obliqueness] as? CGFloat ?? 0) > 0 { open += "*"; close = "*" + close }
                if crossed { open += "~~"; close = "~~" + close }
            }
            let link = safeLink((a[.link] as? URL)?.absoluteString ?? (a[.link] as? String) ?? "", web: web)
            if let last = runs.last, last.open == open, last.link == link {
                runs[runs.count - 1].text += t
            } else {
                runs.append((open, close, link, t))
            }
        }
        var out = ""
        for run in runs {
            let t = run.text
            // A line break at a span's end stands outside its marks too: «**» before one is two asterisks, not bold.
            let u = t.unicodeScalars, blank = CharacterSet.whitespacesAndNewlines
            guard let first = u.firstIndex(where: { !blank.contains($0) }), let last = u.lastIndex(where: { !blank.contains($0) }) else { out += t; continue }
            let core = String(u[first...last]), leading = String(u[..<first]), trailing = String(u[u.index(after: last)...])
            var span = run.open + core + run.close
            if !run.link.isEmpty {
                // The address with the characters that would end it early or break it encoded; the text with its
                // brackets escaped, so a «]» in it does not close the link (security pass 2026-11-29).
                var url = run.link
                for (c, e) in [("%", "%25"), (" ", "%20"), ("(", "%28"), (")", "%29"), ("<", "%3C"), (">", "%3E")] {
                    url = url.replacingOccurrences(of: c, with: e)
                }
                url = url.replacingOccurrences(of: "%25(?=[0-9A-Fa-f]{2})", with: "%", options: .regularExpression)
                let label = run.open + core.replacingOccurrences(of: #"([\\\[\]])"#, with: "\\\\$1", options: .regularExpression) + run.close
                span = run.link == core ? "<\(url)>" : "[\(label)](\(url))"
            }
            out += leading + span + trailing
        }
        return out
    }

    /// «10⁶», «m²», «H₂O»: run together with what stands before it a raised number is another number. Letters («5th») stay,
    /// and a web page's «[1]»; what has no small form is marked («50^1,2», «e^2x»).
    static func raised(_ t: String, up: Bool) -> String {
        let from = Array("0123456789+-−=()n"), to = Array(up ? "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁼⁽⁾ⁿ" : "₀₁₂₃₄₅₆₇₈₉₊₋₋₌₍₎ₙ")
        let c = t.map { $0.isWhitespace ? $0 : from.firstIndex(of: $0).map { to[$0] } }
        if !c.contains(nil) { return String(c.compactMap { $0 }) }
        return t.count <= 12 && t.contains(where: \.isNumber) && !t.hasPrefix("[") && t.first?.isWhitespace == false ? (up ? "^" : "_") + t : t
    }

    /// A link is kept only where clicking it in a Markdown viewer is safe. From a web page (HTML): http, https and
    /// mailto only, the schemes a page's text links to; a javascript: or data: link, or one relative to the page that
    /// the import could not resolve, is dropped and its text stays. From native apps (RTF) their own schemes stay
    /// (applenotes:, message:, file:), the reason the link was made; only the ones that run code go.
    static func safeLink(_ link: String, web: Bool) -> String {
        guard let colon = link.firstIndex(of: ":") else { return "" }
        let scheme = link[..<colon].lowercased()
        if web { return ["http", "https", "mailto"].contains(scheme) ? link : "" }
        return ["javascript", "vbscript", "data"].contains(scheme) ? "" : link
    }

    static func renderTable(_ rows: [Int: [Int: String]]) -> String {
        let width = (rows.values.compactMap { $0.keys.max() }.max() ?? 0) + 1
        var lines: [String] = []
        for (i, r) in rows.keys.sorted().enumerated() {
            var cells = (0..<width).map { rows[r]?[$0] ?? "" }
            // A header row is bold by itself; the marks would only repeat it.
            if i == 0 { cells = cells.map { $0.hasPrefix("**") && $0.hasSuffix("**") && $0.count > 4 ? String($0.dropFirst(2).dropLast(2)) : $0 } }
            lines.append("| " + cells.joined(separator: " | ") + " |")
            if i == 0 { lines.append("|" + String(repeating: " --- |", count: width)) }
        }
        return lines.joined(separator: "\n")
    }
}

/// Pasteboard HTML without anything that makes the HTML import fetch: on macOS 13 the import loads stylesheets,
/// @import, pictures, posters and backgrounds over the network through WebKit's own network process, which the helper's
/// sandbox (no network entitlement) does not cover; measured 2026-11-29 with a local listener: the real helper's import
/// fetched /css, /import, /img.png, /poster, /bg. macOS 27.2 fetched nothing even unsandboxed. A page could otherwise
/// learn that and when its text was saved. A byte scan, not a parser: tags and their attributes are read as HTML reads
/// them (quoted, unquoted, bare), text and comments are copied untouched, so only references go.
enum HTMLScrub {
    /// Elements dropped whole: they only fetch or run. script's content goes with it.
    static let dropTags: Set<String> = ["link", "script", "base"]
    /// Attributes that fetch (href is kept on a and area: a link fetches nothing until clicked).
    static let dropAttrs: Set<String> = ["src", "srcset", "srcdoc", "poster", "background", "data", "lowsrc", "dynsrc",
        "ping", "manifest", "codebase", "code", "archive", "imagesrcset", "http-equiv", "xlink:href", "href"]
    /// Elements whose content is text, not markup (a «<img» inside a textarea is two words). iframe, noembed and noframes
    /// are raw text to HTML too: read as markup here, «<noembed><!--</noembed><img src=…>» made the scrub copy the rest
    /// as one comment, picture and all, while HTML ended the noembed and loaded the picture.
    static let rawText: Set<String> = ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes"]
    /// CSS that fetches: url(), image-set() (strings work there too), @import, src(), cross-fade().
    static let cssFetch = ["url(", "image-set(", "@import", "src(", "cross-fade("]

    static func scrub(_ data: Data) -> Data {
        let b = [UInt8](data), n = b.count
        var out = [UInt8](); out.reserveCapacity(n)
        var i = 0
        func lower(_ r: Range<Int>) -> String { String(decoding: b[r], as: UTF8.self).lowercased() }
        func isNameStart(_ c: UInt8) -> Bool { (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A }
        func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0C || c == 0x0D }
        func find(_ pattern: String, from: Int, caseless: Bool, only: Bool = false) -> Int? {   // only: at `from` or nowhere
            let p = Array(pattern.utf8), m = p.count
            guard m > 0, from + m <= n else { return nil }
            var k = from
            while k + m <= n {
                var j = 0
                // Only letters fold: «| 0x20» on any byte also read the controls 0x1C and 0x0F as «<» and «/».
                while j < m, (caseless && isNameStart(b[k + j]) ? b[k + j] | 0x20 : b[k + j]) == p[j] { j += 1 }
                if j == m { return k }
                if only { return nil }
                k += 1
            }
            return nil
        }
        while i < n {
            guard b[i] == 0x3C else {                                   // text up to the next «<»
                let next = b[i...].firstIndex(of: 0x3C) ?? n
                out.append(contentsOf: b[i..<next]); i = next; continue
            }
            if i + 3 < n, b[i + 1] == 0x21, b[i + 2] == 0x2D, b[i + 3] == 0x2D {  // <!-- … -->
                // Ended where HTML ends it: «<!-->» and «<!--->» are whole comments and «--!>» closes one too. Read on to
                // the next «-->», «<!--><img src=…>-->» kept the tag untouched while the import parsed it as a picture.
                var k = i + 4, end = n
                if k < n, b[k] == 0x3E { end = k + 1 }
                else if k + 1 < n, b[k] == 0x2D, b[k + 1] == 0x3E { end = k + 2 }
                else {
                    while k + 2 < n {
                        if b[k] == 0x2D, b[k + 1] == 0x2D {
                            if b[k + 2] == 0x3E { end = k + 3; break }
                            if k + 3 < n, b[k + 2] == 0x21, b[k + 3] == 0x3E { end = k + 4; break }
                        }
                        k += 1
                    }
                }
                out.append(contentsOf: b[i..<end]); i = end; continue
            }
            // «<!…», «<?…» and «</» before no letter: HTML makes a comment of them that ends at the first «>», so in
            // «<? <!-- ><img src=…> -->» the picture is live while the scrub took it for a comment's text. Dropped whole.
            // CDATA in <svg> and <math> ends at «]]>» instead: only its opening goes, the rest is read as markup.
            if i + 1 < n, b[i + 1] == 0x21 || b[i + 1] == 0x3F || (b[i + 1] == 0x2F && i + 2 < n && !isNameStart(b[i + 2])) {
                if find("<![cdata[", from: i, caseless: true, only: true) != nil { i += 9 }
                else {
                    let end = (b[i...].firstIndex(of: 0x3E) ?? (n - 1)) + 1
                    // The doctype stays: without it the page lays out in quirks mode.
                    if find("<!doctype", from: i, caseless: true, only: true) != nil, !b[(i + 1)..<end].contains(0x3C) { out.append(contentsOf: b[i..<end]) }
                    i = end
                }
                continue
            }
            var j = i + 1
            let closing = j < n && b[j] == 0x2F
            if closing { j += 1 }
            guard j < n, isNameStart(b[j]) else { out.append(b[i]); i += 1; continue }  // «<» that opens no tag
            let nameStart = j
            while j < n, !isSpace(b[j]), b[j] != 0x2F, b[j] != 0x3E { j += 1 }
            let nameEnd = j, name = lower(nameStart..<j)
            // Attributes, as the HTML tokenizer splits them.
            var attrs: [(name: String, range: Range<Int>, value: Range<Int>?)] = []
            var selfClosing = false
            while j < n {
                while j < n, isSpace(b[j]) || b[j] == 0x2F { if b[j] == 0x2F { selfClosing = true }; j += 1 }
                guard j < n, b[j] != 0x3E else { break }
                selfClosing = false
                let aStart = j
                j += 1
                while j < n, !isSpace(b[j]), b[j] != 0x2F, b[j] != 0x3E, b[j] != 0x3D { j += 1 }
                let aName = lower(aStart..<j)
                var k = j
                while k < n, isSpace(b[k]) { k += 1 }
                var value: Range<Int>? = nil
                if k < n, b[k] == 0x3D {
                    k += 1
                    while k < n, isSpace(b[k]) { k += 1 }
                    if k < n, b[k] == 0x22 || b[k] == 0x27 {
                        let q = b[k], vStart = k + 1
                        let vEnd = b[vStart...].firstIndex(of: q) ?? n
                        value = vStart..<vEnd; k = min(vEnd + 1, n)
                    } else {
                        let vStart = k
                        while k < n, !isSpace(b[k]), b[k] != 0x3E { k += 1 }
                        value = vStart..<k
                    }
                    j = k
                }
                attrs.append((aName, aStart..<j, value))
            }
            let tagEnd = min(j + 1, n)                                   // past «>»
            if closing {
                if name == "xmp" { out.append(contentsOf: Array("</pre>".utf8)) }
                else if !dropTags.contains(name) { out.append(contentsOf: b[i..<tagEnd]) }
                i = tagEnd; continue
            }
            if !dropTags.contains(name) {
                // xmp goes as pre, the same look, whose text can be escaped (below).
                out.append(contentsOf: name == "xmp" ? Array("<pre".utf8) : Array(b[i..<nameEnd]))
                for a in attrs {
                    if dropAttrs.contains(a.name) && !(a.name == "href" && (name == "a" || name == "area")) { continue }
                    if a.name == "style", let v = a.value, fetches(css: cssDecode(decodeEntities(lower(v))).lowercased()) { continue }   // escapes can spell upper case: «\55rl(»
                    out.append(0x20); out.append(contentsOf: b[a.range])
                }
                if selfClosing { out.append(0x2F) }
                out.append(0x3E)
            }
            i = tagEnd
            if rawText.contains(name) {                                  // its content, up to its own end tag
                // HTML ends it only at «</name» followed by a space, «/» or «>»: «</stylex>» is still the sheet's text,
                // and ending there passed the CSS after it («{}body{background:url(…)}») on as page text, unscrubbed.
                var close = find("</" + name, from: i, caseless: true) ?? n
                while close < n {
                    let after = close + 2 + name.utf8.count
                    if after >= n || isSpace(b[after]) || b[after] == 0x2F || b[after] == 0x3E { break }
                    close = find("</" + name, from: close + 1, caseless: true) ?? n
                }
                if name == "style" {
                    // No «<» stays in a sheet: inside <svg> or <math> its content is markup, and «<img …>» there breaks out.
                    // CSS needs it only in «<!--», which it ignores, and in a width range, nothing to a Markdown file.
                    // Renamed, then read with its escapes resolved: what still spells a fetch («u\72l(») drops the sheet;
                    // in <svg> character references are read too («&#117;rl(»).
                    let css = neutralize(css: String(decoding: b[i..<close], as: UTF8.self)
                        .replacingOccurrences(of: "<!--", with: " ").replacingOccurrences(of: "<", with: " "))
                    if !fetches(css: cssDecode(css).lowercased()), !fetches(css: cssDecode(decodeEntities(css.lowercased())).lowercased()) { out.append(contentsOf: Array(css.utf8)) }
                } else if name != "script" {
                    // Inside <svg> or <math> these are no raw text, and «<img …>» in them breaks out to HTML: each «<»
                    // goes as «&lt;». textarea and title read it back as «<», pre (was xmp) too, once its «&» are
                    // escaped as well; the content of the others is never shown.
                    for c in b[i..<close] {
                        if c == 0x3C { out.append(contentsOf: Array("&lt;".utf8)) }
                        else if c == 0x26, name == "xmp" { out.append(contentsOf: Array("&amp;".utf8)) }
                        else { out.append(c) }
                    }
                }
                i = close
                if name == "script", close < n {                         // the end tag goes with the script
                    i = (b[close...].firstIndex(of: 0x3E) ?? (n - 1)) + 1
                }
            }
        }
        return Data(out)
    }

    /// CSS (lowercased, entities and escapes resolved) that would load something; the renamed «x-url(» does not.
    static func fetches(css: String) -> Bool {
        css.range(of: #"(?<!x-)(?:url|image-set|src|cross-fade)\(|@import"#, options: .regularExpression) != nil
    }

    /// CSS escapes resolved («\75 rl(» is «url(» to CSS): «\» and 1-6 hex digits and one space, or «\» and a character.
    static func cssDecode(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = String.UnicodeScalarView(), it = Array(s.unicodeScalars), k = 0
        while k < it.count {
            guard it[k] == "\\", k + 1 < it.count else { out.append(it[k]); k += 1; continue }
            var h = k + 1, hex = ""
            while h < it.count, hex.count < 6, it[h].properties.isASCIIHexDigit { hex.unicodeScalars.append(it[h]); h += 1 }
            if !hex.isEmpty {
                out.append(UInt32(hex, radix: 16).flatMap(Unicode.Scalar.init) ?? "\u{FFFD}")
                if h + 1 < it.count, it[h] == "\r", it[h + 1] == "\n" { h += 1 }   // one line end
                if h < it.count, [" ", "\n", "\t", "\r", "\u{0C}"].contains(it[h]) { h += 1 }
                k = h
            } else if it[k + 1] == "\n" { k += 2 } else { out.append(it[k + 1]); k += 2 }
        }
        return String(out)
    }

    /// A stylesheet with its fetching functions renamed into ones CSS does not know, so only those declarations drop.
    static func neutralize(css: String) -> String {
        var s = css
        for f in cssFetch {
            s = s.replacingOccurrences(of: f, with: f.hasPrefix("@") ? "@x-" + f.dropFirst() : "x-" + f, options: .caseInsensitive)
        }
        return s
    }

    /// Character references in an attribute value, as the HTML parser decodes them before CSS reads the value.
    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = "", rest = Substring(s)
        let named = ["quot": "\"", "amp": "&", "apos": "'", "lt": "<", "gt": ">", "lpar": "(", "rpar": ")",
                     "colon": ":", "sol": "/", "bsol": "\\", "commat": "@", "nbsp": " ", "tab": "\t", "newline": "\n"]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if after.first == "#" {
                // A numeric reference ends at its first character that is no digit, «;» or not: HTML reads «&#117rl(» as
                // «url(», which taken with its letters as one reference («#117rl») passed the style on unscrubbed.
                let hex = after.dropFirst().first == "x" || after.dropFirst().first == "X"
                let body = after.dropFirst(hex ? 2 : 1)
                let digits = body.prefix { $0.isASCII && (hex ? $0.isHexDigit : $0.isNumber) }
                var tail = body.dropFirst(digits.count)
                if tail.first == ";" { tail = tail.dropFirst() }
                if let code = UInt32(digits, radix: hex ? 16 : 10), let u = Unicode.Scalar(code) { out.unicodeScalars.append(u); rest = tail; continue }
                out += "&"; rest = after; continue
            }
            let ref = after.prefix { $0.isLetter || $0.isNumber }
            var tail = after.dropFirst(ref.count)
            if tail.first == ";" { tail = tail.dropFirst() }
            if let v = named[String(ref)] { out += v; rest = tail; continue }
            out += "&"; rest = after
        }
        return out + rest
    }
}

/// Errors of a windowless helper, shown without blocking: one alert window, not modal, that gathers every failure until
/// it is closed. runModal froze the helper's main thread, so every later caller's Services call hung behind it
/// (monkey 2026-11-29: the folder deleted mid-burst left 11 callers without an answer). While it is on screen the
/// helper stays, so the person can read it; saves go on beside it.
final class ErrorPanel: NSObject {
    private var alert: NSAlert?
    private var selections = 0, files = 0
    private var reasons: [String] = []
    var isShown: Bool { alert != nil }

    func add(_ reason: String, file: Bool = false) {
        if file { files += 1 } else { selections += 1 }
        if !reasons.contains(reason) { reasons.append(reason) }
        let a: NSAlert
        if let alert { a = alert } else {
            a = NSAlert()
            a.alertStyle = .warning
            let ok = a.addButton(withTitle: "OK")
            ok.target = self; ok.action = #selector(close)
            alert = a
        }
        a.messageText = Self.message(selections: selections, files: files)
        // The distinct reasons, the latest last; a burst against a deleted folder is one line, not twenty.
        a.informativeText = Self.list(reasons, named: files > 0)
        a.layout()
        let w = a.window
        if !w.isVisible { w.level = .floating; w.center() }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    @objc func close() {
        alert?.window.orderOut(nil)
        alert = nil; selections = 0; files = 0; reasons = []
    }

    /// Files are named one by one, so that the person knows which to save again: as many as a window holds, and how many more.
    static func list(_ reasons: [String], named: Bool) -> String {
        let most = named ? 20 : 5
        return ((reasons.count > most && named ? ["\(reasons.count - most) more, and:"] : []) + reasons.suffix(most)).joined(separator: "\n")
    }

    static func message(selections: Int, files: Int) -> String {
        if files == 0 { return selections == 1 ? "The selection was not saved." : "\(selections) selections were not saved." }
        if selections == 0 { return files == 1 ? "The file was not saved." : "\(files) files were not saved." }
        return "\(selections + files) selections and files were not saved."
    }
}
