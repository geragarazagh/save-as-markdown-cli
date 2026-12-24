// One writer for every door (the Safari extension, the Services helper) and the settings they share with the app's
// window, so all of them name, place and copy the same way: «YYYY-MM-DD HH-MM-SS Title.md» in the chosen folder,
// « (2)» appended when the name is taken, then the chosen copy to the clipboard. Opus 5.5, 2026-11-29.
// CLI edition (Opus 5.5, 2026-12-09): after a save, at most once a day, the app itself is started in the background for
// its silent update check (Settings.startAppForUpdates); the windowed edition has no such line.
import AppKit

/// The owner's settings («variant 1», 2026-11-29), kept in the app group so the app, the appex and the helper read one
/// store. Why the team prefix in the group: a Developer ID app (no provisioning profile) may use only team-prefixed
/// groups without macOS asking the person for access to another app's data.
enum Settings {
    static let suite = "4PWXU4KC48.com.geragaraza.SaveAsMarkdown"
    static var store: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }
    /// The time the app launched the helper only to have it registered (AppDelegate.registerHelper); not a setting.
    // nosemgrep (the name of a settings key, not a secret)
    static let registerKey = "registerLaunch"
    /// CLI edition: when a save last started the app for its update check (startAppForUpdates); not a setting.
    // nosemgrep (the name of a settings key, not a secret)
    static let updateLaunchKey = "updateLaunch"

    /// CLI edition. Nothing of the app runs in the background and it has no window to be opened, so its updater (Sparkle,
    /// which lives in the app because an install replaces the bundle it runs from) would never run. A save is the one
    /// moment the app is in use: after it, when a day has passed since the last time, the app is started the way Finder
    /// starts it (no window, no Dock icon: LSUIElement), checks, installs a found update silently and quits
    /// (AppDelegate). Called by the Services helper and the Safari extension; the app bundle is the nearest «.app»
    /// above the caller's own. A failed start is only skipped: the next save tries again a day later.
    static func startAppForUpdates() {
        let last = store.object(forKey: updateLaunchKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= 24 * 3600 || last > Date() else { return }
        var url = Bundle.main.bundleURL.deletingLastPathComponent()
        while url.path != "/" && url.pathExtension != "app" { url = url.deletingLastPathComponent() }
        guard url.pathExtension == "app", Bundle(url: url)?.bundleIdentifier == "com.geragaraza.SaveAsMarkdown",
              !url.path.contains("/AppTranslocation/") else { return }
        store.set(Date(), forKey: updateLaunchKey)
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        c.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: url, configuration: c) { _, _ in }
    }

    /// "desktop" | "downloads" | "documents" | "none" | an absolute folder path.
    static var saveTo: String {
        get { let s = store.string(forKey: "saveTo") ?? ""; return s.isEmpty ? "desktop" : s }
        set { store.set(newValue, forKey: "saveTo") }
    }
    /// "none" | "markdown" | "path" | "file", as the person set it; `effectiveCopy` is what a save does.
    static var copy: String {
        get { store.string(forKey: "copy") ?? "none" }
        set { store.set(newValue, forKey: "copy") }
    }
    /// At least one of file or copy must happen: with no file the Markdown is copied, and a path or the file needs a file.
    static var effectiveCopy: String {
        if saveTo == "none" { return "markdown" }
        return ["none", "markdown", "path", "file"].contains(copy) ? copy : "none"
    }

    /// In the sandbox NSHomeDirectory() is the container; the real home comes from the user database.
    static let home = String(cString: getpwuid(getuid())!.pointee.pw_dir)

    /// The folder a setting names, nil for «Don’t Save».
    static func folder(_ saveTo: String) -> String? {
        switch saveTo {
        case "none": return nil
        case "desktop": return home + "/Desktop"
        case "downloads": return home + "/Downloads"
        case "documents": return home + "/Documents"
        default: return saveTo
        }
    }

    /// The appex and the helper may write only under the home and /Volumes (their entitlements); a folder elsewhere
    /// would fail every save, so the window refuses it.
    static func reachable(_ path: String) -> Bool {
        let p = (path as NSString).standardizingPath
        return p == home || p.hasPrefix(home + "/") || p.hasPrefix("/Volumes/")
    }
}

enum MarkdownFile {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Every save goes through here: the file into the chosen folder (unless «Don’t Save»), then the chosen copy.
    /// Returns the file's path, nil when nothing was written. A missing or unwritable folder is an error, never a
    /// quiet save somewhere else: a file in a place the person did not choose is a file they do not find.
    @discardableResult
    static func deliver(title: String, md: String) throws -> String? {
        let done = deliver([(title, md)])
        if let error = done.errors.first { throw error }
        return done.paths.first
    }

    /// Several texts of one action (files picked together in Finder): each its own file, then one copy that holds them
    /// all, since of copies made one after another only the last would be left on the clipboard. Markdown is joined with
    /// a rule between the texts, paths stand one to a line, files are copied together as Finder copies them. A text
    /// that was not saved is an error here and is not copied.
    static func deliver(_ docs: [(title: String, md: String)]) -> (paths: [String], errors: [Error]) {
        var paths: [String] = [], copied: [(title: String, md: String)] = [], errors: [Error] = []
        let dir = Settings.folder(Settings.saveTo)
        for doc in docs {
            do {
                guard !doc.md.isEmpty else { throw Failure(message: "Nothing to save.") }
                if let dir { paths.append(try save(title: doc.title, md: doc.md, in: dir)) }
                copied.append(doc)
            } catch { errors.append(error) }
        }
        guard !copied.isEmpty else { return (paths, errors) }
        switch Settings.effectiveCopy {
        case "markdown": put(joined(copied))
        case "path": put(paths.joined(separator: "\n"))
        case "file": putFiles(paths)
        default: break
        }
        Settings.startAppForUpdates()
        return (paths, errors)
    }

    /// Of several texts each says whose it is: its file is named only outside, and the clipboard has no outside.
    static func joined(_ docs: [(title: String, md: String)]) -> String {
        guard docs.count > 1 else { return docs.first?.md ?? "" }
        return docs.map { "**\($0.title.replacingOccurrences(of: #"([\\*_`\[\]<])"#, with: "\\\\$1", options: .regularExpression))**\n\n" + $0.md.trimmingCharacters(in: .newlines) }
            .joined(separator: "\n\n---\n\n") + "\n"
    }

    /// A plain string, the one form every app pastes.
    static func put(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
    }

    /// The file itself, as Finder's Copy puts it (public.file-url through NSURL): Finder pastes the file, and a chat
    /// app or a mail window attaches it instead of pouring the whole page in as text. No plain-text twin of the path:
    /// apps that take text before files (Telegram, Notes, a terminal) would then paste the path, and the path is what
    /// «path» is for. Added 2026-12-09 (Opus 5.5) for the owner's chat app, which takes a pasted file as one chip.
    static func putFiles(_ paths: [String]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
    }

    static func save(title: String, md: String, in dir: String) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
            throw Failure(message: "The folder “\(dir)” does not exist.")
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let base = "\(dir)/\(f.string(from: Date()))" + { $0.isEmpty ? "" : " \($0)" }(fileName(title))
        // Created exclusively (O_EXCL), not checked and then written: two saves in one second with one title (the
        // extension and the helper, or the extension's requests on parallel threads) both found the name free and the
        // second overwrote the first (monkey 2026-11-29: 200 saves at once left 45 files). Not atomic any more: a
        // reader may see the file while it is written; what a full disk cut short is removed.
        let data = Data(md.utf8)
        var path = base + ".md", n = 2
        while true {
            do { try data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting); return path }
            catch let e as CocoaError where e.code == .fileWriteFileExists { path = "\(base) (\(n)).md"; n += 1 }
            catch let e as CocoaError where e.code == .fileWriteOutOfSpace {
                try? FileManager.default.removeItem(atPath: path)   // ours: created above, under a name that was free
                throw e
            }
        }
    }

    /// A title made safe for a file name, at most 80 characters and 200 bytes, cut at a word when one ends near the limit.
    static func fileName(_ title: String) -> String {
        let flat = title.components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t\"<>|?*\u{2028}\u{2029}")).joined(separator: " ")
        // Control characters out: NUL made the name invalid and the save failed, ESC or DEL stayed in it as invisible
        // bytes; and the direction overrides, which make a name read backwards («evil U+202E dm.exe.md»). Monkey 2026-11-29.
        let bidi: Set<UInt32> = [0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: flat.unicodeScalars.filter { $0.properties.generalCategory != .control && !bidi.contains($0.value) })
        var name = String(kept).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        // A leading dot would hide the file in Finder.
        while name.hasPrefix(".") { name.removeFirst() }
        if name.count > 80 {
            let cut = String(name.prefix(80))
            if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > 40 {
                name = String(cut[..<space])
            } else { name = cut }
        }
        // A name is limited in bytes, not characters: 80 family emoji, flags or letters with many accents ran past it and
        // the save failed («The file name is invalid», monkey 2026-11-29). 200 leaves room for the date, « (n)» and «.md».
        while name.utf8.count > 200 { name.removeLast() }
        return name.trimmingCharacters(in: .whitespaces)
    }
}
