import AppKit
import ApplicationServices
import AVFAudio

private final class ClapSky: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private struct VoiceAttempt {
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        var revealed = false
        var pressedPID: pid_t?
    }

    private let preferences = UserDefaults.standard
    private let menu = NSMenu()
    private var statusItem: NSStatusItem!
    private var statusLine: NSMenuItem!
    private var lastResult: NSMenuItem!
    private var lastTrigger: NSMenuItem!
    private var listeningToggle: NSMenuItem!
    private var voiceTest: NSMenuItem!
    private var sensitivityItems: [NSMenuItem] = []
    private var triggerItems: [NSMenuItem] = []
    private var actionItems: [NSMenuItem] = []
    private let reader = ReplyReader()
    private let speech = Speech()
    private var readingToggle: NSMenuItem!
    private var readerStatus: NSMenuItem!
    private var permissionItem: NSMenuItem!
    private var stopItem: NSMenuItem!
    private let hasSpeech = Bundle.main.url(forAuxiliaryExecutable: "ptts") != nil
    private var reading: Bool { hasSpeech && preferences.bool(forKey: "readReplies") }

    private var mic: Microphone?
    private var inputObserver: NSObjectProtocol?
    private var captureGeneration = 0
    private var enabled = false
    private var requestingMic = false
    private var systemPauses: Set<String> = []
    private var attempt: VoiceAttempt?
    private var panel: Skydive.PanelRequest?
    private var voiceActive = false
    private var voiceTimer: Timer?
    private var result = "" { didSet { refreshMenu() } }

    private var sensitivity: Sensitivity {
        Sensitivity(rawValue: preferences.integer(forKey: "sensitivity")) ?? .balanced
    }
    private var mode: TriggerMode {
        if let saved = preferences.object(forKey: "triggerMode") as? Int,
           let mode = TriggerMode(rawValue: saved) { return mode }
        return preferences.integer(forKey: "clapCount") == 2 ? .doubleOrPhrase : .singleOrPhrase
    }
    private var detectOnly: Bool { preferences.bool(forKey: "detectOnly") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        preferences.register(defaults: ["sensitivity": Sensitivity.balanced.rawValue, "readReplies": true])
        buildMenu()
        if hasSpeech { speech.prepare() }
        speech.onChange = { [weak self] in self?.playbackChanged() }
        reader.onStatus = { [weak self] in self?.refreshMenu() }
        reader.onReply = { [weak self] text in
            guard let self, self.reading, self.systemPauses.isEmpty else { return }
            self.speech.readReply(text)
        }
        reader.onDisconnect = { [weak self] in
            if self?.speech.automatic == true { self?.speech.stopSpeech() }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(forName: event, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == Skydive.bundleID { self?.reader.skydiveChanged() }
            }
        }
        workspace.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification,
                              object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == "com.apple.systempreferences" { self?.reader.skydiveChanged() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self, self.reading, self.systemPauses.isEmpty else { return }
            self.reader.setEnabled(true)
        }
        observe(workspace, NSWorkspace.willSleepNotification, reason: "sleep", paused: true)
        observe(workspace, NSWorkspace.didWakeNotification, reason: "sleep", paused: false)
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, reason: "session", paused: true)
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification, reason: "session", paused: false)
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked"), reason: "lock", paused: true)
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked"), reason: "lock", paused: false)
        reader.setEnabled(reading)
        if reading, !CGPreflightScreenCaptureAccess(), !preferences.bool(forKey: "requestedScreenAccess") {
            requestScreenAccess()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        enabled = false
        stopCapture()
        clearVoiceTracking()
        reader.setEnabled(false)
        speech.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasSpeech { speech.showInput() }
        return true
    }

    private func buildMenu() {
        menu.autoenablesItems = false
        menu.delegate = self
        statusLine = item("ClapSky — Paused")
        lastResult = item("")
        lastResult.isHidden = true
        menu.addItem(statusLine)
        lastTrigger = item("")
        lastTrigger.isHidden = true
        menu.addItem(lastTrigger)
        menu.addItem(lastResult)
        menu.addItem(.separator())

        listeningToggle = item("Enable Listening", #selector(toggleListening))
        menu.addItem(listeningToggle)
        triggerItems = choices("Trigger", TriggerMode.allCases.map(\.title), #selector(selectTrigger))
        sensitivityItems = choices("Clap Sensitivity", Sensitivity.allCases.map(\.title), #selector(selectSensitivity))
        actionItems = choices("When Detected", ["Start Skydive Voice", "Detect Only"], #selector(selectAction))

        if hasSpeech { addSpeechItems() }

        menu.addItem(.separator())
        voiceTest = item("Test Start Skydive Voice", #selector(testVoice))
        menu.addItem(voiceTest)
        let settings = ["Microphone", "Accessibility"] + (hasSpeech ? ["Screen Recording"] : [])
        _ = choices("System Settings", settings, #selector(openPrivacyPane))
        menu.addItem(.separator())
        menu.addItem(item("Quit ClapSky", #selector(quit)))

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.menu = menu
        refreshMenu()
    }

    private func addSpeechItems() {
        menu.addItem(.separator())
        readingToggle = item("Read Skydive Replies", #selector(toggleReading))
        readerStatus = item("")
        permissionItem = item("Allow Screen Recording…", #selector(requestScreenAccess))
        stopItem = item("Stop Speaking", #selector(stopSpeaking))
        menu.addItem(readingToggle)
        menu.addItem(readerStatus)
        menu.addItem(permissionItem)
        menu.addItem(stopItem)
        let quickRead = item("Quick Read…", #selector(Speech.showInput))
        quickRead.target = speech
        menu.addItem(quickRead)
        let preview = item("Test Phonon Voice", #selector(Speech.testVoice))
        preview.target = speech
        menu.addItem(preview)
    }

    private func item(_ title: String, _ action: Selector? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.isEnabled = action != nil
        return entry
    }

    private func choices(_ title: String, _ titles: [String], _ action: Selector) -> [NSMenuItem] {
        let parent = item(title)
        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false
        let items = titles.enumerated().map { index, name in
            let entry = item(name, action)
            entry.tag = index
            submenu.addItem(entry)
            return entry
        }
        parent.submenu = submenu
        parent.isEnabled = true
        menu.addItem(parent)
        return items
    }

    private func refreshMenu() {
        let state: (String, String)
        if requestingMic { state = ("Waiting for microphone permission", "ellipsis") }
        else if !systemPauses.isEmpty { state = ("Paused", "hands.clap") }
        else if attempt != nil { state = ("Starting Skydive voice…", "ellipsis") }
        else if voiceActive { state = ("Skydive voice active", "mic.fill") }
        else if mic != nil { state = ("Listening for " + mode.title, "hands.clap.fill") }
        else { state = ("Listening paused", "hands.clap") }

        statusLine.title = "ClapSky — \(state.0)"
        statusItem.button?.image = NSImage(systemSymbolName: state.1, accessibilityDescription: statusLine.title)
        statusItem.button?.setAccessibilityLabel(statusLine.title)
        statusItem.button?.toolTip = statusLine.title
        lastResult.title = result
        lastResult.isHidden = result.isEmpty
        listeningToggle.title = enabled ? "Pause Listening" : "Enable Listening"
        listeningToggle.isEnabled = !requestingMic
        voiceTest.isEnabled = !requestingMic && systemPauses.isEmpty && attempt == nil && !voiceActive
        if hasSpeech { refreshSpeechItems() }
        for item in triggerItems { item.state = item.tag == mode.rawValue ? .on : .off }
        for item in sensitivityItems {
            item.state = item.tag == sensitivity.rawValue ? .on : .off
            item.isEnabled = mode.clapCount > 0
        }
        for item in actionItems { item.state = item.tag == (detectOnly ? 1 : 0) ? .on : .off }
    }

    private func refreshSpeechItems() {
        readingToggle.state = reading ? .on : .off
        let count = speech.repliesPlayed
        let summary = count > 0 ? "\(reader.status) · \(count) read" : reader.status
        readerStatus.title = speech.message ?? summary
        readerStatus.isHidden = !reading && speech.message == nil
        speech.setReaderStatus(reading ? summary : "Off")
        permissionItem.isHidden = !reading || CGPreflightScreenCaptureAccess()
        stopItem.isEnabled = speech.busy
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if reading, systemPauses.isEmpty { reader.skydiveChanged() }
        refreshMenu()
    }

    @objc private func toggleReading() {
        preferences.set(!reading, forKey: "readReplies")
        reader.setEnabled(reading && systemPauses.isEmpty)
        if reading, !CGPreflightScreenCaptureAccess() { requestScreenAccess() }
        refreshMenu()
    }

    @objc private func requestScreenAccess() {
        if preferences.bool(forKey: "requestedScreenAccess") {
            openSettings("Privacy_ScreenCapture")
        } else {
            preferences.set(true, forKey: "requestedScreenAccess")
            CGRequestScreenCaptureAccess()
        }
        reader.skydiveChanged()
    }

    private func playbackChanged() {
        // Keep the Mac's own spoken reply from triggering a fresh clap.
        if speech.busy {
            if mic != nil { stopCapture() }
            refreshMenu()
        } else {
            resumeAfterDelay()
        }
    }

    @objc private func stopSpeaking() {
        reader.cancelPending()
        speech.stopSpeech()
    }

    @objc private func toggleListening() {
        if enabled {
            enabled = false
            stopCapture()
            clearVoiceTracking()
            result = ""
            return
        }
        if !detectOnly, !checkAccessibility() { return }

        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            enableCapture()
        case .undetermined:
            requestingMic = true
            refreshMenu()
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.requestingMic = false
                    if granted { self.enableCapture() }
                    else { self.result = "Allow ClapSky in Microphone settings." }
                }
            }
        default:
            result = "Allow ClapSky in Microphone settings."
            openSettings("Privacy_Microphone")
        }
    }

    private func enableCapture() {
        enabled = true
        result = ""
        startCapture()
    }

    private func startCapture() {
        guard enabled, systemPauses.isEmpty, mic == nil, attempt == nil, !voiceActive, !speech.busy else { return }
        if !detectOnly, let app = Skydive.running, case .active = Skydive.voiceControl(app) {
            voiceActive = true
            scheduleVoiceCheck(after: 1)
            refreshMenu()
            return
        }
        let microphone = Microphone()
        captureGeneration += 1
        let generation = captureGeneration
        do {
            try microphone.start(sensitivity: sensitivity, mode: mode) { [weak self] event in
                guard let self, self.captureGeneration == generation, self.mic != nil else { return }
                self.detected(event)
            }
            mic = microphone
            inputObserver = microphone.observeInputChanges { [weak self] in
                guard let self, self.captureGeneration == generation else { return }
                self.stopCapture()
                self.resumeAfterDelay()
            }
        } catch is WakePhrase.Failure {
            enabled = false
            result = "Wake phrase unavailable. Choose a clap-only trigger."
        } catch {
            enabled = false
            NSLog("ClapSky microphone start failed: %@", error.localizedDescription)
            result = "Microphone unavailable. Check Sound settings."
        }
        refreshMenu()
    }

    private func stopCapture() {
        captureGeneration += 1
        if let inputObserver { NotificationCenter.default.removeObserver(inputObserver) }
        inputObserver = nil
        mic?.stop()
        mic = nil
    }

    private func resumeAfterDelay() {
        let generation = captureGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.captureGeneration == generation else { return }
            self.startCapture()
        }
        refreshMenu()
    }

    private func detected(_ event: Microphone.Event) {
        let label: String
        switch event {
        case .clap: label = mode.clapCount == 2 ? "Two claps" : "Clap"
        case .phrase: label = "“Hey Skydive”"
        case .keywordError:
            enabled = false
            stopCapture()
            result = "Wake phrase paused. Try enabling listening again."
            return
        }
        lastTrigger.title = "\(label) detected at \(Date.now.formatted(date: .omitted, time: .standard))"
        lastTrigger.isHidden = false
        if detectOnly { return }
        guard AXIsProcessTrusted() else {
            enabled = false
            stopCapture()
            result = "Allow ClapSky in Accessibility settings."
            return
        }
        beginVoice()
    }

    @objc private func testVoice() {
        if checkAccessibility() { beginVoice() }
    }

    private func beginVoice() {
        guard systemPauses.isEmpty, attempt == nil, !voiceActive else { return }
        stopCapture()
        attempt = VoiceAttempt()
        result = ""
        checkVoice()
    }

    private func checkVoice() {
        guard AXIsProcessTrusted() else {
            finishVoice("Allow ClapSky in Accessibility settings.")
            return
        }
        let running = Skydive.running
        if voiceActive {
            if let running, case .active = Skydive.voiceControl(running) {
                if var request = panel {
                    switch request.advance(running) {
                    case .waiting:
                        panel = request
                        scheduleVoiceCheck(after: 0.25)
                        return
                    case .open:
                        NSLog("ClapSky verified expanded Skydive voice input is listening.")
                        result = ""
                    case .unconfirmed:
                        NSLog("ClapSky could not confirm the expanded Skydive voice input.")
                        result = "Voice active. Check the blue Skydive bubble."
                    }
                    panel = nil
                }
                scheduleVoiceCheck(after: 1)
            } else {
                finishVoice("")
            }
            return
        }
        guard var request = attempt else { return }
        let state = running.map(Skydive.voiceControl) ?? .unavailable
        if case .active = state, let running {
            attempt = nil
            voiceActive = true
            // Don't change the panel of an unrelated voice session.
            if request.pressedPID == running.processIdentifier {
                NSLog("ClapSky confirmed Skydive voice activation.")
                panel = Skydive.PanelRequest(running)
            }
            reader.skydiveChanged()
            result = ""
            scheduleVoiceCheck(after: panel == nil ? 1 : 0.25)
            return
        }
        if ProcessInfo.processInfo.systemUptime >= request.deadline {
            finishVoice(request.pressedPID != nil ? "Skydive voice start could not be confirmed." : "Open Skydive and check its voice setup.")
            return
        }

        if request.pressedPID == nil {
            if case let .start(control) = state, let running, !running.isHidden || request.revealed {
                request.pressedPID = running.processIdentifier
                attempt = request
                guard Skydive.pressStart(control, app: running) else {
                    finishVoice("Skydive could not start voice.")
                    return
                }
            } else if !request.revealed {
                guard Skydive.reveal(running) else {
                    finishVoice("Set up Skydive in ChatGPT first.")
                    return
                }
                request.revealed = true
                attempt = request
                scheduleVoiceCheck(after: 0.35)
                return
            }
        }
        scheduleVoiceCheck(after: 0.25)
    }

    private func scheduleVoiceCheck(after interval: TimeInterval) {
        voiceTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in self?.checkVoice() }
        timer.tolerance = interval * 0.2
        voiceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func clearVoiceTracking() {
        voiceTimer?.invalidate()
        voiceTimer = nil
        attempt = nil
        panel = nil
        voiceActive = false
    }

    private func finishVoice(_ message: String) {
        clearVoiceTracking()
        result = message
        resumeAfterDelay()
    }

    private func checkAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        result = "Allow ClapSky in Accessibility settings, then try again."
        return false
    }

    @objc private func selectTrigger(_ sender: NSMenuItem) {
        preferences.set(sender.tag, forKey: "triggerMode")
        resetCapture()
    }

    @objc private func selectSensitivity(_ sender: NSMenuItem) {
        preferences.set(sender.tag, forKey: "sensitivity")
        resetCapture()
    }

    @objc private func selectAction(_ sender: NSMenuItem) {
        if sender.tag == 0, enabled, !checkAccessibility() { return }
        preferences.set(sender.tag == 1, forKey: "detectOnly")
        if detectOnly { clearVoiceTracking() }
        resetCapture()
    }

    private func resetCapture() {
        stopCapture()
        result = ""
        startCapture()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, reason: String, paused: Bool) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if paused {
                self.systemPauses.insert(reason)
                self.reader.setEnabled(false)
                self.speech.stopSpeech()
                self.stopCapture()
                self.clearVoiceTracking()
                self.refreshMenu()
            } else {
                self.systemPauses.remove(reason)
                if self.systemPauses.isEmpty { self.reader.setEnabled(self.reading) }
                self.resumeAfterDelay()
            }
        }
    }

    @objc private func openPrivacyPane(_ sender: NSMenuItem) {
        openSettings(["Privacy_Microphone", "Privacy_Accessibility", "Privacy_ScreenCapture"][sender.tag])
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() { NSApplication.shared.terminate(nil) }
}

let app = NSApplication.shared
private let delegate = ClapSky()
app.delegate = delegate
app.run()
