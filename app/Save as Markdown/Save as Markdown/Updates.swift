// Updates through Sparkle (sparkle-project.org), silent: the CLI edition has no window to ask in, so a found update is
// downloaded and installed by itself. Nothing is ever shown. Opus 5.5, 2026-12-09 (holdq-cli's updates.swift, reshaped for
// an app that does not stay running).
//
// - When it runs: only inside a plain launch of the app (AppDelegate), which a save starts at most once a day
//   (Settings.startAppForUpdates), `save-as-markdown-cli update` starts on request, and Sparkle's own relaunch after an
//   install starts too. That run checks when the last check is an hour old or older (so the relaunch after an install
//   does not check again), then quits; a found update is installed first and the app relaunched, which quits at once.
// - The feed is the one in Info.plist (SUFeedURL): appcast.xml of the newest release of save-as-markdown-cli. Nothing
//   about the Mac is sent. SUAutomaticallyUpdate and SUAllowsAutomaticUpdates are on in Info.plist, never written to
//   the settings (the windowed edition shares the bundle id and its sandbox container, and must keep asking).
// - A background check downloads by itself and offers the install through updater(_:willInstallUpdateOnQuit:...),
//   where it goes in at once; a check asked by the CLI is a user-initiated one, every question answered «install».
// - Sandboxed, so Sparkle's sandbox recipe stays: Installer.xpc (SUEnableInstallerLauncherService) does the install
//   outside the sandbox. The feed and the image are EdDSA-signed (SUPublicEDKey): Sparkle opens no image that key did not
//   sign (to let a key be changed, it also takes one signed by the same Developer ID team).
// - The CLI hears a check it asked for through two files in the app group's container (update.request, update.log): a
//   sandboxed app's launch arguments and distributed notifications with a payload are not reliable across the sandbox,
//   and a file is.
// - Nothing is left behind: URLSessionConfiguration.default is swapped for the ephemeral one before Sparkle starts
//   (Sparkle's default keeps ~/Library/Caches/<id> and HTTPStorages/<id>), and its emptied working folders go at the
//   next launch (the family's updates.swift, where this was measured).

import AppKit
import Sparkle

extension URLSessionConfiguration {
    @objc fileprivate class func memoryOnly() -> URLSessionConfiguration { .ephemeral }
}

/// The files the CLI and the app share for a check the CLI asked for.
enum UpdateFiles {
    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Settings.suite)
    }
    static var request: URL? { folder?.appendingPathComponent("update.request") }
    static var log: URL? { folder?.appendingPathComponent("update.log") }

    /// One line per step: «state<TAB>message»; state is progress, current, installing or error.
    static func append(_ state: String, _ message: String) {
        guard let log else { return }
        let line = Data("\(state)\t\(message)\n".utf8)
        if let h = try? FileHandle(forWritingTo: log) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: log)
        }
    }
}

final class Updates: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    static let shared = Updates()
    private var updater: SPUUpdater!
    private var asked = false        // the CLI asked for this check and reads update.log
    private var found: String?       // the version this check found
    private var installing = false   // handed to Sparkle's installer: Sparkle ends the app, not us
    private var done: (() -> Void)?

    /// Checks when due or asked, then calls `finished` (unless an install takes the app down first).
    func runOnce(_ finished: @escaping () -> Void) {
        done = finished
        if let r = UpdateFiles.request, let d = (try? r.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            try? FileManager.default.removeItem(at: r)
            asked = abs(d.timeIntervalSinceNow) < 120
        }
        let c: AnyClass = URLSessionConfiguration.self
        if let a = class_getClassMethod(c, NSSelectorFromString("defaultSessionConfiguration")),
           let b = class_getClassMethod(c, #selector(URLSessionConfiguration.memoryOnly)) { method_exchangeImplementations(a, b) }
        Self.removeEmptyLeftovers()
        updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try updater.start() } catch {
            if asked { UpdateFiles.append("error", "Updates are off: \(error.localizedDescription)") }
            return finish()
        }
        let last = updater.lastUpdateCheckDate ?? .distantPast
        if asked {
            updater.checkForUpdates()
        } else if Date().timeIntervalSince(last) >= 3600 || last > Date() {
            updater.checkForUpdatesInBackground()
        } else {
            return finish()
        }
        // A cap, so a stuck check never leaves the app running; an install in progress is left to Sparkle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [weak self] in
            guard let self, !self.installing else { return }
            if self.asked { UpdateFiles.append("error", "No answer from the update check in 10 minutes.") }
            self.finish()
        }
    }

    private func finish() {
        let d = done; done = nil
        d?()
    }

    private static func removeEmptyLeftovers() {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first, let id = Bundle.main.bundleIdentifier else { return }
        let mine = caches.appendingPathComponent(id), sparkle = mine.appendingPathComponent("org.sparkle-project.Sparkle")
        let files = (fm.enumerator(at: sparkle, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? [])
            .contains { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        if !files { try? fm.removeItem(at: sparkle) }
        if (try? fm.contentsOfDirectory(atPath: mine.path))?.isEmpty == true { try? fm.removeItem(at: mine) }
    }

    private func reply(_ message: String, _ state: String) {
        if asked { UpdateFiles.append(state, message) }
    }

    // MARK: SPUUpdaterDelegate

    // A silently downloaded update would wait for the app to quit; it goes in now, and Sparkle relaunches the app.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                             immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        MainActor.assumeIsolated { installing = true }
        immediateInstallHandler()
        return true
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        MainActor.assumeIsolated {
            guard !installing else { return }
            finish()
        }
    }

    // MARK: SPUUserDriver: no interface

    nonisolated func show(_ request: SPUUpdatePermissionRequest) async -> SUUpdatePermissionResponse {
        SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false)
    }

    nonisolated func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        MainActor.assumeIsolated { reply("Checking for updates…", "progress") }
    }

    nonisolated func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState) async -> SPUUserUpdateChoice {
        if appcastItem.isInformationOnlyUpdate {
            await MainActor.run { reply("Save as Markdown \(appcastItem.displayVersionString) is only described, not downloadable.", "error") }
            return .dismiss
        }
        await MainActor.run {
            found = appcastItem.displayVersionString
            reply("Found Save as Markdown \(appcastItem.displayVersionString); downloading…", "progress")
        }
        return .install
    }

    nonisolated func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    nonisolated func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    nonisolated func showUpdateNotFoundWithError(_ error: any Error) async {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        // Sparkle also comes here when there is a newer one this Mac cannot run; its raw value: systemIsTooOld is 3.
        let tooOld = ((error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber)?.intValue == 3
        await MainActor.run { reply(tooOld ? "A newer Save as Markdown needs a newer macOS; Save as Markdown \(current) is the last for this one." : "Save as Markdown \(current) is the newest version.", "current") }
    }

    nonisolated func showUpdaterError(_ error: any Error) async {
        await MainActor.run { reply("Update failed: \(error.localizedDescription)", "error") }
    }

    nonisolated func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    nonisolated func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    nonisolated func showDownloadDidReceiveData(ofLength length: UInt64) {}
    nonisolated func showDownloadDidStartExtractingUpdate() {}
    nonisolated func showExtractionReceivedProgress(_ progress: Double) {}

    nonisolated func showReadyToInstallAndRelaunch() async -> SPUUserUpdateChoice {
        await MainActor.run {
            installing = true
            reply("Installing Save as Markdown \(found ?? "update")…", "installing")
        }
        return .install
    }

    nonisolated func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {}
    nonisolated func showUpdateInstalledAndRelaunched(_ relaunched: Bool) async {}
    nonisolated func showUpdateInFocus() {}
    nonisolated func dismissUpdateInstallation() {}
}
