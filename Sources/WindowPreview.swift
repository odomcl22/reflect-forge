import AppKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import Vision

/// The desktop host supplies the selected application's PID. Only explicit
/// UI requests can enumerate or select windows. A poll directly requests one
/// image and never schedules another one. OCR is a separate approved request.
@MainActor final class WindowPreview {
    private let source: PreviewSource
    private let clock: () -> TimeInterval
    private var choices = [PreviewWindow]()
    private var listedAt: TimeInterval = 0
    private var selected: PreviewWindow?
    private var generation: UInt64 = 0
    private var busy = false
    private var previous: Data?
    private var sequence = 0

    init(source: PreviewSource = NativePreviewSource(), clock: @escaping () -> TimeInterval = {
        ProcessInfo.processInfo.systemUptime
    }) {
        self.source = source
        self.clock = clock
    }

    func stop() {
        generation &+= 1
        choices.removeAll()
        selected = nil
        busy = false
        previous = nil
    }

    /// This can prompt for Screen Recording permission. Call only after a
    /// user explicitly asks to choose a window. No pixels are captured here.
    func windows(pid: Int32) async throws -> [[String: Any]] {
        stop()
        guard pid > 0, pid != getpid() else { throw PreviewError.unavailable }
        let epoch = generation
        try Task.checkCancellation()
        let offered = try await source.list(pid)
        try check(epoch)
        var seen = Set<UInt32>()
        choices = Array(offered.filter {
            $0.pid == pid && $0.id > 0 && seen.insert($0.id).inserted
        }.prefix(64))
        listedAt = clock()
        return choices.map { item in
            let title = PreviewPixels.clean(item.title, maxScalars: 140)
            return ["id": Int(item.id), "title": title.isEmpty ? "Window \(item.id)" : title]
        }
    }

    func start(pid: Int32, windowID: UInt32) async throws {
        let choice = choices.first { $0.pid == pid && $0.id == windowID }
        let elapsed = clock() - listedAt
        stop()
        try Task.checkCancellation()
        guard let choice, (0...120).contains(elapsed) else { throw PreviewError.unavailable }
        _ = try source.verify(choice)
        selected = choice
    }

    func poll() async throws -> [String: Any] { try await sample(ocr: false) }

    /// The caller approves a read separately. Only recognized text and frame
    /// metadata are returned to the caller. A read cannot consume a preview.
    func read() async throws -> [String: Any] { try await sample(ocr: true) }

    private func check(_ epoch: UInt64) throws {
        try Task.checkCancellation()
        guard generation == epoch else { throw PreviewError.stopped }
    }

    private func sample(ocr: Bool) async throws -> [String: Any] {
        guard let target = selected else { throw PreviewError.stopped }
        guard !busy else { throw PreviewError.busy }
        let epoch = generation
        busy = true
        defer { if epoch == generation { busy = false } }
        do {
            try check(epoch)
            let size = try source.verify(target)
            let dimensions = try PreviewPixels.size(size, ocr: ocr)
            let start = clock()
            let timestamp = Int(Date().timeIntervalSince1970 * 1000)
            let image = try await source.capture(target, dimensions)
            try check(epoch)
            _ = try source.verify(target)
            guard clock() - start <= 3, image.width > 0, image.height > 0,
                  image.width <= Int(dimensions.width), image.height <= Int(dimensions.height)
            else { throw PreviewError.stale }
            var result: [String: Any] = ["windowID": Int(target.id), "width": image.width,
                                         "height": image.height, "capturedAtMS": timestamp]
            var jpeg: Data?
            if ocr {
                let lines = try await source.recognize(image)
                let bounded = PreviewPixels.text(lines)
                result["text"] = bounded.text
                result["truncated"] = bounded.truncated
            } else {
                jpeg = try await PreviewPixels.encode(image)
            }
            // A stop, app relaunch, closed window or delayed callback invalidates
            // a frame even when it happened during OCR or JPEG encoding.
            try check(epoch)
            _ = try source.verify(target)
            let age = clock() - start
            guard age >= 0, age <= (ocr ? 12 : 3) else { throw PreviewError.stale }
            if let jpeg {
                let changed = previous != jpeg
                result["changed"] = changed
                if changed {
                    result["image"] = "data:image/jpeg;base64," + jpeg.base64EncodedString()
                    previous = jpeg
                }
            }
            sequence += 1
            result["seq"] = sequence
            result["ageMS"] = Int(age * 1000)
            return result
        } catch {
            if generation == epoch { stop() }
            throw error
        }
    }
}

struct PreviewWindow {
    let pid: Int32
    let id: UInt32
    let launched: Date
    let title: String
    let window: SCWindow?

    init(pid: Int32, id: UInt32, launched: Date, title: String, window: SCWindow? = nil) {
        self.pid = pid
        self.id = id
        self.launched = launched
        self.title = title
        self.window = window
    }
}

@MainActor protocol PreviewSource {
    func list(_ pid: Int32) async throws -> [PreviewWindow]
    func verify(_ target: PreviewWindow) throws -> CGSize
    func capture(_ target: PreviewWindow, _ size: CGSize) async throws -> CGImage
    func recognize(_ image: CGImage) async throws -> [String]
}

enum PreviewError: LocalizedError {
    case unavailable, stopped, permission, stale, busy, image, ocr
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Window unavailable. Choose a visible window in the selected app again."
        case .stopped: return "Window preview stopped."
        case .permission: return "Allow Reflect Forge in System Settings → Privacy & Security → Screen & System Audio Recording, then reopen Forge and choose the window again."
        case .stale: return "The frame is stale or invalid. Choose the window again."
        case .busy: return "A window request is in progress. Wait for it to finish."
        case .image: return "Could not capture the selected window. Check Screen Recording permission and choose it again."
        case .ocr: return "Could not recognize text in the selected window."
        }
    }
}

private struct NativePreviewSource: PreviewSource {
    nonisolated init() {}

    private func launchDate(_ pid: Int32) throws -> Date {
        guard pid > 0, pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated, !app.isHidden, app.activationPolicy == .regular,
              let launch = app.launchDate else { throw PreviewError.unavailable }
        return launch
    }

    func list(_ pid: Int32) async throws -> [PreviewWindow] {
        let launch = try launchDate(pid)
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch { throw PreviewError.permission }
        guard try launchDate(pid) == launch else { throw PreviewError.unavailable }
        return content.windows.compactMap { window in
            guard window.owningApplication?.processID == pid, window.isOnScreen,
                  window.windowLayer == 0, !window.frame.isEmpty else { return nil }
            return PreviewWindow(pid: pid, id: window.windowID, launched: launch,
                                 title: window.title ?? "", window: window)
        }
    }

    /// Only query metadata for the pinned ID. Never select by name, ask for
    /// all onscreen pixels, or fall back to a different window or display.
    func verify(_ target: PreviewWindow) throws -> CGSize {
        guard try launchDate(target.pid) == target.launched,
              let window = target.window, window.windowID == target.id,
              window.owningApplication?.processID == target.pid,
              let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, target.id) as? [[String: Any]],
              info.count == 1, let row = info.first,
              row[kCGWindowNumber as String] as? UInt32 == target.id,
              row[kCGWindowOwnerPID as String] as? Int32 == target.pid,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              row[kCGWindowLayer as String] as? Int == 0,
              (row[kCGWindowAlpha as String] as? Double ?? 0) > 0,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty else {
            throw PreviewError.unavailable
        }
        return rect.size
    }

    func capture(_ target: PreviewWindow, _ size: CGSize) async throws -> CGImage {
        guard let window = target.window else { throw PreviewError.unavailable }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.preservesAspectRatio = true
        config.scalesToFit = true
        config.showsCursor = false
        config.capturesAudio = false
        config.ignoreShadowsSingleWindow = true
        if #available(macOS 14.2, *) { config.includeChildWindows = false }
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch { throw PreviewError.image }
    }

    func recognize(_ image: CGImage) async throws -> [String] {
        try await PreviewPixels.recognize(image)
    }
}

enum PreviewPixels {
    static func size(_ window: CGSize, ocr: Bool) throws -> CGSize {
        guard window.width.isFinite, window.height.isFinite, window.width >= 2, window.height >= 2 else {
            throw PreviewError.unavailable
        }
        let scale = min(ocr ? 2 : 1, (ocr ? 1920 : 960) / window.width, (ocr ? 1440 : 720) / window.height)
        return CGSize(width: max(2, floor(window.width * scale / 2) * 2),
                      height: max(2, floor(window.height * scale / 2) * 2))
    }

    static func encode(_ image: CGImage) async throws -> Data {
        for quality in [0.68, 0.42, 0.22] {
            try Task.checkCancellation()
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw PreviewError.image }
            CGImageDestinationAddImage(destination, image,
                [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), out.length > 0, out.length <= 192 * 1024 {
                return out as Data
            }
        }
        throw PreviewError.image
    }

    static func recognize(_ image: CGImage) async throws -> [String] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
        catch { throw PreviewError.ocr }
        return (request.results ?? []).prefix(129).compactMap { $0.topCandidates(1).first?.string }
    }

    static func clean(_ s: String, maxScalars: Int) -> String {
        var text = ""
        for c in s.unicodeScalars.prefix(maxScalars) {
            switch c.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: continue
            default: text.unicodeScalars.append(c)
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func text(_ lines: [String]) -> (text: String, truncated: Bool) {
        var text = ""
        for (index, value) in lines.enumerated() {
            if index >= 128 { return (text, true) }
            let line = clean(value, maxScalars: 4096)
            guard !line.isEmpty else { continue }
            let addition = (text.isEmpty ? "" : "\n") + line
            let remaining = 4096 - text.utf8.count
            if addition.utf8.count > remaining || value.unicodeScalars.count > 4096 {
                var end = addition.utf8.prefix(remaining)
                while String(bytes: end, encoding: .utf8) == nil { end = end.dropLast() }
                text += String(decoding: end, as: UTF8.self)
                return (text, true)
            }
            text += addition
        }
        return (text, false)
    }
}
