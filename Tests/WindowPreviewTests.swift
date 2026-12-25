// Offline checks. Preview uses synthetic pixels and scripted labels. No native
// window query, screen capture, prompt or microphone access is performed.
import Foundation
import CoreGraphics

@MainActor private final class FakePreviewSource: PreviewSource {
    let pid: Int32 = 7077
    var launched = Date(timeIntervalSince1970: 5)
    var tick: TimeInterval = 10
    var listCount = 0
    var captures = [UInt32]()
    var reads = 0
    var visible = true
    var moved = false
    var windowSize = CGSize(width: 3000, height: 2000)
    var tone: CGFloat = 0.2
    var lines = ["Alpha", "Beta"]
    var onList: (() -> Void)?
    var onCapture: (() async throws -> Void)?
    var onRecognize: (() -> Void)?
    var oversized = false
    func list(_ pid: Int32) async throws -> [PreviewWindow] {
        listCount += 1
        onList?()
        return [
            PreviewWindow(pid: self.pid, id: 7, launched: launched, title: "  App\nWindow\u{202e} "),
            PreviewWindow(pid: self.pid, id: 8, launched: launched, title: ""),
            PreviewWindow(pid: self.pid, id: 8, launched: launched, title: "Duplicate"),
            PreviewWindow(pid: self.pid, id: 0, launched: launched, title: "Invalid"),
            PreviewWindow(pid: self.pid + 1, id: 42, launched: launched, title: "Wrong target")
        ]
    }
    func verify(_ target: PreviewWindow) throws -> CGSize {
        guard target.pid == pid, target.launched == launched, visible, !moved,
              [7, 8].contains(target.id) else { throw PreviewError.unavailable }
        return windowSize
    }
    func capture(_ target: PreviewWindow, _ size: CGSize) async throws -> CGImage {
        captures.append(target.id)
        try await onCapture?()
        let width = Int(size.width) + (oversized ? 2 : 0)
        let context = CGContext(data: nil, width: width, height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: tone, green: 0.4, blue: 0.7, alpha: 1.0)
        context.fill(CGRect(origin: .zero, size: size))
        tick += 0.125
        return context.makeImage()!
    }
    func recognize(_ image: CGImage) async throws -> [String] {
        reads += 1
        onRecognize?()
        return lines
    }
}

@main @MainActor struct WindowPreviewTests {
    static func main() async throws {
        let fake = FakePreviewSource()
        let preview = WindowPreview(source: fake, clock: {fake.tick})
        let pid = fake.pid
        var checks = 0
        func expect(_ value: Bool, line: Int = #line) {
            precondition(value, "Preview check failed at line \(line)")
            checks += 1
        }
        func denied(_ reason: PreviewError, line: Int = #line, _ action: () async throws -> Void) async {
            do {
                try await action()
                preconditionFailure("Unexpected preview grant at line \(line)")
            } catch {
                expect((error as? PreviewError) == reason, line: line)
            }
        }
        func select(_ id: UInt32 = 7) async throws {
            _ = try await preview.windows(pid: pid)
            try await preview.start(pid: pid, windowID: id)
        }

        await denied(.stopped) { _ = try await preview.poll() }
        await denied(.stopped) { _ = try await preview.read() }
        await denied(.unavailable) { _ = try await preview.windows(pid: 0) }
        await denied(.unavailable) { _ = try await preview.windows(pid: getpid()) }
        await denied(.unavailable) { try await preview.start(pid: pid, windowID: 7) }
        expect(fake.listCount == 0)
        let windows = try await preview.windows(pid: pid)
        expect(windows.count == 2 && JSONSerialization.isValidJSONObject(windows))
        expect(windows[0]["id"] as? Int == 7)
        expect(windows[0]["title"] as? String == "AppWindow")
        expect(windows[1]["title"] as? String == "Window 8")
        expect(windows.allSatisfy { Set($0.keys) == ["id", "title"] })
        await denied(.unavailable) { try await preview.start(pid: pid + 1, windowID: 7) }
        _ = try await preview.windows(pid: pid)
        await denied(.unavailable) { try await preview.start(pid: pid, windowID: 42) }
        _ = try await preview.windows(pid: pid)
        fake.tick += 121
        await denied(.unavailable) { try await preview.start(pid: pid, windowID: 7) }
        _ = try await preview.windows(pid: pid)
        fake.launched = Date(timeIntervalSince1970: 10)
        await denied(.unavailable) { try await preview.start(pid: pid, windowID: 7) }
        fake.onList = { preview.stop() }
        await denied(.stopped) { _ = try await preview.windows(pid: pid) }
        fake.onList = nil
        try await select()
        expect(fake.captures.isEmpty && fake.reads == 0)

        let first = try await preview.poll()
        expect(JSONSerialization.isValidJSONObject(first))
        expect((first["width"] as? Int) == 960 && (first["height"] as? Int) == 640)
        expect(first["windowID"] as? Int == 7)
        expect(first["ageMS"] as? Int == 125)
        expect(first["seq"] as? Int == 1)
        expect(first["capturedAtMS"] is Int)
        expect(first["changed"] as? Bool == true && first["text"] == nil)
        let encoded = first["image"] as! String
        let prefix = "data:image/jpeg;base64,"
        expect(encoded.hasPrefix(prefix))
        let bytes = Data(base64Encoded: String(encoded.dropFirst(prefix.count)))!
        expect(bytes.count <= 192*1024 && bytes.prefix(2) == Data([255, 216]))
        let unchanged = try await preview.poll()
        expect(unchanged["changed"] as? Bool == false && unchanged["image"] == nil)
        expect(unchanged["seq"] as? Int == 2 && fake.reads == 0)
        fake.tone = 0.91
        let text = try await preview.read()
        expect(JSONSerialization.isValidJSONObject(text))
        expect(text["text"] as? String == "Alpha\nBeta" && text["truncated"] as? Bool == false)
        expect(text["image"] == nil && text["changed"] == nil && fake.reads == 1)
        expect(text["width"] as? Int == 1920 && text["height"] as? Int == 1280)
        let changed = try await preview.poll()
        expect(changed["image"] as? String != encoded && changed["changed"] as? Bool == true)
        expect(fake.captures == [7,7,7,7] && fake.reads == 1)
        try await select(8)
        let other = try await preview.poll()
        expect(other["windowID"] as? Int == 8 && other["changed"] as? Bool == true)
        expect(other["image"] != nil && fake.captures.last == 8)

        fake.lines = [String(repeating: "世", count: 1500)]
        let large = try await preview.read()
        expect(large["truncated"] as? Bool == true)
        expect((large["text"] as! String).utf8.count == 4095)
        expect(PreviewPixels.text(["  Name\u{202e}", "value\u{00}", "  "]).text == "Name\nvalue")
        expect(PreviewPixels.text(Array(repeating: "line", count: 129)).truncated)
        expect(!PreviewPixels.text([]).truncated)
        expect(try PreviewPixels.size(CGSize(width: 500, height: 1700), ocr: false).height == 720)
        expect(try PreviewPixels.size(CGSize(width: 400, height: 240), ocr: false).width == 400)
        await denied(.unavailable) { _ = try PreviewPixels.size(.zero, ocr: true) }
        await denied(.unavailable) { _ = try PreviewPixels.size(CGSize(width: CGFloat.infinity, height: 10), ocr: false) }

        fake.visible = false
        let countBeforeStop = fake.captures.count
        await denied(.unavailable) { _ = try await preview.poll() }
        fake.visible = true
        await denied(.stopped) { _ = try await preview.poll() }
        expect(fake.captures.count == countBeforeStop)
        try await select()
        fake.onCapture = { fake.moved = true }
        await denied(.unavailable) { _ = try await preview.poll() }
        fake.moved = false
        fake.onCapture = { preview.stop() }
        try await select()
        await denied(.stopped) { _ = try await preview.poll() }
        fake.onCapture = { fake.tick += 4 }
        try await select()
        await denied(.stale) { _ = try await preview.poll() }
        fake.oversized = true
        fake.onCapture = nil
        try await select()
        await denied(.stale) { _ = try await preview.read() }
        fake.oversized = false
        try await select()
        fake.onRecognize = { preview.stop() }
        await denied(.stopped) { _ = try await preview.read() }
        try await select()
        fake.onRecognize = { fake.tick += 15 }
        await denied(.stale) { _ = try await preview.read() }
        try await select()
        fake.onRecognize = { fake.launched = Date(timeIntervalSince1970: 80) }
        await denied(.unavailable) { _ = try await preview.read() }
        fake.onRecognize = nil
        try await select()
        fake.onCapture = {
            await denied(.busy) { _ = try await preview.read() }
            await denied(.busy) { _ = try await preview.poll() }
        }
        expect(try await preview.poll()["changed"] as? Bool == true)
        fake.onCapture = { try await select(8) }
        await denied(.stopped) { _ = try await preview.poll() }
        fake.onCapture = nil
        expect(try await preview.poll()["windowID"] as? Int == 8)
        preview.stop()
        await denied(.stopped) { _ = try await preview.read() }
        print("PASS  \(checks) offline window checks for identity, opt-in, frame changes, OCR, bounds, cancellation and stale callbacks.")
    }
}
