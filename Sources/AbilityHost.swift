import AppKit
import WebKit

/// The JS registry advertises only enabled tools. Process and desktop grants
/// live here for one app session. Tool results never grant new access.
@MainActor final class AbilityHost {
    private let mcp=ForgeMCP()
    private let desktop=DesktopAbility()
    private let preview=WindowPreview()
    private var computer=ComputerSession()
    private var generation=0
    private var freefall=Set<String>()
    func cancel(){generation+=1;desktop.cancel();preview.stop();mcp.cancel()}
    func close(){cancel();mcp.disconnectAll();disconnectComputer()}
    func disconnectComputer(){
        if computer.active {generation+=1}
        computer.end()
        preview.stop()
        desktop.disconnect()
    }
    func escape(at time:TimeInterval)->Bool{
        guard computer.escape(at:time) else{return false}
        generation+=1
        disconnectComputer()
        return true
    }
    private func status()->[String:Any]{
        var state=desktop.status()
        if state["selected"] is NSNull && computer.active {disconnectComputer()}
        if computer.active {state["session"]=computer.epoch.uuidString}
        return state
    }
    func handle(_ op:String,_ a:[String:Any],approve:(String,String,String) async throws -> Void) async throws -> Any {
        let epoch=generation
        func text(_ key:String)->String{a[key] as? String ?? ""}
        let id=text("server")
        func unchanged() throws {if epoch != generation{throw App.Problem("Stopped.")}}
        switch op {
        case "mcpStatus":
            var path=""
            let build=Bundle.main.bundleURL.deletingLastPathComponent()
            let adjacent=build.appendingPathComponent("freefall/.venv/bin/freefall").path
            // The old venv uses absolute paths. Suggest it without starting it.
            let prior=build.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Reflect Forge Next/build/freefall/.venv/bin/freefall").path
            for candidate in [adjacent,prior,"/opt/homebrew/bin/freefall","/usr/local/bin/freefall",NSHomeDirectory()+"/.local/bin/freefall",NSHomeDirectory()+"/freefall/.venv/bin/freefall"] where FileManager.default.isExecutableFile(atPath:candidate){path=candidate;break}
            return ["connected":mcp.connectedIDs,"freefall":path]
        case "desktopStatus":return status()
        case "desktopSelect":
            guard let pid=a["pid"] as? Int32 else{throw App.Problem("Select a running app first.")}
            disconnectComputer()
            _=try desktop.select(pid:pid)
            computer.start()
            return status()
        case "desktopDisconnect":disconnectComputer();return true
        case "desktopMode":
            try computer.accept(a)
            _=try desktop.setMode(text("mode"))
            return status()
        case "previewStop":preview.stop();return true
        case "previewWindows","previewStart","previewRead","previewPoll":
            try computer.accept(a)
            let target=try desktop.selectedTarget()
            func fresh() throws {
                try unchanged()
                guard try desktop.selectedTarget()==target else{throw App.Problem("Choose the app again.")}
            }
            if op=="previewWindows" {
                let list=try await preview.windows(pid:target.pid)
                try fresh()
                return list
            }
            if op=="previewStart" {
                guard let windowID=a["windowID"] as? UInt32 else {throw App.Problem("Choose a window.")}
                try await approve("Preview a window from "+target.name+"?", "This window may include private text. Forge keeps its preview on this Mac. Only text you explicitly share can enter a conversation. Stop the preview at any time.", "Start preview")
                try fresh()
                try await preview.start(pid:target.pid,windowID:windowID)
                try fresh()
                return true
            }
            if op=="previewRead" && a["agent"] as? Bool==true {
                try await approve("Read the preview from "+target.name+"?", "Recognize visible text on this Mac. You can review it before sharing it with the model.", "Recognize text")
                try fresh()
            }
            let result:[String:Any]
            if op=="previewRead" {result=try await preview.read()}
            else {result=try await preview.poll()}
            try fresh()
            return result
        case "desktop":
            try computer.accept(a)
            guard var command=a["command"] as? [String:Any] else {throw App.Problem("Invalid control request.")}
            if let label=command.removeValue(forKey:"label") as? String {
                guard command["ref"] == nil,let op=command["op"] as? String else{throw App.Problem("Choose one control.")}
                command["ref"]=try desktop.resolveControl(label:label,operation:op)
            }
            let detail=try desktop.preview(command, agent:a["agent"] as? Bool ?? true)
            NSApp.activate(ignoringOtherApps:true)
            if command["op"] as? String=="sequence",let steps=command["steps"] as? [[String:Any]] {
                try await approve("Allow \(steps.count) desktop actions?",detail,"Run sequence")
                try unchanged()
                let hud=SequencePanel { [weak self] in self?.disconnectComputer() }
                defer {hud.close()}
                do {
                    return try await desktop.perform(command) { index,count in hud.update(index,count) }
                } catch {
                    if hud.stopped {return ["stopped":true,"rejected":true,"note":error.localizedDescription]}
                    throw error
                }
            }
            try await approve("Allow one desktop action?",detail,"Allow once")
            try unchanged()
            return try await desktop.perform(command)
        case "mcpConnect":
            let executable=text("executable")
            guard let args=a["args"] as? [String],args.count<=32,executable.hasPrefix("/"),
                  !executable.contains("\n"),args.allSatisfy({$0.utf8.count<4096 && !$0.contains("\0")}) else{throw App.Problem("Choose a local executable and a short list of arguments.")}
            let isFreefall=a["freefall"] as? Bool==true
            guard !isFreefall || args==["mcp"] else{throw App.Problem("Use the Freefall stdio entry point.")}
            let json=String(decoding:try JSONSerialization.data(withJSONObject:args),as:UTF8.self)
            try await approve("Connect an MCP server?", "This program runs with your Mac permissions, including access to files and the network. Only connect a server you trust. Forge will ask before each tool call.\n\n\(executable)\n\(json)","Connect")
            try unchanged()
            let result=try await mcp.connect(id:id,executable:executable,args:args)
            if epoch != generation {mcp.disconnect(id:id);throw App.Problem("Stopped.")}
            if isFreefall {freefall.insert(id)} else {freefall.remove(id)}
            return result
        case "mcpDisconnect":generation+=1;mcp.disconnect(id:id);freefall.remove(id);return true
        case "mcpList":
            guard mcp.connectedIDs.contains(id) else {throw App.Problem("Reconnect this server in Abilities.")}
            return ["server":id,"tools":try await mcp.tools(id:id)]
        case "mcpCall":
            let name=text("name")
            guard mcp.connectedIDs.contains(id),var params=a["arguments"] as? [String:Any] else{throw App.Problem("Select a connected MCP tool.")}
            // The companion can otherwise inherit a previous live background mode.
            if freefall.contains(id),name=="freefall_run_task", !(params["mode"] is String) {
                params["mode"]="dry-run"
            }
            let data=try JSONSerialization.data(withJSONObject:params,options:[.prettyPrinted,.sortedKeys])
            guard data.count<=12000 else{throw App.Problem("Reduce the tool arguments to a reviewable size.")}
            let plan=freefall.contains(id) ? "Freefall runs separately and may use screen content and the provider configured there. A delegated task can take multiple actions. Check the mode and use Freefall’s stop control to end it.\n\n" : ""
            try await approve("Allow this connected tool?",plan+"Server  \(id)\nTool  \(name)\n\n"+String(decoding:data,as:UTF8.self),"Run once")
            try unchanged()
            return try await mcp.call(serverID:id,tool:name,args:params)
        default:throw App.Problem("Unknown ability.")
        }
    }
}

// The selected foreground app may cover Forge. Keep a nonactivating Stop
// button on screen while the approved sequence is being executed.
@MainActor private final class SequencePanel: NSObject {
    private let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:282,height:52),
                              styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let label=NSTextField(labelWithString:"Forge")
    private let onStop:()->Void
    private(set) var stopped=false
    init(onStop:@escaping ()->Void) {
        self.onStop=onStop
        super.init()
        panel.isReleasedWhenClosed=false
        panel.level = .floating
        panel.hidesOnDeactivate=false
        panel.isMovableByWindowBackground=true
        panel.isExcludedFromWindowsMenu=true
        panel.collectionBehavior = [.transient,.fullScreenAuxiliary,.canJoinAllSpaces]
        panel.isOpaque=false
        panel.backgroundColor = .clear
        let body=NSVisualEffectView(frame:NSRect(x:0,y:0,width:282,height:52))
        body.material = .hudWindow
        body.state = .active
        body.wantsLayer=true
        body.layer?.cornerRadius=12
        body.layer?.masksToBounds=true
        panel.contentView=body
        label.frame=NSRect(x:16,y:16,width:172,height:20)
        label.font = .systemFont(ofSize:13,weight:.medium)
        label.textColor = .labelColor
        body.addSubview(label)
        let stop=NSButton(title:"Stop",target:self,action:#selector(cancel))
        stop.frame=NSRect(x:191,y:10,width:80,height:32)
        stop.bezelStyle = .rounded
        stop.setAccessibilityLabel("Stop desktop sequence and disconnect")
        body.addSubview(stop)
        if let frame=NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x:frame.maxX-298,y:frame.maxY-16))
        }
        panel.orderFrontRegardless()
    }
    func update(_ index:Int,_ count:Int) {label.stringValue="Forge · Step \(index) of \(count)"}
    func close(){panel.orderOut(nil);panel.close()}
    @objc private func cancel(){
        guard !stopped else{return}
        stopped=true
        label.stringValue="Stopping…"
        onStop()
    }
}
