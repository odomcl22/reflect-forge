// Deliberately no AX tree access, permissions, real target apps or clicks.
import Foundation

@MainActor private final class MockDesktop: DesktopDriver {
    var trusted = true
    var front = true
    var apps = [DesktopTarget(pid: 41, name: "Editor", bundle: "test.editor", launched: Date(timeIntervalSince1970: 22))]
    var inspectCount = 0
    var broughtForward = 0
    var applied: [DesktopCommand] = []
    var validated: [DesktopCommand] = []
    var highlighted: [CGRect] = []
    var extras: [DesktopControl] = []
    var onHighlight: (() -> Void)?
    var onValidate: (() -> Void)?
    var invalidGeometry = false
    var onInspect: (() -> Void)?
    var failApply = false
    var windowName = "window"
    var marker = 100
    var buttonName = "Preview"
    var buttonID = "node01"
    var buttonFrame = CGRect(x: 20, y: 20, width: 120, height: 32)
    var focused = false
    func targets() -> [DesktopTarget] { apps }
    func alive(_ target: DesktopTarget) -> Bool { apps.contains(target) }
    func isFront(_ target: DesktopTarget) -> Bool { front }
    func bringForward(_ target: DesktopTarget) async throws { broughtForward += 1 }
    func inspect(_ target: DesktopTarget, mode: DesktopMode, check: () throws -> Void) async throws -> DesktopView {
        inspectCount += 1
        onInspect?()
        try check()
        let controls = [
            DesktopControl(handle: buttonID as CFString, role: "AXButton", label: buttonName,
                           focused: false, actions: ["press"], frame: buttonFrame),
            DesktopControl(handle: "node02" as CFString, role: "AXTextField", label: "Search",
                           focused: focused, actions: [focused ? "type" : "focus"], frame: .zero)
        ]
        return DesktopView(window: windowName as CFString, role: "AXWindow", marker: marker,
                           controls: controls + extras, truncated: false)
    }
    func validate(_ command: DesktopCommand, node: DesktopControl, view: DesktopView,
                  target: DesktopTarget, mode: DesktopMode) throws {
        validated.append(command)
        if invalidGeometry { throw DesktopError.stale }
        onValidate?()
    }
    func highlight(_ frame: CGRect, check: () throws -> Void) async throws {
        highlighted.append(frame)
        onHighlight?()
        try check()
    }
    func apply(_ command: DesktopCommand, to node: DesktopControl,
               target: DesktopTarget, mode: DesktopMode) throws {
        applied.append(command)
        if failApply { throw DesktopError("No confirmation") }
        if command.op == "focus" { focused = true }
    }
}

@main @MainActor struct DesktopTests {
    static func main() async throws {
        typealias Args = [String:Any]
        var checks = 0
        func expect(_ predicate: Bool, line: Int = #line) {
            precondition(predicate, "Desktop check failed at line \(line)")
            checks += 1
        }
        func denied(_ body: () async throws -> Void, line: Int = #line) async {
            do { try await body(); preconditionFailure("Unexpected success at line \(line)") }
            catch { checks += 1 }
        }
        let driver = MockDesktop()
        let service = DesktopAbility(driver: driver)
        let observe: Args = ["op": "observe"]
        let initial = service.status()
        expect(JSONSerialization.isValidJSONObject(initial))
        expect(initial["selected"] is NSNull)
        await denied { _ = try service.preview(observe) }
        driver.trusted = false
        await denied { try service.select(pid: 41) }
        driver.trusted = true
        await denied { try service.select(pid: 99) }
        let status = try service.select(pid: 41)
        expect((status["selected"] as? Args)?["name"] as? String == "Editor")
        expect(JSONSerialization.isValidJSONObject(status))
        expect(driver.broughtForward == 0)
        await denied { _ = try await service.perform(observe) }
        expect(driver.inspectCount == 0)
        for invalid: Args in [
            ["op": "observe", "pid": 41], ["op": "click"], ["op": "press", "ref": "e0"],
            ["op": "press", "ref": "e02"], ["op": "focus", "ref": 2],
            ["op": "press", "ref": "e1", "x": 5], ["op": "type", "text": "No reference"],
            ["op": "type", "ref": "e2", "text": "do\nthis"], ["op": "type", "ref": "e2", "text": ""],
            ["op": "type", "ref": "e2", "text": "a\u{202E}b"],
            ["op": "type", "ref": "e2", "text": String(repeating: "é", count: 513)]
        ] { await denied { _ = try DesktopCommand(invalid) } }
        expect(driver.inspectCount == 0)

        expect(try service.preview(observe, agent:false).contains("No model is called"))
        expect(try service.preview(observe).contains("selected model"))

        func read() async throws -> [String] {
            let notice = try service.preview(observe)
            expect(notice.contains("Editor") && notice.contains("test.editor") && notice.contains("PID 41"))
            let result = try await service.perform(observe)
            expect(JSONSerialization.isValidJSONObject(result))
            let elements = result["elements"] as! [Args]
            expect(elements.count == 2 && elements.allSatisfy { $0["value"] == nil && $0["handle"] == nil })
            return elements.map { $0["ref"] as! String }
        }
        expect(status["mode"] as? String == "dry-run")
        expect(try service.setMode("foreground")["mode"] as? String == "foreground")
        let first = try await read()
        expect(first == ["e1", "e2"])
        expect(try await read() == first)
        let press: Args = ["op": "press", "ref": first[0]]
        let focus: Args = ["op": "focus", "ref": first[1]]
        let typing: Args = ["op": "type", "ref": first[1], "text": "Hello"]
        await denied { _ = try service.preview(typing) }
        await denied { _ = try service.preview(["op": "press", "ref": first[1]]) }
        expect(try service.preview(press).contains("Preview"))
        await denied { _ = try await service.perform(focus) }
        await denied { _ = try await service.perform(press) }
        expect(driver.applied.isEmpty)
        _ = try service.preview(focus)
        _ = try await service.perform(focus)
        expect(driver.applied.map(\.op) == ["focus"])
        await denied { _ = try service.preview(focus) }
        let second = try await read()
        expect(second != first)
        let insert: Args = ["op": "type", "ref": second[1], "text": "Hello café"]
        var changed = insert
        changed["text"] = "Hello cafe\u{0301}"
        expect(try service.preview(insert).contains("Hello café"))
        await denied { _ = try await service.perform(changed) }
        _ = try service.preview(insert)
        let reply = try await service.perform(insert)
        expect(reply["ok"] as? Bool == true && reply["text"] == nil)
        await denied { _ = try await service.perform(insert) }
        expect(driver.applied.count == 2)

        for mutate in 0...5 {
            let id = try await read()[0]
            let action: Args = ["op":"press", "ref":id]
            _ = try service.preview(action)
            switch mutate {
            case 0: driver.windowName = "new window"
            case 1: driver.marker += 1
            case 2: driver.buttonID = "new button"
            case 3: driver.buttonName = "Changed"
            case 4: driver.buttonFrame.origin.y += 12
            default: driver.front = false
            }
            await denied { _ = try await service.perform(action) }
            await denied { _ = try service.preview(action) }
            driver.front = true
        }
        expect(driver.applied.count == 2)
        let id = try await read()[0]
        let pressAgain: Args = ["op": "press", "ref": id]
        _ = try service.preview(pressAgain)
        driver.onInspect = { service.cancel() }
        await denied { _ = try await service.perform(pressAgain) }
        driver.onInspect = nil
        expect(driver.applied.count == 2)
        _ = try service.preview(observe)
        driver.apps[0] = DesktopTarget(pid: 41, name: "Editor", bundle: "test.editor", launched: Date())
        await denied { _ = try await service.perform(observe) }
        expect(service.status()["selected"] is NSNull)
        try service.select(pid: 41)
        expect(service.status()["mode"] as? String == "dry-run")
        try service.setMode("foreground")
        let finalPress: Args = ["op": "press", "ref": try await read()[0]]
        _ = try service.preview(finalPress)
        driver.failApply = true
        await denied { _ = try await service.perform(finalPress) }
        await denied { _ = try service.preview(finalPress) }
        expect(driver.applied.count == 3)
        _ = try service.preview(observe)
        driver.trusted = false
        await denied { _ = try await service.perform(observe) }
        expect(service.status()["selected"] is NSNull)
        for title in ["Password", "AXSecureTextField", "Verification Code", "PIN", "API key",
                      "Recovery phrase", "token", "パスワード", "••••", "http://example.test/",
                      "1234 5678 9999 0123", "j@example.test", "a\u{202A}b"] {
            expect(DesktopPolicy.label(title) == nil)
        }
        for bundle in ["com.apple.Passwords","com.apple.systempreferences","dev.reflect.forge","dev.reflect.forge.next","com.apple.securityagent"] {
            expect(DesktopPolicy.blocked(bundle))
        }
        expect(DesktopPolicy.label("Open Preferences") == "Open Preferences")
        expect(!DesktopPolicy.supported("AXTextField", subrole: "AXSecureTextField", hint: "", hidden: false, protected: false))
        expect(!DesktopPolicy.supported("AXTextField", subrole: "", hint: "Password", hidden: false, protected: false))
        expect(!DesktopPolicy.supported("AXTextArea", subrole: "", hint: "", hidden: false, protected: true))
        expect(!DesktopPolicy.supported("AXButton", subrole: "", hint: "", hidden: true, protected: false))
        expect(!DesktopPolicy.supported("AXSheet", subrole: "", hint: "", hidden: false, protected: false))
        expect(DesktopPolicy.supported("AXButton", subrole: "", hint: "button", hidden: false, protected: false))
        // A new fixture checks the four modes independently of earlier refs.
        let host = MockDesktop()
        let desktop = DesktopAbility(driver: host)
        let toggle = DesktopControl(handle: "node03" as CFString, role: "AXCheckBox", label: "Wrap text",
                                    focused: false, actions: ["press"], frame: CGRect(x: 1, y: 2, width: 4, height: 5))
        let scroller = DesktopControl(handle: "node04" as CFString, role: "AXScrollBar", label: "List",
            focused: false, actions: ["scrollUp", "scrollDown"], frame: CGRect(x: 100, y: 130, width: 12, height: 106),
            scrollActions: ["scrollUp":"AXDecrement", "scrollDown":"AXIncrement"])
        host.extras = [toggle, scroller]
        func desktopRead() async throws -> [Args] {
            _ = try desktop.preview(observe)
            let observation = try await desktop.perform(observe)
            expect(observation["executed"] as? Bool == false)
            expect(observation["mode"] as? String == desktop.status()["mode"] as? String)
            return observation["elements"] as! [Args]
        }
        func request(_ label: String, _ op: String) throws -> Args {
            ["op":op, "ref":try desktop.resolveControl(label: label, operation: op)]
        }
        await denied { _ = try desktop.selectedTarget() }
        await denied { _ = try desktop.setMode("guide") }
        try desktop.select(pid: 41)
        expect(try desktop.selectedTarget() == host.apps[0])
        await denied { _ = try desktop.setMode("automatic") }
        await denied { _ = try desktop.resolveControl(label: "Preview", operation: "press") }
        await denied { _ = try desktop.preview(["op": "observe", "mode": "foreground"]) }
        host.front = false
        let initialRows = try await desktopRead()
        expect(initialRows.count == 4)
        let proposed = try request(" preview ", "press")
        expect(proposed["ref"] as? String == initialRows[0]["ref"] as? String)
        await denied { _ = try request("pre", "press") }
        await denied { _ = try request("Search", "press") }
        await denied { _ = try request("Preview", "scrollUp") }
        await denied { _ = try request("Missing", "press") }
        expect(try desktop.preview(proposed).contains("Dry run"))
        let simulation = try await desktop.perform(proposed)
        expect(simulation["executed"] as? Bool == false)
        expect(simulation["mode"] as? String == "dry-run")
        expect(host.validated.count == 1 && host.applied.isEmpty && host.highlighted.isEmpty && host.broughtForward == 0)
        await denied { _ = try desktop.preview(proposed) }
        _ = try await desktopRead()
        let dryScroll = try request("List", "scrollDown")
        _ = try desktop.preview(dryScroll)
        try desktop.setMode("guide")
        await denied { _ = try await desktop.perform(dryScroll) }
        await denied { _ = try desktop.preview(dryScroll) }
        await denied { _ = try await desktopRead() }
        host.front = true
        _ = try await desktopRead()
        let guide = try request("Preview", "press")
        expect(try desktop.preview(guide).contains("Guide"))
        let result = try await desktop.perform(guide)
        expect(result["executed"] as? Bool == false && host.highlighted == [host.buttonFrame])
        expect(host.applied.isEmpty && host.broughtForward == 3)
        _ = try await desktopRead()
        let cancelled = try request("Preview", "press")
        _ = try desktop.preview(cancelled)
        host.onHighlight = { desktop.cancel() }
        await denied { _ = try await desktop.perform(cancelled) }
        host.onHighlight = nil
        expect(host.applied.isEmpty)
        _ = try await desktopRead()
        let obscured = try request("Preview", "press")
        _ = try desktop.preview(obscured)
        host.invalidGeometry = true
        await denied { _ = try await desktop.perform(obscured) }
        host.invalidGeometry = false
        expect(host.highlighted.count == 2 && host.applied.isEmpty)

        let raised = host.broughtForward
        try desktop.setMode("background")
        host.front = false
        let backgroundRows = try await desktopRead()
        expect(backgroundRows.map { $0["label"] as! String } == ["Wrap text", "List"])
        await denied { _ = try request("Preview", "press") }
        await denied { _ = try request("Search", "focus") }
        let backgroundToggle = try request("Wrap text", "press")
        expect(try desktop.preview(backgroundToggle).contains("Background"))
        let changedToggle = try await desktop.perform(backgroundToggle)
        expect(changedToggle["executed"] as? Bool == true)
        for direction in ["scrollUp", "scrollDown"] {
            _ = try await desktopRead()
            let scroll = try request("List", direction)
            _ = try desktop.preview(scroll)
            let result = try await desktop.perform(scroll)
            expect(result["executed"] as? Bool == true)
            expect(!host.front && host.broughtForward == raised)
        }
        expect(host.applied.map(\.op) == ["press", "scrollUp", "scrollDown"])
        _ = try await desktopRead()
        let pendingScroll = try request("List", "scrollDown")
        _ = try desktop.preview(pendingScroll)
        host.extras[1].scrollActions.removeValue(forKey: "scrollDown")
        await denied { _ = try await desktop.perform(pendingScroll) }
        expect(host.applied.count == 3)
        _ = try await desktopRead()
        let staleMode = try request("Wrap text", "press")
        _ = try desktop.preview(staleMode)
        host.onValidate = { desktop.cancel() }
        await denied { _ = try await desktop.perform(staleMode) }
        host.onValidate = nil
        expect(host.applied.count == 3)
        host.front = true
        try desktop.setMode("foreground")
        host.extras.append(DesktopControl(handle: "node05" as CFString, role: "AXButton", label: "preview",
                                         focused: false, actions: ["press"], frame: .zero))
        _ = try await desktopRead()
        do {
            _ = try request("Preview", "press")
            preconditionFailure("Ambiguous labels must not match")
        } catch { expect(error.localizedDescription.contains("Ambiguous")) }
        try desktop.select(pid: 41)
        expect(desktop.status()["mode"] as? String == "dry-run")
        await denied { _ = try request("Wrap text", "press") }
        desktop.disconnect()
        await denied { _ = try desktop.selectedTarget() }
        expect(DesktopPolicy.scrollActions("AXScrollBar", orientation:"AXVerticalOrientation",
            names:["AXDecrement","AXIncrement","AXPress"]) == scroller.scrollActions)
        expect(DesktopPolicy.scrollActions("AXScrollBar", orientation:"AXHorizontalOrientation",
            names:["AXDecrement","AXIncrement"]).isEmpty)
        expect(DesktopPolicy.scrollActions("AXScrollArea", orientation:"", names:["AXScrollDownByPage"]) ==
               ["scrollDown":"AXScrollDownByPage"])
        expect(DesktopPolicy.scrollActions("AXButton", orientation:"AXVerticalOrientation", names:["AXIncrement"]).isEmpty)
        let screens = [CGRect(x: 0,y: 0,width: 1200,height: 800), CGRect(x: -900,y: 200,width: 900,height: 700)]
        expect(DesktopPolicy.highlightFrame(CGRect(x: 10,y: 100,width: 80,height: 40), screens:screens) ==
            CGRect(x:6,y:656,width:88,height:48))
        expect(DesktopPolicy.highlightFrame(CGRect(x: -100,y: -50,width: 50,height: 20), screens:screens) ==
            CGRect(x:-104,y:826,width:58,height:28))
        expect(DesktopPolicy.highlightFrame(CGRect(x: -200,y: 690,width: 5,height: 10), screens:screens) == nil)
        expect(DesktopPolicy.highlightFrame(.zero, screens:screens) == nil)
        print("PASS  Desktop control used a simulated target for \(checks) permission, scope, identity, privacy, action and cancellation checks.")
    }
}
