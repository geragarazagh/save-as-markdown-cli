// Save as Markdown Service: a windowless helper inside Save as Markdown.app (Contents/Library/Services) that answers the
// «Save as Markdown» Services item. Why a helper: macOS starts a Services provider with an ordinary launch, the same as a
// double click (launchIsDefault true, no launch event; measured 2026-11-29 on macOS 27.2), so the app itself would show
// its window every time; LSBackgroundOnly has none. It leaves by itself when idle (SaveService.startIdleTimer: ten
// seconds after the last save; why exit and not terminate is written there). Opus 5.5, 2026-11-29.
import AppKit
final class Boot: NSObject, NSApplicationDelegate {
    let service = SaveService()
    func applicationWillFinishLaunching(_ n: Notification) { NSApp.servicesProvider = service }
    func applicationDidFinishLaunching(_ n: Notification) {
        // Launched by the app only so that Launch Services registers it (AppDelegate.registerHelper): nothing to do,
        // unless a Services request comes in the same moment (that save then sets its own stay). Any other launch is
        // a Services request's, which arrives at once, or a stray one, which leaves after its minute (SaveService.quitAt).
        if let asked = Settings.store.object(forKey: Settings.registerKey) as? Date, abs(asked.timeIntervalSinceNow) < 10 {
            Settings.store.removeObject(forKey: Settings.registerKey)
            service.stay(2)
        }
        service.startIdleTimer()
    }
}
let app = NSApplication.shared
let boot = Boot()
app.delegate = boot
app.run()
