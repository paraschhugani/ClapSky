import AppKit
import ApplicationServices
import CoreAudio

enum Skydive {
    static let bundleID = "com.openai.sky.dive"

    enum VoiceControl {
        case start(AXUIElement)
        case active
        case unavailable
    }

    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { !$0.isTerminated && $0.isFinishedLaunching }
    }

    static func reveal(_ app: NSRunningApplication?) -> Bool {
        let workspace = NSWorkspace.shared
        let chatGPT = workspace.urlForApplication(withBundleIdentifier: "com.openai.codex")
            ?? URL(fileURLWithPath: "/Applications/ChatGPT.app", isDirectory: true)
        let bundled = chatGPT.appendingPathComponent("Contents/Resources/Skydive.app", isDirectory: true)
        let urls = [app?.bundleURL, workspace.urlForApplication(withBundleIdentifier: bundleID), bundled]
        guard let url = urls.compactMap({ $0 }).first(where: { Bundle(url: $0)?.bundleIdentifier == bundleID }) else {
            return false
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        workspace.openApplication(at: url, configuration: config, completionHandler: nil)
        return true
    }

    static func microphoneActive(_ app: NSRunningApplication) -> Bool {
        var pid = app.processIdentifier
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: process))
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                         UInt32(MemoryLayout.size(ofValue: pid)), &pid, &size, &process) == noErr,
              process != kAudioObjectUnknown else { return false }

        address.mSelector = kAudioProcessPropertyIsRunningInput
        var active: UInt32 = 0
        size = UInt32(MemoryLayout.size(ofValue: active))
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &active) == noErr && active != 0
    }

    static func voiceControl(_ app: NSRunningApplication) -> VoiceControl {
        if microphoneActive(app) { return .active }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.1)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25

        // A named Session command can work even when Skydive's panel is hidden.
        if let menuBar = attribute(root, kAXMenuBarAttribute), CFGetTypeID(menuBar) == AXUIElementGetTypeID(),
           let session = children(menuBar as! AXUIElement).first(where: { label($0, kAXTitleAttribute) == "session" }) {
            let commands = children(session).flatMap(children)
            switch control(in: commands, until: deadline) {
            case .active: return .active
            case let .start(item): return .start(item)
            case .unavailable: break
            }
        }

        let containers = [kAXWindowRole, kAXGroupRole, kAXToolbarRole, kAXSplitGroupRole, kAXScrollAreaRole, kAXSheetRole]
        let buttonRoles = [kAXButtonRole, kAXCheckBoxRole]
        var queue = (attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter {
            attribute($0, kAXMinimizedAttribute) as? Bool != true
        }
        var start: AXUIElement?
        var index = 0
        while index < min(queue.count, 90), ProcessInfo.processInfo.systemUptime < deadline {
            let item = queue[index]
            index += 1
            let role = attribute(item, kAXRoleAttribute) as? String ?? ""
            if containers.contains(role) {
                queue.append(contentsOf: children(item).prefix(90 - min(queue.count, 90)))
            } else if buttonRoles.contains(role), attribute(item, kAXEnabledAttribute) as? Bool == true {
                switch classify(item) {
                case .active: return .active
                case .start: if start == nil { start = item }
                case .unavailable: break
                }
            }
        }
        return start.map(VoiceControl.start) ?? .unavailable
    }

    // Skydive can be listening while its only visible control is a small bubble.
    // Use the existing voice timer only during the opening animation.
    struct PanelRequest {
        enum Result { case waiting, open, unconfirmed }
        private let pid: pid_t
        private let deadline = ProcessInfo.processInfo.systemUptime + 4
        private var raised = false
        private var submitted = false

        init(_ app: NSRunningApplication) { pid = app.processIdentifier }

        private func owned(_ item: AXUIElement) -> Bool {
            var owner: pid_t = 0
            return AXUIElementGetPid(item, &owner) == .success && owner == pid
        }

        private func listening(_ item: AXUIElement) -> Bool {
            let value = label(item, kAXValueAttribute)
            return value == "listening" || (value.isEmpty && label(item, kAXValueDescriptionAttribute) == "listening")
        }

        mutating func advance(_ app: NSRunningApplication) -> Result {
            let now = ProcessInfo.processInfo.systemUptime
            guard now < deadline, !app.isTerminated, app.processIdentifier == pid,
                  app.bundleIdentifier == bundleID, !app.isHidden else { return .unconfirmed }
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.08)
            let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            var backdrop: AXUIElement?
            var bubble: AXUIElement?
            var queue: [AXUIElement] = []
            for window in windows.prefix(12) where owned(window) {
                if ProcessInfo.processInfo.systemUptime > now + 0.15 { return .waiting }
                let title = label(window, kAXTitleAttribute)
                switch title.isEmpty ? label(window, kAXDescriptionAttribute) : title {
                case "skydive launcher": queue.append(window)
                case "skydive composer backdrop": backdrop = window
                default: continue
                }
            }
            var index = 0
            while index < queue.count, ProcessInfo.processInfo.systemUptime < now + 0.15 {
                let item = queue[index]
                index += 1
                switch attribute(item, kAXRoleAttribute) as? String {
                case kAXWindowRole, kAXGroupRole:
                    queue.append(contentsOf: children(item).prefix(40 - queue.count))
                case kAXButtonRole:
                    guard owned(item), listening(item) else { continue }
                    switch label(item, kAXDescriptionAttribute) {
                    case "mute microphone": return .open
                    case "expand voice input": bubble = item
                    default: continue
                    }
                default: continue
                }
            }
            if !submitted, let bubble, owned(bubble),
               attribute(bubble, kAXEnabledAttribute) as? Bool == true,
               listening(bubble),
               label(bubble, kAXDescriptionAttribute) == "expand voice input" {
                // AX references can expire during the animation. Reacquire next tick
                // only on an explicit rejection, never after an ambiguous timeout.
                let result = AXUIElementPerformAction(bubble, kAXPressAction as CFString)
                submitted = result == .success || result == .cannotComplete
                if submitted { NSLog("ClapSky submitted Expand voice input.") }
            } else if !raised, !submitted, let backdrop {
                raised = true
                AXUIElementPerformAction(backdrop, kAXRaiseAction as CFString)
            }
            return .waiting
        }
    }

    static func pressStart(_ item: AXUIElement, app: NSRunningApplication) -> Bool {
        var owner: pid_t = 0
        guard AXUIElementGetPid(item, &owner) == .success,
              owner == app.processIdentifier, !app.isTerminated,
              attribute(item, kAXEnabledAttribute) as? Bool == true,
              case .start = classify(item), !microphoneActive(app) else { return false }

        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        // An app can time out while handling a press. Confirm before doing anything else.
        return result == .success || result == .cannotComplete
    }

    private static func control(in elements: [AXUIElement], until deadline: TimeInterval) -> VoiceControl {
        var start: AXUIElement?
        for item in elements.prefix(32) {
            if ProcessInfo.processInfo.systemUptime >= deadline { break }
            guard attribute(item, kAXEnabledAttribute) as? Bool == true else { continue }
            switch classify(item) {
            case .active: return .active
            case .start: if start == nil { start = item }
            case .unavailable: break
            }
        }
        return start.map(VoiceControl.start) ?? .unavailable
    }

    private static func classify(_ item: AXUIElement) -> VoiceControl {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
            switch label(item, name) {
            case "start voice", "start listening", "unmute microphone", "turn on microphone":
                return .start(item)
            case "stop voice", "stop listening", "mute microphone", "turn off microphone", "cancel voice connection":
                return .active
            default: continue
            }
        }
        return .unavailable
    }

    private static func label(_ item: AXUIElement, _ name: String) -> String {
        let raw = attribute(item, name) as? String ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(item, name as CFString, &value)
        return value
    }

    private static func children(_ item: AXUIElement) -> [AXUIElement] {
        attribute(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
}
