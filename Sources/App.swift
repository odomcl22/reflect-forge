import AppKit
import WebKit
import UniformTypeIdentifiers

@main
final class App: NSObject, NSApplicationDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate, NSWindowDelegate {
    static func main() {
        #if !QA
        if CommandLine.arguments.dropFirst().elementsEqual(["--prepare-profile"]) {
            do {
                _ = try prepareProfile()
                print("Reflect Forge profile ready.")
                return
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
                exit(1)
            }
        }
        #endif
        let app = NSApplication.shared
        let delegate = App()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private static func prepareProfile() throws -> URL {
        try ForgeProfile.prepare(sample:Bundle.main.url(forResource:"sample-training",withExtension:"jsonl"))
    }

    private var window: NSWindow!
    private var web: WKWebView!
    private var index: URL!
    private var surface: DesktopSurface!
    private let speech=Dictation()
    private let mlx=MLX()
    private let trainer=Training()
    private var trainingActive=false
    private func closeBrowser(){
        surface.closeBrowser()
        web.callAsyncJavaScript("window.setBrowser(false)",arguments:[:],in:nil,in:.page,completionHandler:nil)
    }
    private var workspace: Workspace?
    private var allowedRoots = [String]()
    private var trustedCLI = Set<String>()
    private lazy var abilities=AbilityHost()
    private var escapeMonitor:Any?
    private var trustedBonsai = Set<String>()
    private var model = Models()
    private var runtime = GGUF()
    private var localConfig: [String:Any]?
    private let queue = DispatchQueue(label:"dev.reflect.forge.tools", qos:.userInitiated)
    private var storage: URL!
    private let json = JSONSerialization.self

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if QA
        storage = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/qa-session-\(UUID().uuidString)")
        #else
        do {storage=try Self.prepareProfile()}
        catch {
            let alert=NSAlert()
            alert.messageText="Reflect Forge could not open the local profile."
            alert.informativeText=error.localizedDescription+"\n\nYour earlier profiles are unchanged. Forge will quit without starting an empty session."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        #endif
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.addScriptMessageHandler(self, contentWorld:.page, name:"reflect")
        web = WKWebView(frame:.zero, configuration:config)
        web.navigationDelegate = self
        web.underPageBackgroundColor = NSColor(calibratedWhite:0.07,alpha:1)
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:1270,height:824),
            styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView], backing:.buffered, defer:false)
        window.minSize = NSSize(width:860,height:580)
        window.title = "Reflect Forge"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        surface = DesktopSurface(editor:web)
        window.contentView = surface
        window.delegate = self
        window.center()
        #if QA
        window.setContentSize(NSSize(width:1270,height:824))
        #else
        window.setFrameAutosaveName("ReflectForge")
        #endif
        positionTrafficLights()
        configureMenu()
        index = Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"UI")!
        web.loadFileURL(index,allowingReadAccessTo:index.deletingLastPathComponent())
        window.makeKeyAndOrderFront(nil)
        // Local events only. No global keyboard listener or input-monitoring permission.
        escapeMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] event in
            guard let self,event.keyCode==53,!event.isARepeat,self.abilities.escape(at:event.timestamp) else{return event}
            self.web.callAsyncJavaScript("window.endComputerSession()",arguments:[:],in:nil,in:.page,completionHandler:nil)
            return nil
        }
        NSApp.activate(ignoringOtherApps:true)
    }

    func windowDidResize(_ notification: Notification) { positionTrafficLights() }
    func windowDidExitFullScreen(_ notification: Notification) { positionTrafficLights() }
    private func positionTrafficLights() {
        guard !window.styleMask.contains(.fullScreen) else { return }
        for (i,kind) in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton].enumerated() {
            guard let button = window.standardWindowButton(kind), let parent = button.superview else {continue}
            var frame = parent.frame
            frame.size.height = 50
            if let height = parent.superview?.bounds.height { frame.origin.y = height - frame.height }
            parent.frame = frame
            button.setFrameOrigin(NSPoint(x:16+i*20,y:18))
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { speech.cancel(); speech.cancelInstall(); abilities.close(); model.cancel(); workspace?.cancel(); trainer.cancel(); mlx.stop(); runtime.stop(); surface?.closeBrowser() }

    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { speech.cancel();abilities.close() }
    func windowWillMiniaturize(_ notification:Notification) { endDictation();endComputerSession() }
    func applicationWillHide(_ notification:Notification) { endDictation();endComputerSession() }
    private func endComputerSession(){
        abilities.disconnectComputer()
        web.callAsyncJavaScript("window.endComputerSession()",arguments:[:],in:nil,in:.page,completionHandler:nil)
    }
    private func endDictation() {
        web.callAsyncJavaScript("window.action('dictateCancel')",arguments:[:],in:nil,in:.page,completionHandler:nil)
        speech.cancel()
    }

    private func configureMenu() {
        let main = NSMenu()
        func submenu(_ title:String) -> NSMenu {
            let item = NSMenuItem()
            main.addItem(item)
            item.submenu = NSMenu(title:title)
            return item.submenu!
        }
        func action(_ menu:NSMenu, _ name:String, _ shortcut:String, _ command:String) {
            let item = menu.addItem(withTitle:name,action:#selector(menuAction(_:)),keyEquivalent:shortcut)
            item.representedObject = command
            item.target = self
        }
        let app = submenu("Reflect Forge")
        app.addItem(withTitle:"About Reflect Forge",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        action(app,"Settings…",",","settings")
        app.addItem(.separator())
        app.addItem(withTitle:"Hide Reflect Forge",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"Quit Reflect Forge",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = submenu("File")
        action(file,"New Session","n","new")
        action(file,"Open Folder…","o","open")
        file.addItem(.separator())
        file.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit = submenu("Edit")
        for (title,key,selector) in [("Undo","z","undo:"),("Redo","Z","redo:"),("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            edit.addItem(withTitle:title,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        edit.addItem(.separator())
        action(edit,"Start or Finish Dictation","D","dictate")
        let view = submenu("View")
        action(view,"Search Sessions","k","search")
        action(view,"Toggle Sidebar","b","sidebar")
        action(view,"Project Files","1","files")
        action(view,"Review Changes","2","changes")
        action(view,"Command Runner","3","terminal")
        action(view,"Toggle Browser","B","browser")
        action(view,"Review Screenshot…","4","screenshot")
        action(view,"Agent Flows","5","flows")
        action(view,"Abilities","6","abilities")
        action(view,"Models","7","models")
        action(view,"Computer Use","8","computer")
        action(view,"Training","9","training")
        let win = submenu("Window")
        win.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"Zoom",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
    @objc private func menuAction(_ item:NSMenuItem) {
        web.callAsyncJavaScript("window.action(command)",arguments:["command":item.representedObject as! String],in:nil,in:.page, completionHandler:nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor nav:WKNavigationAction, decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        let url = nav.request.url?.standardizedFileURL
        decisionHandler(nav.targetFrame?.isMainFrame == true && url == index.standardizedFileURL ? .allow : .cancel)
    }
    func webView(_ webView:WKWebView, didFinish nav: WKNavigation!) {
        positionTrafficLights()
        #if QA
        WindowQA.run(webView, window, storage, surface)
        #endif
    }

    private func save(_ obj:Any, _ name:String) throws {
        let data = try json.data(withJSONObject:obj)
        guard data.count < ForgeProfile.limit else { throw Problem("History is full. Delete an old session to continue saving.") }
        try FileManager.default.createDirectory(at:storage,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try data.write(to:storage.appendingPathComponent(name),options:.atomic)
    }
    private func load(_ name:String) -> Any? {
        guard let data = try? Data(contentsOf:storage.appendingPathComponent(name)) else { return nil }
        return try? json.jsonObject(with:data)
    }
    private func openRoot(_ path:String) throws -> [String:Any] {
        guard allowedRoots.contains(path) else { throw Problem("Choose this project with Open Folder.") }
        let next = try Workspace(root:URL(fileURLWithPath:path))
        guard next.root.path == path else { throw Problem("This directory has moved. Choose the folder again.") }
        workspace = next
        return ["path":path,"name":next.root.lastPathComponent]
    }

    private func choose(_ folder:Bool, project:Bool=false, image:Bool=false) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.allowsMultipleSelection = false
        if image { panel.allowedContentTypes=[.image] }
        panel.prompt = project ? "Open Project" : "Choose"
        return await panel.beginSheetModal(for:window) == .OK ? (project ? panel.url?.resolvingSymlinksInPath(): panel.url) : nil
    }

    private func authorize(_ title:String, _ info:String, _ action:String) async throws {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:action)
        guard await alert.beginSheetModal(for:window) == .alertSecondButtonReturn else { throw Problem("Cancelled.") }
    }

    private func trustBonsai(_ config:[String:Any]) async throws -> BonsaiInstallation {
        let kit=try BonsaiInstallation(config["endpoint"] as? String ?? "",config["model"] as? String ?? "")
        let key=kit.file.path
        if !trustedBonsai.contains(key) {
            try await authorize("Use Bonsai "+kit.name+"?", "The selected client receives conversation and tool text and runs with your account permissions. Choose an installation you trust. Any resident Forge model will unload. Trust lasts until you quit.\n\n"+key+"\n\n"+kit.checkpoint.path,"Use Bonsai")
            trustedBonsai.insert(key)
        }
        return kit
    }

    struct Problem: LocalizedError {
        let errorDescription:String?
        init(_ message:String) { errorDescription = message }
    }

    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage,replyHandler reply:@escaping (Any?,String?)->Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.standardizedFileURL == index.standardizedFileURL,
              let body = message.body as? [String:Any], let op = body["op"] as? String else { reply(nil,"Invalid request."); return }
        let args = body["args"] as? [String:Any] ?? [:]
        let path = body["path"] as? String ?? ""
        var config = body["config"] as? [String:Any] ?? [:]
        Task { @MainActor in
            do {
                switch op {
                case "load":
                    allowedRoots = load("projects.json") as? [String] ?? []
                    var result:[String:Any] = ["projects":allowedRoots,"state":load("sessions.json") ?? [:]]
                    // Suggest only recognizable adjacent developer tools. Nothing is started until approved.
                    let root = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    let env = root.appendingPathComponent(".reflect-runtime/bin")
                    let localModel = root.appendingPathComponent("Reflect Models/Qwen2.5-Coder-0.5B-Instruct-4bit")
                    let runs = root.appendingPathComponent("Reflect Training Runs")
                    let sample = Bundle.main.url(forResource:"sample-training",withExtension:"jsonl")
                    let fm = FileManager.default
                    var paths:[String:String] = ["sample":sample?.path ?? ""]
                    if fm.isExecutableFile(atPath:env.path+"/python"){paths["python"]=env.path+"/python"}
                    if fm.isExecutableFile(atPath:env.path+"/soup"){paths["soup"]=env.path+"/soup"}
                    if fm.fileExists(atPath:localModel.path+"/config.json"){paths["model"]=localModel.path}
                    if fm.fileExists(atPath:runs.path){paths["output"]=runs.path}
                    result["paths"]=paths
                    let nearby = root
                        .appendingPathComponent("Bonsai-2.5")
                    if let first=BonsaiInstallation.available(nearby.path).first {
                        result["bonsai"]=["endpoint":nearby.path,"model":first]
                    }
                    let binary = nearby.appendingPathComponent("runtime/bin/llama-server")
                    let weight = nearby.appendingPathComponent("small/original/Qwen3.5-0.8B-Q8_0.gguf")
                    if FileManager.default.isExecutableFile(atPath:binary.path),FileManager.default.fileExists(atPath:weight.path) {
                        result["suggestion"] = ["endpoint":binary.path,"file":weight.path]
                    }
                    #if QA
                    try FileManager.default.createDirectory(at:storage,withIntermediateDirectories:true)
                    let fixture = storage.appendingPathComponent("Sample")
                    try FileManager.default.createDirectory(at:fixture,withIntermediateDirectories:true)
                    try Data("# Sample\nA tiny project for testing Reflect Forge.\n".utf8).write(to:fixture.appendingPathComponent("README.md"))
                    allowedRoots = [fixture.path]
                    trustedCLI.insert(FileManager.default.currentDirectoryPath + "/Examples/reflect-demo.py")
                    trustedCLI.insert(FileManager.default.currentDirectoryPath + "/Tests/multistep.py")
                    #endif
                    reply(result,nil)
                case "save":
                    guard let state = body["state"] as? [String:Any] else { throw Problem("Missing history.") }
                    try save(state,"sessions.json")
                    reply(true,nil)
                case "pick":
                    reply(await choose(body["folder"] as? Bool ?? false)?.path ?? "",nil)
                case "open":
                    guard let url = await choose(true,project:true) else { reply(NSNull(),nil);return }
                    allowedRoots.removeAll { $0 == url.path }
                    allowedRoots.insert(url.path,at:0)
                    let res = try openRoot(url.path)
                    try save(allowedRoots,"projects.json")
                    reply(res,nil)
                case "switch":
                    if path.isEmpty { workspace = nil; reply(NSNull(),nil) }
                    else { reply(try openRoot(path),nil) }
                case "forget":
                    allowedRoots.removeAll { $0 == path }
                    if workspace?.root.path == path { workspace = nil }
                    try save(allowedRoots,"projects.json")
                    reply(true,nil)
                case "copy":
                    NSPasteboard.general.clearContents()
                    reply(NSPasteboard.general.setString(body["text"] as? String ?? "",forType:.string),nil)
                case "drag":
                    if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseDragged { window.performDrag(with:event) }
                    reply(true,nil)
                case "zoom":window.performZoom(nil);reply(true,nil)
                case "browser":
                    if surface.browser != nil {
                        closeBrowser()
                        reply(false,nil)
                    } else {
                        surface.showBrowser(onShare:{[weak self] text in
                            self?.web.callAsyncJavaScript("window.reviewContext('Browser', text)",arguments:["text":text],in:nil,in:.page,completionHandler:nil)
                        },onClose:{[weak self] in self?.closeBrowser()})
                        reply(true,nil)
                    }
                case "speechStatus":reply(speech.status(),nil)
                case "speechSelect":reply(try speech.select(body["engine"] as? String ?? ""),nil)
                case "speechInstall":
                    try await authorize("Install Parakeet v3?", "Download about 685 MB from Hugging Face and PyPI. A private Python environment in Application Support will run the local recognizer with your account permissions. Voice recordings stay on this Mac.","Download and install")
                    reply(try await speech.install(),nil)
                case "speechInstallCancel":speech.cancelInstall();reply(speech.status(),nil)
                case "interruptModel":model.cancel();reply(true,nil)
                case "mcpStatus","mcpConnect","mcpDisconnect","desktopStatus","desktopSelect","desktopDisconnect","desktopMode",
                     "previewWindows","previewStart","previewRead","previewPoll","previewStop":
                    reply(try await abilities.handle(op,args,approve:authorize),nil)
                case "dictateStart":
                    guard !trainingActive else {throw Problem("Wait for training to finish.")}
                    try await speech.start(level:{[weak self] value in
                        self?.web.callAsyncJavaScript("window.voiceLevel(value)",arguments:["value":value],in:nil,in:.page,completionHandler:nil)
                    },limit:{[weak self] in
                        self?.web.callAsyncJavaScript("window.voiceLimit()",arguments:[:],in:nil,in:.page,completionHandler:nil)
                    })
                    reply(true,nil)
                case "dictateFinish": reply(try await speech.finish(),nil)
                case "dictateCancel": speech.cancel();reply(true,nil)
                case "screenshot":
                    guard let file=await choose(false,image:true) else {reply("",nil);return}
                    let text=try await Task.detached(priority:.userInitiated){ try ScreenshotReview.text(at:file) }.value
                    reply(text,nil)
                case "trainInspect","trainExport","trainRun":
                    guard !trainingActive else {throw Problem("A training run is active.")}
                    let details=config, engine=trainer
                    if op=="trainRun" {
                        guard !mlx.isRunning && !runtime.isRunning else {throw Problem("Unload the active local model in Models before training.")}
                        guard let exe=config["executable"] as? String, !exe.isEmpty else {throw Problem("Choose the Soup executable.")}
                        trainingActive=true
                        defer{trainingActive=false}
                        try await authorize("Run local fine-tuning?", "This starts a trusted program with your Mac permissions and saves a copy of the dataset and a new adapter in a fresh run folder. Training uses GPU memory.\n\n"+exe+"\n\nData\n"+(details["data"] as? String ?? "")+"\n\nDestination\n"+(details["output"] as? String ?? ""),"Start training")
                        let result=try await engine.run(details){[weak self] chunk in
                            DispatchQueue.main.async{
                                self?.web.callAsyncJavaScript("window.trainingLog(chunk)",arguments:["chunk":chunk],in:nil,in:.page,completionHandler:nil)
                            }
                        }
                        reply(result,nil)
                    } else {
                        let result=try await Task.detached(priority:.userInitiated){
                            try op=="trainInspect" ? engine.inspect(details) : engine.export(details)
                        }.value
                        reply(result,nil)
                    }
                case "trainCancel":trainer.cancel();reply(true,nil)
                case "cancel":
                    model.cancel();workspace?.cancel();abilities.cancel();surface.browser?.cancelResearch()
                    if config["kind"] as? String == "mlx" {mlx.stop()}
                    reply(true,nil)
                case "startMLX":
                    guard !trainingActive, let python=config["endpoint"] as? String, let folder=config["file"] as? String else {throw Problem("Choose Python and the MLX model folder.")}
                    let adapter=config["adapter"] as? String ?? ""
                    try await authorize("Load a local MLX model?", "Reflect Forge runs this Python environment with your user permissions. Use only trusted environments and weights. This replaces the current local model.\n\n"+python+"\n\n"+folder+(adapter.isEmpty ? "" : "\n\nAdapter\n"+adapter),"Load model")
                    runtime.stop();localConfig=nil
                    let name=try await mlx.start(python:python,folder:folder,adapter:adapter)
                    reply(name,nil)
                case "runtimeStatus":reply(["mlx":mlx.isRunning,"gguf":runtime.isRunning],nil)
                case "stopRuntime":
                    runtime.stop(); mlx.stop(); localConfig = nil; reply(true,nil)
                case "start":
                    guard !trainingActive, let server = config["endpoint"] as? String, let file = config["file"] as? String else { throw Problem("Select llama-server and a GGUF file.") }
                    try await authorize("Start a local model?", "Reflect Forge will run this program with your user permissions. Only use a trusted executable.\n\n\(server)\n\nModel\n\(file)\n\nThe server listens on this Mac until stopped or Reflect Forge quits.","Start model")
                    mlx.stop();localConfig = nil
                    let started = try await runtime.start(server:server,file:file)
                    localConfig = started
                    reply(started["model"] ?? "Local model",nil)
                case "selectBonsai":
                    guard !trainingActive else {throw Problem("Finish training before switching to Bonsai.")}
                    let kit=try await trustBonsai(config)
                    runtime.stop();mlx.stop();localConfig=nil
                    reply(kit.name,nil)
                case "models","chat":
                    if config["kind"] as? String == "gguf" {
                        guard let running = localConfig, runtime.isRunning else { throw Problem("Start your GGUF model in Models first.") }
                        config = running
                    }
                    if op == "models" { reply(try await model.list(config),nil);return }
                    if config["kind"] as? String == "bonsai" {
                        guard !trainingActive && !mlx.isRunning && !runtime.isRunning else {throw Problem("Finish training and unload any resident model before running Bonsai.")}
                        _=try await trustBonsai(config)
                    }
                    if config["kind"] as? String == "cli",let exe = config["endpoint"] as? String,!trustedCLI.contains(exe) {
                        try await authorize("Trust this local adapter?", "This executable will receive your conversation and can access your Mac and network with your permissions. Trust applies until you quit Reflect Forge.\n\n\(exe)","Trust adapter")
                        trustedCLI.insert(exe)
                    }
                    guard let messages = body["messages"] as? [[String:String]], let id = body["id"] as? String else { throw Problem("Missing messages.") }
                    let sink:(String)->Void = { [weak self] token in
                        DispatchQueue.main.async {
                            self?.web.callAsyncJavaScript("window.receiveToken(id, token)",arguments:["id":id,"token":token],in:nil,in:.page,completionHandler:nil)
                        }
                    }
                    if config["kind"] as? String=="mlx" {
                        reply(try await mlx.chat(messages:messages,onToken:sink),nil)
                    } else {
                        reply(try await model.chat(config,messages:messages,onToken:sink),nil)
                    }
                case "ability":
                    let action=body["name"] as? String ?? ""
                    if ["webSearch","webRead"].contains(action) {
                        if surface.browser==nil {
                            surface.showBrowser(onShare:{[weak self] text in
                                self?.web.callAsyncJavaScript("window.reviewContext('Browser', text)",arguments:["text":text],in:nil,in:.page,completionHandler:nil)
                            },onClose:{[weak self] in self?.closeBrowser()})
                            web.callAsyncJavaScript("window.setBrowser(true)",arguments:[:],in:nil,in:.page,completionHandler:nil)
                        }
                        guard let view=surface.browser else {throw Problem("Open the browser and retry.")}
                        reply(try await view.research(action,args),nil)
                    } else {
                        guard ["mcpList","mcpCall","desktop"].contains(action) else {throw Problem("Unsupported ability.")}
                        reply(try await abilities.handle(action,args,approve:authorize),nil)
                    }
                case "tool":
                    guard let space = workspace, space.root.path == path else { throw Problem("Open the project folder first.") }
                    let name = body["name"] as? String ?? ""
                    if name=="gameCheck" {
                        guard let file=args["path"] as? String, ["html","htm"].contains((file as NSString).pathExtension.lowercased()) else {throw Problem("Choose a saved HTML file.")}
                        let read=try space.perform("read",["path":file,"count":2000])
                        guard let html=read["content"] as? String,read["truncated"] as? Bool==false else {throw Problem("Only complete, standalone pages up to 64 KiB can be tested.")}
                        let result=await GameCheck.run(html:html)
                        let current=try space.perform("read",["path":file,"count":2000])
                        guard workspace === space,current["truncated"] as? Bool==false,current["content"] as? String==html else {throw Problem("The file changed during the browser check. Test the current version again.")}
                        reply(result,nil)
                        return
                    }
                    queue.async {
                        let result = Result {try space.perform(name,args)}
                        DispatchQueue.main.async {
                            switch result {
                            case .success(let data): reply(data,nil)
                            case .failure(let error): reply(nil,error.localizedDescription)
                            }
                        }
                    }
                default: throw Problem("Unsupported action.")
                }
            } catch {reply(nil,error.localizedDescription)}
        }
    }
}
