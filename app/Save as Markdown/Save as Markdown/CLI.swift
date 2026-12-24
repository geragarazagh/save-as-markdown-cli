// The command line of Save as Markdown's CLI edition, the only way to set it: there is no window. Run as
// save-as-markdown-cli (a symlink to Save as Markdown.app/Contents/MacOS/Save as Markdown) or as the binary with a command:
//
//   save-as-markdown-cli status [--json]   version, Save To, the folder, Copy, the Safari extension's state, last update check
//   save-as-markdown-cli save-to [VALUE]   desktop | downloads | documents | none | a folder (the window's Save To)
//   save-as-markdown-cli copy [VALUE]      none | markdown | path | file (the window's Copy; file: the saved file itself)
//   save-as-markdown-cli safari-settings   opens Safari's settings at this extension (the window's «Safari Settings…»)
//   save-as-markdown-cli update            checks now and installs a found update silently (the window's Check for Updates…)
//   save-as-markdown-cli --version | --help
//
// Without a command the binary is the app itself (AppDelegate: register the Services helper, the update run, quit).
// Opus 5.5, 2026-12-09.

import AppKit
import SafariServices

private let cliName = "save-as-markdown-cli"
private let appName = "Save as Markdown"

/// The app bundle this binary sits in. From the kernel's path of the running executable (proc_pidpath), not Bundle.main
/// or argv[0]: run through the ~/.local/bin or Homebrew symlink, those name the symlink's folder (holdq-cli, measured
/// 2026-11-23: version 0), and the sandbox may not read the symlink to resolve it (measured 2026-12-09: version 0 again).
private let appBundle: Bundle = {
    var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let n = proc_pidpath(getpid(), &buf, UInt32(buf.count))
    let real = n > 0 ? URL(fileURLWithPath: String(cString: buf)) : (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
    return Bundle(url: real.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) ?? .main
}()
private let appID = "com.geragaraza.SaveAsMarkdown"
private var appVersion: String { appBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

private func fail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(1)
}

private func printJSON(_ obj: Any) -> Never {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else { fail("Could not encode JSON.") }
    print(text)
    exit(0)
}

/// True when this process was started as an app (Finder, `open`, launchd), not by a shell or a script: then it is not
/// a command line, and a command is refused, so that another app cannot set Save as Markdown through `open --args`.
private func answersForItself() -> Bool {
    typealias Lookup = @convention(c) (pid_t) -> pid_t
    let me = getpid()
    if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
        let r = unsafeBitCast(f, to: Lookup.self)(me)
        if r > 0 { return r == me }
    }
    return getppid() == 1
}

/// Runs the main run loop until `done` or the time is up; true when done.
private func wait(_ seconds: Double, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if done() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    return done()
}

private func others() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: appID)
        .filter { $0.processIdentifier != getpid() }
}

/// The Safari extension's state as Safari reports it: true, false, or nil when Safari did not answer.
private func extensionEnabled() -> Bool? {
    var state: Bool?, answered = false
    SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: extensionBundleIdentifier) { s, e in
        if let e, ProcessInfo.processInfo.environment["SAM_DEBUG"] != nil { FileHandle.standardError.write(Data("\(e)\n".utf8)) }
        DispatchQueue.main.async { state = s?.isEnabled; answered = true }
    }
    _ = wait(5) { answered }
    return state
}

/// Through a symlink this process's main bundle is the symlink's folder, and the Safari framework asks about the
/// extension of the main bundle (measured 2026-12-09: «safariExtension: unknown» and a sandbox_extension_issue_file
/// line through ~/.local/bin, «on» from the real path). So the binary runs itself again from its real path, argv kept.
private func reexecFromRealPath(_ rawArgs: [String]) {
    let real = appBundle.bundleURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(
        appBundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? appName)
    // The main bundle's identifier, not its URL: through a symlink its bundleURL is nil and bridging it traps.
    guard Bundle.main.bundleIdentifier != appID, appBundle.bundleIdentifier == appID,
          FileManager.default.isExecutableFile(atPath: real.path) else { return }
    var argv: [UnsafeMutablePointer<CChar>?] = rawArgs.map { strdup($0) } + [nil]
    execv(real.path, &argv)
}

func runCLI(_ rawArgs: [String]) -> Bool {
    if rawArgs.count > 1 { reexecFromRealPath(rawArgs) }
    let exe = appBundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? appName
    let named = URL(fileURLWithPath: rawArgs[0]).lastPathComponent != exe
    let rest = Array(rawArgs.dropFirst())
    let usage = """
    Usage: \(cliName) status [--json]       version, Save To, folder, Copy, Safari extension, last update check
           \(cliName) save-to [VALUE]       prints or sets where files go: desktop | downloads | documents | none | FOLDER
           \(cliName) copy [VALUE]          prints or sets what goes to the clipboard: none | markdown | path | file
           \(cliName) safari-settings       opens Safari's settings at the extension (turn it on, allow websites)
           \(cliName) update                checks for an update now and installs it silently
           \(cliName) --version | --help
    Saving is done from the right-click menu: «Save as Markdown» in Safari and in any app's selected text.
    """
    guard let cmd = rest.first else {
        if named || isatty(STDIN_FILENO) != 0 { print(usage); exit(0) }   // the binary of a downloaded image, run in a terminal: no app starts there
        return false
    }
    let tail = Array(rest.dropFirst())
    switch cmd {
    case "--help", "-h":
        print(usage); exit(0)
    case "--version", "-V":
        print("\(appName) \(appVersion)"); exit(0)
    case "status", "save-to", "copy", "safari-settings", "update":
        break
    default:
        // AppKit's own launch arguments (-NSDocumentRevisionsDebugMode and the like) reach a plain launch from Xcode.
        if named || cmd.hasPrefix("--") || !cmd.hasPrefix("-") { fail(usage) }
        return false
    }
    if answersForItself() {
        fail("\(cliName) runs from a terminal or script, not launched as an app.")
    }
    switch cmd {
    case "save-to":
        guard tail.count <= 1 else { fail(usage) }
        if let v = tail.first { setSaveTo(v) }
        print("saveTo: \(Settings.saveTo)")
        if let f = Settings.folder(Settings.saveTo) { print("folder: \(f)") }
        print("copy: \(Settings.effectiveCopy)")
        exit(0)
    case "copy":
        guard tail.count <= 1 else { fail(usage) }
        if let v = tail.first {
            guard ["none", "markdown", "path", "file"].contains(v) else { fail("copy takes none, markdown, path or file.") }
            if Settings.saveTo == "none" && v != "markdown" {
                fail("With save-to none the Markdown is the only result, so copy stays markdown; set save-to first.")
            }
            Settings.copy = v
        }
        print("copy: \(Settings.effectiveCopy)")
        exit(0)
    case "safari-settings":
        guard tail.isEmpty else { fail(usage) }
        var error: Error?, answered = false
        SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionBundleIdentifier) { e in
            DispatchQueue.main.async { error = e; answered = true }
        }
        guard wait(15, { answered }) else { fail("Safari did not answer.") }
        if let error { fail("Safari Settings didn’t open: \(error.localizedDescription)") }
        exit(0)
    case "update":
        guard tail.isEmpty else { fail(usage) }
        update()
    default:
        break
    }
    let json = tail == ["--json"]
    guard tail.isEmpty || json else { fail(usage) }
    let enabled = extensionEnabled()
    // Sparkle's own record, in the app's defaults (its sandbox container); read by id, since through a symlink this
    // process's main bundle is not the app's.
    let last = CFPreferencesCopyAppValue("SULastCheckTime" as CFString, appID as CFString) as? Date
    let iso = ISO8601DateFormatter()
    if json {
        printJSON([
            "version": appVersion,
            "saveTo": Settings.saveTo,
            "folder": Settings.folder(Settings.saveTo).map { $0 as Any } ?? NSNull(),
            "copy": Settings.effectiveCopy,
            "safariExtension": enabled.map { $0 ? "on" : "off" } ?? "unknown",
            "lastUpdateCheck": last.map { iso.string(from: $0) as Any } ?? NSNull(),
        ])
    }
    print("version: \(appVersion)")
    print("saveTo: \(Settings.saveTo)")
    print("folder: \(Settings.folder(Settings.saveTo) ?? "none")")
    print("copy: \(Settings.effectiveCopy)")
    print("safariExtension: \(enabled.map { $0 ? "on" : "off" } ?? "unknown")")
    print("lastUpdateCheck: \(last.map { iso.string(from: $0) } ?? "never")")
    exit(0)
}

/// The window's Save To: the three named folders, «Don’t Save», or a folder chosen in «Other…» (here: a path). The
/// extension and the helper may write only under the home and /Volumes, so a folder elsewhere is refused, as the window
/// refused it; a folder that is not there is refused too (the window's panel could only pick an existing one).
private func setSaveTo(_ v: String) {
    switch v {
    case "desktop", "downloads", "documents":
        Settings.saveTo = v
    case "none":
        Settings.saveTo = v
        // Copy is not touched: effectiveCopy gives the Markdown while there is no file, and the choice is back with it.
    default:
        // In the sandbox the home and the current folder this process sees are its container's, so «~» is the real
        // home (Settings.home) and a relative path is taken against the shell's PWD (measured 2026-12-09: «Downloads»
        // run in ~ became …/Containers/com.geragaraza.SaveAsMarkdown/Data/Downloads).
        var path = v
        if path == "~" || path.hasPrefix("~/") { path = Settings.home + path.dropFirst() }
        if !path.hasPrefix("/") {
            guard let pwd = ProcessInfo.processInfo.environment["PWD"], pwd.hasPrefix("/") else { fail("Give the folder as an absolute path.") }
            path = pwd + "/" + path
        }
        path = URL(fileURLWithPath: path).standardizedFileURL.path
        guard Settings.reachable(path) else {
            fail("“\(path)” is outside your home folder and outside /Volumes. Save as Markdown can save only there.")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            fail("“\(path)” is not a folder.")
        }
        // A copy setting of none or path is kept as the person left it, as the window did when leaving Don’t Save.
        Settings.saveTo = path
    }
}

/// The app is started (the plain launch that checks for updates) with a request file beside it, and its steps are read
/// from update.log as they come. The install replaces the bundle this process runs from, so the process that installs
/// is the started app, not this one; an installed update ends with the new version in the bundle on disk.
private func update() -> Never {
    guard let request = UpdateFiles.request, let log = UpdateFiles.log else { fail("The app group's folder is not reachable.") }
    // A plain launch already running (after a save) finishes first: a second one would not start.
    guard wait(90, { others().isEmpty }) else { fail("\(appName) is busy (an update run started by a save); try again in a minute.") }
    let before = appVersion
    try? FileManager.default.removeItem(at: log)
    guard FileManager.default.createFile(atPath: request.path, contents: Data()) else { fail("Could not write \(request.path).") }
    let c = NSWorkspace.OpenConfiguration()
    c.activates = false
    c.addsToRecentItems = false
    c.createsNewApplicationInstance = true   // this process is the app's binary too; Launch Services must start another
    var launchError: Error?, launched = false
    NSWorkspace.shared.openApplication(at: appBundle.bundleURL, configuration: c) { _, e in
        DispatchQueue.main.async { launchError = e; launched = true }
    }
    guard wait(20, { launched }) else { fail("\(appName) did not start.") }
    if let launchError { fail("\(appName) did not start: \(launchError.localizedDescription)") }
    var printed = 0, final: String?, installing: String?
    let answered = wait(600) {
        let lines = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        while printed < lines.count {
            let parts = lines[printed].split(separator: "\t", maxSplits: 1).map(String.init)
            printed += 1
            guard parts.count == 2 else { continue }
            print(parts[1])
            fflush(stdout)
            if parts[0] == "installing" { installing = parts[1] }
            if parts[0] != "progress" { final = parts[0] }
        }
        return final != nil
    }
    try? FileManager.default.removeItem(at: request)
    guard answered else { fail("No answer from the update check in 10 minutes.") }
    if final == "error" { try? FileManager.default.removeItem(at: log); exit(1) }
    guard installing != nil else { try? FileManager.default.removeItem(at: log); exit(0) }
    let plist = appBundle.bundleURL.appendingPathComponent("Contents/Info.plist")
    var now = before
    let updated = wait(180) {
        now = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String) ?? before
        return now != before
    }
    try? FileManager.default.removeItem(at: log)
    guard updated else { fail("The update did not finish in 3 minutes.") }
    print("Updated to \(now).")
    exit(0)
}
