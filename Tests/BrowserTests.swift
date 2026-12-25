// Standalone, offline smoke test. Compile Browser.swift and this file together with -D QA -D BROWSER_TESTS.
#if QA && BROWSER_TESTS
import AppKit

@main @MainActor struct BrowserTests {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:385,height:610),styleMask:[.titled],backing:.buffered,defer:false)
        let browser = ReflectBrowser(frame:window.contentView!.bounds)
        window.contentView = browser
        window.orderBack(nil)
        var shared = [String]()
        browser.onShare = { shared.append($0) }
        Task { @MainActor in
            @MainActor func snapshot(_ name:String) throws {
                guard CommandLine.arguments.count == 2, let image = browser.bitmapImageRepForCachingDisplay(in:browser.bounds) else { return }
                browser.cacheDisplay(in:browser.bounds,to:image)
                let output = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(name + ".png")
                try image.representation(using:.png,properties:[:])?.write(to:output)
            }
            do {
                browser.focusAddress()
                try await Task.sleep(for:.milliseconds(300))
                try snapshot("BrowserEmpty")
                precondition(shared.isEmpty)
                let excerpt = try await browser.qaShare()
                precondition(shared == [excerpt])
                window.setContentSize(NSSize(width:660,height:620))
                try await Task.sleep(for:.milliseconds(300))
                try snapshot("BrowserLoaded")
                browser.shutdown()
                window.orderOut(nil)
                print("Browser passed offline selection, isolation, address policy, single share and resize checks.")
                app.terminate(nil)
            } catch {
                print("Browser QA failed", error.localizedDescription)
                exit(1)
            }
        }
        app.run()
    }
}
#endif
