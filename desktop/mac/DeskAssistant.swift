import AppKit
import ServiceManagement
import ApplicationServices
import AVFoundation
import EventKit
import LocalAuthentication
import QuartzCore
import Speech
import UniformTypeIdentifiers
import WebKit

enum LoginWake {
    static func setMainLogin(_ enabled: Bool) throws {
        let service = SMAppService.mainApp
        switch (enabled, service.status) {
        case (true, .enabled), (true, .requiresApproval), (false, .notRegistered): return
        case (true, _): try service.register()
        case (false, _): try service.unregister()
        }
    }
    static let id = "app.opportunitydesk.voice.wake"
    static var service: SMAppService { SMAppService.loginItem(identifier: id) }
    static var registered: Bool { service.status == .enabled || service.status == .requiresApproval }
    static func enable() throws {
        if !registered { try service.register() }
        if service.status == .enabled && NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/Juno Listener.app")
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error { NSLog("Juno Listener startup: %@", error.localizedDescription) }
            }
        }
    }
    static func disable() throws {
        if registered { try service.unregister() }
        for helper in NSRunningApplication.runningApplications(withBundleIdentifier: id) { helper.terminate() }
    }
}

final class DeskWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

final class VoicePanel: NSView {
    override func makeBackingLayer() -> CALayer {
        let layer = CAGradientLayer()
        layer.colors = [NSColor(srgbRed: 0.105, green: 0.09, blue: 0.15, alpha: 1).cgColor,
                        NSColor(srgbRed: 0.046, green: 0.043, blue: 0.075, alpha: 1).cgColor]
        layer.startPoint = CGPoint(x: 0, y: 1)
        layer.endPoint = CGPoint(x: 1, y: 0)
        return layer
    }
}

final class DeskSurface: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.043, green: 0.041, blue: 0.064, alpha: 1).setFill()
        dirtyRect.fill()
    }
}

final class AgendaDocument: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class DeskAssistant: NSObject, NSApplicationDelegate, NSWindowDelegate, AVSpeechSynthesizerDelegate, WKNavigationDelegate {
    fileprivate struct TaskCompletion: Codable {
        let id: String
        let title: String
    }

    private struct ScheduledJob: Codable {
        let id: UUID
        let due: Date
        let query: String
        var result: String?
        var started = false

        var title: String { query.isEmpty ? "Prepare plan brief" : "Research with Gemini" }
    }

    private let settings: UserDefaults
    private var audio = AVAudioEngine()
    private let speaker = AVSpeechSynthesizer()
    private let bilingual = BilingualVoice()
    private var utteranceID: ObjectIdentifier?
    private let events = EKEventStore()
    private let accountHost = PrivateSyncHost()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var turnID: UUID?
    private var task: SFSpeechRecognitionTask?
    private var installedTap = false
    private var timeout: Timer?
    private var silence: Timer?
    private var wake: DispatchWorkItem?
    private var backgroundVoice = false
    private var appOpeningRequest: UUID?
    private var selectedScreenContext: (text: String, expires: Date)?
    private var statusItem: NSStatusItem?
    private lazy var voiceIndicator = AssistantVoiceIndicator()
    private var canContinueVoice: Bool { active && (backgroundVoice || NSApp.isActive) }
    private var armWakeWork: DispatchWorkItem?
    private var wakeSuspended = false
    private lazy var wakeListener = WakeListener(onWake: { [weak self] in self?.wakeFromIdle() },
        onStatus: { [weak self] message in self?.setPhase(.standby, message) })
    private lazy var interruptListener = WakeListener(interruptOnly: true, onWake: { [weak self] in
        self?.interruptReply()
    }, onStatus: { _ in })
    private var interpretation: Task<Void, Never>?
    private var guestChat = false
    private var geminiChat = false
    private var geminiConversation: [GeminiAdvice.Exchange] = []
    private var active = false
    private var assistantSleeping = false
    private var availabilityActivity: NSObjectProtocol?
    private var requestingPermission = false
    private var calendarRequest: UUID?
    private var voiceTest = false
    private var temporaryVoiceTimer: Timer?
    private var transcript = ""
    private var pending: (String, Date)?
    private var ownerContext: LAContext?
    private var ownerRequest: UUID?
    private var enrollmentAttempts = 0
    private var ownerSamples: [[Double]]?
    private var enrollingGuest: String?
    private var enrollmentWaitingForFocus = false
    private var voiceCapture: VoiceCapture?
    private var verification: UUID?
    private var rejectedCommand: String?
    private var pendingFocus: (DeskPlan.Project?, Date)?
    private var pendingTaskCompletion: (task: DeskPlan.Project, expires: Date)?
    private var pendingClose: (app: NSRunningApplication, expires: Date, spoken: Bool)?
    private var pendingButtonPress: (app: NSRunningApplication, element: AXUIElement, label: String, expires: Date)?
    private var awaitingAppName = false
    private var projectLink: (URL, Date)?
    private var focusTimer: Timer?
    private var focusSession: (id: String, title: String, step: String, start: Date, file: URL?, task: DeskPlan.Project?)?
    private var flushingFocus = false
    private var runningShortcut = false
    private var timers: [Timer] = []
    private var jobsTimer: Timer?
    private var runningJob: UUID?
    private lazy var jobsButton = NSButton(title: "Scheduled jobs", target: self, action: #selector(showScheduledJobs))
    private lazy var geminiButton = NSButton(title: "Gemini setup", target: self, action: #selector(showGeminiSetup))
    private lazy var chatButton = NSButton(title: "Start chat", target: self, action: #selector(toggleGeminiChat))
    private let jobStatus = NSTextField(wrappingLabelWithString: "")
    private var window: NSWindow?
    private let orb = AssistantOrb()
    private let phaseLabel = NSTextField(labelWithString: AssistantPhase.standby.rawValue)
    private let phaseDot = NSImageView()
    private let status = NSTextField(wrappingLabelWithString: "Microphone off")
    private let heard = NSTextField(wrappingLabelWithString: "")
    private let agendaRows = NSStackView()
    private let agendaPermission = NSTextField(wrappingLabelWithString: "")
    private let priorityTitle = NSTextField(wrappingLabelWithString: "")
    private let priorityDetail = NSTextField(wrappingLabelWithString: "")
    private lazy var agendaRange = NSSegmentedControl(labels: ["Today", "Next 7 days"], trackingMode: .selectOne,
                                                     target: self, action: #selector(selectAgendaRange))
    private lazy var agendaCalendar = NSButton(title: "Connect Calendar", target: self, action: #selector(openAgendaCalendar))
    private lazy var focusNext = NSButton(title: "Start focus…", target: self, action: #selector(reviewNextFocus))
    private lazy var markDone = NSButton(title: "Mark done", target: self, action: #selector(markPriorityDone))
    private lazy var undoDone = NSButton(title: "Undo", target: self, action: #selector(undoDoneClicked))
    private let lastCompleted = NSTextField(wrappingLabelWithString: "")
    private lazy var completionRow = NSStackView(views: [lastCompleted, undoDone])
    private lazy var quietToggle = NSButton(checkboxWithTitle: "Quiet mode", target: self, action: #selector(toggleWorkspaceQuiet))
    private lazy var searchSuggestions: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.isHidden = true
        view.heightAnchor.constraint(equalToConstant: 72).isActive = true
        return view
    }()
    private let reply = NSTextView()
    private let desktopCommandField = NSTextField(string: "")
    private lazy var approveVoice = NSButton(title: "Review command and authenticate", target: self,
                                           action: #selector(approveRejectedCommand))
    private var availableUpdate: AppUpdate?
    private var scanningImage = false
    private var screenCaptureAfterReply = false
    private var screenSourceApp: NSRunningApplication?
    private var hackathonContextUntil: Date?
    private var hackathonName: String?
    private var hackathonDeadlineEvidence: String?
    private var proposedHackathonPrep: (draft: VoiceIntent.CalendarDraft, expires: Date)?
    private var screenPlanHotKey: ScreenPlanHotKey?
    private var quickControlsHotKey: ScreenPlanHotKey?
    private var selectedQuickAction: QuickAction?
    private var capturingPlan = false
    private var voicePlanDraft: String?
    private var pendingCalendarEvent: VoiceIntent.CalendarDraft?
    private var noteRequest: UUID?
    private var checkingUpdate = false
    private var nextUpdateCheck: TimeInterval = 0
    private let temporaryVoiceLabel = NSTextField(labelWithString: "Temporary session · Voice matching off")
    private let updateTitle = NSTextField(labelWithString: "")
    private let updateBanner = NSView()
    private lazy var listen = NSButton(title: "Start listening", target: self, action: #selector(toggleListening))
    private lazy var sleepButton = NSButton(title: "Sleep Juno", target: self, action: #selector(toggleAssistantSleep))
    private let railInk = NSColor(srgbRed: 0.065, green: 0.05, blue: 0.11, alpha: 1)
    private let railTint = NSColor(srgbRed: 0.79, green: 0.69, blue: 1, alpha: 1)

    init(settings: UserDefaults = .standard) {
        self.settings = settings
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        speaker.delegate = self
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(rememberScreenSource(_:)),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier { screenSourceApp = front }
        workspace.addObserver(self, selector: #selector(suspendWake), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(resumeWake), name: NSWorkspace.didWakeNotification, object: nil)
        buildWindow()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "Juno")
        let menu = NSMenu()
        for (title, action) in [("Open Juno", #selector(openFromMenu)), ("Away Mode…", #selector(showAwayMode)), ("Start listening", #selector(listenFromMenu)), ("Sleep Juno", #selector(sleepFromMenu))] {
            let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
            row.target = self
            menu.addItem(row)
        }
        menu.addItem(.separator())
        let manage = NSMenuItem(title: "Background Listener…", action: #selector(manageListener), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        let quitAll = NSMenuItem(title: "Quit Completely and Disable Listener", action: #selector(quitCompletely), keyEquivalent: "")
        quitAll.target = self
        menu.addItem(quitAll)
        menu.addItem(withTitle: "Quit Main App", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        NotificationCenter.default.addObserver(self, selector: #selector(calendarChanged(_:)),
                                               name: .EKEventStoreChanged, object: events)
        screenPlanHotKey = ScreenPlanHotKey { [weak self] in self?.captureScreenPlan() }
        quickControlsHotKey = ScreenPlanHotKey(quickControls: true) { [weak self] in self?.showQuickControls() }
        checkForUpdate()
        if settings.bool(forKey: "privateSyncEnabled") || awayEnabled { try? startPrivateSync() }
        monitorAway()
        refreshDashboard()
        updateJobs()
        updateAvailability()
        flushFocusLogs()
        if !settings.bool(forKey: "voiceSetupSeen") {
            settings.set(true, forKey: "voiceSetupSeen")
            showWindow()
            showSetup()
        }
        if settings.bool(forKey: "localWakeEnabled"), !active, !requestingPermission { requestWakeAccessIfNeeded() }
        scheduleWake()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if enrollmentWaitingForFocus {
            startEnrollmentIfFocused()
        }
        checkForUpdate()
        refreshDashboard()
        scheduleWake()
    }

    private func checkForUpdate() {
        guard !checkingUpdate, ProcessInfo.processInfo.systemUptime >= nextUpdateCheck,
              let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        checkingUpdate = true
        Task {
            defer { checkingUpdate = false }
            do {
                presentUpdate(try await AppUpdate.check(installed: installed))
                nextUpdateCheck = ProcessInfo.processInfo.systemUptime + 60 * 60
            } catch {
                nextUpdateCheck = ProcessInfo.processInfo.systemUptime + 5 * 60
            }
        }
    }

    private func presentUpdate(_ update: AppUpdate?) {
        availableUpdate = update
        updateTitle.stringValue = update.map { "Update available · \($0.version)" } ?? ""
        updateBanner.isHidden = update == nil
    }

    @objc private func downloadUpdate() {
        if let update = availableUpdate { NSWorkspace.shared.open(update.downloadURL) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let availabilityActivity { ProcessInfo.processInfo.endActivity(availabilityActivity) }
        accountHost.stop()
        wakeListener.disarm()
        interruptListener.disarm()
        armWakeWork?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if focusSession != nil { finishFocus(announce: false) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !backgroundVoice { showWindow() }
        scheduleWake()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.contains(where: DeskCommand.isVoiceURL) else { return }
        guard settings.bool(forKey: "vocalShortcutAllowed") else {
            showWindow()
            setReply("Enable the vocal shortcut in Voice setup, then try again.")
            return
        }
        wakeFromIdle()
    }

    @objc private func rememberScreenSource(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            screenSourceApp = app
        }
    }

    private func wakeFromIdle() {
        guard !active, !requestingPermission, verification == nil, NSApp.modalWindow == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier { screenSourceApp = front }
        armWakeWork?.cancel()
        wakeListener.disarm()
        buildWindow()
        backgroundVoice = true
        startListening(wakeResponse: true)
    }

    @objc private func manageListener() {
        let alert = NSAlert()
        alert.messageText = "Listen for Juno after quitting"
        alert.informativeText = "Juno Listener starts at login and uses on-device speech recognition while the main app is closed. Audio is not saved. Use the microphone menu to pause it. The main app has its own wake setting under Voice setup."
        alert.addButton(withTitle: LoginWake.registered ? "Disable Listener" : "Enable Listener at Login")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Login Items…")
        let result = alert.runModal()
        if result == .alertThirdButtonReturn { SMAppService.openSystemSettingsLoginItems(); return }
        guard result == .alertFirstButtonReturn else { return }
        do {
            if LoginWake.registered { try LoginWake.disable() }
            else {
                try LoginWake.enable()
                if LoginWake.service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            }
        } catch { NSAlert(error: error).runModal() }
    }

    @objc private func quitCompletely() {
        do { try LoginWake.disable(); NSApp.terminate(nil) }
        catch { NSAlert(error: error).runModal() }
    }

    @objc private func openFromMenu() { showWindow() }
    @objc private func listenFromMenu() { wakeFromIdle() }
    @objc private func sleepFromMenu() { sleepAssistant() }

    func applicationDidResignActive(_ notification: Notification) {
        if active && !backgroundVoice && !requestingPermission { stop("Microphone off · window inactive") }
        else { scheduleWake() }
    }

    func windowWillClose(_ notification: Notification) {
        wakeListener.disarm()
        stop("Microphone off")
    }
    func windowDidMiniaturize(_ notification: Notification) { stop("Microphone off · window minimized") }
    func windowDidBecomeKey(_ notification: Notification) { scheduleWake() }
    func applicationDidHide(_ notification: Notification) {
        wakeListener.disarm()
        stop("Microphone off · app hidden")
    }
    func applicationDidUnhide(_ notification: Notification) { scheduleWake() }

    @objc private func suspendWake() {
        wakeSuspended = true
        wakeListener.disarm()
        stop("Microphone off · Mac asleep")
    }

    @objc private func resumeWake() {
        wakeSuspended = false
        scheduleWake()
        updateJobs()
    }

    private func scheduleWake() {
        armWakeWork?.cancel()
        guard settings.bool(forKey: "localWakeEnabled") else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.active, !self.requestingPermission, !self.scanningImage, !self.enrollmentWaitingForFocus,
                  self.utteranceID == nil,
                  self.verification == nil, !self.wakeSuspended, NSApp.modalWindow == nil else { return }
            self.wakeListener.arm()
        }
        armWakeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func verifyWindow(snapshot: String? = nil, phase: AssistantPhase = .standby) -> Bool {
        buildWindow()
        guard let window, let content = window.contentView, window.title == "Juno", listen.title == "Start listening" else {
            return false
        }
        for voicePhase in AssistantPhase.allCases {
            setPhase(voicePhase, "Voice state check")
            guard phaseLabel.stringValue == voicePhase.rawValue else { return false }
        }
        setPhase(phase, phase == .standby ? "Microphone off" : "Voice state preview")
        if let snapshot {
            content.layoutSubtreeIfNeeded()
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return false }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
            do { try png.write(to: URL(fileURLWithPath: snapshot)) } catch { return false }
        }
        return true
    }

    func verifyCloseRouting() -> Bool {
        // Exercise the actual speech and typed paths without quitting any application.
        runTurn("Close Chrome")
        let target = pendingClose?.app
        guard !scanningImage, !screenCaptureAfterReply,
              target?.bundleIdentifier == "com.google.Chrome" || reply.string.contains("running app") ||
              reply.string.contains("more than one matching app") else { return false }
        desktopCommandField.stringValue = "Cancel"
        runTypedDesktopCommand()
        guard pendingClose == nil else { return false }
        desktopCommandField.stringValue = "Confirm close"
        runTypedDesktopCommand()
        return reply.string.contains("No current request") && target?.isTerminated != true
    }

    func verifyTaskCompletion() -> Bool {
        settings.set("First test task\nSecond test task", forKey: "workList")
        refreshDashboard()
        guard markDone.isEnabled else { return false }
        runTurn("What's my plan?")
        guard reply.string.contains("First test task"), reply.string.contains("Second test task") else { return false }
        handle(DeskCommand.parse("I completed this task"))
        guard pendingTaskCompletion?.task.title == "First test task", taskCompletions.isEmpty else { return false }
        runTurn("Yes, mark that task as complete")
        guard priorityTitle.stringValue == "Second test task", taskCompletions.last?.title == "First test task" else { return false }
        undoDoneClicked()
        guard priorityTitle.stringValue == "First test task", taskCompletions.isEmpty else { return false }
        markPriorityDone()
        return priorityTitle.stringValue == "Second test task" && taskCompletions.last?.title == "First test task"
    }

    func verifyScheduledJobs() -> Bool {
        let now = Date()
        scheduledJobs = [ScheduledJob(id: UUID(), due: now.addingTimeInterval(-30), query: ""),
                         ScheduledJob(id: UUID(), due: now.addingTimeInterval(600), query: "")]
        updateJobs()
        defer { jobsTimer?.invalidate() }
        sleepAssistant()
        return scheduledJobs.first?.result?.contains("Second test task") == true &&
            scheduledJobs.last?.result == nil && jobsTimer != nil &&
            phaseLabel.stringValue == "Sleeping" && sleepButton.title == "Wake Juno"
    }

    private func buildWindow() {
        guard window == nil else { return }
        let frame = NSRect(x: 0, y: 0, width: 1150, height: 720)
        let window = DeskWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Juno"
        window.contentMinSize = NSSize(width: 900, height: 595)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        let root = DeskSurface(frame: frame)
        let sidebar = VoicePanel()
        sidebar.wantsLayer = true
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(sidebar)
        let title = NSTextField(labelWithString: "Juno")
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        title.textColor = .white
        let brandIcon = NSImageView(image: NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: nil) ?? NSImage())
        brandIcon.contentTintColor = railTint
        brandIcon.symbolConfiguration = .init(pointSize: 24, weight: .medium)
        let brand = NSStackView(views: [brandIcon, title])
        brand.alignment = .centerY
        brand.spacing = 9
        status.textColor = railTint
        status.font = .systemFont(ofSize: 13, weight: .medium)
        status.setAccessibilityLabel("Microphone status")
        listen.imagePosition = .imageLeading
        listen.isBordered = false
        listen.wantsLayer = true
        listen.layer?.cornerRadius = 12
        listen.layer?.backgroundColor = railTint.cgColor
        listen.heightAnchor.constraint(equalToConstant: 44).isActive = true
        setListenButton(active: false)
        let plan = NSButton(title: "Start my day", target: self, action: #selector(showToday))
        plan.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
        plan.imagePosition = .imageLeading
        let progress = NSButton(title: "Focus progress", target: self, action: #selector(showFocusProgress))
        progress.image = NSImage(systemSymbolName: "chart.bar", accessibilityDescription: nil)
        progress.imagePosition = .imageLeading
        let work = NSButton(title: "Work list", target: self, action: #selector(openWorkList))
        work.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
        work.imagePosition = .imageLeading
        let notes = NSButton(title: "Memory", target: self, action: #selector(openVoiceNotes))
        notes.toolTip = "Open your saved personal notes"
        notes.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)
        notes.imagePosition = .imageLeading
        let scan = NSButton(title: "Scan image", target: self, action: #selector(scanImage))
        scan.image = NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil)
        scan.imagePosition = .imageLeading
        let pastePost = NSButton(title: "Paste a post", target: self, action: #selector(pasteHackathonPost))
        pastePost.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        pastePost.imagePosition = .imageLeading
        let beforeEvent = NSButton(title: "Plan before an event", target: self, action: #selector(planBeforeEvent))
        beforeEvent.image = NSImage(systemSymbolName: "calendar.badge.clock", accessibilityDescription: nil)
        beforeEvent.imagePosition = .imageLeading
        let workload = NSButton(title: "Workload manager", target: self, action: #selector(showWorkload))
        workload.image = NSImage(systemSymbolName: "list.bullet.rectangle", accessibilityDescription: nil)
        workload.imagePosition = .imageLeading
        let capture = NSButton(title: "Plan from screen", target: self, action: #selector(captureScreenPlan))
        capture.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        capture.imagePosition = .imageLeading
        capture.toolTip = "Option–P"
        let attach = NSButton(title: "Connect phone", target: self, action: #selector(attachPlan))
        attach.image = NSImage(systemSymbolName: "iphone", accessibilityDescription: nil)
        attach.imagePosition = .imageLeading
        let freefall = NSButton(title: "Desktop voice control", target: self, action: #selector(openFreefall))
        freefall.image = NSImage(systemSymbolName: "cursorarrow.rays", accessibilityDescription: nil)
        freefall.toolTip = "Open Juno Desktop Control for push-to-talk and Mac app control."
        jobsButton.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)
        geminiButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        sleepButton.image = NSImage(systemSymbolName: "moon", accessibilityDescription: nil)
        sleepButton.imagePosition = .imageLeading
        sleepButton.isBordered = false
        sleepButton.alignment = .left
        sleepButton.font = .systemFont(ofSize: 13, weight: .medium)
        sleepButton.contentTintColor = railTint
        sleepButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
        for item in [progress, work, notes, workload, capture, pastePost, scan, attach, jobsButton, geminiButton, freefall] {
            item.isBordered = false
            item.contentTintColor = railTint
            item.alignment = .left
            item.imagePosition = .imageLeading
            item.attributedTitle = NSAttributedString(string: item.title, attributes: [
                .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 13, weight: .medium)
            ])
            item.heightAnchor.constraint(greaterThanOrEqualToConstant: 27).isActive = true
        }
        jobStatus.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        jobStatus.textColor = .secondaryLabelColor
        jobStatus.maximumNumberOfLines = 2
        func section(_ name: String) -> NSTextField {
            let label = NSTextField(labelWithString: name)
            label.font = .systemFont(ofSize: 10, weight: .semibold)
            label.textColor = .secondaryLabelColor
            return label
        }
        let planning = section("WORKSPACE")
        let automation = section("AUTOMATION")
        let tools = section("CAPTURE & DEVICES")
        let rail = NSStackView(views: [brand, listen, sleepButton, planning, workload, notes, work, progress,
                                      automation, freefall, jobsButton, jobStatus, geminiButton,
                                      tools, capture, pastePost, scan, attach])
        rail.orientation = .vertical
        rail.alignment = .leading
        rail.spacing = 3
        rail.setCustomSpacing(16, after: brand)
        rail.setCustomSpacing(10, after: sleepButton)
        rail.setCustomSpacing(10, after: progress)
        rail.setCustomSpacing(10, after: geminiButton)
        rail.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(rail)

        let responseTitle = NSTextField(labelWithString: "Assistant")
        responseTitle.font = .systemFont(ofSize: 25, weight: .semibold)
        let stage = AssistantStage()
        stage.wantsLayer = true
        phaseDot.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
        phaseDot.symbolConfiguration = .init(pointSize: 8, weight: .medium)
        let phaseLine = NSStackView(views: [phaseDot, phaseLabel])
        phaseLine.alignment = .centerY
        phaseLine.spacing = 8
        let phase = NSStackView(views: [orb, phaseLine, status])
        phase.orientation = .vertical
        phase.alignment = .centerX
        phase.spacing = 4
        phaseLabel.font = .monospacedSystemFont(ofSize: 16, weight: .semibold)
        phaseLabel.alignment = .center
        status.alignment = .center
        status.maximumNumberOfLines = 2
        phase.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(phase)
        phase.setCustomSpacing(0, after: orb)
        setPhase(.standby, "Microphone off")
        let responseArea = NSScrollView()
        responseArea.borderType = .noBorder
        responseArea.hasVerticalScroller = true
        responseArea.autohidesScrollers = true
        responseArea.drawsBackground = true
        responseArea.backgroundColor = NSColor(srgbRed: 0.066, green: 0.06, blue: 0.10, alpha: 1)
        responseArea.wantsLayer = true
        responseArea.layer?.cornerRadius = 14
        responseArea.layer?.borderWidth = 1
        responseArea.layer?.borderColor = railTint.withAlphaComponent(0.13).cgColor
        reply.isEditable = false
        reply.isSelectable = true
        reply.drawsBackground = false
        reply.isRichText = false
        reply.textContainerInset = NSSize(width: 13, height: 14)
        reply.isVerticallyResizable = true
        reply.isHorizontallyResizable = false
        reply.autoresizingMask = [.width]
        reply.textContainer?.widthTracksTextView = true
        reply.setAccessibilityLabel("Assistant response")
        responseArea.documentView = reply

        heard.textColor = .secondaryLabelColor
        heard.font = .systemFont(ofSize: 13)
        heard.maximumNumberOfLines = 3
        heard.isHidden = true
        let setup = NSButton(title: "Voice setup", target: self, action: #selector(showSetup))
        let help = NSButton(title: "Quick controls", target: self, action: #selector(showQuickControls))
        help.toolTip = "Option–Space"
        help.keyEquivalent = " "
        help.keyEquivalentModifierMask = .option
        for item in [setup, help] {
            item.isBordered = false
            item.attributedTitle = NSAttributedString(string: item.title, attributes: [
                .foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
            ])
            item.heightAnchor.constraint(equalToConstant: 32).isActive = true
            item.widthAnchor.constraint(greaterThanOrEqualToConstant: 74).isActive = true
        }
        let top = NSStackView(views: [responseTitle, NSView(), setup, help])
        top.alignment = .centerY
        top.spacing = 8
        updateTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        let download = NSButton(title: "Download update", target: self, action: #selector(downloadUpdate))
        let updateRow = NSStackView(views: [updateTitle, NSView(), download])
        updateRow.alignment = .centerY
        updateRow.spacing = 8
        updateRow.translatesAutoresizingMaskIntoConstraints = false
        updateBanner.addSubview(updateRow)
        updateBanner.wantsLayer = true
        updateBanner.layer?.cornerRadius = 11
        updateBanner.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        updateBanner.isHidden = availableUpdate == nil
        approveVoice.isHidden = true
        temporaryVoiceLabel.isHidden = true
        temporaryVoiceLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        let responseHeader = NSTextField(labelWithString: "Conversation")
        responseHeader.font = .systemFont(ofSize: 15, weight: .semibold)
        quietToggle.state = quietMode ? .on : .off
        chatButton.toolTip = "Start a Gemini conversation. Your saved plans and notes stay in Juno."
        let conversationBar = NSStackView(views: [responseHeader, NSView(), chatButton, quietToggle])
        conversationBar.alignment = .centerY
        desktopCommandField.placeholderString = "Type a task, reminder or question…"
        desktopCommandField.setAccessibilityLabel("Message to Juno")
        desktopCommandField.target = self
        desktopCommandField.action = #selector(runTypedDesktopCommand)
        desktopCommandField.font = .systemFont(ofSize: 14)
        let send = NSButton(title: "Send", target: self, action: #selector(runTypedDesktopCommand))
        send.bezelStyle = .rounded
        send.contentTintColor = railTint
        send.widthAnchor.constraint(equalToConstant: 58).isActive = true
        let composer = NSStackView(views: [desktopCommandField, send])
        composer.alignment = .centerY
        composer.spacing = 8
        let workspace = NSStackView(views: [top, updateBanner, temporaryVoiceLabel, stage, conversationBar,
                                          heard, approveVoice, responseArea, searchSuggestions, composer])
        workspace.orientation = .vertical
        workspace.alignment = .leading
        workspace.spacing = 12
        workspace.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(workspace)
        let dashboard = makeDashboard(beforeEvent: beforeEvent, morning: plan)
        root.addSubview(dashboard)
        let preferredStageHeight = stage.heightAnchor.constraint(equalToConstant: 235)
        preferredStageHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 206),
            rail.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
            rail.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -16),
            rail.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 30),
            listen.widthAnchor.constraint(equalTo: rail.widthAnchor),
            workspace.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: 20),
            workspace.trailingAnchor.constraint(equalTo: dashboard.leadingAnchor, constant: -18),
            workspace.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            workspace.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -24),
            dashboard.widthAnchor.constraint(equalToConstant: 288),
            dashboard.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            dashboard.topAnchor.constraint(equalTo: workspace.topAnchor),
            dashboard.bottomAnchor.constraint(equalTo: workspace.bottomAnchor),
            top.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            conversationBar.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            composer.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            jobStatus.widthAnchor.constraint(equalTo: rail.widthAnchor),
            stage.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            stage.heightAnchor.constraint(greaterThanOrEqualToConstant: 205),
            preferredStageHeight,
            phase.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            phase.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            phase.widthAnchor.constraint(equalTo: stage.widthAnchor, constant: -40),
            status.widthAnchor.constraint(lessThanOrEqualTo: phase.widthAnchor),
            orb.widthAnchor.constraint(equalTo: phase.widthAnchor),
            orb.heightAnchor.constraint(equalToConstant: 150),
            updateBanner.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            updateRow.topAnchor.constraint(equalTo: updateBanner.topAnchor, constant: 8),
            updateRow.bottomAnchor.constraint(equalTo: updateBanner.bottomAnchor, constant: -8),
            updateRow.leadingAnchor.constraint(equalTo: updateBanner.leadingAnchor, constant: 12),
            updateRow.trailingAnchor.constraint(equalTo: updateBanner.trailingAnchor, constant: -12),
            heard.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            responseArea.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            searchSuggestions.widthAnchor.constraint(equalTo: workspace.widthAnchor),
            responseArea.heightAnchor.constraint(greaterThanOrEqualToConstant: 90)
        ])
        window.contentView = root
        window.initialFirstResponder = listen
        window.center()
        self.window = window
        setReply("Try “What’s my plan?”, “Open Calculator”, or “Schedule a job”.")
        refreshDashboard()
        refreshJobStatus()
    }

    private func makeDashboard(beforeEvent: NSButton, morning: NSButton) -> NSView {
        let panel = NSView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 18
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = railTint.withAlphaComponent(0.18).cgColor
        panel.layer?.backgroundColor = NSColor(srgbRed: 0.078, green: 0.069, blue: 0.115, alpha: 1).cgColor

        func heading(_ title: String, size: CGFloat) -> NSTextField {
            let field = NSTextField(labelWithString: title)
            field.font = .systemFont(ofSize: size, weight: .semibold)
            return field
        }
        let title = heading("Schedule", size: 21)
        let priorityHeading = heading("Next priority", size: 15)
        priorityTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        priorityTitle.textColor = railTint
        priorityTitle.maximumNumberOfLines = 3
        priorityDetail.font = .systemFont(ofSize: 12)
        priorityDetail.textColor = .secondaryLabelColor
        priorityDetail.maximumNumberOfLines = 3
        agendaPermission.font = .systemFont(ofSize: 12)
        agendaPermission.textColor = .secondaryLabelColor
        agendaRange.selectedSegment = 0
        agendaRange.setAccessibilityLabel("Schedule range")
        agendaRange.segmentDistribution = .fillEqually

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let document = AgendaDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        agendaRows.orientation = .vertical
        agendaRows.alignment = .leading
        agendaRows.spacing = 8
        agendaRows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(agendaRows)
        agendaRows.setContentHuggingPriority(.required, for: .vertical)

        let divider = NSBox()
        divider.boxType = .separator
        morning.title = "Today’s briefing"
        for button in [morning, beforeEvent, agendaCalendar, focusNext, markDone, undoDone] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
        }
        let taskButtons = NSStackView(views: [focusNext, markDone])
        taskButtons.distribution = .fillEqually
        taskButtons.spacing = 6
        lastCompleted.font = .systemFont(ofSize: 11, weight: .medium)
        lastCompleted.textColor = .secondaryLabelColor
        lastCompleted.maximumNumberOfLines = 2
        completionRow.alignment = .centerY
        undoDone.setContentCompressionResistancePriority(.required, for: .horizontal)
        undoDone.setAccessibilityLabel("Undo last task completion")
        let column = NSStackView(views: [title, agendaRange, agendaPermission, agendaCalendar, scroll, divider,
                                         priorityHeading, priorityTitle, priorityDetail, taskButtons,
                                         completionRow, beforeEvent, morning])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 8
        column.setCustomSpacing(13, after: title)
        column.setCustomSpacing(14, after: divider)
        column.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 15),
            column.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -15),
            column.topAnchor.constraint(equalTo: panel.topAnchor, constant: 15),
            column.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -15),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 75),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            agendaRows.topAnchor.constraint(equalTo: document.topAnchor, constant: 4),
            agendaRows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
            agendaRows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            agendaRows.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -12)
        ])
        for view in [agendaRange, agendaPermission, agendaCalendar, scroll, divider, priorityTitle,
                     priorityDetail, taskButtons, completionRow, beforeEvent, morning] {
            view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        return panel
    }

    @objc private func selectAgendaRange() { refreshDashboard() }
    @objc nonisolated private func calendarChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.refreshDashboard() }
    }
    @objc private func openAgendaCalendar() { showSchedule(week: agendaRange.selectedSegment == 1, listEvents: true) }
    @objc private func toggleWorkspaceQuiet() { setQuietMode(quietToggle.state == .on) }
    @objc private func markPriorityDone() {
        guard let task = completionTarget() else { return }
        completeTask(task, aloud: false)
    }
    @objc private func undoDoneClicked() { undoTaskCompletion(aloud: false) }

    private var taskCompletions: [TaskCompletion] {
        get {
            guard let data = settings.data(forKey: "taskCompletions") else { return [] }
            return (try? JSONDecoder().decode([TaskCompletion].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { settings.set(data, forKey: "taskCompletions") }
        }
    }

    private func completionTarget(_ name: String = "") -> DeskPlan.Project? {
        let ready = workload().ready
        if name.isEmpty {
            if let session = focusSession { return session.task }
            return ready.first
        }
        let exact = ready.filter { $0.title.caseInsensitiveCompare(name) == .orderedSame }
        if !exact.isEmpty { return exact.count == 1 ? exact.first : nil }
        let partial = ready.filter { $0.title.localizedCaseInsensitiveContains(name) }
        return partial.count == 1 ? partial.first : nil
    }

    private func completeTask(_ task: DeskPlan.Project, aloud: Bool) {
        pendingTaskCompletion = nil
        let id = task.completionID
        var history = taskCompletions
        let respond = aloud ? say : setReply
        guard !history.contains(where: { $0.id == id }) else {
            respond("“\(task.title)” is already marked done.")
            return
        }
        history.append(.init(id: id, title: task.title))
        taskCompletions = history
        refreshDashboard()
        let next = workload().ready.first.map { " Next up is \($0.title)." } ?? ""
        respond("Marked “\(task.title)” done." + next)
    }

    private func undoTaskCompletion(aloud: Bool) {
        pendingTaskCompletion = nil
        var history = taskCompletions
        let respond = aloud ? say : setReply
        guard let task = history.popLast() else { respond("There’s no task completion to undo."); return }
        taskCompletions = history
        refreshDashboard()
        respond("Undid completion for “\(task.title)”.")
    }

    @objc private func reviewNextFocus() {
        if focusSession != nil { finishFocus(); return }
        guard let next = workload().ready.first else { refreshDashboard(); return }
        stop("Microphone off")
        let review = NSAlert()
        review.messageText = "Start a 25-minute focus session?"
        review.informativeText = next.instruction
        review.addButton(withTitle: "Start focus")
        review.addButton(withTitle: "Cancel")
        guard review.runModal() == .alertFirstButtonReturn, focusSession == nil else { return }
        pendingFocus = (next, Date().addingTimeInterval(75))
        confirmFocus()
    }

    private func refreshDashboard() {
        guard window != nil else { return }
        let now = Date()
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let week = agendaRange.selectedSegment == 1
        guard let end = calendar.date(byAdding: .day, value: week ? 7 : 1, to: today) else { return }
        let plan = sharedPlan()
        let queue = workload(shared: plan, now: now)
        let priority = queue.ready.first
        priorityTitle.stringValue = focusSession?.title ?? priority?.title ?? "No tasks ready"
        if let session = focusSession {
            let finish = session.start.addingTimeInterval(25 * 60)
            priorityDetail.stringValue = "Focusing until " + DateFormatter.localizedString(from: finish, dateStyle: .none, timeStyle: .short)
        } else if let priority {
            priorityDetail.stringValue = priority.cutoff.map {
                "Due " + DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short)
            } ?? priority.step
        } else {
            priorityDetail.stringValue = "Add a task in Work list."
        }
        priorityDetail.isHidden = priorityDetail.stringValue.isEmpty
        focusNext.title = focusSession == nil ? "Start focus…" : "Finish focus"
        focusNext.isEnabled = priority != nil || focusSession != nil
        let history = taskCompletions
        let displayedTask = focusSession == nil ? priority : focusSession?.task
        markDone.isEnabled = displayedTask.map { task in !history.contains { $0.id == task.completionID } } ?? false
        if let last = history.last { lastCompleted.stringValue = "Done · " + last.title }
        completionRow.isHidden = history.isEmpty

        let readable = hasReadableCalendar
        agendaPermission.stringValue = "Connect Apple Calendar to include meetings and other events."
        agendaPermission.isHidden = readable
        agendaCalendar.isHidden = readable
        let meetings = readable ? calendarEvents(from: today, to: end).filter { $0.endDate > now } : []
        var items = meetings.map { event in
            (date: max(event.startDate, today), title: event.title.flatMap { $0.isEmpty ? nil : $0 } ?? "Calendar event",
             label: event.isAllDay ? "All day" : DateFormatter.localizedString(from: event.startDate, dateStyle: .none, timeStyle: .short),
             icon: "calendar")
        }
        for block in plan?.openFocus ?? [] {
            guard let interval = block.interval, interval.end > now, interval.start < end else { continue }
            // Calendar can already contain the matching tracked focus block.
            if meetings.contains(where: { $0.startDate == interval.start && $0.endDate == interval.end
                && $0.title == block.title + " · " + block.step }) { continue }
            items.append((max(interval.start, today), block.title,
                          DateFormatter.localizedString(from: interval.start, dateStyle: .none, timeStyle: .short) + " · Focus",
                          "timer"))
        }
        for task in queue.ready {
            guard let due = task.cutoff, due >= now, due < end else { continue }
            items.append((due, task.title, DateFormatter.localizedString(from: due, dateStyle: .none, timeStyle: .short) + " · Due", "flag"))
        }
        items.sort { ($0.date, $0.title) < ($1.date, $1.title) }
        for view in agendaRows.arrangedSubviews { view.removeFromSuperview() }

        func add(_ view: NSView) {
            agendaRows.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: agendaRows.widthAnchor).isActive = true
        }
        if items.isEmpty {
            let label = NSTextField(wrappingLabelWithString: readable
                ? (week ? "Nothing scheduled in the next seven days." : "Nothing else scheduled today.")
                : "No upcoming tasks or focus blocks in this range.")
            label.font = .systemFont(ofSize: 13)
            label.textColor = .secondaryLabelColor
            add(label)
        }
        var lastDay: Date?
        for item in items.prefix(100) {
            let day = calendar.startOfDay(for: item.date)
            if day != lastDay {
                let date = NSTextField(labelWithString: DateFormatter.localizedString(from: day, dateStyle: .full, timeStyle: .none))
                date.font = .systemFont(ofSize: 11, weight: .semibold)
                date.textColor = .secondaryLabelColor
                add(date)
                lastDay = day
            }
            let title = NSTextField(wrappingLabelWithString: item.title)
            title.font = .systemFont(ofSize: 13, weight: .medium)
            title.maximumNumberOfLines = 3
            let time = NSTextField(labelWithString: item.label)
            time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            time.textColor = railTint
            let labels = NSStackView(views: [time, title])
            labels.orientation = .vertical
            labels.alignment = .leading
            labels.spacing = 2
            let icon = NSImageView(image: NSImage(systemSymbolName: item.icon, accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = railTint
            icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
            let row = NSStackView(views: [icon, labels])
            row.alignment = .top
            row.spacing = 8
            add(row)
            title.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        }
        if items.count > 100 {
            add(NSTextField(wrappingLabelWithString: "Showing the first 100 items."))
        }
    }

    private func setPhase(_ phase: AssistantPhase, _ detail: String) {
        orb.setPhase(phase)
        if backgroundVoice && active && phase != .standby && window?.isVisible != true {
            voiceIndicator.show(phase)
        } else {
            voiceIndicator.hide()
        }
        let symbol: String
        switch phase {
        case .listening: symbol = "mic.fill"
        case .thinking: symbol = "brain"
        case .speaking: symbol = "speaker.wave.2.fill"
        default: symbol = "waveform.circle"
        }
        statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Juno · \(phase.rawValue)")
        statusItem?.button?.toolTip = "Juno · \(phase.rawValue) · \(detail)"
        phaseLabel.stringValue = assistantSleeping && phase == .standby ? "Sleeping" : phase.rawValue
        phaseLabel.textColor = phase.color
        phaseDot.contentTintColor = phase.color
        if phase == .standby, detail == "Microphone off",
           !settings.bool(forKey: "localWakeEnabled"), !settings.bool(forKey: "vocalShortcutAllowed") {
            status.stringValue = "Wake by name is off · Voice setup"
        } else {
            status.stringValue = detail
        }
    }

    private func setListenButton(active: Bool) {
        let label = active ? "Stop listening" : "Start listening"
        listen.attributedTitle = NSAttributedString(string: label, attributes: [
            .foregroundColor: railInk, .font: NSFont.systemFont(ofSize: 14, weight: .semibold)
        ])
        listen.image = NSImage(systemSymbolName: active ? "stop.circle" : "mic", accessibilityDescription: nil)
        listen.contentTintColor = railInk
        listen.setAccessibilityLabel(label)
    }

    private func showWindow() {
        buildWindow()
        voiceIndicator.hide()
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggleListening() {
        if active { stop("Microphone off") } else { startListening() }
    }

    @objc private func openFreefall() {
        guard AppNavigation.application(named: "freefall") != nil else {
            setReply("Install Juno Desktop Control.app to use desktop voice control.")
            return
        }
        handle(.openApp("freefall"))
    }

    @objc private func toggleAssistantSleep() {
        if assistantSleeping { startListening() } else { sleepAssistant() }
    }

    private func sleepAssistant() {
        assistantSleeping = true
        sleepButton.title = "Wake Juno"
        sleepButton.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)
        stop("Conversation paused")
        setReply("Juno is sleeping. Use Wake Juno or say “Juno” if wake by name is enabled.")
    }

    @objc private func changeAvailability(_ sender: NSButton) {
        settings.set(sender.state == .on, forKey: "keepMacAvailable")
        updateAvailability()
    }

    private func updateAvailability() {
        if awayEnabled || settings.bool(forKey: "keepMacAvailable") {
            if availabilityActivity == nil {
                availabilityActivity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled],
                                                                             reason: "Keep Juno available")
            }
        } else if let availabilityActivity {
            ProcessInfo.processInfo.endActivity(availabilityActivity)
            self.availabilityActivity = nil
        }
    }

    private enum QuickAction: Int, CaseIterable {
        case listen, desktopVoiceControl, readScreen, planBeforeEvent, week, workList, commands, quietMode

        var title: String {
            switch self {
            case .listen: return "Start listening"
            case .desktopVoiceControl: return "Desktop voice control"
            case .readScreen: return "Read part of the screen"
            case .planBeforeEvent: return "Plan before an event"
            case .week: return "Show week schedule"
            case .workList: return "Open work list"
            case .commands: return "Show voice commands"
            case .quietMode: return "Toggle quiet mode"
            }
        }
    }

    @objc private func showQuickControls() {
        guard NSApp.modalWindow == nil, !requestingPermission, !scanningImage else { return }
        stop("Microphone off")
        wakeListener.disarm()
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier { screenSourceApp = front }
        NSApp.activate(ignoringOtherApps: true)
        let menu = NSAlert()
        menu.messageText = "What would you like to do?"
        let buttons = QuickAction.allCases.map { action in
            let label = action == .quietMode ? (quietMode ? "Turn off quiet mode" : "Turn on quiet mode") : action.title
            let button = NSButton(title: label, target: self, action: #selector(chooseQuickAction(_:)))
            button.tag = action.rawValue
            button.widthAnchor.constraint(equalToConstant: 230).isActive = true
            return button
        }
        let choices = NSStackView(views: buttons)
        choices.orientation = .vertical
        choices.alignment = .centerX
        choices.spacing = 6
        choices.frame = NSRect(x: 0, y: 0, width: 250, height: choices.fittingSize.height)
        menu.accessoryView = choices
        menu.addButton(withTitle: "Close").keyEquivalent = "\u{1b}"
        selectedQuickAction = nil
        menu.runModal()
        let action = selectedQuickAction
        selectedQuickAction = nil
        defer { scheduleWake() }
        guard let action else { return }
        switch action {
        case .listen: wakeFromIdle()
        case .desktopVoiceControl: openFreefall()
        case .readScreen: captureScreenPlan()
        case .planBeforeEvent: planBeforeEvent()
        case .week: showWindow(); showWeekSchedule()
        case .workList: showWindow(); openWorkList()
        case .commands: showWindow(); showHelp()
        case .quietMode: setQuietMode(!quietMode)
        }
    }

    @objc private func chooseQuickAction(_ sender: NSButton) {
        selectedQuickAction = QuickAction(rawValue: sender.tag)
        NSApp.stopModal()
    }

    private var quietMode: Bool { settings.bool(forKey: "quietReplies") }

    private func setQuietMode(_ enabled: Bool) {
        settings.set(enabled, forKey: "quietReplies")
        quietToggle.state = enabled ? .on : .off
        say(enabled ? "Quiet mode is on. Replies will appear here." : "Quiet mode is off. I’ll speak replies again.")
    }

    private func scrollPage(up: Bool, inJuno: Bool) {
        if inJuno {
            if up { reply.pageUp(nil) } else { reply.pageDown(nil) }
            if active { beginTurn() }
            return
        }
        guard let app = screenSourceApp, !app.isTerminated else {
            say("Open the app you want to scroll, then wake Juno. Say scroll down in Juno to scroll this reply.")
            return
        }
        guard AXIsProcessTrusted(),
              let press = AppNavigation.pageKey(up: up, down: true),
              let release = AppNavigation.pageKey(up: up, down: false) else {
            say("To scroll another app, allow Juno under Privacy & Security → Accessibility.")
            return
        }
        let pid = app.processIdentifier
        stop("Microphone off · scrolling another app")
        guard app.activate(options: []) else { setReply("I couldn’t bring that app to the front."); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                self?.setReply("I couldn’t focus the app to scroll it.")
                return
            }
            press.postToPid(pid)
            release.postToPid(pid)
        }
    }

    @objc private func runTypedDesktopCommand() {
        let words = desktopCommandField.stringValue
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let command = DeskCommand.parse(words)
        desktopCommandField.stringValue = ""
        if command != .confirmButtonPress { pendingButtonPress = nil }
        if command != .confirmClose { pendingClose = nil }
        if showRequestedView(words) { return }
        if handleMemory(words, aloud: false) { return }
        if let enable = GeminiAdvice.chatToggle(words) {
            setGeminiChat(enable, aloud: false)
            return
        }
        if let question = GeminiAdvice.question(in: words) {
            askGemini(question, aloud: false)
            return
        }
        switch command {
        case .pressButton(let label): previewButtonPress(label)
        case .confirmButtonPress: confirmButtonPress()
        case .openApp, .scroll, .closeApp, .confirmClose: handle(command)
        case .remember, .findNotes, .readNotes, .notes, .today, .week, .sharedPlan: handle(command)
        case .workload: setReply(workload().brief)
        case .scheduledJobs: showScheduledJobs()
        case .web(let query): askGemini(query, web: true, aloud: false)
        case .cancel: setReply("Cancelled.")
        case .unknown where geminiChat: askGemini(words, aloud: false, chat: true)
        default: setReply("Try “What’s my plan?” or “Remember this: I study best after lunch.” Select Start chat to talk through an idea.")
        }
    }

    @objc private func toggleGeminiChat() {
        setGeminiChat(!geminiChat, aloud: active)
        if geminiChat, !active { window?.makeFirstResponder(desktopCommandField) }
    }

    private func setGeminiChat(_ enable: Bool, aloud: Bool, hindi: Bool = false) {
        let respond: (String) -> Void = aloud ? say : setReply
        guard !enable || GeminiAdvice.key() != nil else {
            respond("Open Gemini setup to connect your API key.")
            return
        }
        interpretation?.cancel()
        interpretation = nil
        geminiChat = enable
        geminiConversation.removeAll()
        refreshGeminiChatButton()
        if enable && hindi {
            respond("हाँ, बोलो। चैट के मैसेज जेमिनी को जाते हैं। तुम्हारे सेव किए हुए प्लान और नोट्स यहीं रहते हैं।")
            return
        }
        respond(enable ? "I’m listening. Chat messages go to Gemini. Your saved plans and notes stay here."
                       : "Chat ended. I’m still here for your plans and tasks.")
    }

    private func refreshGeminiChatButton() {
        chatButton.title = geminiChat ? "End chat" : "Start chat"
        desktopCommandField.placeholderString = geminiChat ? "Talk with Juno…" : "Type a task, reminder or question…"
    }

    private var scheduledJobs: [ScheduledJob] {
        get {
            guard let data = settings.data(forKey: "scheduledJobs") else { return [] }
            return (try? JSONDecoder().decode([ScheduledJob].self, from: data)) ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { settings.set(data, forKey: "scheduledJobs") }
        }
    }

    private func refreshJobStatus() {
        let jobs = scheduledJobs
        jobStatus.stringValue = runningJob != nil ? "Job running" :
            jobs.filter { $0.result == nil }.isEmpty ? "No jobs queued" : "\(jobs.filter { $0.result == nil }.count) queued"
    }

    @objc private func showScheduledJobs() {
        if active { stop("Microphone off") }
        let jobs = scheduledJobs
        let summary = jobs.suffix(5).reversed().map { job in
            let when = DateFormatter.localizedString(from: job.due, dateStyle: .medium, timeStyle: .short)
            return job.title + " · " + when + "\n" + (job.result ?? (job.started ? "Running" : "Queued"))
        }.joined(separator: "\n\n")
        let alert = NSAlert()
        alert.messageText = "Scheduled jobs"
        alert.informativeText = summary.isEmpty ? "Queue a plan brief or Gemini research for later." : String(summary.prefix(1_800))
        let keepAwake = NSButton(checkboxWithTitle: "Keep this Mac available while Juno is open", target: self,
                                action: #selector(changeAvailability(_:)))
        keepAwake.state = settings.bool(forKey: "keepMacAvailable") ? .on : .off
        keepAwake.toolTip = "Prevents idle system sleep. The display can still turn off."
        if awayEnabled {
            keepAwake.state = .on
            keepAwake.isEnabled = false
            keepAwake.title = "Kept awake by Away Mode"
        }
        keepAwake.sizeToFit()
        alert.accessoryView = keepAwake
        alert.addButton(withTitle: "Schedule a job")
        alert.addButton(withTitle: "Close")
        if let latest = jobs.last(where: { !$0.started && $0.result == nil }) {
            alert.addButton(withTitle: "Cancel latest queued job")
            let choice = alert.runModal()
            if choice == .alertThirdButtonReturn {
                scheduledJobs = scheduledJobs.filter { $0.id != latest.id || $0.started }
                updateJobs()
                return
            }
            guard choice == .alertFirstButtonReturn else { return }
        } else {
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        let form = NSAlert()
        form.messageText = "Schedule a job"
        form.informativeText = "Juno runs the job while it is open and the Mac is awake. Jobs due during sleep run after wake. Research sends your question to Gemini at the scheduled time."
        let time = NSDatePicker()
        time.datePickerElements = [.yearMonthDay, .hourMinute]
        time.dateValue = Date().addingTimeInterval(3600)
        time.setAccessibilityLabel("Job start time")
        let query = NSTextField(string: "")
        query.placeholderString = "Gemini research question (optional)"
        query.setAccessibilityLabel("Gemini research question")
        let jobLabel = NSTextField(labelWithString: "Leave the question blank to prepare a plan brief.")
        jobLabel.font = .systemFont(ofSize: 12)
        let fields = NSStackView(views: [time, query, jobLabel])
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 9
        fields.translatesAutoresizingMaskIntoConstraints = false
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 355, height: 88))
        box.addSubview(fields)
        NSLayoutConstraint.activate([
            fields.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            fields.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            fields.topAnchor.constraint(equalTo: box.topAnchor),
            query.widthAnchor.constraint(equalTo: fields.widthAnchor)
        ])
        form.accessoryView = box
        form.addButton(withTitle: "Schedule")
        form.addButton(withTitle: "Cancel")
        guard form.runModal() == .alertFirstButtonReturn else { return }
        let search = query.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard time.dateValue > Date() else { setReply("Choose a future time for this job."); return }
        guard search.utf16.count <= 2_000 else { setReply("Keep the research question under 2,000 characters."); return }
        guard search.isEmpty || GeminiAdvice.key() != nil else {
            setReply("Connect Gemini before scheduling research.")
            return
        }
        var queue = scheduledJobs
        guard queue.filter({ $0.result == nil }).count < 20 else { setReply("There are already 20 jobs queued."); return }
        let savedResultIDs = Set(queue.filter { $0.result != nil }.suffix(20).map(\.id))
        queue.removeAll { $0.result != nil && !savedResultIDs.contains($0.id) }
        let newJob = ScheduledJob(id: UUID(), due: time.dateValue, query: search)
        queue.append(newJob)
        scheduledJobs = queue
        setReply(newJob.title + " is queued for " +
            DateFormatter.localizedString(from: newJob.due, dateStyle: .medium, timeStyle: .short) + ".")
        updateJobs()
    }

    private func updateJobs() {
        jobsTimer?.invalidate()
        jobsTimer = nil
        refreshJobStatus()
        guard runningJob == nil else { return }
        var queue = scheduledJobs
        for index in queue.indices where queue[index].started && queue[index].result == nil {
            queue[index].result = "Interrupted before a result was saved. Schedule it again to retry."
        }
        scheduledJobs = queue
        guard let next = queue.indices.filter({ queue[$0].result == nil }).min(by: { queue[$0].due < queue[$1].due }) else {
            refreshJobStatus()
            return
        }
        let job = queue[next]
        if job.due > Date() {
            let timer = Timer(fire: job.due, interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.updateJobs() }
            }
            RunLoop.main.add(timer, forMode: .common)
            jobsTimer = timer
            return
        }
        queue[next].started = true
        scheduledJobs = queue
        if job.query.isEmpty {
            queue[next].result = workload().brief
            scheduledJobs = queue
            updateJobs()
            return
        }
        runningJob = job.id
        refreshJobStatus()
        Task {
            let result: String
            if let key = GeminiAdvice.key(),
               let research = try? await GeminiAdvice.search(job.query, key: key) {
                let links = research.sources.prefix(4).map(\.uri).joined(separator: "\n")
                result = research.answer + (links.isEmpty ? "" : "\n\n" + links)
            } else {
                result = "Gemini could not complete this research. Check the connection and schedule it again."
            }
            var latest = scheduledJobs
            if let index = latest.firstIndex(where: { $0.id == job.id }) {
                latest[index].result = String(result.prefix(6_000))
                scheduledJobs = latest
            }
            runningJob = nil
            updateJobs()
        }
    }

    private func previewButtonPress(_ instruction: String) {
        var label = instruction
        var app = screenSourceApp
        if let separator = instruction.range(of: " in ", options: [.caseInsensitive, .backwards]) {
            let requestedApp = instruction[separator.upperBound...].trimmingCharacters(in: .whitespaces)
            let matches = NSWorkspace.shared.runningApplications.filter {
                $0.localizedName?.caseInsensitiveCompare(requestedApp) == .orderedSame
            }
            if let match = matches.first, matches.count == 1 {
                app = match
                label = instruction[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: #"(?i)\s+button$"#, with: "", options: .regularExpression)
            }
        }
        guard let app, !app.isTerminated, let name = app.localizedName,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            say("Open the app with that button, then wake Juno.")
            return
        }
        guard AXIsProcessTrusted() else {
            say("Allow Juno in Privacy & Security, under Accessibility, to press buttons in other apps.")
            return
        }
        guard let button = AppNavigation.button(named: label, in: app.processIdentifier) else {
            say("I couldn’t find a unique enabled button named “\(label)” in \(name). Check that its window is open and try the full label.")
            return
        }
        pendingButtonPress = (app, button, label, Date().addingTimeInterval(45))
        say("Press “\(label)” in \(name)? Say “Confirm button press” or “Cancel.”")
    }

    private func confirmButtonPress() {
        guard let request = pendingButtonPress, Date() < request.expires else {
            pendingButtonPress = nil
            say("Ask me to press a button first.")
            return
        }
        pendingButtonPress = nil
        let perform = {
            guard Date() < request.expires, !request.app.isTerminated, AXIsProcessTrusted(),
                  let button = AppNavigation.button(named: request.label, in: request.app.processIdentifier),
                  CFEqual(button, request.element) else {
                self.say("The button is no longer available. Ask me to find it again.")
                return
            }
            let pressed = AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
            let reply = pressed ? "Pressed “\(request.label)”." : "I couldn’t press “\(request.label)”."
            if NSApp.isActive { self.say(reply) } else { self.setReply(reply) }
        }
        if settings.bool(forKey: "anyVoiceEnabled") || temporaryVoiceTimer != nil || !OwnerVoice.enabled {
            requireOwner("confirm the button press in \(request.app.localizedName ?? "the target app")", perform)
        } else {
            perform()
        }
    }

    @objc private func showHelp() {
        setReply("Try “Start my day”, “Start focus”, “Continue my portfolio”, or “Find notes about registration”. Say “Stop listening” to end.")
    }

    @objc private func attachPlan() {
        stop("Microphone off")
        let attached = settings.string(forKey: "sharedPlan")
        let alert = NSAlert()
        alert.messageText = "Connect phone"
        let instructions = "On Android, open Desk settings → Connect phone / laptop. Export the handoff JSON to a location both devices can open, then select that file here."
        alert.informativeText = attached.map { "Linked file: \(URL(fileURLWithPath: $0).lastPathComponent)\n\n" + instructions }
            ?? instructions
        alert.addButton(withTitle: attached == nil ? "Choose shared plan" : "Change shared plan")
        if attached != nil {
            alert.addButton(withTitle: "Share Mac work list")
            alert.addButton(withTitle: "Disconnect")
            alert.addButton(withTitle: "Transfer name and voice")
        }
        alert.addButton(withTitle: "Private account sync")
        alert.addButton(withTitle: "Cancel")
        let choice = alert.runModal()
        let accountButton = attached == nil ? NSApplication.ModalResponse.alertSecondButtonReturn.rawValue
            : NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 2
        if choice.rawValue == accountButton { showPrivateSync(); return }
        if attached != nil && choice == .alertSecondButtonReturn {
            shareMacPlan(settings.string(forKey: "workList") ?? "")
            return
        }
        if attached != nil && choice == .alertThirdButtonReturn {
            settings.removeObject(forKey: "sharedPlan")
            setReply("Shared plan disconnected.")
            return
        }
        if let attached, choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1 {
            showProfileTransfer(URL(fileURLWithPath: attached))
            return
        }
        guard choice == .alertFirstButtonReturn else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose an Juno handoff exported from Android."
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let plan = try DeskPlan.read(url)
            settings.set(url.path, forKey: "sharedPlan")
            setReply(plan.nextAction(now: Date(), calendar: .current) ?? "Plan attached. Ask me to review your progress.")
        } catch {
            setReply("The selected file couldn’t be read as an Juno handoff.")
        }
    }

    private var awayEnabled: Bool { settings.bool(forKey: "awayMode") }
    private var awayTimer: Timer?

    private func monitorAway() {
        awayTimer?.invalidate()
        awayTimer = nil
        guard awayEnabled else { return }
        awayTimer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.awayEnabled, !self.accountHost.running else { return }
                try? self.startPrivateSync()
            }
        }
        RunLoop.main.add(awayTimer!, forMode: .common)
    }

    private func setAway(_ enabled: Bool, restoreLAN: Bool = true) {
        if enabled { settings.set(settings.bool(forKey: "privateSyncEnabled"), forKey: "beforeAwaySync") }
        settings.set(enabled, forKey: "awayMode")
        let sync = enabled || (restoreLAN && settings.bool(forKey: "beforeAwaySync"))
        settings.set(sync, forKey: "privateSyncEnabled")
        accountHost.stop()
        updateAvailability()
        monitorAway()
        if sync { try? startPrivateSync() }
    }

    @objc private func showAwayMode() {
        let alert = NSAlert()
        let address = accountHost.code()?.components(separatedBy: "|").dropFirst().first
        alert.messageText = !awayEnabled ? "Away Mode" : (address == nil ? "Away Mode · connecting" : "Away Mode · ready")
        let route = awayEnabled ? (address.map { "Mac address: " + $0 + ". On Android open Remote laptop → Use Away Mode." } ?? "Waiting for Tailscale. Check that it is connected. Juno retries automatically.") : "Switch private sync to Tailscale only. Leave Tailscale connected on both devices."
        alert.informativeText = route + "\n\nKeeps the system awake while Juno runs, even on battery. Leave the lid open and connect power. The display can turn off. Screen control also needs Screen Sharing."
        let login = NSButton(checkboxWithTitle: "Start Juno at login", target: nil, action: nil)
        let registered = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
        login.state = registered ? .on : .off
        login.sizeToFit()
        alert.accessoryView = login
        alert.addButton(withTitle: awayEnabled ? "Turn off Away Mode" : "Turn on Away Mode")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Refresh / save login setting")
        let choice = alert.runModal()
        guard choice != .alertSecondButtonReturn else { return }
        if choice == .alertFirstButtonReturn { setAway(!awayEnabled) }
        do {
            try LoginWake.setMainLogin(login.state == .on)
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { NSAlert(error: error).runModal() }
        if awayEnabled {
            Task {
                for _ in 0..<20 where self.accountHost.code() == nil { try? await Task.sleep(nanoseconds: 200_000_000) }
                if self.awayEnabled { self.showAwayMode() }
            }
        }
    }

    private func startPrivateSync() throws {
        try accountHost.start(away: awayEnabled)
        try DeskPlan.publishWorkList(settings.string(forKey: "workList") ?? "", to: accountHost.macFile)
        settings.set(true, forKey: "privateSyncEnabled")
    }

    private func showPrivateSync() {
        let alert = NSAlert()
        alert.messageText = "Private account sync"
        if let code = accountHost.code() {
            alert.informativeText = "On Android, open Connect phone / laptop → Private account sync and paste this pairing code. Keep Juno open and connect both devices to the same private network."
            let field = NSTextField(string: code)
            field.isEditable = false
            field.isSelectable = true
            field.frame.size.width = 420
            alert.accessoryView = field
            alert.addButton(withTitle: "Copy pairing code")
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Stop private sync")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
            case .alertThirdButtonReturn:
                if awayEnabled { setAway(false, restoreLAN: false) }
                settings.set(false, forKey: "privateSyncEnabled")
                accountHost.stop()
                setReply("Private account sync stopped.")
            default: break
            }
        } else {
            alert.informativeText = "Run your Juno account on this Mac. The Android app can automatically sync work lists, goals, opportunities and focus progress on the same private network. Gemini, mood check-ins, voice data and notes are outside account sync."
            alert.addButton(withTitle: "Start private sync")
            alert.addButton(withTitle: "Cancel")
            if settings.bool(forKey: "privateSyncEnabled") { alert.addButton(withTitle: "Stop private sync") }
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    try startPrivateSync()
                    let host = accountHost
                    Task {
                        for _ in 0..<20 {
                            if host.code() != nil {
                                if NSApp.isActive && self.window?.isVisible == true { self.showPrivateSync() }
                                else { self.setReply("Private sync is running. Open Connect phone to copy your pairing code.") }
                                return
                            }
                            if !host.running { break }
                            try? await Task.sleep(nanoseconds: 250_000_000)
                        }
                        self.setReply("Couldn’t start private sync. Check that Python 3 is installed and the Mac is on a private network.")
                    }
                } catch {
                    accountHost.stop()
                    setReply("Couldn’t start private sync.")
                }
            case .alertThirdButtonReturn:
                if awayEnabled { setAway(false, restoreLAN: false) }
                settings.set(false, forKey: "privateSyncEnabled")
                accountHost.stop()
                setReply("Private account sync stopped.")
            default: break
            }
        }
    }

    private func showProfileTransfer(_ file: URL) {
        let name = settings.string(forKey: "preferredName") ?? ""
        let alert = NSAlert()
        alert.messageText = "Transfer name and voice"
        alert.informativeText = "Share your enrolled profile with the other device using an encrypted copy in your linked plan. Enter the transfer code on the receiving device."
        alert.addButton(withTitle: "Use transfer code")
        alert.addButton(withTitle: "Cancel")
        if OwnerVoice.enabled && !name.isEmpty { alert.addButton(withTitle: "Share my profile") }
        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn { enterProfileCode(file) }
        if choice == .alertThirdButtonReturn {
            requireOwner("share your voice profile with your phone") {
                Task {
                    do {
                        let code = try await Task.detached(priority: .userInitiated) {
                            let transfer = try SharedProfile(name: name, embeddings: OwnerVoice.load()).seal()
                            try DeskPlan.publishProfile(transfer.encoded, to: file)
                            return transfer.code
                        }.value
                        let result = NSAlert()
                        result.messageText = "Your transfer code"
                        result.informativeText = "On Android, open Desk settings → Connect phone / laptop → Transfer name and voice → Use transfer code."
                        let field = NSTextField(labelWithString: code)
                        field.font = .monospacedSystemFont(ofSize: 16, weight: .medium)
                        field.isSelectable = true
                        field.sizeToFit()
                        result.accessoryView = field
                        result.addButton(withTitle: "Done")
                        result.runModal()
                    } catch {
                        self.setReply("Couldn’t share your profile. Check your name, enrollment, and linked file.")
                    }
                }
            }
        }
    }

    private func enterProfileCode(_ file: URL) {
        guard OwnerVoice.installed else {
            setReply("Run Install Voice Matching from the Mac download first. Then reopen Transfer name and voice.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Use transfer code"
        alert.informativeText = "Enter the code shown on Android. This replaces any name and voice enrollment on this Mac."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Transfer code"
        field.setAccessibilityLabel("Transfer code")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Use profile")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let code = field.stringValue
        requireOwner("use the transferred voice profile") {
            Task {
                do {
                    let profile = try await Task.detached(priority: .userInitiated) {
                        guard let encoded = try DeskPlan.read(file).encryptedProfileV1 else {
                            throw CocoaError(.fileReadNoSuchFile)
                        }
                        return try SharedProfile.open(encoded, code: code)
                    }.value
                    guard self.settings.string(forKey: "sharedPlan") == file.path else { return }
                    self.stop("Microphone off")
                    try OwnerVoice.store(profile.embeddings)
                    self.settings.set(profile.name, forKey: "preferredName")
                    self.setReply("Name and voice profile ready on this Mac. Start listening to try it.")
                } catch {
                    self.setReply("Couldn’t use the profile. Check the code and wait for the linked file to sync.")
                }
            }
        }
    }

    private func sharedPlan() -> DeskPlan? {
        if settings.bool(forKey: "privateSyncEnabled") { return accountHost.plan() }
        guard let path = settings.string(forKey: "sharedPlan") else { return nil }
        return try? DeskPlan.read(URL(fileURLWithPath: path))
    }

    private func shareMacPlan(_ text: String, aloud: Bool = false) {
        guard let path = settings.string(forKey: "sharedPlan") else { return }
        let file = URL(fileURLWithPath: path)
        setReply("Updating the shared plan…")
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try DeskPlan.publishWorkList(text, to: file) }.value
                let message = "Mac work list shared. On Android, choose Refresh linked plan."
                if aloud && active { say(message) } else { setReply(message) }
            } catch {
                let message = "Your work list is saved on this Mac. Check the shared file and try sharing again."
                if aloud && active { say(message) } else { setReply(message) }
            }
        }
    }

    private func readSharedPlan(progress: Bool, aloud: Bool = true) {
        let deliver = aloud ? say : setReply
        guard let plan = sharedPlan() else {
            deliver("Choose Connect phone to link your shared plan and see your progress.")
            return
        }
        let now = Date()
        if progress {
            let today = plan.progress(now: now, calendar: .current, weekly: false)
            let week = plan.progress(now: now, calendar: .current, weekly: true)
            deliver(today + "\n" + week)
        } else {
            deliver(plan.nextAction(now: now, calendar: .current) ?? "Your shared plan has no upcoming prep blocks, dates, or weekly actions.")
        }
    }

    @objc private func showToday() {
        guard !requestingPermission else { return }
        stop("Microphone off")
        showSchedule(week: false, morning: true, listEvents: true)
    }

    @objc private func showWeekSchedule() {
        guard !requestingPermission else { return }
        stop("Microphone off")
        showSchedule(week: true, listEvents: true)
    }

    @objc private func showFocusProgress() {
        stop("Microphone off")
        readSharedPlan(progress: true, aloud: false)
    }

    @objc private func openWorkList() {
        stop("Microphone off")
        showWorkList(draft: "", hindi: false)
    }

    private func workload() -> DeskPlan.Workload {
        workload(shared: sharedPlan(), now: Date())
    }

    private func workload(shared: DeskPlan?, now: Date) -> DeskPlan.Workload {
        var plan = shared?.workload(now: now, calendar: .current) ?? DeskPlan.Workload()
        let completed = Set(taskCompletions.map(\.id))
        if !completed.isEmpty { plan.ready.removeAll { completed.contains($0.completionID) } }
        let local = settings.string(forKey: "workList") ?? ""
        let phone = shared?.workLists?["android"] ?? ""
        plan.includeWorkLists([local, phone], now: now, calendar: .current, completed: completed)
        return plan
    }

    @objc private func showWorkload() {
        stop("Microphone off")
        let plan = workload()
        var sections: [String] = []
        func row(_ item: DeskPlan.Project) -> String {
            var lines = [item.title]
            if let cutoff = item.cutoff {
                lines.append("Due " + DateFormatter.localizedString(from: cutoff, dateStyle: .medium, timeStyle: .short))
            }
            if !item.step.isEmpty { lines.append("Next action: " + item.step) }
            if let detail = item.detail,
               let instruction = detail.range(of: #"[.!?]\s+(?=(?:Use|Export|Follow)\b)"#, options: .regularExpression) {
                lines.append(String(detail[instruction.upperBound...]))
            }
            return lines.joined(separator: "\n")
        }
        if let item = plan.ready.first { sections.append("Start here\n" + row(item)) }
        if plan.ready.count > 1 {
            sections.append("Up next\n" + plan.ready.dropFirst().map { "• " + row($0) }.joined(separator: "\n\n"))
        }
        if !plan.milestones.isEmpty { sections.append("Milestones\n" + plan.milestones.joined(separator: "\n")) }
        if !plan.review.isEmpty { sections.append("Needs a decision\n" + plan.review.joined(separator: "\n")) }
        let completed = taskCompletions.reversed().map(\.title)
        if !completed.isEmpty { sections.append("Completed\n" + completed.joined(separator: "\n")) }
        if sections.isEmpty && plan.references.isEmpty { sections.append("Add tasks or opportunities to see what to tackle next.") }
        setReply(sections.joined(separator: "\n\n"))
        if !plan.references.isEmpty {
            reply.textStorage?.append(NSAttributedString(string: "\n\nReferences\n"))
            for reference in plan.references {
                reply.textStorage?.append(NSAttributedString(string: reference.name + "\n",
                    attributes: [.link: reference.url, .font: NSFont.systemFont(ofSize: 15)]))
            }
        }
    }

    private func prepareNextTask() {
        guard focusSession == nil else { say("A focus session is already running."); return }
        guard let next = workload().ready.first else { say("Add some tasks or link your plan first."); return }
        pendingFocus = (next, Date().addingTimeInterval(75))
        say("\(next.instruction). Say confirm focus to start a 25-minute timer."
            + (focusShortcut() == nil ? "" : " Your configured focus shortcut requires Mac authentication."))
    }

    @objc private func captureScreenPlan() {
        guard !scanningImage, NSApp.modalWindow == nil else { return }
        selectedScreenContext = nil
        scanningImage = true
        wakeListener.disarm()
        stop("Microphone paused · selecting screen text")
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            scanningImage = false
            showWindow()
            setPhase(.standby, "Screen recording permission needed")
            setReply("macOS didn’t grant screen access to this copy of Juno. Check Privacy & Security → Screen & System Audio Recording. If Juno is already enabled, quit and reopen it. You can also use Scan image.")
            scheduleWake()
            return
        }
        setPhase(.thinking, "Drag over the text you want to read")
        setReply("Select the post or text on your screen. Press Escape to cancel.")
        let wasActive = NSApp.isActive
        window?.orderOut(nil)
        if wasActive { screenSourceApp?.activate(options: []) }
        let hindi = settings.string(forKey: "speechLanguage") == "hi-IN"
        Task {
            defer {
                scanningImage = false
                scheduleWake()
            }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try ScreenPlan.selectedText(prefersHindi: hindi)
                }.value
                switch result {
                case .cancelled:
                    setPhase(.standby, "Screen selection cancelled")
                    setReply("Screen selection cancelled. Ask me to read the screen again when you’re ready.")
                case .text(let text) where text.isEmpty:
                    setPhase(.standby, "No readable text found")
                    setReply("I couldn’t find readable text in the selection. Try selecting the post’s title and details.")
                case .text(let text):
                    selectedScreenContext = (String(text.prefix(5000)), Date().addingTimeInterval(15 * 60))
                    backgroundVoice = true
                    startListening(wakeResponse: true, wakeMessage: "I’ve read the selection. Tell me what you'd like to do with it.")
                }
            } catch {
                showWindow()
                setPhase(.standby, "Screen capture failed")
                setReply("Couldn’t capture the screen. Check Screen & System Audio Recording in System Settings, or use Scan image with a screenshot.")
            }
        }
    }

    private func readLinkedInPost() {
        guard #available(macOS 14.0, *) else {
            say("Reading an open browser window by voice requires macOS 14 or later.")
            return
        }
        guard let app = screenSourceApp, !app.isTerminated, ScreenPlan.isBrowser(app.bundleIdentifier) else {
            say("Open the LinkedIn post in your browser, then call me and ask me to read this post.")
            return
        }
        guard CGPreflightScreenCaptureAccess() else {
            say("Enable screen recording for Juno in Privacy and Security, then ask me to read the post again.")
            return
        }
        pendingCalendarEvent = nil
        voicePlanDraft = nil
        capturingPlan = false
        pending = nil
        pendingFocus = nil
        projectLink = nil
        proposedHackathonPrep = nil
        hackathonName = nil
        hackathonDeadlineEvidence = nil
        hackathonContextUntil = nil
        setPhase(.thinking, "Reading the browser window on this Mac")
        let processID = app.processIdentifier
        let hindi = settings.string(forKey: "speechLanguage") == "hi-IN"
        interpretation?.cancel()
        interpretation = Task {
            let scan = Task.detached(priority: .userInitiated) {
                try await ScreenPlan.browserText(processID: processID, prefersHindi: hindi)
            }
            let text = await withTaskCancellationHandler(operation: {
                try? await scan.value
            }, onCancel: { scan.cancel() })
            guard !Task.isCancelled, canContinueVoice else { return }
            guard let text, !text.isEmpty else {
                interpretation = nil
                say("I couldn’t read the browser window. Open the post, expand its text, and try again.")
                return
            }
            // The selected browser window is read once. Only the on-device extractor gets its text.
            let result = await VoiceIntent.hackathonDetails(from: "Selected screen text:\n\(text)")
            guard !Task.isCancelled, canContinueVoice else { return }
            interpretation = nil
            switch result {
            case .hackathon(nil):
                say("I couldn’t identify one hackathon in that window. Open the individual post and expand its text, then ask again.")
            default:
                reportHackathon(result)
            }
        }
    }

    private var hasHackathonContext: Bool {
        hackathonContextUntil.map { $0 > Date() } ?? false
    }

    private func openLinkedInSaved() {
        if hasHackathonContext { hackathonContextUntil = Date().addingTimeInterval(15 * 60) }
        stop("Microphone paused · opening LinkedIn")
        let message = "I’ll open your saved posts. Open the individual post, then call me and ask me to read this post."
        say(message)
        if let url = URL(string: "https://www.linkedin.com/my-items/saved-posts/") {
            NSWorkspace.shared.open(url)
        }
    }

    private func reportHackathon(_ result: VoiceIntent, fromScreen: Bool = false, confirmedYear: Int? = nil) {
        hackathonContextUntil = Date().addingTimeInterval(15 * 60)
        if case .unavailable = result {
            say("On-device language understanding is unavailable. You can still review the selected text and add tasks manually.")
            return
        }
        guard case .hackathon(let details?) = result else {
            say(fromScreen ? "I couldn’t identify one hackathon in that selection. Select the post’s title and deadline."
                : "Which hackathon? Tell me its name and deadline, or show me the post. I haven’t changed your schedule.")
            return
        }
        hackathonName = details.name
        hackathonDeadlineEvidence = details.deadlineText
        let suppliedCutoff = confirmedYear.flatMap { VoiceIntent.hackathonCutoff(details.deadlineText, spoken: false, confirmedYear: $0) }
        guard let cutoff = details.cutoff ?? suppliedCutoff, cutoff > Date() else {
            let known = details.deadlineText.isEmpty ? "" : " The source mentions \(details.deadlineText)."
            let localYear = Calendar.current.component(.year, from: Date())
            let missingYearOnly = details.cutoff == nil && confirmedYear == nil &&
                VoiceIntent.hackathonCutoff(details.deadlineText, spoken: false, confirmedYear: localYear) != nil
            say("I found \(details.name).\(known) " + (missingYearOnly
                ? "What year is that deadline?"
                : "What’s the upcoming registration or submission cutoff, including the time and time zone?"))
            return
        }
        let calendar = Calendar.current
        let now = Date()
        proposedHackathonPrep = nil
        let deadline = DateFormatter.localizedString(from: cutoff, dateStyle: .medium, timeStyle: .short)
        var draft = [
            "\(details.name) — verify the stated cutoff of \(deadline) and the eligibility rules",
            "\(details.name) — review the registration requirements and prepare the application or project outline"
        ]
        if hasReadableCalendar {
            let end = min(cutoff, calendar.date(byAdding: .day, value: 7, to: now) ?? cutoff)
            let predicate = events.predicateForEvents(withStart: now, end: end, calendars: nil)
            var busy = events.events(matching: predicate).filter {
                $0.status != .canceled && $0.availability != .free && $0.endDate > $0.startDate
            }.map { DateInterval(start: $0.startDate, end: $0.endDate) }
            busy += sharedPlan()?.openFocus.compactMap(\.interval) ?? []
            for offset in 0..<7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                      day < end else { break }
                if let start = DeskCommand.focusStart(now: now, day: day, busy: busy, calendar: calendar),
                   start.addingTimeInterval(30 * 60) <= end {
                    let time = DateFormatter.localizedString(from: start, dateStyle: .medium, timeStyle: .short)
                    draft.append("\(details.name) — suggested 30-minute prep slot: \(time), available on your calendar")
                    proposedHackathonPrep = (.init(title: "\(details.name) preparation", start: start, minutes: 30),
                                              min(start, now.addingTimeInterval(15 * 60)))
                    break
                }
            }
        }
        hackathonContextUntil = nil
        hackathonName = nil
        hackathonDeadlineEvidence = nil
        let work = draft.joined(separator: "\n")
        if fromScreen {
            let next = proposedHackathonPrep == nil ? "" : " Ask me to book the prep slot if you want it on Calendar."
            setReply("Found \(details.name). Review the proposed work list. No calendar events were changed.\(next)")
            showWorkList(draft: work, hindi: false, plan: true)
            setPhase(.standby, "Screen plan ready for review")
        } else {
            let availability: String
            if proposedHackathonPrep != nil {
                availability = "You can ask me to book that slot."
            } else if hasReadableCalendar {
                availability = "I didn’t find an available thirty-minute slot in the next seven days before the cutoff."
            } else {
                availability = "I need Calendar access to find a free slot. Ask me to check your schedule to grant access."
            }
            presentVoiceDraft(work, followUp: availability)
        }
    }

    @objc private func pasteHackathonPost() {
        guard !scanningImage else { return }
        stop("Microphone paused · paste a post")
        let alert = NSAlert()
        alert.messageText = "Paste a hackathon post"
        alert.informativeText = "Paste the title and deadline from the post. Add the year only if you’ve verified it."
        let post = NSTextField(wrappingLabelWithString: "")
        post.isEditable = true
        post.isBezeled = true
        post.setAccessibilityLabel("Hackathon post text")
        let year = NSTextField()
        year.placeholderString = "Confirmed year (optional)"
        year.setAccessibilityLabel("Confirmed year")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 145))
        post.frame = NSRect(x: 0, y: 38, width: 420, height: 105)
        year.frame = NSRect(x: 0, y: 0, width: 220, height: 26)
        box.addSubview(post)
        box.addSubview(year)
        alert.accessoryView = box
        alert.window.initialFirstResponder = post
        alert.addButton(withTitle: "Read post")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = post.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { setReply("Paste the post’s title and deadline first."); return }
        let supplied = VoiceIntent.confirmedHackathonYear(year.stringValue)
        scanningImage = true
        wakeListener.disarm()
        setPhase(.thinking, "Reading the pasted post")
        Task {
            defer { scanningImage = false; scheduleWake() }
            let result = await VoiceIntent.hackathonDetails(from: "Selected screen text:\n\(text)")
            reportHackathon(result, fromScreen: true, confirmedYear: supplied)
        }
    }

    private var hasReadableCalendar: Bool {
        if #available(macOS 14, *) { return EKEventStore.authorizationStatus(for: .event) == .fullAccess }
        return EKEventStore.authorizationStatus(for: .event) == .authorized
    }

    @objc private func scanImage() {
        guard !scanningImage else { return }
        stop("Microphone off")
        let panel = NSOpenPanel()
        panel.message = "Choose a photo or screenshot with text."
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let prefersHindi = settings.string(forKey: "speechLanguage") == "hi-IN"
        scanningImage = true
        setReply("Reading text from the image…")
        Task {
            defer { scanningImage = false }
            do {
                let text = try await Task.detached(priority: .userInitiated) {
                    try ImageScan.read(url, prefersHindi: prefersHindi)
                }.value
                guard !text.isEmpty else { setReply("No text found. Try a clearer photo or screenshot."); return }
                setReply("Scan complete. Keep the lines you want in your work list.")
                if window?.isVisible == true { showWorkList(draft: text, hindi: false, scanned: true) }
            } catch {
                setReply("Couldn’t read that image. Try a clear photo or screenshot.")
            }
        }
    }

    private func showWorkList(draft: String, hindi: Bool, scanned: Bool = false, plan: Bool = false) {
        let existing = settings.string(forKey: "workList") ?? ""
        let alert = NSAlert()
        alert.messageText = plan ? "Review plan draft" : scanned ? "Review scanned text" : draft.isEmpty ? "Work list" : "Review new tasks"
        alert.informativeText = plan ? "Keep one action per line. Edit the draft before adding it to your workload."
            : scanned ? "Keep the lines you want to add to your work list."
            : hindi ? "एक लाइन में एक काम। एक बार देख लो, फिर सेव कर दो।" : "One task per line."
        let editor = NSTextView()
        editor.isRichText = false
        editor.font = .systemFont(ofSize: 15)
        editor.string = draft.isEmpty ? existing : draft
        editor.setAccessibilityLabel("Work list")
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 380, height: 180))
        editor.frame = scroll.contentView.bounds
        editor.minSize = NSSize(width: 0, height: scroll.contentView.bounds.height)
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if plan && settings.string(forKey: "sharedPlan") != nil { alert.addButton(withTitle: "Save and share") }
        let choice = alert.runModal()
        guard choice == .alertFirstButtonReturn || choice == .alertThirdButtonReturn else { return }
        let edited = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty && edited.isEmpty { return }
        let next = draft.isEmpty || existing.isEmpty ? edited : existing + "\n" + edited
        guard storeWorkList(next) else { setReply("Keep the work list under 20,000 characters."); return }
        if choice == .alertThirdButtonReturn { shareMacPlan(next); return }
        if plan { showWorkload(); return }
        let message = hindi ? "हो गया। काम आपकी लिस्ट में सेव हैं।" : "Work list saved."
        if hindi { say(message) } else { setReply(message) }
    }

    private func storeWorkList(_ text: String) -> Bool {
        guard text.utf16.count <= 20_000 else { return false }
        if settings.bool(forKey: "privateSyncEnabled") {
            do { try DeskPlan.publishWorkList(text, to: accountHost.macFile) }
            catch { setReply("Couldn’t update the private account."); return false }
        }
        settings.set(text, forKey: "workList")
        refreshDashboard()
        return true
    }

    private func saveVoicePlan(share: Bool) {
        guard let draft = voicePlanDraft else { say("Say update my plan to start a draft."); return }
        guard !share || settings.string(forKey: "sharedPlan") != nil else {
            say("Link your phone to share this plan, or say save plan to keep it on this Mac.")
            return
        }
        let existing = settings.string(forKey: "workList") ?? ""
        let next = existing.isEmpty ? draft : existing + "\n" + draft
        guard storeWorkList(next) else {
            say("The work list is full. Say review plan to shorten the draft.")
            return
        }
        voicePlanDraft = nil
        if share { shareMacPlan(next, aloud: true) } else { say("Plan saved to your Mac work list.") }
    }

    @objc private func planBeforeEvent() {
        stop("Microphone off")
        let form = NSAlert()
        form.messageText = "Plan before an event"
        form.informativeText = "Enter a fixed time and the work you want to finish before it."
        let cutoff = NSDatePicker()
        cutoff.datePickerElements = [.yearMonthDay, .hourMinute]
        cutoff.dateValue = Date().addingTimeInterval(3600)
        cutoff.setAccessibilityLabel("Event start")
        let title = NSTextField(string: "")
        title.placeholderString = "e.g. Study"
        title.setAccessibilityLabel("Task")
        let length = NSPopUpButton()
        length.addItems(withTitles: ["15 minutes", "30 minutes", "45 minutes", "60 minutes", "90 minutes", "120 minutes"])
        length.selectItem(at: 1)
        length.setAccessibilityLabel("Study or work duration")
        let fields = NSStackView(views: [NSTextField(labelWithString: "Fixed event starts"), cutoff,
            NSTextField(labelWithString: "Task to do beforehand"), title,
            NSTextField(labelWithString: "Time needed"), length])
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 5
        title.widthAnchor.constraint(equalToConstant: 290).isActive = true
        fields.frame = NSRect(x: 0, y: 0, width: 300, height: 155)
        form.accessoryView = fields
        form.window.initialFirstResponder = title
        form.addButton(withTitle: "Find time")
        form.addButton(withTitle: "Cancel")
        while form.runModal() == .alertFirstButtonReturn {
            let task = title.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let deadline = cutoff.dateValue
            guard !task.isEmpty, task.utf16.count <= 140, deadline > Date() else {
                form.informativeText = "Enter a task of up to 140 characters and a future event time."
                continue
            }
            let minutes = [15, 30, 45, 60, 90, 120][length.indexOfSelectedItem]
            suggestBeforeEvent(task, minutes: minutes, deadline: deadline)
            return
        }
    }

    private func suggestBeforeEvent(_ title: String, minutes: Int, deadline: Date) {
        let spoken = active
        let requestID = UUID()
        calendarRequest = requestID
        requestingPermission = true
        setPhase(.thinking, "Checking Calendar for a free block")
        Task {
            let allowed: Bool
            if hasReadableCalendar { allowed = true }
            else if #available(macOS 14, *) { allowed = (try? await events.requestFullAccessToEvents()) == true }
            else { allowed = (try? await events.requestAccess(to: .event)) == true }
            guard calendarRequest == requestID else { return }
            calendarRequest = nil
            requestingPermission = false
            defer { scheduleWake() }
            setPhase(.standby, "Schedule check complete")
            let respond = spoken ? say : setReply
            guard allowed else {
                respond("Juno needs Calendar access to check for conflicts. Allow access in System Settings to find time before the event.")
                return
            }
            let now = Date()
            let calendar = Calendar.current
            let day = calendar.startOfDay(for: deadline)
            let start = max(now, day)
            guard deadline > start else {
                respond("That event time has passed. Choose a future time.")
                return
            }
            let predicate = events.predicateForEvents(withStart: start, end: deadline, calendars: nil)
            var busy = events.events(matching: predicate).filter {
                $0.status != .canceled && $0.availability != .free && $0.endDate > $0.startDate
                    && !($0.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false)
            }.map { DateInterval(start: $0.startDate, end: $0.endDate) }
            busy += sharedPlan()?.openFocus.compactMap(\.interval) ?? []
            guard let slot = DeskCommand.focusStart(now: now, day: day, busy: busy, calendar: calendar,
                                                    minutes: minutes, before: deadline) else {
                respond("I couldn’t find \(minutes) free minutes on the event day before it starts. Try a shorter block.")
                return
            }
            let end = slot.addingTimeInterval(TimeInterval(minutes * 60))
            let date = DateFormatter.localizedString(from: slot, dateStyle: .medium, timeStyle: .short)
            let endTime = DateFormatter.localizedString(from: end, dateStyle: .none, timeStyle: .short)
            let message = "\(title) fits on \(date)–\(endTime), before your event."
            if spoken {
                pendingCalendarEvent = .init(title: title, start: slot, minutes: minutes)
                say(message + " Say save the event to add your work block, or cancel.")
                return
            }
            setReply(message)
            guard NSApp.isActive, window?.isVisible == true else { return }
            let review = NSAlert()
            review.messageText = "Review your work block"
            review.informativeText = message
            review.addButton(withTitle: "Add work block to Calendar")
            review.addButton(withTitle: "Close")
            guard review.runModal() == .alertFirstButtonReturn else { return }
            pendingCalendarEvent = .init(title: title, start: slot, minutes: minutes)
            saveCalendarEvent()
        }
    }

    private func showSchedule(week: Bool, morning: Bool = false, listEvents: Bool = false, hindi: Bool = false) {
        guard !requestingPermission else { return }
        agendaRange.selectedSegment = week ? 1 : 0
        refreshDashboard()
        setReply("Checking Calendar…")
        setPhase(.thinking, "Checking Calendar")
        requestingPermission = true
        let request = UUID()
        calendarRequest = request
        let spoken = active
        Task {
            let allowed: Bool
            if hasReadableCalendar {
                allowed = true
            } else if #available(macOS 14, *) {
                allowed = (try? await events.requestFullAccessToEvents()) == true
            } else {
                allowed = (try? await events.requestAccess(to: .event)) == true
            }
            guard calendarRequest == request else { return }
            calendarRequest = nil
            requestingPermission = false
            refreshDashboard()
            let message: String
            if allowed { message = scheduleSummary(week: week, listEvents: listEvents, hindi: hindi) }
            else {
                let plan = sharedPlan()?.nextAction(now: Date(), calendar: .current)
                let permission = hindi ? "शेड्यूल देखने के लिए System Settings में Calendar की अनुमति दे दो।"
                    : "Allow Juno to access Calendars in System Settings."
                message = permission + (plan.map { "\n" + $0 } ?? "")
            }
            var brief = message
            if morning {
                if let name = settings.string(forKey: "preferredName"), !name.isEmpty { brief = "Hi, \(name).\n\n" + brief }
                if let plan = sharedPlan() { brief += "\n" + plan.progress(now: Date(), calendar: .current, weekly: true) }
                brief += "\nSay “Start focus” to prepare a session."
            }
            if spoken && canContinueVoice { say(brief) }
            else if spoken && active { stop("Microphone off · window inactive"); setReply(brief) }
            else { setPhase(.standby, "Microphone off"); setReply(brief) }
        }
    }

    private func calendarEvents(from start: Date, to end: Date) -> [EKEvent] {
        let predicate = events.predicateForEvents(withStart: start, end: end, calendars: nil)
        return events.events(matching: predicate).filter { event in
            event.status != .canceled && event.endDate > start && event.startDate < end
                && !(event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false)
        }.sorted { $0.startDate < $1.startDate }
    }

    private func scheduleSummary(week: Bool, listEvents: Bool = false, hindi: Bool = false) -> String {
        let now = Date()
        let calendar = Calendar.current
        let plan = sharedPlan()
        guard let day = calendar.dateInterval(of: .day, for: now),
              let end = calendar.date(byAdding: .day, value: week ? 7 : 1, to: day.start) else {
            return "I couldn’t determine the calendar dates."
        }
        let upcoming = calendarEvents(from: now, to: end)
        let period = week ? "over the next seven calendar days" : "for the rest of today"
        let count = upcoming.count
        let eventCount = count == 1 ? "one event" : "\(count) events"
        var summary = count == 0 ? "There are no events on Calendar \(period)." : "You have \(eventCount) \(period)."
        if hindi {
            let span = week ? "अगले सात दिनों में" : "आज बाकी दिन में"
            summary = count == 0 ? "\(span) कैलेंडर में कुछ नहीं है।" : "\(span) कैलेंडर में \(count) इवेंट हैं।"
        }
        if let next = upcoming.first(where: { !$0.isAllDay && $0.startDate >= now }) {
            let time = DateFormatter.localizedString(from: next.startDate, dateStyle: week ? .medium : .none, timeStyle: .short)
            let title = (next.title ?? "").isEmpty ? "Calendar event" : (next.title ?? "")
            summary += hindi ? " अगला है \(title), \(time) पर।" : " Next is \(title) at \(time)."
        }
        if !week {
            var busy = upcoming.filter { $0.availability != .free && $0.endDate > $0.startDate }
                .map { DateInterval(start: $0.startDate, end: $0.endDate) }
            busy.append(contentsOf: plan?.openFocus.compactMap(\.interval) ?? [])
            if let start = DeskCommand.focusStart(now: now, day: day.start, busy: busy, calendar: calendar) {
                let time = DateFormatter.localizedString(from: start, dateStyle: .none, timeStyle: .short)
                summary += hindi ? " \(time) से 30 मिनट खाली हैं। तब फोकस कर सकते हो।"
                    : " You have 30 minutes for focus work starting at \(time)."
            } else {
                summary += hindi ? " आज रात 9 बजे से पहले 30 मिनट का स्लॉट नहीं मिला।"
                    : " I couldn’t find a 30-minute focus block before 9 PM today."
            }
        }
        let overlaps = plan?.openFocus.filter { block in
            guard let interval = block.interval, interval.end > now else { return false }
            return upcoming.contains { event in
                event.availability != .free && event.startDate < interval.end && event.endDate > max(now, interval.start)
                    && !(event.startDate == interval.start && event.endDate == interval.end
                         && event.title == block.title + " · " + block.step)
            }
        }.count ?? 0
        if overlaps > 0 {
            summary += hindi ? "\n\(overlaps) फोकस स्लॉट कैलेंडर के इवेंट से टकरा रहे हैं। Android पर दूसरा समय देख लो।"
                : "\n\(overlaps) tracked focus blocks overlap Calendar. Review replacement times on Android."
        }
        if let action = plan?.nextAction(now: now, calendar: calendar) { summary += "\n" + action }
        if listEvents && !upcoming.isEmpty {
            let rows = upcoming.prefix(100).map { event in
                let day = DateFormatter.localizedString(from: event.startDate, dateStyle: .medium, timeStyle: .none)
                let time = event.isAllDay ? "All day" : DateFormatter.localizedString(from: event.startDate, dateStyle: .none, timeStyle: .short)
                let title = (event.title ?? "").isEmpty ? "Calendar event" : (event.title ?? "")
                return "\(day) · \(time) · \(title)"
            }
            summary += "\n\n" + rows.joined(separator: "\n")
            if upcoming.count > rows.count { summary += "\nOpen Calendar to see the remaining events." }
        }
        return summary
    }

    @objc private func showSetup() {
        wakeListener.disarm()
        stop("Microphone off")
        defer { scheduleWake() }
        let alert = NSAlert()
        alert.messageText = "Voice setup"
        alert.informativeText = "Choose your speech language and try a sample. The assistant does not save microphone recordings."
        let language = NSPopUpButton()
        let locales = ["en-IN", "en-US", "en-GB", "hi-IN"]
        language.addItems(withTitles: ["English (India)", "English (US)", "English (UK)", "हिन्दी (भारत)"])
        language.selectItem(at: locales.firstIndex(of: settings.string(forKey: "speechLanguage") ?? "en-IN") ?? 0)
        let terms = NSTextField(string: settings.string(forKey: "speechVocabulary") ?? "")
        let name = NSTextField(string: settings.string(forKey: "preferredName") ?? "")
        name.placeholderString = "What should I call you?"
        name.setAccessibilityLabel("Preferred name")
        terms.placeholderString = "Names or phrases, separated by commas"
        let shortcuts = NSTextField(string: settings.string(forKey: "approvedShortcuts") ?? "")
        shortcuts.placeholderString = "Allowed Mac shortcuts, separated by commas"
        let apple = NSButton(checkboxWithTitle: "Allow Apple online speech if offline is unavailable", target: nil, action: nil)
        apple.state = settings.bool(forKey: "appleSpeechAllowed") ? .on : .off
        let vocal = NSButton(checkboxWithTitle: "Allow a Vocal Shortcut to start listening", target: nil, action: nil)
        vocal.state = settings.bool(forKey: "vocalShortcutAllowed") ? .on : .off
        let localWake = NSButton(checkboxWithTitle: "Listen for Juno while the app is open", target: nil, action: nil)
        localWake.state = settings.bool(forKey: "localWakeEnabled") ? .on : .off
        localWake.toolTip = "Uses the microphone in Standby to recognize the wake phrase on this Mac."
        let anyVoice = NSButton(checkboxWithTitle: "Any voice commands (disabled with saved people)", target: nil, action: nil)
        anyVoice.state = settings.bool(forKey: "anyVoiceEnabled") ? .on : .off
        if OwnerVoice.hasGuestProfiles { anyVoice.state = .off; anyVoice.isEnabled = false }
        anyVoice.toolTip = "Anyone nearby can give commands while Juno is listening. Speech recognition stays on this Mac."
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 385, height: 255))
        let stack = NSStackView(views: [name, NSTextField(labelWithString: "Speech language"), language, terms,
                                       shortcuts, apple, vocal, localWake, anyVoice])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 7
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor), stack.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            stack.topAnchor.constraint(equalTo: box.topAnchor), terms.widthAnchor.constraint(equalTo: stack.widthAnchor),
            shortcuts.widthAnchor.constraint(equalTo: stack.widthAnchor),
            name.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        alert.accessoryView = box
        alert.addButton(withTitle: "Test my voice")
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Owner voice")
        alert.addButton(withTitle: "Focus routine")
        alert.addButton(withTitle: "Gemini setup")
        alert.addButton(withTitle: "Temporary voice session")
        let choice = alert.runModal()
        if choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 4 {
            startTemporaryVoiceSession()
            return
        }
        guard choice != .alertThirdButtonReturn else { return }
        settings.set(locales[max(0, language.indexOfSelectedItem)], forKey: "speechLanguage")
        settings.set(String(name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)), forKey: "preferredName")
        settings.set(String(terms.stringValue.prefix(400)), forKey: "speechVocabulary")
        settings.set(String(shortcuts.stringValue.prefix(800)), forKey: "approvedShortcuts")
        settings.set(apple.state == .on, forKey: "appleSpeechAllowed")
        settings.set(vocal.state == .on, forKey: "vocalShortcutAllowed")
        settings.set(localWake.state == .on, forKey: "localWakeEnabled")
        if choice == .alertSecondButtonReturn {
            settings.set(anyVoice.state == .on, forKey: "anyVoiceEnabled")
        }
        if localWake.state == .on, choice == .alertSecondButtonReturn {
            requestWakeAccessIfNeeded()
        }
        if choice == .alertFirstButtonReturn {
            setReply("Try saying “Hey Juno, open Calendar.” This test shows what I heard without running the command.")
            startListening(test: true)
        } else if choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1 {
            showOwnerVoice()
        } else if choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 2 {
            showFocusSetup()
        } else if choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 3 {
            showGeminiSetup()
        }
    }

    private func startTemporaryVoiceSession() {
        guard !OwnerVoice.hasGuestProfiles else {
            setReply("Temporary access is unavailable while people are registered."); return
        }
        let review = NSAlert()
        review.messageText = "Start a temporary voice session?"
        review.informativeText = "Anyone near this Mac can give supported voice commands during this session. Speech recognition stays on this Mac. The session ends after 10 minutes, when you click Stop listening, or when Juno loses focus."
        review.addButton(withTitle: "Authenticate and listen")
        review.addButton(withTitle: "Cancel")
        guard review.runModal() == .alertFirstButtonReturn else { return }
        requireOwner("start a temporary voice session without voice matching") { [weak self] in
            guard let self, NSApp.isActive, !self.active else { return }
            self.temporaryVoiceTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.temporaryVoiceTimer != nil else { return }
                    self.stop("Temporary voice session ended")
                    self.setReply("Temporary voice session ended. Start listening to use your saved voice profile.")
                }
            }
            self.temporaryVoiceLabel.isHidden = false
            self.setReply("Temporary voice session started. Say a command, such as “Plan my week.”")
            self.startListening()
        }
    }

    @objc private func showGeminiSetup() {
        if active { stop("Microphone off") }
        let existing = GeminiAdvice.key()
        let alert = NSAlert()
        alert.messageText = "Gemini setup"
        alert.informativeText = """
            Connect Gemini for conversation, brainstorming and web research. Gemini receives the text of those requests. Your saved work, notes, calendar and microphone audio stay in Juno.
            """
        let key = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        key.placeholderString = "Gemini API key"
        key.setAccessibilityLabel("Gemini API key")
        alert.accessoryView = key
        alert.window.initialFirstResponder = key
        alert.addButton(withTitle: "Save and test")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use copied key")
        if existing != nil {
            alert.addButton(withTitle: "Test saved key")
            alert.addButton(withTitle: "Remove saved key")
        }
        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn || choice == .alertThirdButtonReturn {
            let source = choice == .alertFirstButtonReturn ? key.stringValue : NSPasteboard.general.string(forType: .string) ?? ""
            let value = source.trimmingCharacters(in: .whitespacesAndNewlines)
            guard GeminiAdvice.validKey(value) else { setReply("Copy or enter a valid Gemini API key."); return }
            guard GeminiAdvice.saveKey(value) else { setReply("Could not save the Gemini key in Keychain."); return }
            testGeminiConnection(value)
        } else if choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1, let existing {
            testGeminiConnection(existing)
        } else if existing != nil, choice.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 2 {
            setReply(GeminiAdvice.saveKey(nil) ? "Gemini key removed." : "Could not remove the Gemini key.")
        }
    }

    private func testGeminiConnection(_ key: String) {
        setReply("Testing the Gemini connection…")
        interpretation?.cancel()
        interpretation = Task {
            let reply = try? await GeminiAdvice.answer("Reply with the single word Ready.", key: key)
            guard !Task.isCancelled else { return }
            interpretation = nil
            setReply(reply?.isEmpty == false ? "Gemini is connected and responded to the test."
                     : "Gemini did not respond. Check the API key, quota and network connection.")
        }
    }

    private func askGemini(_ question: String, web: Bool = false, aloud: Bool = true, chat: Bool = false) {
        let respond: (String) -> Void = aloud ? say : setReply
        guard !question.isEmpty, question.utf16.count <= 2_000 else {
            respond("Give me a question of up to two thousand characters.")
            return
        }
        guard let key = GeminiAdvice.key() else {
            if web { openWebSearch(question) }
            else { respond("Open Gemini setup to connect your API key.") }
            return
        }
        setPhase(.thinking, web ? "Searching the web" : "Working on your request")
        interpretation?.cancel()
        let conversation = chat ? geminiConversation : []
        interpretation = Task {
            if web {
                let result = try? await GeminiAdvice.search(question, key: key)
                guard !Task.isCancelled, !aloud || (canContinueVoice) else { return }
                interpretation = nil
                if !aloud { setPhase(.standby, "Research complete") }
                if let result { showWebResult(result, aloud: aloud) }
                else { respond("I couldn’t get a sourced answer. You can say open browser search followed by your query.") }
                return
            }
            let reply = try? await GeminiAdvice.answer(question, key: key, conversation: conversation)
            guard !Task.isCancelled, !aloud || (canContinueVoice) else { return }
            interpretation = nil
            if chat, let reply {
                geminiConversation = Array((conversation + [.init(question: question, reply: reply)]).suffix(4))
            }
            if !aloud { setPhase(.standby, "Request complete") }
            respond(reply ?? "Gemini is unavailable. Check your internet connection and Gemini key, then try again.")
        }
    }

    private func showWebResult(_ result: GeminiAdvice.SearchResult, aloud: Bool = true) {
        if aloud { say(result.answer) } else { setReply(result.answer) }
        reply.textStorage?.append(NSAttributedString(string: "\n\nSources\n"))
        for source in result.sources {
            guard let url = URL(string: source.uri) else { continue }
            reply.textStorage?.append(NSAttributedString(string: (source.title ?? url.host ?? "Source") + "\n",
                                                        attributes: [.link: url, .font: NSFont.systemFont(ofSize: 15)]))
        }
        guard !result.suggestions.isEmpty else { return }
        let policy = #"<meta http-equiv='Content-Security-Policy' content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">"#
        searchSuggestions.isHidden = false
        searchSuggestions.loadHTMLString(policy + result.suggestions, baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url, url.scheme == "https" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    private func openWebSearch(_ query: String) {
        var url = URLComponents(string: "https://duckduckgo.com/")
        url?.queryItems = [URLQueryItem(name: "q", value: String(query.prefix(500)))]
        guard let target = url?.url else { say("I couldn’t open that search."); return }
        stop("Microphone off · opening browser")
        setReply("Opening a web search for " + query)
        NSWorkspace.shared.open(target)
    }

    private func requestWakeAccessIfNeeded() {
        let speech = SFSpeechRecognizer.authorizationStatus()
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        guard speech == .notDetermined || microphone == .notDetermined else { return }
        requestingPermission = true
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self, self.requestingPermission else { return }
                if status == .authorized { _ = await AVCaptureDevice.requestAccess(for: .audio) }
                guard self.requestingPermission else { return }
                self.requestingPermission = false
                self.scheduleWake()
            }
        }
    }

    private func requireOwner(_ reason: String, fromVoice: Bool = false, _ action: @escaping () -> Void) {
        guard !requestingPermission else { return }
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            say("Device authentication is unavailable. Use a Mac account with a password.")
            return
        }
        ownerContext = context
        let request = UUID()
        ownerRequest = request
        requestingPermission = true
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] allowed, _ in
            DispatchQueue.main.async {
                guard let self, self.ownerRequest == request else { return }
                self.ownerRequest = nil
                self.ownerContext = nil
                self.requestingPermission = false
                if allowed, self.window?.isVisible == true || (fromVoice && self.canContinueVoice) { action() }
                else if self.canContinueVoice { self.say("Device authentication was cancelled.") }
                else { self.stop("Microphone off"); self.setReply("Device authentication was cancelled.") }
            }
        }
    }

    private func showOwnerVoice() {
        let alert = NSAlert()
        if settings.bool(forKey: "anyVoiceEnabled") && !OwnerVoice.hasGuestProfiles {
            alert.messageText = "Any voice mode is on"
        } else {
            alert.messageText = OwnerVoice.enabled ? "Owner voice matching is on" : "Enroll your voice on this Mac"
        }
        alert.informativeText = OwnerVoice.installed
            ? "Record three sentences and verify the new profile with one more phrase. Then you can add your face. Matching data stays on this Mac. Voice matching can make mistakes and can be fooled by recordings."
            : "Run Install Voice Matching from the Mac download first. It installs the local model and runtime."
        alert.addButton(withTitle: OwnerVoice.installed ? "Enroll voice" : "Close")
        alert.addButton(withTitle: "Cancel")
        if OwnerVoice.installed || OwnerVoice.enabled || OwnerVoice.hasGuestProfiles {
            alert.addButton(withTitle: "People")
        }
        if OwnerVoice.enabled {
            alert.addButton(withTitle: "Remove voice and face")
            alert.addButton(withTitle: "Add or update my face")
        }
        let result = alert.runModal()
        if result == .alertFirstButtonReturn, OwnerVoice.installed {
            requireOwner("enroll a voice profile") {
                self.beginEnrollment()
            }
        } else if result == .alertThirdButtonReturn {
            showGuestVoices()
        } else if result.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1, OwnerVoice.enabled {
            requireOwner("remove the voice profile") {
                do { try OwnerVoice.remove(); self.setReply("Owner face and voice removed.") }
                catch { self.setReply("The voice profile couldn’t be removed.") }
            }
        } else if result.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 2, OwnerVoice.enabled {
            requireOwner("update your face profile") { self.enrollOwnerFace() }
        }
    }

    private func enrollOwnerFace() {
        guard let profile = try? OwnerVoice.owner(), verification == nil else { return }
        let name = settings.string(forKey: "preferredName") ?? ""
        let alert = NSAlert()
        alert.messageText = "Add your face to your owner voice?"
        alert.informativeText = "Look at the camera alone. Juno will save a local face template for greetings and discard the image. This does not unlock your Mac."
        alert.addButton(withTitle: "Skip")
        alert.addButton(withTitle: "Capture my face")
        guard alert.runModal() == .alertSecondButtonReturn else { scheduleWake(); return }
        let id = UUID()
        verification = id
        wakeListener.disarm()
        setReply("Checking one face on this Mac…")
        Task {
            defer { if verification == id { verification = nil; scheduleWake() } }
            let face = await FaceSample.read()
            guard verification == id else { return }
            guard let face, let guests = try? OwnerVoice.guests(),
                  !guests.contains(where: { OwnerVoice.score(face, $0.face ?? []) >= 0.5 }),
                  (try? OwnerVoice.load()) == profile.embeddings else {
                setReply("Face not saved. Check camera permission and lighting, then retry Add or update my face with only your face visible.")
                return
            }
            do {
                try OwnerVoice.store(profile.embeddings, name: name.isEmpty ? "friend" : name, face: face)
                setReply("Owner voice and face saved. Say Juno, then ask Do you recognize me?")
            } catch { setReply("Face could not be saved. Your voice is still enrolled.") }
        }
    }

    private func beginEnrollment(guest: String? = nil) {
        enrollmentAttempts = 0
        ownerSamples = []
        enrollingGuest = guest
        let instruction = "Sample 1 of 3. Say a full sentence in your normal voice, such as “Help me plan my week and make time for my project.”"
        setReply(guest.map { "\($0), \(instruction)" } ?? instruction)
        // macOS may return the authentication result before it returns focus to Juno.
        enrollmentWaitingForFocus = true
        showWindow()
        startEnrollmentIfFocused()
    }

    private func startEnrollmentIfFocused() {
        guard enrollmentWaitingForFocus, NSApp.isActive, ownerSamples != nil else { return }
        enrollmentWaitingForFocus = false
        startListening()
    }

    private func showGuestVoices(register: Bool = false) {
        guard let guests = try? OwnerVoice.guests() else { setReply("Couldn’t open people."); return }
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 28))
        picker.addItems(withTitles: guests.map(\.name))
        let alert = NSAlert()
        alert.messageText = "People on this Mac"
        alert.informativeText = "Anyone can chat. Saved faces and voices help Juno greet people by name. Private commands need an owner voice or Mac approval."
        if !guests.isEmpty { alert.accessoryView = picker }
        alert.addButton(withTitle: "Register person")
        alert.buttons[0].isEnabled = OwnerVoice.installed && guests.count < 5
        alert.addButton(withTitle: "Done")
        if !guests.isEmpty { alert.addButton(withTitle: "Remove selected person") }
        let choice: NSApplication.ModalResponse = register ? .alertFirstButtonReturn : alert.runModal()
        if choice == .alertFirstButtonReturn {
            guard OwnerVoice.installed, guests.count < 5 else {
                setReply("Install voice matching first or remove a profile. Juno supports five people."); return
            }
            let add = NSAlert()
            add.messageText = "Register your face and voice?"
            add.informativeText = "Only continue if you are the person being registered. Say three sentences, then look into the camera. Juno saves your name and matching data on this Mac, without photos or recordings. Remove them in Owner voice → People. This turns off Any voice commands and keeps private work restricted."
            let nameField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            nameField.placeholderString = "Your name"
            add.accessoryView = nameField
            add.window.initialFirstResponder = nameField
            add.addButton(withTitle: "Cancel")
            add.addButton(withTitle: "I agree and want to register")
            guard add.runModal() == .alertSecondButtonReturn else { return }
            let name = String(nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            guard !name.isEmpty, !guests.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                setReply("Enter a unique name."); return
            }
            if register { beginEnrollment(guest: name) }
            else { requireOwner("register a person") { self.beginEnrollment(guest: name) } }
        } else if choice == .alertThirdButtonReturn, guests.indices.contains(picker.indexOfSelectedItem) {
            let selected = guests[picker.indexOfSelectedItem]
            requireOwner("remove the selected guest voice") {
                do {
                    try OwnerVoice.storeGuests(OwnerVoice.guests().filter { $0.name != selected.name })
                    self.setReply("Person removed, including face and voice samples.")
                } catch { self.setReply("The guest voice couldn’t be removed.") }
            }
        }
    }

    private func verifyTurn(_ words: String, audio: VoiceCapture) {
        let id = UUID()
        verification = id
        setPhase(.thinking, "Checking your voice on this Mac")
        Task {
            let result = await Task.detached(priority: .userInitiated) { OwnerVoice.embedding(audio) }.value
            let sample = try? result.get()
            guard verification == id, canContinueVoice else { return }
            verification = nil
            if var enrolled = ownerSamples {
                if enrollingGuest == nil, enrolled.count == 3 {
                    guard let sample, OwnerVoice.matches(sample, profile: enrolled) else {
                        say("That test phrase didn’t match. Try saying “Show me what I have planned for this week” in your usual voice. Your previous profile is still saved.")
                        return
                    }
                    stop("Voice enrollment complete")
                    do {
                        try OwnerVoice.store(enrolled)
                        settings.set(false, forKey: "anyVoiceEnabled")
                        setReply("Your new voice profile matched the test phrase and is now active.")
                        enrollOwnerFace()
                    } catch { setReply("The new voice profile couldn’t be saved.") }
                    return
                }
                guard let sample, enrolled.allSatisfy({ OwnerVoice.score($0, sample) >= OwnerVoice.threshold }) else {
                    if case .failure(.runtimeUnavailable) = result {
                        stop("Voice checker unavailable")
                        setReply("Reinstall Voice Matching before trying again.")
                        return
                    }
                    say(sample == nil ? "I need a clearer sample. Try speaking a little closer." : "That sounded different. Try another sentence in the same voice.")
                    return
                }
                enrolled.append(sample)
                if enrolled.count < 3 {
                    ownerSamples = enrolled
                    say("Sample \(enrolled.count + 1) of 3. Say another full sentence in your normal voice.")
                } else if let guest = enrollingGuest {
                    stop("Microphone off")
                    do {
                        let existing = try OwnerVoice.guests()
                        let owner = OwnerVoice.enabled ? try OwnerVoice.load() : []
                        guard existing.count < 5, enrolled.allSatisfy({
                            OwnerVoice.identify($0, owner: owner, guests: existing) == .unknown
                        }) else { setReply("That voice matches an existing profile or the guest list is full."); return }
                        let check = NSAlert()
                        check.messageText = "Look at the camera, alone in the frame"
                        check.informativeText = "Juno will check one image on this Mac. Cancel to discard all three voice samples."
                        check.addButton(withTitle: "Cancel")
                        check.addButton(withTitle: "Capture now")
                        guard check.runModal() == .alertSecondButtonReturn else { return }
                        let token = UUID()
                        verification = token
                        wakeListener.disarm()
                        defer { verification = nil; scheduleWake() }
                        guard let face = await FaceSample.read(), verification == token, !active,
                              !(try OwnerVoice.people()).contains(where: { OwnerVoice.score(face, $0.face ?? []) >= 0.5 }) else {
                            setReply("Nothing saved. Check camera access, model installation and lighting. Only one new face should be visible."); return
                        }
                        try OwnerVoice.storeGuests(existing + [.init(name: guest, embeddings: enrolled, face: face)])
                        settings.set(false, forKey: "anyVoiceEnabled")
                        setReply("Registered \(guest). Ask “Do you recognize me?” to check both face and voice.")
                    } catch { setReply("The voice profile couldn’t be saved.") }
                } else {
                    ownerSamples = enrolled
                    say("Now test your new profile. Say “Show me what I have planned for this week” in your normal voice.")
                }
                return
            }
            let speaker = sample.map {
                OwnerVoice.identify($0, owner: (try? OwnerVoice.load()) ?? [], guests: (try? OwnerVoice.guests()) ?? [])
            } ?? .unknown
            if speaker == .owner { guestChat = false }
            if speaker != .owner {
                pending = nil
                pendingFocus = nil
                pendingTaskCompletion = nil
                pendingButtonPress = nil
                projectLink = nil
                voicePlanDraft = nil
                pendingCalendarEvent = nil
                capturingPlan = false
            }
            let phrase = DeskCommand.withoutGreeting(words).lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ["do you recognize me", "do you recognise me", "recognize me", "who am i", "mujhe pehchano", "मुझे पहचानो"].contains(phrase) {
                guard speaker != .unknown, let sample else { say("I couldn’t match a registered person by voice."); return }
                let prompt = NSAlert()
                prompt.messageText = "Check your face on this Mac?"
                prompt.informativeText = "Look at the camera with only your face visible. The image is discarded."
                prompt.addButton(withTitle: "Cancel")
                prompt.addButton(withTitle: "Check now")
                NSApp.activate(ignoringOtherApps: true)
                guard prompt.runModal() == .alertSecondButtonReturn else { say("Camera check cancelled."); return }
                verification = id
                let face = await FaceSample.read()
                guard verification == id, canContinueVoice else { return }
                verification = nil
                guard let face, let people = try? OwnerVoice.people(),
                      let name = OwnerVoice.recognizedName(voice: sample, face: face, guests: people) else {
                    say("I couldn’t match both face and voice."); return
                }
                say("Hi, \(name)! Good to see you.")
                return
            }
            if speaker != .owner {
                let command = DeskCommand.parse(words)
                if command.availableToGuest && (speaker == .guest || command == .time || command == .date || command == .help) {
                    handle(command); return
                }
                switch phrase {
                case "hi", "hello", "hey", "hello there": say("Hi there! How’s your day going?"); return
                case "namaste", "नमस्ते", "kaise ho", "कैसे हो": say("नमस्ते! मैं ठीक हूँ। आप कैसे हैं?"); return
                case "how are you", "how are you doing": say("I’m doing well, thanks! What’s on your mind?"); return
                default: break
                }
                if let enable = GeminiAdvice.chatToggle(words) {
                    guestChat = false
                    if enable {
                        let consent = NSAlert()
                        consent.messageText = "Start a guest chat with Gemini?"
                        consent.informativeText = "Guest questions go to Google until you say End chat or stop listening. No saved profiles, plans or chat history are attached. Each question stands alone."
                        consent.addButton(withTitle: "Cancel")
                        consent.addButton(withTitle: "Start guest chat")
                        NSApp.activate(ignoringOtherApps: true)
                        guestChat = consent.runModal() == .alertSecondButtonReturn
                    }
                    say(guestChat ? "What would you like to talk about?" : "Guest chat is off.")
                    return
                }
                if let question = GeminiAdvice.question(in: words) {
                    askGemini(question); return
                }
                if command == .unknown {
                    if guestChat { askGemini(words); return }
                    say("Say let’s chat to talk with Gemini, or ask me for the time or date.")
                    return
                }
            }
            guard speaker == .owner else {
                rejectedCommand = words
                approveVoice.isHidden = false
                switch result {
                case .failure(.insufficientSpeech):
                    say("I heard the words, but there wasn’t enough clear speech to check your voice. Try a full sentence or review the command and authenticate.")
                case .failure(.runtimeUnavailable):
                    say("The on-device voice checker couldn’t run. You can review the command and authenticate, or reinstall Voice Matching.")
                case .success:
                    say("Your voice didn’t match the saved profile. You can review the command and authenticate, or re-enroll in Voice setup.")
                }
                return
            }
            runTurn(words)
        }
    }

    @objc private func approveRejectedCommand() {
        guard canContinueVoice, let words = rejectedCommand else { return }
        clearRejectedCommand()
        stopCapture()
        interruptListener.disarm()
        wake?.cancel()
        wake = nil
        utteranceID = nil
        bilingual.stop()
        speaker.stopSpeaking(at: .immediate)
        let review = NSAlert()
        review.messageText = "Approve this voice command?"
        review.informativeText = words
        review.addButton(withTitle: "Authenticate")
        review.addButton(withTitle: "Cancel")
        guard review.runModal() == .alertFirstButtonReturn else {
            if active { beginTurn() }
            return
        }
        setPhase(.thinking, "Waiting for Mac authentication")
        requireOwner("approve this one voice command") {
            guard self.canContinueVoice else { return }
            self.runTurn(words)
        }
    }

    private func clearRejectedCommand() {
        rejectedCommand = nil
        approveVoice.isHidden = true
    }

    private func showFocusSetup() {
        let alert = NSAlert()
        alert.messageText = "Focus routine"
        let folder = settings.string(forKey: "focusFolder")
        alert.informativeText = "Project folder: \(folder.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "None")\nThe routine can also run one Shortcut from your approved list."
        let shortcut = NSTextField(string: settings.string(forKey: "focusShortcut") ?? "")
        shortcut.placeholderString = "Exact Shortcut name (optional)"
        shortcut.frame = NSRect(x: 0, y: 0, width: 330, height: 26)
        alert.accessoryView = shortcut
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Choose Folder")
        alert.addButton(withTitle: "Clear Folder")
        alert.addButton(withTitle: "Cancel")
        let selection = alert.runModal()
        let name = shortcut.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selection.rawValue <= NSApplication.ModalResponse.alertThirdButtonReturn.rawValue else { return }
        guard name.isEmpty || DeskCommand.allowedShortcut(name, configured: settings.string(forKey: "approvedShortcuts") ?? "") != nil else {
            setReply("Approve that exact Shortcut name in Voice setup first.")
            return
        }
        settings.set(name, forKey: "focusShortcut")
        if selection == .alertThirdButtonReturn { settings.removeObject(forKey: "focusFolder") }
        if selection == .alertSecondButtonReturn {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            if panel.runModal() == .OK, let url = panel.url { settings.set(url.path, forKey: "focusFolder") }
        }
        setReply("Focus routine saved. Say “Start focus” to preview it.")
    }

    private func startListening(test: Bool = false, wakeResponse: Bool = false, wakeMessage: String = "Hmm?") {
        guard !active && !requestingPermission && verification == nil else { return }
        assistantSleeping = false
        sleepButton.title = "Sleep Juno"
        sleepButton.image = NSImage(systemSymbolName: "moon", accessibilityDescription: nil)
        armWakeWork?.cancel()
        wakeListener.disarm()
        pending = nil
        active = true
        voiceTest = test
        setListenButton(active: true)
        setPhase(.waking, wakeResponse ? "Wake phrase detected" : "Checking speech permissions")
        if wakeResponse { setReply("Getting ready to listen…") }
        requestingPermission = true
        SFSpeechRecognizer.requestAuthorization { [weak self] permission in
            DispatchQueue.main.async {
                guard let self, self.active, self.requestingPermission else { return }
                guard permission == .authorized else {
                    self.requestingPermission = false
                    self.stop("Allow Speech Recognition in Privacy & Security settings.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { allowed in
                    DispatchQueue.main.async {
                        guard self.active, self.requestingPermission else { return }
                        self.requestingPermission = false
                        guard allowed else { self.stop("Allow Microphone in Privacy & Security settings."); return }
                        if wakeResponse {
                            self.say(wakeMessage)
                        } else {
                            self.beginTurn()
                        }
                    }
                }
            }
        }
    }

    private func beginTurn() {
        guard canContinueVoice else { stop("Microphone off"); return }
        wake = nil
        stopCapture()
        let locale = Locale(identifier: settings.string(forKey: "speechLanguage") ?? "en-IN")
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            stop("Speech engine unavailable. Try another English language in Voice setup."); return
        }
        let offline = recognizer.supportsOnDeviceRecognition
        let localVoice = ownerSamples != nil || OwnerVoice.enabled || OwnerVoice.hasGuestProfiles
        let temporarySession = temporaryVoiceTimer != nil
        let anyVoice = settings.bool(forKey: "anyVoiceEnabled") && ownerSamples == nil && !OwnerVoice.hasGuestProfiles
        guard offline || (!anyVoice && !temporarySession && !localVoice && settings.bool(forKey: "appleSpeechAllowed")) else {
            stop("Offline speech is unavailable for this language. Try another language or check your Mac’s speech settings."); return
        }
        audio = AVAudioEngine()
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else { stop("No microphone input is available."); return }
        // Enrollment needs the actual voice, never a transcription or a command.
        if let samples = ownerSamples {
            guard enrollmentAttempts < 10 else {
                stop("Enrollment paused")
                setReply("No new profile saved. Try again in a quiet room, near the microphone.")
                return
            }
            enrollmentAttempts += 1
            let capture = VoiceCapture(rate: format.sampleRate)
            let id = UUID()
            turnID = id
            voiceCapture = capture
            guard JunoInstallTap(input, 1024, { buffer, _ in capture.append(buffer) }) else {
                stop("Microphone changed. Retry the sample."); return
            }
            installedTap = true
            audio.prepare()
            do { try audio.start() } catch { stop("Could not start the microphone."); return }
            let label = samples.count == 3 ? "Verification" : "Sample " + String(samples.count + 1) + " of 3"
            let end = ProcessInfo.processInfo.systemUptime + 8
            setPhase(.listening, label + " · 8 seconds")
            setReply(label + " — Speak one full sentence now. Wait for the next prompt.")
            timeout = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
                DispatchQueue.main.async {
                    guard let self, self.turnID == id else { return }
                    let left = Int(ceil(end - ProcessInfo.processInfo.systemUptime))
                    if left > 0 {
                        self.setPhase(.listening, label + " · " + String(left) + " seconds")
                        return
                    }
                    self.stopCapture()
                    guard self.canContinueVoice, self.ownerSamples != nil else { return }
                    self.verifyTurn("", audio: capture)
                }
            }
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = offline
        request.shouldReportPartialResults = true
        request.contextualStrings = ["Juno", "Hey Juno", "जूनो", "confirm shortcut", "confirm focus", "start my day", "stop listening",
                                     "plan this", "manage my work", "start my next task", "plan from screen",
                                     "I completed this task", "yes mark that task as complete", "undo completion",
                                     "read this LinkedIn post", "fit it into my schedule", "book that prep slot",
                                     "update my plan", "save plan", "save and share plan", "review plan", "cancel plan", "on Dhun",
                                     "go to sleep", "goodbye",
                                     "read my notes", "read notes about", "note padho", "नोट पढ़ो"] +
            (settings.string(forKey: "speechVocabulary") ?? "").split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        self.recognizer = recognizer
        self.request = request
        let id = UUID()
        turnID = id
        transcript = ""
        let capture = !voiceTest && (!temporarySession || OwnerVoice.hasGuestProfiles) && !anyVoice && localVoice ? VoiceCapture(rate: format.sampleRate) : nil
        voiceCapture = capture
        guard JunoInstallTap(input, 1024, { buffer, _ in
            capture?.append(buffer)
            request.append(buffer)
        }) else { stop("Microphone changed. Try speaking again."); return }
        installedTap = true
        audio.prepare()
        do { try audio.start() } catch { stop("Could not start the microphone."); return }
        setPhase(.listening, anyVoice ? "Any voice · on device" :
            offline ? "On-device microphone session" : "Using Apple speech recognition")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.turnID == id else { return }
                if let result {
                    let words = result.bestTranscription.formattedString
                    if result.isFinal {
                        self.finishTurn(words)
                        return
                    }
                    if self.transcript != words {
                        self.transcript = words
                        if capture == nil { self.setHeard(words) }
                        self.silence?.invalidate()
                        self.silence = Timer.scheduledTimer(withTimeInterval: self.capturingPlan ? 5.5 : 4, repeats: false) { [weak self] _ in
                            DispatchQueue.main.async {
                                guard let self, self.turnID == id else { return }
                                self.finishTurn(self.transcript)
                            }
                        }
                    }
                } else if error != nil {
                    if !self.transcript.isEmpty { self.finishTurn(self.transcript) }
                    else { self.stop("Speech recognition stopped. Start listening to retry.") }
                }
            }
        }
        timeout = Timer.scheduledTimer(withTimeInterval: capturingPlan ? 60 : 35, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.turnID == id else { return }
                if self.transcript.isEmpty { self.stop("No speech heard · microphone off") }
                else { self.finishTurn(self.transcript) }
            }
        }
    }

    private func stopCapture() {
        timeout?.invalidate()
        timeout = nil
        silence?.invalidate()
        silence = nil
        let old = request
        request = nil
        turnID = nil
        if audio.isRunning { audio.stop() }
        if installedTap { audio.inputNode.removeTap(onBus: 0); installedTap = false }
        old?.endAudio()
        task?.cancel()
        task = nil
        recognizer = nil
        voiceCapture = nil
    }

    private func stop(_ message: String) {
        temporaryVoiceTimer?.invalidate()
        temporaryVoiceTimer = nil
        temporaryVoiceLabel.isHidden = true
        active = false
        guestChat = false
        geminiChat = false
        geminiConversation.removeAll()
        refreshGeminiChatButton()
        voiceTest = false
        capturingPlan = false
        voicePlanDraft = nil
        pendingCalendarEvent = nil
        screenCaptureAfterReply = false
        pendingClose = nil
        backgroundVoice = false
        appOpeningRequest = nil
        interpretation?.cancel()
        interpretation = nil
        requestingPermission = false
        calendarRequest = nil
        noteRequest = nil
        pending = nil
        pendingFocus = nil
        pendingTaskCompletion = nil
        pendingButtonPress = nil
        awaitingAppName = false
        projectLink = nil
        ownerSamples = nil
        enrollingGuest = nil
        enrollmentWaitingForFocus = false
        verification = nil
        clearRejectedCommand()
        ownerContext?.invalidate()
        ownerContext = nil
        ownerRequest = nil
        wake?.cancel()
        wake = nil
        stopCapture()
        interruptListener.disarm()
        utteranceID = nil
        bilingual.stop()
        speaker.stopSpeaking(at: .immediate)
        setListenButton(active: false)
        setPhase(.standby, message)
        scheduleWake()
    }

    private func finishTurn(_ spoken: String) {
        clearRejectedCommand()
        let words = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let audio = voiceCapture
        stopCapture()
        if voiceTest {
            stop("Test complete · microphone off")
            setHeard(words)
            setReply("Check the words above. You can adjust the language or vocabulary in Voice setup.")
            return
        }
        guard !words.isEmpty else { stop("No speech heard · microphone off"); return }
        if ownerSamples == nil {
            let phrase = DeskCommand.withoutGreeting(words).lowercased().trimmingCharacters(in: .punctuationCharacters)
            if ["register this person", "register a person", "add this person", "is person ko register karo"].contains(phrase) {
                requireOwner("register a person on this Mac", fromVoice: true) {
                    self.stop("Microphone off")
                    self.showWindow()
                    self.showGuestVoices(register: true)
                }
                return
            }
            let command = DeskCommand.parse(words)
            if command == .ready || command == .stop {
                setHeard(words)
                handle(command, hindi: DeskCommand.casualHindi(words) != nil)
                return
            }
        }
        if let audio {
            verifyTurn(words, audio: audio)
            return
        }
        runTurn(words)
    }

    private func appCloseTargets(_ name: String) -> [NSRunningApplication] {
        guard !name.isEmpty else { return [] }
        let id = DeskCommand.appIDs[name]
        return NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  app.bundleIdentifier != "com.apple.finder" else { return false }
            if let id { return app.bundleIdentifier == id }
            return app.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    private func runTurn(_ words: String) {
        let command = DeskCommand.parse(words)
        if command != .confirmClose { pendingClose = nil }
        setHeard(words)
        setPhase(.thinking, "Processing your request")
        if pendingCalendarEvent == nil, voicePlanDraft == nil, !capturingPlan,
           showRequestedView(words) { return }
        if pendingCalendarEvent == nil, voicePlanDraft == nil, !capturingPlan,
           handleSelectedScreen(words) { return }
        if pendingCalendarEvent == nil, voicePlanDraft == nil, !capturingPlan,
           let event = VoiceIntent.scheduleEvent(words) {
            if case .calendarEvent(let draft) = event { presentCalendarDraft(draft); return }
            // The local language model can resolve less structured calendar requests.
            interpretSpeech(words, context: .none)
            return
        }
        if pendingCalendarEvent == nil, voicePlanDraft == nil, !capturingPlan,
           handleMemory(words, aloud: true) { return }
        if pendingCalendarEvent == nil, voicePlanDraft == nil, !capturingPlan,
           let request = VoiceIntent.workBeforeEvent(words) {
            suggestBeforeEvent(request.title, minutes: request.minutes, deadline: request.deadline)
            return
        }
        if let question = GeminiAdvice.question(in: words) { askGemini(question); return }
        if pendingCalendarEvent == nil, voicePlanDraft == nil, !capturingPlan,
           let reminder = VoiceIntent.reminder(words) {
            switch reminder {
            case .calendarEvent(let draft): presentCalendarDraft(draft)
            default: say("Tell me what to remind you about and give an exact time. For example, remind me to rehearse tomorrow at 6 PM.")
            }
            return
        }
        if awaitingAppName {
            awaitingAppName = false
            if command == .unknown, AppNavigation.application(named: words) != nil {
                handle(.openApp(words))
                return
            }
        }
        if pendingButtonPress != nil {
            if command == .confirmButtonPress { confirmButtonPress(); return }
            pendingButtonPress = nil
            if command == .cancel { say("Button press cancelled."); return }
        }
        if let completion = pendingTaskCompletion {
            if completion.expires <= Date() { pendingTaskCompletion = nil }
            else {
                let answer = DeskCommand.withoutGreeting(words).lowercased()
                    .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
                if command == .confirmTaskCompletion || ["yes", "yes please", "mark it done"].contains(answer) {
                    completeTask(completion.task, aloud: true)
                    return
                }
                pendingTaskCompletion = nil
                if command == .cancel || ["no", "no thanks"].contains(answer) {
                    say("Kept “\(completion.task.title)” open.")
                    return
                }
            }
        }
        if command == .quickControls { showQuickControls(); return }
        if command == .readLinkedInPost { readLinkedInPost(); return }
        if command == .screenPlan || command == .linkedInSaved {
            if command == .linkedInSaved, words.localizedCaseInsensitiveContains("hackathon") {
                if !hasHackathonContext { hackathonName = nil }
                hackathonContextUntil = Date().addingTimeInterval(15 * 60)
            }
            handle(command)
            return
        }
        if pendingCalendarEvent == nil, hasHackathonContext, command == .cancel {
            hackathonContextUntil = nil
            hackathonName = nil
            hackathonDeadlineEvidence = nil
            say("Cancelled the hackathon plan.")
            return
        }
        if hasHackathonContext, let name = hackathonName, let evidence = hackathonDeadlineEvidence,
           let year = VoiceIntent.confirmedHackathonYear(words) {
            reportHackathon(.hackathon(.init(name: name, cutoff: nil, deadlineText: evidence)), confirmedYear: year)
            return
        }
        if command == .bookHackathonPrep { handle(command); return }
        if !capturingPlan, pendingCalendarEvent == nil, voicePlanDraft == nil,
           case .web(let query) = command { askGemini(query, web: true); return }
        if VoiceIntent.needsHackathonContext(words) || (hasHackathonContext && command == .unknown) {
            if !hasHackathonContext { hackathonName = nil }
            proposedHackathonPrep = nil
            let source = hackathonName.map { "Previously identified hackathon: \($0)\nUser speech: \(words)" } ?? "User speech: \(words)"
            setPhase(.thinking, "Checking the hackathon details")
            interpretation = Task {
                let result = await VoiceIntent.hackathonDetails(from: source)
                guard !Task.isCancelled, canContinueVoice else { return }
                interpretation = nil
                reportHackathon(result)
            }
            return
        }
        if pendingCalendarEvent != nil {
            let answer = DeskCommand.withoutGreeting(words).lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?।")))
            if ["yes", "yes please", "go ahead", "add it", "save it", "add it to my schedule", "put it on my calendar"].contains(answer) {
                saveCalendarEvent()
                return
            }
            if ["no", "don't add it", "do not add it", "no thanks"].contains(answer) {
                pendingCalendarEvent = nil
                say("Calendar event discarded.")
                return
            }
            switch command {
            case .saveCalendarEvent, .saveReminder, .cancel, .stop: handle(command)
            default: interpretSpeech(words, context: .calendarConfirmation)
            }
            return
        }
        if voicePlanDraft != nil {
            switch command {
            case .savePlan, .reviewPlan, .cancel, .stop: handle(command)
            default: interpretSpeech(words, context: .planDraft)
            }
            return
        }
        let continuing = capturingPlan
        capturingPlan = false
        let plan: String
        switch command {
        case .stop, .cancel, .savePlan, .reviewPlan, .ready, .completeTask, .confirmTaskCompletion,
             .undoTaskCompletion, .pressButton, .confirmButtonPress: plan = ""
        default: plan = DeskCommand.planDraft(words, continuing: continuing)
        }
        if !plan.isEmpty {
            presentVoiceDraft(plan)
            return
        }
        let draft = DeskCommand.taskDraft(words)
        if !draft.isEmpty || DeskCommand.showTasks(words) {
            let hindi = words.range(of: #"(?i)\p{Devanagari}|aaj mujhe|mere kaam|meri list|list (?:mein|me) daal do"#,
                                    options: .regularExpression) != nil
            stop("Microphone off")
            showWorkList(draft: draft, hindi: hindi)
            return
        }
        if command == .unknown {
            let now = Date()
            let context: VoiceIntent.Context
            if let pending, pending.1 > now { context = .shortcutConfirmation }
            else if let pendingFocus, pendingFocus.1 > now { context = .focusConfirmation }
            else if let projectLink, projectLink.1 > now { context = .projectLink }
            else { context = .none }
            if context == .none, let enable = GeminiAdvice.chatToggle(words) {
                setGeminiChat(enable, aloud: true, hindi: words.lowercased().contains("baat") || words.contains("बात"))
                return
            }
            if context == .none, !geminiChat, GeminiAdvice.brainstorming(words) { askGemini(words); return }
            interpretSpeech(words, context: context)
            return
        }
        performVoiceCommand(command, words: words)
    }

    private func performVoiceCommand(_ command: DeskCommand, words: String) {
        if command != .confirmShortcut { pending = nil }
        if command != .confirmFocus { pendingFocus = nil }
        if command != .openProject { projectLink = nil }
        handle(command, hindi: DeskCommand.casualHindi(words) != nil || DeskCommand.hindiNote(words))
    }

    private func presentVoiceDraft(_ plan: String, followUp: String = "") {
        pending = nil
        pendingFocus = nil
        projectLink = nil
        if plan.utf16.count > 1000 {
            stop("Microphone off")
            showWorkList(draft: plan, hindi: false, plan: true)
        } else {
            voicePlanDraft = plan
            let tasks = plan.split(separator: "\n").map(String.init).joined(separator: ". ")
            let next = followUp.isEmpty ? "" : " " + followUp
            say("I have \(tasks).\(next) Would you like me to save it, review it, or discard it?")
        }
    }

    private func interpretSpeech(_ words: String, context: VoiceIntent.Context) {
        setPhase(.thinking, "Understanding what you said")
        interpretation?.cancel()
        interpretation = Task {
            let intent = await VoiceIntent.interpret(words, context: context)
            guard !Task.isCancelled, canContinueVoice else { return }
            interpretation = nil
            switch intent {
            case .command(.screenPlan):
                // Explicit screen requests are handled by runTurn before model inference.
                say("If you want me to read your screen, say “Read my screen” or press Option P.")
            case .command(let command):
                if context == .calendarConfirmation {
                    switch command {
                    case .saveCalendarEvent, .saveReminder, .cancel, .stop: handle(command)
                    default: say("Would you like me to add that event to Calendar or discard it?")
                    }
                } else if context == .planDraft {
                    switch command {
                    case .savePlan, .reviewPlan, .cancel, .stop, .bookHackathonPrep: handle(command)
                    default: say("There’s still a draft open. Would you like to save it or discard it?")
                    }
                } else {
                    performVoiceCommand(command, words: words)
                }
            case .draft(let plan) where context != .planDraft: presentVoiceDraft(plan)
            case .calendarEvent(let draft) where context != .planDraft:
                presentCalendarDraft(draft)
            case .calendarDetailsNeeded:
                say("Tell me the event name, day, and start time together so I can add it to Calendar.")
            case .hackathon:
                reportHackathon(intent)
            case .unavailable:
                if context == .none, geminiChat { askGemini(words, chat: true) }
                else { say("Natural-language understanding is unavailable. Check Apple Intelligence in System Settings.") }
            default:
                if context == .calendarConfirmation { say("Would you like me to add that event to Calendar or discard it?") }
                else if context == .planDraft { say("Would you like me to save or discard that draft?") }
                else if context == .none, geminiChat { askGemini(words, chat: true) }
                else { say("I heard you. What would you like me to do with that?") }
            }
        }
    }

    private func handleSelectedScreen(_ words: String) -> Bool {
        guard VoiceIntent.isSelectedScheduleRequest(words) else { return false }
        guard let selection = selectedScreenContext, selection.expires > Date() else {
            say("Select the event on screen with Option P, or tell me its name, day and time.")
            return true
        }
        setPhase(.thinking, "Checking the selected event")
        interpretation?.cancel()
        interpretation = Task {
            let intent = await VoiceIntent.interpretSelectedSchedule(selection.text)
            guard !Task.isCancelled, canContinueVoice else { return }
            interpretation = nil
            if case .calendarEvent(let draft) = intent {
                presentCalendarDraft(draft)
            } else {
                say("What event should I schedule, and on which day and time?")
            }
        }
        return true
    }

    private func presentCalendarDraft(_ draft: VoiceIntent.CalendarDraft) {
        pendingCalendarEvent = draft
        let date = DateFormatter.localizedString(from: draft.start, dateStyle: .full, timeStyle: .short)
        if draft.isReminder {
            say("Set a Calendar alert for \(draft.title) on \(date)? Say save the reminder or cancel.")
        } else {
            say("Add \(draft.title) on \(date), for \(draft.minutes) minutes, to your default calendar?")
        }
    }

    private func saveCalendarEvent() {
        guard let draft = pendingCalendarEvent else { say("Tell me what to add to your calendar first."); return }
        pendingCalendarEvent = nil
        guard draft.start > Date() else { say("That time has already passed. Tell me a new time."); return }
        let id = UUID()
        calendarRequest = id
        requestingPermission = true
        setPhase(.thinking, "Saving to Calendar")
        Task {
            let allowed: Bool
            if #available(macOS 14, *) {
                switch EKEventStore.authorizationStatus(for: .event) {
                case .fullAccess, .writeOnly: allowed = true
                default: allowed = (try? await events.requestWriteOnlyAccessToEvents()) == true
                }
            } else {
                allowed = (try? await events.requestAccess(to: .event)) == true
            }
            guard calendarRequest == id else { return }
            calendarRequest = nil
            requestingPermission = false
            guard allowed, let calendar = events.defaultCalendarForNewEvents else {
                say("I couldn’t access a writable default calendar. Check Calendar permissions in System Settings.")
                return
            }
            let event = EKEvent(eventStore: events)
            event.calendar = calendar
            event.title = draft.title
            event.startDate = draft.start
            event.endDate = draft.start.addingTimeInterval(TimeInterval(draft.minutes * 60))
            if draft.isReminder {
                event.availability = .free
                event.addAlarm(EKAlarm(relativeOffset: 0))
            }
            do {
                try events.save(event, span: .thisEvent)
                refreshDashboard()
                say(draft.isReminder ? "Saved the Calendar alert for \(draft.title)." : "Added \(draft.title) to your calendar.")
            } catch {
                say("Calendar couldn’t save that event. Try again when your calendar is available.")
            }
        }
    }

    private func setHeard(_ message: String) {
        heard.stringValue = "Heard: " + message
        heard.isHidden = message.isEmpty
    }

    private func setReply(_ message: String) {
        searchSuggestions.isHidden = true
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        reply.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph
        ]))
        reply.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    private func say(_ message: String) {
        interruptListener.disarm()
        stopCapture()
        wake?.cancel()
        wake = nil
        setReply(message)
        if quietMode {
            utteranceID = nil
            bilingual.stop()
            speaker.stopSpeaking(at: .immediate)
            if screenCaptureAfterReply {
                screenCaptureAfterReply = false
                captureScreenPlan()
            } else if active {
                beginTurn()
            } else {
                scheduleWake()
            }
            return
        }
        let line = AVSpeechUtterance(string: message)
        let hindi = message.range(of: #"\p{Devanagari}"#, options: .regularExpression) != nil
        let selected = settings.string(forKey: "speechLanguage") ?? "en-IN"
        line.voice = AVSpeechSynthesisVoice(language: hindi ? "hi-IN" : selected == "hi-IN" ? "en-IN" : selected)
            ?? AVSpeechSynthesisVoice(language: "en-US")
        utteranceID = ObjectIdentifier(line)
        bilingual.stop()
        if speaker.isSpeaking { speaker.stopSpeaking(at: .immediate) }
        canInterruptReply = active && ownerSamples == nil && !voiceTest && !requestingPermission &&
            message.range(of: #"(?i)\b(?:juno|juneau|wait)\b|जूनो"#, options: .regularExpression) == nil
        guard BilingualVoice.installed else { speaker.speak(line); return }
        setPhase(.thinking, "Preparing voice on this Mac")
        bilingual.speak(message, started: { [weak self] in
            guard let self else { return }
            self.speechSynthesizer(self.speaker, didStart: line)
        }, done: { [weak self] ok in
            guard let self, self.utteranceID == ObjectIdentifier(line) else { return }
            if ok { self.speechSynthesizer(self.speaker, didFinish: line) }
            else { self.speaker.speak(line) }
        })
    }

    private var canInterruptReply = false

    private func interruptReply() {
        guard canContinueVoice, canInterruptReply, utteranceID != nil else { return }
        // The interruption can only stop playback; the next turn still verifies the speaker.
        canInterruptReply = false
        utteranceID = nil
        screenCaptureAfterReply = false
        bilingual.stop()
        speaker.stopSpeaking(at: .immediate)
        beginTurn()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.utteranceID == id else { return }
            if self.canInterruptReply {
                self.setPhase(.speaking, "Say “Juno” or “wait” to interrupt")
                self.interruptListener.arm()
            } else {
                self.setPhase(.speaking, "Microphone paused during reply")
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.utteranceID == id else { return }
            self.interruptListener.disarm()
            self.utteranceID = nil
            if self.screenCaptureAfterReply {
                self.screenCaptureAfterReply = false
                self.captureScreenPlan()
                return
            }
            guard self.active else {
                self.setPhase(.standby, "Microphone off")
                self.scheduleWake()
                return
            }
            self.setPhase(.waking, "Reopening the microphone")
            let work = DispatchWorkItem { [weak self] in if self?.active == true { self?.beginTurn() } }
            self.wake = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.utteranceID == id else { return }
            self.stop("Voice reply interrupted")
        }
    }

    private func prepareFocus(hackathon: Bool, hindi: Bool = false) {
        guard focusSession == nil else {
            say(hindi ? "एक फोकस सेशन पहले से चल रहा है।" : "A focus session is already running. Say finish focus to log it.")
            return
        }
        let plan = sharedPlan()
        let now = Date()
        let upcoming = plan?.openFocus.filter { ($0.interval?.end ?? .distantPast) > now }
            .min { $0.start < $1.start }
        let project = hackathon ? plan?.project(named: "", hackathon: true) :
            (upcoming.flatMap { plan?.project(named: $0.title) } ?? plan?.project(named: ""))
        if hackathon, project == nil { say("Attach a plan with an active hackathon first."); return }
        pendingFocus = (project, Date().addingTimeInterval(75))
        if hindi {
            var message = project.map { "\($0.title)। \($0.step)। " } ?? ""
            message += "25 मिनट का फोकस टाइमर तैयार है।"
            if settings.string(forKey: "focusFolder") != nil { message += " आपका चुना हुआ प्रोजेक्ट फ़ोल्डर भी खुलेगा।" }
            if let name = focusShortcut() { message += " \(name) चलाने से पहले Mac की पुष्टि चाहिए होगी।" }
            if !settings.bool(forKey: "privateSyncEnabled") && settings.string(forKey: "sharedPlan") == nil { message += " समय लॉग करने के लिए पहले शेयर किया हुआ प्लान जोड़ लो।" }
            say(message + " शुरू करने के लिए बोलो, हाँ, फोकस शुरू करो।")
            return
        }
        var message = project.map { "\($0.title). \($0.step) A 25-minute focus timer is ready." }
            ?? "A 25-minute focus timer is ready."
        if settings.string(forKey: "focusFolder") != nil { message += " I’ll open your chosen project folder." }
        if let name = focusShortcut() { message += " I’ll ask you to authenticate before running \(name)." }
        if !settings.bool(forKey: "privateSyncEnabled") && settings.string(forKey: "sharedPlan") == nil { message += " Attach a shared plan to count this time toward your targets." }
        say(message + " Say confirm focus to start.")
    }

    private func focusShortcut() -> String? {
        let selected = settings.string(forKey: "focusShortcut") ?? ""
        return DeskCommand.allowedShortcut(selected, configured: settings.string(forKey: "approvedShortcuts") ?? "")
    }

    private func confirmFocus(hindi: Bool = false) {
        guard let (project, until) = pendingFocus, until > Date(), focusSession == nil else {
            pendingFocus = nil
            say(hindi ? "पहले बोलो, फोकस शुरू करो।" : "Ask me to start focus first.")
            return
        }
        pendingFocus = nil
        if let shortcut = focusShortcut() {
            guard !runningShortcut else { say("Wait for your current Shortcut to finish."); return }
            requireOwner("run your focus Shortcut and start a focus session") {
                self.startFocus(project, hindi: hindi)
                self.runShortcut(shortcut)
                self.openFocusFolder()
            }
        } else {
            startFocus(project, hindi: hindi)
            openFocusFolder()
        }
    }

    private func openFocusFolder() {
        guard let path = settings.string(forKey: "focusFolder") else { return }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
            NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    private func startFocus(_ project: DeskPlan.Project?, hindi: Bool = false) {
        let file = settings.bool(forKey: "privateSyncEnabled") ? accountHost.macFile
            : settings.string(forKey: "sharedPlan").map { URL(fileURLWithPath: $0) }
        focusSession = (UUID().uuidString, project?.title ?? "Focus session", project?.step ?? "Focus work", Date(), file, project)
        refreshDashboard()
        projectLink = project?.link.map { ($0, Date().addingTimeInterval(75)) }
        focusTimer = Timer.scheduledTimer(withTimeInterval: 25 * 60, repeats: false) { [weak self] _ in
            DispatchQueue.main.async { self?.finishFocus() }
        }
        let message = hindi ? "चलो, फोकस शुरू। \(project?.step ?? "टाइमर खत्म होगा तो बता दूँगा।")"
            : "Focus started. \(project?.step ?? "I’ll let you know when the timer ends.")"
        say(message + (projectLink == nil ? "" : hindi ? " लिंक खोलने के लिए बोलो, open project link." : " Say open project link to open its page."))
    }

    private func finishFocus(announce: Bool = true) {
        guard let session = focusSession else { say("There is no focus session running."); return }
        focusTimer?.invalidate()
        focusTimer = nil
        focusSession = nil
        refreshDashboard()
        let end = min(Date(), session.start.addingTimeInterval(25 * 60))
        let seconds = max(0, Int(end.timeIntervalSince(session.start)))
        if let file = session.file {
            var queue = focusLogs()
            queue.append(DeskPlan.FocusLog(file: file, id: session.id, title: session.title, step: session.step, start: session.start, end: end))
            saveFocusLogs(queue)
            if announce { flushFocusLogs() }
        }
        guard announce else { return }
        let message = "Focus session ended. \(seconds / 60) minutes and \(seconds % 60) seconds."
        if NSApp.isActive { say(message) } else { setReply(message); if !quietMode { NSSound.beep() } }
    }

    private func focusLogs() -> [DeskPlan.FocusLog] {
        guard let data = settings.data(forKey: "pendingFocusLogs") else { return [] }
        return (try? JSONDecoder().decode([DeskPlan.FocusLog].self, from: data)) ?? []
    }

    private func saveFocusLogs(_ logs: [DeskPlan.FocusLog]) {
        if let data = try? JSONEncoder().encode(logs) { settings.set(data, forKey: "pendingFocusLogs") }
    }

    private func flushFocusLogs(report: Bool = false) {
        guard !flushingFocus else { if report { say("Focus logs are updating.") }; return }
        let logs = focusLogs()
        guard !logs.isEmpty else { if report { say("There are no pending focus logs.") }; return }
        flushingFocus = true
        Task {
            let done = await Task.detached(priority: .utility) {
                logs.compactMap { log -> String? in
                    do { try log.write(); return log.id } catch { return nil }
                }
            }.value
            flushingFocus = false
            let remaining = focusLogs().filter { !done.contains($0.id) }
            saveFocusLogs(remaining)
            let message = remaining.isEmpty ? "Focus time saved to the shared plan." :
                "Some focus time is saved on this Mac. Say retry focus log when the shared file is available."
            if report && canContinueVoice { say(message) }
            else { setReply(message) }
            if remaining.contains(where: { entry in !logs.contains(where: { $0.id == entry.id }) }) { flushFocusLogs() }
        }
    }

    private func resumeProject(_ name: String) {
        guard let project = sharedPlan()?.project(named: name) else {
            say("Use the exact title in your attached plan.")
            return
        }
        if let link = project.link { projectLink = (link, Date().addingTimeInterval(60)) }
        say("\(project.title). \(project.step)" + (projectLink == nil ? "" : " Say open project link to open its page."))
    }

    private func handle(_ command: DeskCommand, hindi: Bool = false) {
        switch command {
        case .stop:
            sleepAssistant()
            if hindi { setReply("ठीक है, बातचीत रोक दी। फिर से शुरू करने के लिए Wake Juno दबाओ।") }
        case .ready: say("Hmm?")
        case .quickControls: showQuickControls()
        case .scheduledJobs: showScheduledJobs()
        case .quietMode(let enabled): setQuietMode(enabled)
        case .scroll(let up, let inJuno): scrollPage(up: up, inJuno: inJuno)
        case .pressButton(let label): previewButtonPress(label)
        case .confirmButtonPress: confirmButtonPress()
        case .help: say("Try start my day, start focus, continue my portfolio, review my progress, or open Calendar.")
        case .time: say(DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short))
        case .date: say(DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none))
        case .morning: showSchedule(week: false, morning: true)
        case .today: showSchedule(week: false, hindi: hindi)
        case .week: showSchedule(week: true, hindi: hindi)
        case .planBeforeEvent: planBeforeEvent()
        case .sharedPlan: readSharedPlan(progress: false)
        case .progress: readSharedPlan(progress: true)
        case .workload:
            say(workload().brief)
        case .nextTask: prepareNextTask()
        case .completeTask(let name):
            guard let task = completionTarget(name) else {
                say(name.isEmpty ? "Which task did you finish? Tell me its name." : "I couldn’t find a unique open task called “\(name)”. Tell me the title from your work list.")
                return
            }
            pendingTaskCompletion = (task, Date().addingTimeInterval(60))
            say("Mark “\(task.title)” done? Say “Yes, mark that task as complete” or “Cancel.”")
        case .confirmTaskCompletion: say("Tell me which task you completed first.")
        case .undoTaskCompletion: undoTaskCompletion(aloud: true)
        case .dictatePlan:
            capturingPlan = true
            say("Tell me what to add to your plan. I’ll read it back before saving.")
        case .savePlan(let share): saveVoicePlan(share: share)
        case .saveReminder:
            guard pendingCalendarEvent?.isReminder == true else { say("There’s no reminder waiting to be saved."); return }
            saveCalendarEvent()
        case .saveCalendarEvent: saveCalendarEvent()
        case .reviewPlan:
            guard let draft = voicePlanDraft else { say("Say update my plan to start a draft."); return }
            stop("Microphone off")
            showWorkList(draft: draft, hindi: false, plan: true)
        case .playDhun(let song):
            guard let url = DeskCommand.dhunPlaybackURL(song: song) else {
                say("Say the song title and optionally the artist."); return
            }
            guard let dhun = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "io.github.jaitak2121spec.dhun.desktop") else {
                say("Install Dhun on this Mac to play a song."); return
            }
            stop("Microphone off · opening Dhun")
            setReply("Sent “\(song)” to Dhun.")
            NSWorkspace.shared.open([url], withApplicationAt: dhun, configuration: .init()) { _, error in
                if error != nil { DispatchQueue.main.async { self.setReply("Couldn’t open Dhun. Check that it’s installed.") } }
            }
        case .screenPlan:
            screenCaptureAfterReply = true
            say("Select the part of your screen you want me to read.")
        case .readLinkedInPost: readLinkedInPost()
        case .linkedInSaved: openLinkedInSaved()
        case .bookHackathonPrep:
            guard let proposedHackathonPrep, proposedHackathonPrep.expires > Date() else {
                say("There’s no current prep slot to book. Ask me to plan around the hackathon first.")
                return
            }
            self.proposedHackathonPrep = nil
            presentCalendarDraft(proposedHackathonPrep.draft)
        case .voiceControl:
            stop("Microphone off · opening Accessibility")
            setReply("In Accessibility, open Voice Control to click, scroll, and dictate by voice.")
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess") {
                NSWorkspace.shared.open(url)
            }
        case .focus(let hackathon): prepareFocus(hackathon: hackathon, hindi: hindi)
        case .confirmFocus: confirmFocus(hindi: hindi)
        case .finishFocus: finishFocus()
        case .retryLog: flushFocusLogs(report: true)
        case .resume(let name): resumeProject(name)
        case .openProject:
            guard let (url, until) = projectLink, until > Date() else { say("Ask me to continue a saved project first."); return }
            stop("Microphone off · opening project")
            NSWorkspace.shared.open(url)
        case .closeApp(let name):
            let matches = appCloseTargets(name)
            guard matches.count == 1, let app = matches.first else {
                let message = matches.isEmpty ? "I couldn’t find a running app with that exact name. Try “Close Google Chrome”." :
                    "There’s more than one matching app. Please quit the one you want directly."
                if active { say(message) } else { setReply(message) }
                return
            }
            pendingClose = (app, Date().addingTimeInterval(30), active)
            let message = "Quit \(app.localizedName ?? name) and close all its windows? \(active ? "Say" : "Type") “Confirm close” or “Cancel”."
            if active { say(message) } else { setReply(message) }
        case .confirmClose:
            let request = pendingClose
            pendingClose = nil
            let message: String
            if let request, request.expires > Date(), request.spoken == active, !request.app.isTerminated {
                let name = request.app.localizedName ?? "the app"
                message = request.app.terminate() ? "Asked \(name) to quit. Check for any save prompts." : "\(name) declined the quit request."
            } else {
                message = "No current request to close an app."
            }
            if active { say(message) } else { setReply(message) }
        case .openApp(let name):
            guard !name.isEmpty else {
                awaitingAppName = active
                say(active ? "Which app should I open? Tell me its name." : "Include the app name. Try “Open Calculator”.")
                return
            }
            guard let url = AppNavigation.application(named: name) else {
                say("I couldn’t find one installed app with that name. Try saying its full name."); return
            }
            if Bundle(url: url)?.bundleIdentifier == Bundle.main.bundleIdentifier {
                showWindow()
                setReply("Juno is open.")
                return
            }
            let inBackground = active && backgroundVoice
            if inBackground {
                stopCapture()
                setPhase(.thinking, "Opening " + name)
            } else {
                stop("Microphone off · opening app")
            }
            let request = UUID()
            appOpeningRequest = request
            setReply("Opening " + name)
            let options = NSWorkspace.OpenConfiguration()
            options.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: options) { [weak self] opened, error in
                DispatchQueue.main.async {
                    guard let self, self.appOpeningRequest == request else { return }
                    self.appOpeningRequest = nil
                    let result: String
                    if let opened, error == nil {
                        result = "Opened " + (opened.localizedName ?? name) + "."
                    } else {
                        result = "Couldn’t open “\(name)”. " + (error?.localizedDescription ?? "macOS did not return a running app.")
                    }
                    if inBackground && self.canContinueVoice { self.say(result) }
                    else { self.setReply(result) }
                }
            }
        case .folder(let folder):
            let home = FileManager.default.homeDirectoryForCurrentUser
            let url = folder == "home" ? home : home.appendingPathComponent(folder.capitalized, isDirectory: true)
            stop("Microphone off · opening Finder")
            setReply("Opening " + folder)
            NSWorkspace.shared.open(url)
        case .web(let query): askGemini(query, web: true)
        case .browserSearch(let query): openWebSearch(query)
        case .remember(let text):
            withVoiceNotes(adding: text) { result in
                if !result.saved { self.say(hindi ? "नोट सेव नहीं हो पाया।" : "I couldn’t save your note.") }
                else if !result.synced { self.say(hindi ? "नोट इस मैक पर सेव है। सिंक फिर से कोशिश करेगा।"
                    : "Saved on this Mac. Sync will retry when you open Voice notes.") }
                else { self.say(hindi ? "ठीक है, नोट सेव कर दिया।" : "Saved your voice note.") }
            }
        case .notes: speakVoiceNotes(query: "", hindi: hindi)
        case .readNotes(let query): speakVoiceNotes(query: query, hindi: hindi)
        case .findNotes(let query): showVoiceNotes(query: query)
        case .timer(let seconds):
            timers.removeAll { !$0.isValid }
            guard timers.count < 8 else { say("There are already eight timers running."); return }
            timers.append(Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: false) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.setReply("Timer finished.")
                    if NSApp.isActive { self?.say("Timer finished.") } else if self?.quietMode == false { NSSound.beep() }
                }
            })
            say(seconds % 60 == 0 ? "Timer set for \(seconds / 60) minutes." : "Timer set for \(seconds) seconds.")
        case .shortcut(let name):
            guard !runningShortcut, let approved = DeskCommand.allowedShortcut(name, configured: settings.string(forKey: "approvedShortcuts") ?? "") else {
                say("That shortcut is not approved or another shortcut is running. Review your allowed list in Voice setup."); return
            }
            pending = (approved, Date().addingTimeInterval(40))
            say("Run \(approved)? Say confirm shortcut or cancel.")
        case .confirmShortcut:
            guard let request = pending, request.1 > Date(), !runningShortcut else { pending = nil; say("There’s no shortcut waiting for confirmation."); return }
            pending = nil
            requireOwner("allow the approved Shortcut to run") { self.runShortcut(request.0) }
        case .cancel: pending = nil; voicePlanDraft = nil; pendingCalendarEvent = nil; say("Cancelled.")
        case .unknown: say("I didn’t recognize that command. Say help for the list.")
        }
    }

    private func runShortcut(_ name: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] command in
            DispatchQueue.main.async {
                self?.runningShortcut = false
                self?.setReply(command.terminationStatus == 0 ? "Shortcut finished." : "Shortcut returned an error.")
            }
        }
        do {
            try process.run()
            runningShortcut = true
            say("Running \(name).")
        } catch { say("I couldn’t start that shortcut.") }
    }

    @objc private func openVoiceNotes() {
        openMemory()
    }

    private func handleMemory(_ words: String, aloud: Bool) -> Bool {
        guard let request = MemoryFolder.request(words) else { return false }
        switch request {
        case .open(let folder):
            if folder == "Schedule" {
                showSchedule(week: true, listEvents: true)
            } else {
                showVoiceNotes(query: "", folder: folder)
            }
        case .save(let folder, let text):
            fileMemory(text, folder: folder, aloud: aloud)
        }
        return true
    }

    private func showRequestedView(_ words: String) -> Bool {
        let phrase = DeskCommand.withoutGreeting(words).lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?।")))
        switch phrase {
        case "show my plan", "show me my plan", "open my plan", "show my workload":
            showWindow()
            showWorkload()
        case "show my schedule", "show me my schedule", "open my schedule", "show my calendar",
             "show my week", "show my week schedule":
            showWindow()
            showWeekSchedule()
        case "show my schedule today", "show today's schedule", "show my day":
            showWindow()
            showToday()
        case "show my plans", "open my plans", "show my memory", "open my memory":
            showWindow()
            openMemory()
        default: return false
        }
        return true
    }

    private func fileMemory(_ text: String, folder: String, aloud: Bool) {
        withVoiceNotes(adding: text, filing: folder) { result in
            let destination = MemoryFolder.title(folder)
            let message: String
            if !result.saved { message = "I couldn’t save that in \(destination)." }
            else if !result.synced { message = "Saved in \(destination) on this Mac. Sync will retry when you open Memory." }
            else { message = "Saved in \(destination)." }
            if aloud { self.say(message) } else { self.setReply(message) }
        }
    }

    private func openMemory() {
        stop("Microphone off")
        withVoiceNotes { result in
            let folders = MemoryFolder.folders(in: result.entries)
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 370, height: 32))
            for folder in folders {
                let count = result.entries.filter { MemoryFolder.includes(folder, note: $0) }.count
                picker.addItem(withTitle: "\(MemoryFolder.title(folder))   ·   \(count)")
                let symbol = folder == "Personality" ? "person.crop.circle" :
                    folder == "Schedule" ? "calendar" : folder == "Notes" ? "note.text" : "folder"
                picker.lastItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            }
            let alert = NSAlert()
            alert.messageText = "Memory"
            alert.informativeText = "Browse what Juno remembers. Each named plan has its own folder."
            alert.accessoryView = picker
            alert.addButton(withTitle: "Open folder")
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "File a note")
            alert.addButton(withTitle: "Open Calendar")
            switch alert.runModal().rawValue {
            case NSApplication.ModalResponse.alertFirstButtonReturn.rawValue:
                guard folders.indices.contains(picker.indexOfSelectedItem) else { return }
                self.showVoiceNotesPanel(query: "", result: result, folder: folders[picker.indexOfSelectedItem])
            case NSApplication.ModalResponse.alertThirdButtonReturn.rawValue:
                self.promptToFileMemory()
            case NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1:
                self.showWeekSchedule()
            default: break
            }
        }
    }

    private func promptToFileMemory(folder: String? = nil) {
        let alert = NSAlert()
        alert.messageText = "File a note"
        alert.informativeText = "Choose a folder. Use Plans / followed by a name for a separate plan."
        let name = NSTextField(string: folder.map(MemoryFolder.title) ?? "")
        name.placeholderString = "Folder, e.g. Plans / Hackathon"
        name.setAccessibilityLabel("Memory folder")
        let note = NSTextField(string: "")
        note.placeholderString = "What should Juno remember?"
        note.setAccessibilityLabel("Memory note")
        let form = NSStackView(views: [name, note])
        form.orientation = .vertical
        form.frame = NSRect(x: 0, y: 0, width: 370, height: 58)
        alert.accessoryView = form
        alert.window.initialFirstResponder = folder == nil ? name : note
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let text = note.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let destination = MemoryFolder.name(name.stringValue), !text.isEmpty else {
            setReply("Enter a folder name and something to remember.")
            return
        }
        fileMemory(text, folder: destination, aloud: false)
    }

    private func showVoiceNotes(query: String, folder: String? = nil) {
        stop("Microphone off")
        withVoiceNotes { result in self.showVoiceNotesPanel(query: query, result: result, folder: folder) }
    }

    private func showVoiceNotesPanel(query: String, result: VoiceNotes.Result, folder: String? = nil) {
        let alert = NSAlert()
        alert.messageText = folder.map(MemoryFolder.title) ?? "Search memory"
        if folder == "Schedule" { alert.informativeText = "Open Calendar for current events. Notes filed under Schedule are listed here." }
        let linked = settings.string(forKey: "voiceNotesFolder") != nil
        if linked && !result.synced { alert.informativeText = "Sync is unavailable. Showing saved and cached notes." }
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: linked ? "Change sync folder" : "Link sync folder")
        if linked { alert.addButton(withTitle: "Disconnect sync") }
        let addButtonIndex = linked ? 3 : 2
        alert.addButton(withTitle: "File a note")
        if folder == "Schedule" { alert.addButton(withTitle: "Open Calendar") }
        let search = NSSearchField(frame: NSRect(x: 0, y: 234, width: 410, height: 24))
        search.placeholderString = "Search voice notes"
        search.setAccessibilityLabel("Search voice notes")
        search.stringValue = query
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 410, height: 224))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        let results = NSTextView(frame: scroll.contentView.bounds)
        results.isEditable = false
        results.isSelectable = true
        results.font = .systemFont(ofSize: 15)
        results.textContainerInset = NSSize(width: 8, height: 10)
        results.isVerticallyResizable = true
        results.autoresizingMask = [.width]
        results.minSize = NSSize(width: 0, height: scroll.contentView.bounds.height)
        results.textContainer?.widthTracksTextView = true
        results.setAccessibilityLabel("Matching voice notes")
        scroll.documentView = results
        let body = NSView(frame: NSRect(x: 0, y: 0, width: 410, height: 258))
        body.addSubview(search)
        body.addSubview(scroll)
        alert.accessoryView = body
        let notes = result.entries.filter { entry in folder.map { MemoryFolder.includes($0, note: entry) } ?? true }
        func update() {
            let matches = notes.filter { DeskCommand.noteMatches($0.text, query: search.stringValue) }
            results.string = notes.isEmpty ? "No notes here yet. Choose File a note to add one."
                : matches.isEmpty ? "No matching notes." : matches.map { entry in
                    let path = entry.folder.map(MemoryFolder.title) ?? "Notes"
                    return folder == nil || folder == "Plans" ? "\(path)\n\(entry.text)" : entry.text
                }.joined(separator: "\n\n")
            results.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
        update()
        let observer = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification,
                                                               object: search, queue: .main) { _ in
            MainActor.assumeIsolated { update() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        alert.window.initialFirstResponder = search
        NSApp.activate(ignoringOtherApps: true)
        let choice = alert.runModal()
        if choice == .alertSecondButtonReturn { linkVoiceNotesFolder() }
        if choice == .alertThirdButtonReturn && linked {
            settings.removeObject(forKey: "voiceNotesFolder")
            setReply("Voice note sync disconnected.")
        }
        if choice.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + addButtonIndex {
            promptToFileMemory(folder: folder)
        }
        if folder == "Schedule",
           choice.rawValue == NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + addButtonIndex + 1 {
            showWeekSchedule()
        }
    }

    private func linkVoiceNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose the same private folder you linked on Android. Voice note text is saved in that folder."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.set(url.path, forKey: "voiceNotesFolder")
        withVoiceNotes { result in
            self.setReply(result.synced ? "Voice notes folder synced." : "Couldn’t sync voice notes. Check the folder connection.")
        }
    }

    private func withVoiceNotes(adding text: String? = nil, filing destination: String? = nil,
                                then: @escaping (VoiceNotes.Result) -> Void) {
        let request = UUID()
        noteRequest = request
        let folder = settings.string(forKey: "voiceNotesFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        let device = settings.string(forKey: "voiceNotesDevice") ?? UUID().uuidString.lowercased()
        settings.set(device, forKey: "voiceNotesDevice")
        let detail = text == nil ? "Checking voice notes" : "Saving voice note"
        setPhase(.thinking, detail)
        setReply(detail + "…")
        Task {
            let result = await VoiceNotes.update(folder: folder, device: device, adding: text, filing: destination)
            guard noteRequest == request else { return }
            noteRequest = nil
            if !active { setPhase(.standby, "Microphone off") }
            then(result)
        }
    }

    private func speakVoiceNotes(query: String, hindi: Bool) {
        withVoiceNotes { result in
            let matches = result.notes.filter { DeskCommand.noteMatches($0, query: query) }
            let preview = matches.prefix(2).map { String($0.prefix(500)) }.joined(separator: "। ")
            let message = preview.isEmpty ? (hindi ? "कोई मिलता हुआ नोट नहीं मिला।" : "I couldn’t find a matching note.") : preview
            let offline = result.synced ? "" : (hindi ? "सिंक उपलब्ध नहीं है। " : "Sync is unavailable. ")
            self.say(offline + message)
        }
    }
}

@main
enum DeskAssistantApp {
    @MainActor static func main() {
        if CommandLine.arguments.count == 2,
           let option = CommandLine.arguments.last,
           ["--enable-main-login", "--disable-main-login"].contains(option) {
            let enable = option == "--enable-main-login"
            do {
                try LoginWake.setMainLogin(enable)
                let state = SMAppService.mainApp.status
                if state == .requiresApproval {
                    print("Approve Juno in System Settings → General → Login Items & Extensions.")
                    exit(EXIT_FAILURE)
                }
                guard state == (enable ? .enabled : .notRegistered) else {
                    print("Unexpected login status", state.rawValue)
                    exit(EXIT_FAILURE)
                }
                print(enable ? "Start Juno at login enabled" : "Start Juno at login disabled")
            } catch { print("Main login registration failed", error); exit(EXIT_FAILURE) }
            return
        }
        if let option = CommandLine.arguments.dropFirst().first,
           ["--enable-login-listener", "--listener-status", "--disable-login-listener"].contains(option) {
            do {
                if option == "--enable-login-listener" { try LoginWake.enable() }
                if option == "--disable-login-listener" { try LoginWake.disable() }
                print("Listener registration", LoginWake.service.status.rawValue, "main login", SMAppService.mainApp.status.rawValue)
            } catch { print("Registration error", error); exit(EXIT_FAILURE) }
            return
        }
        if CommandLine.arguments.dropFirst().first == "--away-navigation" {
            let args = CommandLine.arguments
            guard args.count == 4, let timestamp = Double(args[3]),
                  abs(Date().timeIntervalSince1970 - timestamp / 1000) <= 12,
                  UserDefaults.standard.bool(forKey: "awayMode"),
                  AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
                  app.activationPolicy == .regular else { exit(EXIT_FAILURE) }
            let command = args[2]
            let press: CGEvent?, release: CGEvent?
            switch command {
            case "scroll up", "scroll down":
                press = AppNavigation.pageKey(up: command == "scroll up", down: true)
                release = AppNavigation.pageKey(up: command == "scroll up", down: false)
            case "next tab", "previous tab":
                guard ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac"]
                    .contains(app.bundleIdentifier ?? "") else { exit(EXIT_FAILURE) }
                press = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: true)
                release = CGEvent(keyboardEventSource: nil, virtualKey: 48, keyDown: false)
                let flags: CGEventFlags = command == "next tab" ? [.maskControl] : [.maskControl, .maskShift]
                press?.flags = flags
                release?.flags = flags
            default: exit(EXIT_FAILURE)
            }
            guard let press, let release, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
            else { exit(EXIT_FAILURE) }
            press.postToPid(app.processIdentifier)
            release.postToPid(app.processIdentifier)
            return
        }
        if CommandLine.arguments.contains("--private-plan-brief") {
            let limit = 4 * 1024 * 1024
            guard let data = try? FileHandle.standardInput.read(upToCount: limit + 1),
                  data.count <= limit, let plan = try? JSONDecoder().decode(DeskPlan.self, from: data),
                  plan.format == "opportunity-desk", plan.version == 1 else { exit(EXIT_FAILURE) }
            let stored = UserDefaults.standard.data(forKey: "taskCompletions") ?? Data()
            let completed = Set(((try? JSONDecoder().decode([DeskAssistant.TaskCompletion].self, from: stored)) ?? []).map(\.id))
            let now = Date()
            var workload = plan.workload(now: now, calendar: .current)
            if !completed.isEmpty { workload.ready.removeAll { completed.contains($0.completionID) } }
            workload.includeWorkLists([plan.workLists?["mac"] ?? "", plan.workLists?["android"] ?? ""],
                                      now: now, calendar: .current, completed: completed)
            print(String(workload.brief.prefix(4_000)))
            return
        }
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.contains("--self-test") {
            precondition(DeskCommand.parse("Hey, bro, आज क्या करना है भाई?") == .today)
            precondition(DeskCommand.parse("Hey Juno, update my plan") == .dictatePlan)
            precondition(DeskCommand.planDraft("Hey Juno, update my plan: draft a demo, then apply") == "draft a demo\napply")
            precondition(DeskCommand.parse("Save plan") == .savePlan(share: false))
            precondition(DeskCommand.parse("Save and share plan") == .savePlan(share: true))
            precondition(DeskCommand.parse("Review plan") == .reviewPlan)
            precondition(DeskCommand.parse("I completed this task.") == .completeTask(""))
            precondition(DeskCommand.parse("I completed COSMOTHON registration.") == .completeTask("COSMOTHON registration"))
            precondition(DeskCommand.parse("Mark register as done.") == .completeTask("register"))
            precondition(DeskCommand.parse("Undo completion") == .undoTaskCompletion)
            precondition(DeskCommand.parse("Juno, open the Calculator app.") == .openApp("calculator"))
            precondition(DeskCommand.parse("Please launch the app Safari.") == .openApp("safari"))
            precondition(DeskCommand.parse("Close chrome") == .closeApp("chrome"))
            precondition(DeskCommand.parse("Juno, could you please quit Google Chrome?") == .closeApp("google chrome"))
            precondition(DeskCommand.parse("Close the Calculator app, please.") == .closeApp("calculator"))
            precondition(DeskCommand.parse("Don't close Chrome") == .unknown)
            precondition(DeskCommand.parse("Confirm close.") == .confirmClose)
            precondition(DeskCommand.parse("Open the app") == .openApp(""))
            precondition(DeskCommand.parse("Click the Show Details button.") == .pressButton("Show Details"))
            precondition(DeskCommand.parse("Show the side bar button") == .pressButton("Show Sidebar"))
            precondition(DeskCommand.parse("Confirm button press") == .confirmButtonPress)
            precondition(DeskCommand.parse("Don't click Cancel") == .unknown)
            precondition(DeskCommand.parse("Cancel plan") == .cancel)
            precondition(DeskCommand.parse("Juno") == .ready)
            precondition(DeskCommand.parse("Juno plan my week") == .week)
            precondition(DeskCommand.parse("हे जूनो, आज क्या करना है") == .today)
            precondition(DeskCommand.parse("Hey Juno, plan my week") == .week)
            precondition(WakeListener.matches("Hey, Juno"))
            precondition(WakeListener.matches("Juno"))
            precondition(WakeListener.matches("जूनो"))
            precondition(WakeListener.matches("Hey Juno."))
            precondition(WakeListener.matches("Hey Juneau"))
            precondition(WakeListener.matches("हे जूनो"))
            precondition(WakeListener.matches("जुनो"))
            precondition(!WakeListener.matches("Junior"))
            precondition(!WakeListener.matches("you know"))
            precondition(!WakeListener.matches("Bruno"))
            precondition(WakeListener.interruptMatches("Juno!"))
            precondition(DeskCommand.isVoiceURL(URL(string: "orion-mac://listen")!))
            precondition(!WakeListener.matches("Hey, good one"))
            precondition(!WakeListener.matches("Juno works tomorrow"))
            precondition(DeskCommand.parse("Goodbye.") == .stop)
            precondition(DeskCommand.parse("Go to sleep.") == .stop)
            precondition(DeskCommand.parse("Could you look up COSMOTHON eligibility") == .web("COSMOTHON eligibility"))
            precondition(DeskCommand.parse("Update my plan to research COSMOTHON") == .unknown)
            precondition(DeskCommand.planDraft("Update my plan to research COSMOTHON") == "to research COSMOTHON")
            precondition(DeskCommand.parse("Look up my notes about COSMOTHON") == .findNotes("COSMOTHON"))
            precondition(DeskCommand.parse("Look up my schedule") == .week)
            precondition(GeminiAdvice.brainstorming("Help me brainstorm a demo"))
            precondition(GeminiAdvice.chatToggle("Juno, let’s chat") == true)
            precondition(GeminiAdvice.chatToggle("End chat.") == false)
            precondition(GeminiAdvice.chatToggle("Remember this: let’s chat") == nil)
            precondition(DeskCommand.parse("Remember that I study best after lunch") == .remember("I study best after lunch"))
            precondition(DeskCommand.parse("What do you remember about lunch?") == .readNotes("lunch"))
            precondition(!GeminiAdvice.brainstorming("Remember this: brainstorm a demo"))
            let searchFixture = Data(#"{"candidates":[{"content":{"parts":[{"text":"Results"}]},"groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://example.org/event","title":"Organizer"}},{"web":{"uri":"file:///private","title":"Invalid"}}],"searchEntryPoint":{"renderedContent":"<div>Search suggestions</div>"}}}]}"#.utf8)
            let searchAnswer = try! GeminiAdvice.decodeSearch(searchFixture)
            precondition(searchAnswer.answer == "Results" && searchAnswer.sources.count == 1 && !searchAnswer.suggestions.isEmpty)
            precondition(GeminiAdvice.question(in: "Juno, ask Gemini: Help with my plan") == "Help with my plan")
            precondition(GeminiAdvice.question(in: "What can I ask Gemini?") == nil)
            let geminiFixture = Data(#"{"candidates":[{"content":{"parts":[{"thought":true,"text":"internal"},{"text":"Which event?"}]}}]}"#.utf8)
            precondition((try? GeminiAdvice.decode(geminiFixture)) == "Which event?")
            precondition(VoiceIntent.route("saveEvent", detail: "", context: .none) == .clarify)
            precondition(VoiceIntent.route("saveEvent", detail: "", context: .calendarConfirmation) == .command(.saveCalendarEvent))
            precondition(VoiceIntent.CalendarDraft.parse(title: "Practice", localStart: "2099-02-30 14:30", minutes: 30) == nil)
            precondition(VoiceIntent.CalendarDraft.parse(title: "Practice", localStart: "2099-02-28 14:30", minutes: 30) != nil)
            if case .calendarEvent(let draft)? = VoiceIntent.scheduleEvent("Add demo rehearsal tomorrow at 6 PM for 45 minutes to my schedule") {
                precondition(draft.title == "demo rehearsal" && draft.minutes == 45 && !draft.isReminder)
            } else { preconditionFailure("Explicit calendar request should create a draft") }
            precondition(VoiceIntent.scheduleEvent("Schedule a job") == nil)
            precondition(VoiceIntent.isSelectedScheduleRequest("Add this to my schedule"))
            precondition(VoiceIntent.route("savePlan", detail: "", context: .none) == .clarify)
            precondition(VoiceIntent.route("savePlan", detail: "", context: .planDraft) == .command(.savePlan(share: false)))
            precondition(VoiceIntent.route("confirmShortcut", detail: "", context: .focusConfirmation) == .clarify)
            precondition(VoiceIntent.route("music", detail: "https://example.com", context: .none) == .clarify)
            precondition(VoiceIntent.route("plan", detail: "Draft the demo\nSend the application", context: .none) ==
                .draft("Draft the demo\nSend the application"))
            let a = [1.0, 0.0], b = [0.0, 1.0]
            let people = [OwnerVoice.Guest(name: "A", embeddings: [a,a,a], face: a),
                          OwnerVoice.Guest(name: "B", embeddings: [b,b,b], face: b)]
            precondition(OwnerVoice.recognizedName(voice: a, face: a, guests: people) == "A")
            precondition(OwnerVoice.recognizedName(voice: b, face: a, guests: people) == nil)
            precondition(OwnerVoice.recognizedName(voice: a, face: a, guests: people + [people[0]]) == nil)
            precondition(DeskCommand.playDhun("Kesariya").availableToGuest)
            precondition(!DeskCommand.savePlan(share: true).availableToGuest)
            precondition(!DeskCommand.shortcut("Focus").availableToGuest)
            precondition(DeskCommand.parse("Hey Juno, play Kesariya by Arijit Singh on Dhun.") == .playDhun("Kesariya by Arijit Singh"))
            precondition(DeskCommand.dhunPlaybackURL(song: "A+B & बारिश")?.absoluteString.contains("A%2BB%20%26") == true)
            precondition(DeskCommand.dhunPlaybackURL(song: "https://example.com") == nil)
            precondition(DeskCommand.casualHindi("अच्छा, week ka plan batao") == .week)
            precondition(DeskCommand.casualHindi("हाँ, फोकस शुरू करो।") == .confirmFocus)
            precondition(DeskCommand.casualHindi("हाँ") == nil)
            precondition(DeskCommand.taskDraft("Aaj mujhe report bhejni hai aur bag pack karna hai, yeh list mein daal do.")
                         == "report bhejni hai\nbag pack karna hai")
            let updateJSON = """
                {"tag_name":"v0.10.0","draft":false,"prerelease":false,"assets":[
                {"name":"Juno-Mac.zip","state":"uploaded",
                "browser_download_url":"https://github.com/jaitak2121-spec/Juno/releases/download/v0.10.0/Juno-Mac.zip"}]}
                """
            func update(_ json: String, installed: String = "0.9.0") -> AppUpdate? {
                try! AppUpdate.parse(Data(json.utf8), installed: installed)
            }
            precondition(update(updateJSON)?.version == "0.10.0")
            precondition(update(updateJSON, installed: "0.10.0") == nil)
            precondition(update(updateJSON, installed: "0.12.0") == nil)
            precondition(update(updateJSON.replacingOccurrences(of: "prerelease\":false", with: "prerelease\":true")) == nil)
            precondition(update(updateJSON.replacingOccurrences(of: "github.com", with: "example.com")) == nil)
            precondition(update(updateJSON.replacingOccurrences(of: "Juno-Mac.zip", with: "other.zip")) == nil)
            precondition(DeskCommand.parse("Hey, bro, open Safari") == .openApp("safari"))
            precondition(DeskCommand.parse("Hey Juno, open Safari") == .openApp("safari"))
            precondition(DeskCommand.parse("Hey Juno, plan my day") == .today)
            precondition(DeskCommand.parse("Hey, bro, plan my day") == .today)
            let reminderZone = TimeZone(identifier: "Asia/Kolkata")!
            let reminderNow = ISO8601DateFormatter().date(from: "2026-12-07T12:00:00+05:30")!
            let reminderTime = ISO8601DateFormatter().date(from: "2026-12-08T18:00:00+05:30")!
            let study = VoiceIntent.workBeforeEvent("Find me 45 minutes to study before 6 PM tomorrow",
                                                   now: reminderNow, zone: reminderZone)
            precondition(study?.title == "study" && study?.minutes == 45 && study?.deadline == reminderTime)
            let expectedReminder = VoiceIntent.calendarEvent(.init(title: "practice my demo", start: reminderTime,
                minutes: 1, isReminder: true))
            precondition(VoiceIntent.reminder("Remind me to practice my demo tomorrow at 6 p.m.", now: reminderNow, zone: reminderZone) == expectedReminder)
            precondition(VoiceIntent.reminder("Hey Juno, remind me tomorrow at 6 PM to practice my demo", now: reminderNow, zone: reminderZone) == expectedReminder)
            precondition(VoiceIntent.reminder("Remind me to practice my demo tomorrow", now: reminderNow, zone: reminderZone) == .reminderDetailsNeeded)
            precondition(VoiceIntent.reminder("Remind me today at 9 AM to practice", now: reminderNow, zone: reminderZone) == .reminderDetailsNeeded)
            precondition(VoiceIntent.reminder("Don't remind me tomorrow at 6 PM", now: reminderNow, zone: reminderZone) == nil)
            precondition(DeskCommand.parse("Save the reminder") == .saveReminder)
            precondition(DeskCommand.parse("Open quick controls") == .quickControls)
            precondition(DeskCommand.parse("Juno, open desktop voice control") == .openApp("freefall"))
            precondition(DeskCommand.parse("Turn on quiet mode") == .quietMode(true))
            precondition(DeskCommand.parse("Speak again") == .quietMode(false))
            precondition(DeskCommand.parse("Scroll down") == .scroll(up: false, inJuno: false))
            precondition(DeskCommand.parse("Scroll up in Juno") == .scroll(up: true, inJuno: true))
            precondition(DeskCommand.parse("Plan my week") == .week)
            precondition(DeskCommand.parse("Juno, start my day") == .morning)
            precondition(DeskCommand.parse("Start hackathon mode") == .focus(true))
            precondition(DeskCommand.parse("Continue my portfolio") == .resume("portfolio"))
            precondition(DeskCommand.parse("Confirm focus") == .confirmFocus)
            precondition(OwnerVoice.matches([0.8, 0.2], profile: [[1, 0], [0.9, 0.1], [1, 0.1]]))
            precondition(!OwnerVoice.matches([0, 1], profile: [[1, 0], [0.9, 0.1], [1, 0.1]]))
            precondition(DeskCommand.parse("Review my progress") == .progress)
            precondition(DeskCommand.parse("Show my prep plan") == .sharedPlan)
            precondition(DeskCommand.parse("What’s my plan?") == .workload)
            precondition(DeskCommand.parse("Whats my plan") == .workload)
            let calendar = Calendar(identifier: .gregorian)
            let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 9))!
            let end = start.addingTimeInterval(30 * 60)
            let busy = [DateInterval(start: start, end: end)]
            let event = start.addingTimeInterval(75 * 60)
            precondition(DeskCommand.focusStart(now: start, day: start, busy: busy, calendar: calendar,
                                                minutes: 45, before: event) == end)
            precondition(DeskCommand.focusStart(now: start, day: start, busy: busy, calendar: calendar,
                                                minutes: 60, before: event) == nil)
            precondition(DeskCommand.focusStart(now: start, day: start, busy: busy, calendar: calendar) == end)
            precondition(DeskCommand.focusStart(now: start.addingTimeInterval(12 * 3600), day: start, busy: [], calendar: calendar) == nil)
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let when = utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
            let stamp = Int64(when.timeIntervalSince1970 * 1000)
            let json = """
            {"format":"opportunity-desk","version":1,
            "goals":[{"title":"Portfolio","week":"Draft an outline","resumeStep":"Write the problem statement",
              "resumeLink":"https://example.com/portfolio"}],
            "workLists":{"android":"Apply for internships"},
            "targets":[{"id":"day-2026-11-30","date":"2026-11-30","zone":"UTC","minutes":30}],
            "sessions":[{"endedAt":\(stamp),"seconds":900,"completed":true}]}
            """
            let plan = try! JSONDecoder().decode(DeskPlan.self, from: Data(json.utf8))
            precondition(plan.nextAction(now: when, calendar: utc) == "Weekly goal: Draft an outline.")
            precondition(plan.progress(now: when, calendar: utc, weekly: false).contains("50 percent"))
            precondition(plan.project(named: "portfolio")?.step == "Write the problem statement")
            precondition(plan.project(named: "portfolio")?.link?.host == "example.com")
            precondition(DeskCommand.parse("Set a timer for five minutes") == .timer(300))
            precondition(DeskCommand.parse("Don't set a timer for five minutes") == .unknown)
            precondition(DeskCommand.parse("Remember this: prep for Friday") == .remember("prep for Friday"))
            precondition(DeskCommand.parse("Hey, bro, note kar lo: DevFest demo on Friday") == .remember("DevFest demo on Friday"))
            precondition(DeskCommand.parse("Search my notes for DevFest registration?") == .findNotes("DevFest registration"))
            precondition(DeskCommand.parse("नोट ढूँढो: पंजीकरण।") == .findNotes("पंजीकरण"))
            precondition(DeskCommand.parse("Hey, bro, read my notes about DevFest") == .readNotes("DevFest"))
            precondition(DeskCommand.parse("Note padho DevFest") == .readNotes("DevFest"))
            precondition(DeskCommand.parse("मेरे नोट दिखाओ।") == .findNotes(""))
            precondition(DeskCommand.parse("Search for DevFest") == .web("DevFest"))
            precondition(DeskCommand.noteMatches("DevFest: confirm registration", query: "REGISTRATION devfest"))
            precondition(!DeskCommand.noteMatches("DevFest: write the pitch", query: "devfest registration"))
            precondition(DeskCommand.parse("Run shortcut Focus Mode") == .shortcut("Focus Mode"))
            precondition(DeskCommand.allowedShortcut("focus mode", configured: "Focus Mode, Open Work") == "Focus Mode")
            precondition(DeskCommand.allowedShortcut("delete all", configured: "Focus Mode") == nil)
            precondition(DeskCommand.parse("open a shell and execute anything") != .confirmShortcut)
            precondition(DeskCommand.isVoiceURL(URL(string: "juno-mac://listen")!))
            precondition(!DeskCommand.isVoiceURL(URL(string: "juno-mac://listen?run=anything")!))
            precondition(DeskCommand.isVoiceURL(URL(string: "opportunitydesk-mac://listen")!))
            precondition(!DeskCommand.isVoiceURL(URL(string: "opportunitydesk-mac://listen?run=anything")!))
            precondition(DeskCommand.parse("Hey, bro, manage my work") == .workload)
            precondition(DeskCommand.parse("Plan this.") == .dictatePlan)
            precondition(DeskCommand.parse("Plan from screen") == .screenPlan)
            precondition(DeskCommand.parse("Could you read my screen?") == .screenPlan)
            precondition(DeskCommand.parse("Could you see what's on my screen?") == .screenPlan)
            precondition(DeskCommand.parse("Read this LinkedIn post and fit it into my schedule") == .readLinkedInPost)
            precondition(DeskCommand.parse("Read this post and tell me when I can prepare") == .readLinkedInPost)
            precondition(DeskCommand.parse("Don’t read this LinkedIn post") != .readLinkedInPost)
            precondition(WakeListener.interruptMatches("Wait."))
            precondition(WakeListener.interruptMatches("Juno"))
            precondition(!WakeListener.interruptMatches("I can wait a moment"))
            precondition(ScreenPlan.isBrowser("com.google.Chrome") && !ScreenPlan.isBrowser("com.apple.mail"))
            precondition(DeskCommand.parse("Could you see my last saved post on LinkedIn and adjust for that hackathon?") == .linkedInSaved)
            precondition(DeskCommand.parse("Book the prep slot") == .bookHackathonPrep)
            precondition(VoiceIntent.needsHackathonContext("I’m planning to take part in a hackathon. Would you adjust my plan?"))
            precondition(VoiceIntent.confirmedHackathonYear("It’s in 2026.".replacingOccurrences(of: "’", with: "'")) == 2026)
            precondition(VoiceIntent.confirmedHackathonYear("not 2026") == nil)
            precondition(DeskCommand.parse("Open voice control settings") == .voiceControl)
            precondition(DeskCommand.planDraft("Plan this: build a demo, then apply for internships. Then make one contribution.")
                == "build a demo\napply for internships\nmake one contribution")
            let workloadFixture = """
            {"format":"opportunity-desk","version":1,
            "opportunities":[
                {"title":"Future internship","state":"Committed","deadline":"2026-12-07","deadlineZone":"UTC"},
                {"title":"Timeboxed contribution","state":"Committed","deadline":"2026-11-30","deadlineTime":"14:00","deadlineZone":"UTC"},
                {"title":"Old application","state":"Committed","deadline":"2026-11-29","deadlineZone":"UTC"},
                {"title":"Hackathon","state":"Considering"}],
            "goals":[{"title":"Portfolio","week":"Publish a case study"}]}
            """
            let workload = try! JSONDecoder().decode(DeskPlan.self, from: Data(workloadFixture.utf8))
                .workload(now: when, calendar: utc)
            precondition(workload.ready.map(\.title) == ["Timeboxed contribution", "Future internship", "Portfolio"])
            precondition(workload.review == ["Old application · check cutoff", "Hackathon · considering"])
            var india = Calendar(identifier: .gregorian)
            india.timeZone = reminderZone
            var mixed = DeskPlan.Workload()
            mixed.includeWorkLists(["""
            COSMOTHON — Submit Round 1 by 13 Dec 2026, 11:59 p.m. IST. Use the organizer’s PPT template and export a PDF up to 20 MB.
            COSMOTHON — Check Round 1 results on 14 Dec. Demo day is 20 Dec.
            COSMOTHON — Official details: https://www.cosmino.space/hackathon
            outline project tasks
            COSMOTHON — Register by 12 Dec 2026, 11:59 p.m. IST.
            """], now: when, calendar: india)
            precondition(mixed.ready.map(\.title) == ["COSMOTHON — Register", "COSMOTHON — Submit Round 1", "outline project tasks"])
            precondition(mixed.ready[1].step.contains("PPT template"))
            precondition(mixed.references.count == 1 && mixed.milestones.count == 1)
            var afterCompletion = DeskPlan.Workload()
            afterCompletion.includeWorkLists(["COSMOTHON — Register by 12 Dec 2026, 11:59 p.m. IST.", "outline project tasks"],
                                             now: when, calendar: india, completed: [mixed.ready[0].completionID])
            precondition(afterCompletion.ready.map(\.title) == ["outline project tasks"])
            do {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                let file = directory.appendingPathComponent("plan.json")
                try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                try! Data(json.utf8).write(to: file)
                let log = DeskPlan.FocusLog(file: file, id: "smoke-focus", title: "Portfolio",
                                            step: "Write the problem statement", start: when, end: when.addingTimeInterval(600))
                try! log.write()
                try! log.write()
                try! DeskPlan.publishWorkList("Prepare a startup demo", to: file)
                let updated = try! DeskPlan.read(file)
                precondition(updated.sessions?.count == 2)
                precondition(updated.workLists == ["android": "Apply for internships", "mac": "Prepare a startup demo"])
                precondition(updated.progress(now: when, calendar: utc, weekly: false).contains("83 percent"))
                let notesFolder = directory.appendingPathComponent("shared", isDirectory: true)
                try! FileManager.default.createDirectory(at: notesFolder, withIntermediateDirectories: true)
                let phoneFile = notesFolder.appendingPathComponent("opportunity-desk-notes-00000000-0000-0000-0000-000000000001.json")
                let device = "00000000-0000-0000-0000-000000000002"
                let local = directory.appendingPathComponent("voice-notes.json")
                try! Data(#"["A legacy Mac note"]"#.utf8).write(to: local)
                let fixture = #"[{"id":"00000000-0000-0000-0000-000000000003","text":"DevFest is Friday","updatedAt":42}]"#
                try! Data(fixture.utf8).write(to: phoneFile)
                let result = VoiceNotes.load(directory: directory, folder: notesFolder, device: device, adding: "New Mac note")
                precondition(result.saved && result.synced && result.notes == ["New Mac note", "DevFest is Friday", "A legacy Mac note"])
                let macFile = notesFolder.appendingPathComponent("opportunity-desk-notes-" + device + ".json")
                precondition(try! JSONDecoder().decode([VoiceNote].self, from: Data(contentsOf: macFile)).count == 2)
                precondition(try! String(contentsOf: phoneFile, encoding: .utf8) == fixture)
                let tombstone = #"[{"id":"00000000-0000-0000-0000-000000000003","text":"","updatedAt":43,"deleted":true}]"#
                try! Data(tombstone.utf8).write(to: phoneFile)
                let afterDelete = VoiceNotes.load(directory: directory, folder: notesFolder, device: device, adding: nil)
                precondition(afterDelete.synced && afterDelete.notes == ["New Mac note", "A legacy Mac note"])
            }
            print("Mac commands, voice matching, and shared focus log checks passed.")
            return
        }
        let app = NSApplication.shared
        if let index = CommandLine.arguments.firstIndex(of: "--self-test-voice-indicator"),
           CommandLine.arguments.indices.contains(index + 1) {
            let folder = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let indicator = AssistantVoiceIndicator()
            for phase in [AssistantPhase.listening, .thinking, .speaking] {
                try! indicator.snapshot(phase: phase, to: folder.appendingPathComponent(phase.rawValue.lowercased() + ".png"))
            }
            return
        }
        if CommandLine.arguments.contains("--self-test-task-completion") {
            let suite = "app.opportunitydesk.test.\(UUID().uuidString)"
            let settings = UserDefaults(suiteName: suite)!
            defer { settings.removePersistentDomain(forName: suite) }
            settings.set(true, forKey: "quietReplies")
            let delegate = DeskAssistant(settings: settings)
            precondition(delegate.verifyWindow() && delegate.verifyCloseRouting() && delegate.verifyTaskCompletion())
            precondition(delegate.verifyScheduledJobs())
            print("Mac task completion, priority, undo and scheduled-job checks passed.")
            return
        }
        let delegate = DeskAssistant()
        if let check = CommandLine.arguments.firstIndex(of: "--self-test-window") {
            let snapshot = CommandLine.arguments.dropFirst(check + 1).first
            let state = CommandLine.arguments.dropFirst(check + 2).first.flatMap(AssistantPhase.init(rawValue:)) ?? .standby
            precondition(delegate.verifyWindow(snapshot: snapshot, phase: state))
            print("Mac assistant window built with microphone off.")
            return
        }
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
