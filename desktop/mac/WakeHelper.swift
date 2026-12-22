import AppKit
import AVFoundation
import Speech

@main
@MainActor
final class WakeHelper: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let helper = WakeHelper()
        app.delegate = helper
        app.run()
        withExtendedLifetime(helper) {}
    }

    let workspace = NSWorkspace.shared
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let label = NSMenuItem(title: "Juno Listener", action: nil, keyEquivalent: "")
    let pauseItem = NSMenuItem(title: "Pause until resumed", action: #selector(togglePause), keyEquivalent: "")
    var paused = false
    var sleeping = false
    var launching = false
    var requesting = false
    var lastStatus = ""
    var mainURL: URL {
        var url = Bundle.main.bundleURL
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url
    }
    var mainRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "app.opportunitydesk.voice")
            .contains { !$0.isTerminated && $0.bundleURL?.standardizedFileURL == mainURL.standardizedFileURL }
    }
    lazy var listener = WakeListener(onWake: { [weak self] in self?.launch() },
        onStatus: { [weak self] text in self?.status(text) })

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle(url: mainURL)?.bundleIdentifier == "app.opportunitydesk.voice" else {
            NSApp.terminate(nil); return
        }
        let menu = NSMenu()
        menu.addItem(label)
        menu.addItem(.separator())
        pauseItem.target = self
        menu.addItem(pauseItem)
        for (title, selector) in [("Check access and retry", #selector(retry)),
                                  ("Open Juno", #selector(openMain)),
                                  ("Quit Listener until next login", #selector(quit))] {
            let row = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            row.target = self
            menu.addItem(row)
        }
        item.menu = menu
        let center = workspace.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(self, selector: #selector(appChanged(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        refresh()
    }

    func status(_ text: String) {
        guard lastStatus != text else { return }
        lastStatus = text
        label.title = text
        item.button?.toolTip = "Juno Listener · " + text
        item.button?.image = NSImage(systemSymbolName: text.hasPrefix("Waiting") ? "mic.circle.fill" : "mic.slash.circle",
                                     accessibilityDescription: "Juno Listener · " + text)
        // Only operational state. Never log audio or speech transcripts.
        UserDefaults.standard.set(text, forKey: "listenerStatus")
    }

    @objc func appChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "app.opportunitydesk.voice" else { return }
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now()+1) { self.refresh() }
    }
    @objc func suspend() { sleeping = true; refresh() }
    @objc func resume() { sleeping = false; refresh() }
    @objc func togglePause() {
        paused.toggle()
        pauseItem.title = paused ? "Resume listening" : "Pause until resumed"
        refresh()
    }
    @objc func retry() { listener.disarm(); refresh() }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        listener.disarm()
        status("Stopped")
        workspace.notificationCenter.removeObserver(self)
    }
    func refresh() {
        let busy = mainRunning
        item.isVisible = !busy
        if busy || paused || sleeping || launching {
            listener.disarm()
            status(busy ? "Main app running" : launching ? "Opening Juno" : "Paused")
            return
        }
        guard !requesting else { return }
        let speech = SFSpeechRecognizer.authorizationStatus()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if speech == .notDetermined || mic == .notDetermined {
            requesting = true
            status("Waiting for microphone and speech access")
            Task {
                if mic == .notDetermined { _ = await AVCaptureDevice.requestAccess(for: .audio) }
                if speech == .notDetermined {
                    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                        SFSpeechRecognizer.requestAuthorization { _ in c.resume() }
                    }
                }
                requesting = false
                if SFSpeechRecognizer.authorizationStatus() == .notDetermined ||
                    AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    status("Access pending · Check access and retry")
                } else { refresh() }
            }
            return
        }
        guard speech == .authorized, mic == .authorized else {
            listener.disarm()
            status("Allow microphone and speech in Privacy & Security, then retry")
            return
        }
        listener.arm()
    }
    @objc func openMain() {
        workspace.openApplication(at: mainURL, configuration: .init()) { _, _ in }
    }
    func launch() {
        guard !paused, !sleeping, !launching, !mainRunning else { refresh(); return }
        launching = true
        refresh()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        workspace.open([URL(string:"juno-mac://listen")!], withApplicationAt: mainURL, configuration: config) { _, error in
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                self.launching = false
                if error != nil { self.status("Could not open Juno") }
                self.refresh()
            }
        }
    }
}
