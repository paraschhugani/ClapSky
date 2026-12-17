import AppKit
import AVFAudio
import Carbon
import NaturalLanguage

final class Speech: NSObject, AVAudioPlayerDelegate {
    private let field = NSTextField()
    private let language = NSPopUpButton()
    private let status = NSTextField(labelWithString: "")
    private let readingStatus = NSTextField(labelWithString: "")
    private let languages = ["Auto", "English", "French", "German", "Spanish", "Portuguese"]
    private let languageCodes = ["en", "fr", "de", "es", "pt"]
    private lazy var window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 156),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: true)
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var synthesis: Process?
    private var workingDirectory: URL?
    private var player: AVAudioPlayer?
    private var previousApp: NSRunningApplication?
    private(set) var automatic = false
    private(set) var repliesPlayed = 0
    private(set) var busy = false
    private(set) var message: String?
    var onChange: (() -> Void)?

    func prepare() {
        configureMenu()
        language.addItems(withTitles: languages)
        language.selectItem(at: UserDefaults.standard.integer(forKey: "speechLanguage"))
        language.target = self
        language.action = #selector(saveLanguage)
        registerShortcut()
    }

    @objc private func saveLanguage() {
        UserDefaults.standard.set(language.indexOfSelectedItem, forKey: "speechLanguage")
    }

    func setReaderStatus(_ value: String) {
        readingStatus.stringValue = "Skydive  ·  " + value
    }

    func shutdown() {
        stopSpeech()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    private func configureWindow() {
        window.title = "ClapSky"
        window.isReleasedWhenClosed = false
        window.center()

        field.placeholderString = "Enter a reply to speak"
        field.setAccessibilityLabel("Text to speak")
        field.target = self
        field.action = #selector(speak)

        language.setAccessibilityLabel("Language")
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let test = NSButton(title: "Test Voice", target: self, action: #selector(testVoice))
        let stop = NSButton(title: "Stop", target: self, action: #selector(stopSpeech))
        let speak = NSButton(title: "Speak", target: self, action: #selector(speak))
        speak.keyEquivalent = "\r"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [language, spacer, test, stop, speak])
        controls.orientation = .horizontal
        controls.spacing = 8

        let layout = NSStackView(views: [readingStatus, field, controls, status])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 10
        layout.translatesAutoresizingMaskIntoConstraints = false
        if let content = window.contentView {
            content.addSubview(layout)
            NSLayoutConstraint.activate([
                layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
                layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
                layout.topAnchor.constraint(equalTo: content.topAnchor, constant: 19),
                field.widthAnchor.constraint(equalTo: layout.widthAnchor),
                controls.widthAnchor.constraint(equalTo: layout.widthAnchor),
                status.widthAnchor.constraint(equalTo: layout.widthAnchor),
            ])
        }
        window.initialFirstResponder = field
    }

    private func registerShortcut() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let registered = InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Speech>.fromOpaque(pointer).takeUnretainedValue().showInput()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        let key = EventHotKeyID(signature: 0x43575350, id: 1)
        if registered == noErr {
            RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey | cmdKey), key,
                                GetApplicationEventTarget(), 0, &hotKey)
        }
        status.stringValue = hotKey == nil ? "Shortcut unavailable. Use Quick Read in the menu." : "Quick Read shortcut  ⌃⌥⌘R"
    }

    @objc func showInput() {
        if window.initialFirstResponder == nil { configureWindow() }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
    }

    @objc private func speak() {
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if generate(text, language: languageCode(for: text)) {
            field.stringValue = ""
            if let previousApp, !previousApp.isTerminated {
                window.orderOut(nil)
                previousApp.activate(options: [])
            }
            previousApp = nil
        }
    }

    private func languageCode(for text: String) -> String {
        let choice = language.indexOfSelectedItem
        if choice > 0 { return languageCodes[choice - 1] }
        let inferred = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "en"
        return languageCodes.contains(inferred) ? inferred : "en"
    }

    func readReply(_ text: String) {
        _ = generate(text, language: languageCode(for: text), automatic: true)
    }

    @objc func testVoice() {
        _ = generate("Hello. Phonon is speaking locally on your Mac.", language: "en")
    }

    private func update(_ text: String, busy: Bool = false, finished: Bool = false) {
        self.busy = busy
        if !busy { automatic = false }
        message = finished ? nil : text
        status.stringValue = text
        onChange?()
    }

    private func generate(_ text: String, language: String, automatic: Bool = false) -> Bool {
        guard text.utf8.count <= 12_000 else {
            status.stringValue = "Enter up to 12,000 bytes of text per reply."
            return false
        }
        cancelPlayback()
        guard let worker = Bundle.main.url(forAuxiliaryExecutable: "ptts"),
              let model = Bundle.main.resourceURL?.appendingPathComponent("Phonon", isDirectory: true) else {
            update("Phonon files are missing.")
            return false
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("clapsky-speech-\(UUID())")
        let wav = dir.appendingPathComponent("speech.wav")
        let task = Process()
        task.executableURL = worker
        task.arguments = ["--model", model.path, "--lang", language, "--quant", "q8", "--device", "cpu",
                          "--threads", "2", "-o", wav.path, "--", text]
        task.environment = ["HF_HUB_OFFLINE": "1"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] completed in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: dir) }
                guard let self, self.synthesis === completed else { return }
                self.synthesis = nil
                self.workingDirectory = nil
                guard completed.terminationStatus == 0 else {
                    self.update("Phonon could not generate speech.")
                    return
                }
                self.play(wav)
            }
        }

        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try task.run()
            synthesis = task
            workingDirectory = dir
            self.automatic = automatic
            update("Generating speech…", busy: true)
            return true
        } catch {
            try? FileManager.default.removeItem(at: dir)
            update("Unable to start Phonon.")
            return false
        }
    }

    private func play(_ wav: URL) {
        do {
            let audio = try AVAudioPlayer(data: Data(contentsOf: wav))
            audio.delegate = self
            guard audio.play() else { throw CocoaError(.fileReadUnknown) }
            player = audio
            update("Speaking…", busy: true)
        } catch {
            update("Unable to play generated audio.")
        }
    }

    private func cancelPlayback() {
        if let synthesis, synthesis.isRunning { synthesis.terminate() }
        synthesis = nil
        if let workingDirectory { try? FileManager.default.removeItem(at: workingDirectory) }
        workingDirectory = nil
        player?.stop()
        player = nil
    }

    @objc func stopSpeech() {
        cancelPlayback()
        update("Ready", finished: true)
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard self.player === player else { return }
        self.player = nil
        if flag && automatic { repliesPlayed += 1 }
        update(flag ? "Playback finished" : "Playback ended early", finished: flag)
    }

    private func configureMenu() {
        let menuBar = NSMenu()
        let applicationItem = NSMenuItem()
        let applicationMenu = NSMenu()
        applicationMenu.addItem(withTitle: "Quit ClapSky", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        applicationItem.submenu = applicationMenu
        menuBar.addItem(applicationItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        menuBar.addItem(editItem)
        NSApplication.shared.mainMenu = menuBar
    }
}
