// Save as Markdown, CLI edition: the windowed app (github.com/geragarazagh/save-as-markdown) with its window cut out.
// The function is whole and lives where it always lived: the Safari Web Extension (Contents/PlugIns) and the Services
// helper (Contents/Library/Services) do every save. The app itself has two jobs left:
// - run with a command (save-as-markdown-cli, CLI.swift): the window's settings as commands;
// - run with none (a save started it, `open`, a double click, Sparkle's relaunch after an install): register the
//   Services helper, check for an update when an hour has passed since the last check or the CLI asked for one,
//   install a found one silently (Updates.swift), and quit. No window, no Dock icon (LSUIElement), nothing left running.
// Opus 5.5, 2026-12-09 (from the windowed AppDelegate.swift of 2026-11-29).
import Cocoa

let extensionBundleIdentifier = "com.geragaraza.SaveAsMarkdown.Extension"

@main
enum Main {
    static func main() {
        // A command is answered and the process exits inside runCLI; false means a plain launch.
        if runCLI(CommandLine.arguments) { exit(0) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var helperDone = false, updatesDone = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.store.set(Date(), forKey: Settings.updateLaunchKey)   // this run counts as the day's start for updates
        registerHelper { [weak self] in self?.helperDone = true; self?.quitWhenDone() }
        Updates.shared.runOnce { [weak self] in self?.updatesDone = true; self?.quitWhenDone() }
        // The helper's launch answers in well under a second; if it never does, the app still does not stay.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.helperDone = true; self?.quitWhenDone() }
    }

    /// Quits once Services are refreshed and the update run is over; exit, since nothing needs terminate's teardown.
    private func quitWhenDone() {
        if helperDone && updatesDone { exit(0) }
    }

    /// The helper becomes a Services provider once Launch Services knows it, and Launch Services learns of a bundle when
    /// it is launched. LSRegisterURL would be the direct way, but in the sandbox it fails (-10819, measured 2026-11-29
    /// on a fresh macOS 27.2 user: no «Save as Markdown» in Services after the first launch; on the owner's Mac `build
    /// install` had run lsregister by hand, which hid it). So the helper is launched, told by the shared store that the
    /// launch is only for this (a sandboxed app's launch arguments are dropped: measured, the helper got none), quits
    /// at once, and Services are refreshed. Not from App Translocation (a quarantined app opened where it was not moved by
    /// Finder): that path is a temporary mount, and a provider registered there is gone with it.
    func registerHelper(_ then: @escaping () -> Void) {
        let app = Bundle.main.bundleURL
        guard !app.path.contains("/AppTranslocation/") else { return then() }
        let helper = app.appendingPathComponent("Contents/Library/Services/Save as Markdown Service.app")
        let c = NSWorkspace.OpenConfiguration()
        c.activates = false
        c.addsToRecentItems = false
        Settings.store.set(Date(), forKey: Settings.registerKey)
        NSWorkspace.shared.openApplication(at: helper, configuration: c) { _, _ in
            DispatchQueue.main.async { NSUpdateDynamicServices(); then() }
        }
    }
}
