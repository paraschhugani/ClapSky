import AppKit
import ScreenCaptureKit

// ScreenCaptureKit can emit just one frame for static content. Settle with
// a timer, and cancel that timer on any changed or cleared text.
final class ReplyGate {
    private var baseline: Bool
    private var current: Int?
    private var timer: Timer?
    private let deliver: (String) -> Void

    init(skipInitial: Bool, deliver: @escaping (String) -> Void) {
        baseline = skipInitial
        self.deliver = deliver
    }

    func observe(_ text: String?) {
        let key = text.map(Self.identity)
        if baseline {
            baseline = false
            current = key
            return
        }
        guard current != key else { return }
        current = key
        cancel()
        guard let text else { return }
        let delay = Timer(timeInterval: 0.72, repeats: false) { [weak self] _ in
            self?.deliver(text)
        }
        timer = delay
        RunLoop.main.add(delay, forMode: .common)
    }

    static func identity(_ text: String) -> Int {
        text.lowercased().filter { $0.isLetter || $0.isNumber }.hashValue
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    deinit { cancel() }
}

private final class OverlayOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    // Accessed only on the serial frame queue.
    private var lastCrop: Int?
    private var firstFrame = true
    var onChange: ((String?) -> Void)?
    var onFailure: (() -> Void)?

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid,
              let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let status = info.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue, let frame = buffer.imageBuffer else { return }
        autoreleasepool {
            let crop = ReplyText.crop(frame)
            guard firstFrame || crop?.fingerprint != lastCrop else { return }
            firstFrame = false
            lastCrop = crop?.fingerprint
            let text = crop.flatMap { ReplyText.recognize($0.image) }
            DispatchQueue.main.async { [weak self] in self?.onChange?(text) }
        }
    }
}

final class ReplyReader {
    private struct Connection {
        let stream: SCStream
        let output: OverlayOutput
        let gate: ReplyGate
        var ready = false
    }

    private let frames = DispatchQueue(label: "ClapSky.Vision", qos: .utility)
    private var connections = [CGWindowID: Connection]()
    private var owner: NSRunningApplication?
    private var timer: Timer?
    private var generation = 0
    private var searching = false
    private var initialScan = false
    private var recent: (key: Int, time: TimeInterval)?
    private var enabled = false
    private(set) var status = "Off" {
        didSet { if status != oldValue { onStatus?() } }
    }
    var onStatus: (() -> Void)?
    var onReply: ((String) -> Void)?
    var onDisconnect: (() -> Void)?

    func setEnabled(_ value: Bool) {
        enabled = value
        reset()
        guard enabled else { status = "Off"; return }
        initialScan = true
        refresh()
    }

    func skydiveChanged() {
        guard enabled else { return }
        if owner?.isTerminated == true { reset() }
        refresh()
    }

    func cancelPending() {
        for connection in connections.values { connection.gate.cancel() }
    }

    private func reset() {
        generation += 1
        searching = false
        timer?.invalidate()
        timer = nil
        for id in Array(connections.keys) { remove(id) }
        owner = nil
        recent = nil
        onDisconnect?()
    }

    private func remove(_ id: CGWindowID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        connection.gate.cancel()
        connection.output.onChange = nil
        connection.output.onFailure = nil
        connection.stream.stopCapture(completionHandler: nil)
    }

    private func refresh() {
        guard enabled else { return }
        guard CGPreflightScreenCaptureAccess() else {
            if owner != nil { reset() }
            status = "Screen Recording access needed"
            return
        }
        guard let app = Skydive.running else {
            if owner != nil { reset() }
            initialScan = false
            status = "Waiting for Skydive"
            return
        }
        if owner?.processIdentifier != app.processIdentifier {
            if owner != nil { reset() }
            owner = app
            let poll = Timer(timeInterval: 1.25, repeats: true) { [weak self] _ in self?.refresh() }
            poll.tolerance = 0.25
            timer = poll
            RunLoop.main.add(poll, forMode: .common)
        }
        guard !searching else { return }
        // Check window metadata first. Only ask for shareable content when
        // there is a new untitled Skydive drawing layer to attach to.
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return }
        let ids = Set(windows.compactMap { row -> CGWindowID? in
            guard row[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  row[kCGWindowLayer as String] as? Int == 102,
                  let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double, let height = bounds["Height"] as? Double,
                  width >= 600, height >= 400 else { return nil }
            return row[kCGWindowNumber as String] as? CGWindowID
        })
        for id in Set(connections.keys).subtracting(ids) { remove(id) }
        let newIDs = ids.subtracting(connections.keys)
        guard !newIDs.isEmpty else {
            initialScan = false
            updateStatus()
            return
        }
        let version = generation
        searching = true
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { [weak self] content, error in
            DispatchQueue.main.async {
                guard let self, self.generation == version else { return }
                self.searching = false
                guard let content, error == nil, !app.isTerminated else {
                    self.status = "Overlay access unavailable"
                    return
                }
                for window in content.windows where newIDs.contains(window.windowID) {
                    guard window.isOnScreen, window.windowLayer == 102,
                          window.title?.isEmpty != false,
                          window.owningApplication?.bundleIdentifier == Skydive.bundleID,
                          window.owningApplication?.processID == app.processIdentifier else { continue }
                    self.connect(window)
                }
                self.initialScan = false
                self.updateStatus()
            }
        }
    }

    private func updateStatus() {
        if connections.isEmpty { status = "Waiting for a Skydive overlay" }
        else if connections.values.contains(where: \.ready) { status = "Watching for replies" }
        else { status = "Connecting to Skydive…" }
    }

    private func connect(_ window: SCWindow) {
        let id = window.windowID
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width.rounded())
        config.height = Int(window.frame.height.rounded())
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // ScreenCaptureKit defaults to clear. Its backgroundColor property
        // does not retain a temporary CGColor while the stream is created.
        config.shouldBeOpaque = false
        config.includeChildWindows = false
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        config.capturesAudio = false
        config.queueDepth = 3
        config.minimumFrameInterval = CMTime(value: 1, timescale: 4)

        let output = OverlayOutput()
        let stream = SCStream(filter: filter, configuration: config, delegate: output)
        let gate = ReplyGate(skipInitial: initialScan) { [weak self] text in
            guard let self, self.owner?.isTerminated == false, self.connections[id] != nil,
                  CGPreflightScreenCaptureAccess() else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let key = ReplyGate.identity(text)
            if let recent = self.recent, recent.key == key, now - recent.time < 6 { return }
            self.recent = (key, now)
            self.onReply?(text)
        }
        output.onChange = { [weak gate] text in gate?.observe(text) }
        output.onFailure = { [weak self, weak stream] in
            guard let self, let stream, self.connections[id]?.stream === stream else { return }
            self.remove(id)
            self.status = "Reconnecting to Skydive…"
        }
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: frames)
            connections[id] = Connection(stream: stream, output: output, gate: gate)
            stream.startCapture { [weak self, weak output] error in
                DispatchQueue.main.async {
                    guard let self, let output, self.connections[id]?.output === output else { return }
                    if error != nil { output.onFailure?(); return }
                    self.connections[id]?.ready = true
                    self.updateStatus()
                }
            }
        } catch {
            status = "Unable to start overlay capture"
        }
    }
}
