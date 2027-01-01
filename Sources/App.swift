import AppKit
import WebKit
import UniformTypeIdentifiers

// A meter belongs to a single bridge request. Model providers may call
// back on a worker thread. Never carry messages, provider settings or URLs.
private final class ModelMeter: @unchecked Sendable {
    private let lock=NSLock()
    private var samples=[[String:Int]]()
    let scope:String
    init(scope:String=UUID().uuidString){self.scope=scope}
    func add(_ sample:[String:Int]){
        lock.withLock {if samples.count<128 {samples.append(sample)}}
    }
    var rows:[[String:Int]] {lock.withLock {samples}}
}

@main
final class App: NSObject, NSApplicationDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate, NSWindowDelegate {
    static func main() {
        #if QA && LIVE_QA
        WindowQA.prepareLaunch()
        #endif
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
        #if QA && (PROJECT_QA || FARE_QA)
        app.setActivationPolicy(.accessory)
        #else
        app.setActivationPolicy(.regular)
        #endif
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
    private let weather=WeatherService()
    private let mlx=MLX(), nativeGGUF=MLX()
    private let trainer=Training()
    private var trainingActive=false
    // A grant binds the operation, tab, URL, search provider and browser mode.
    // Keeping a single pending token also prevents replay after a rejected request.
    private struct WebReview {
        let token=UUID().uuidString
        let action:String
        let args:NSDictionary
        let pane:ObjectIdentifier?
        let tab:ObjectIdentifier?
        let generation:Int?
        let url:URL?
        let provider:String
        let engine:String
        let detail:String
    }
    private var grant:WebReview?
    private let researchRecovery=ResearchRecovery()
    // Configurations (including a local server's optional key) stay in memory.
    // No provider settings are handed to a site or included in a status event.
    private var fareGrant:(token:String,goal:String,mode:String,provider:String,config:[String:String],id:String,query:FareQuery?)?
    private var fareSession:FareSearch?
    private var publicResearch:PublicResearch?
    private var researchInference:Task<String,Error>?
    private var loadedModel:[String:String]?
    private var ggufCache=true
    private var ggufLoadMS:Int?
    private var modelResume:ModelResume {ModelResume(directory:storage)}
    private var restoringModel=false
    private var attemptedRestore=false
    private func loadBuiltIn(_ config:[String:Any],file:String,approval:ModelResume.Identity?) async throws -> String {
        try modelResume.clear()
        mlx.stop();runtime.stop();localConfig=nil;loadedModel=nil
        let helper=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/LocalGGUF")
        let start=ProcessInfo.processInfo.systemUptime
        let name=try await nativeGGUF.startGGUF(helper:helper,file:file)
        ggufLoadMS=Int(((ProcessInfo.processInfo.systemUptime-start)*1000).rounded())
        ggufCache=config["cache"] as? Bool != false
        if let approval {
            do {try modelResume.remember(approval)}
            catch {nativeGGUF.stop();throw error}
        }
        loadedModel=residentIdentity(config,model:name)
        return name
    }
    private func cancelWeb(){
        fareGrant=nil
        researchInference?.cancel()
        publicResearch?.cancel()
        fareSession?.cancel()
        grant=nil
        researchRecovery.cancel()
    }
    private var live:LiveControl?
    private var discovery:LiveDiscovery?
    private func clearDiscovery(){
        discovery?.cancel()
        discovery=nil
    }
    private var liveEpoch=UUID()
    private func endLive(){
        clearDiscovery()
        liveEpoch=UUID()
        live?.cancel()
        live=nil
    }
    private func reviewWeb(_ action:String,_ args:[String:Any],engine:String="webkit") throws -> WebReview {
        guard ["auto","webkit","chrome"].contains(engine) else {throw Problem("Choose a research browser in Abilities.")}
        let browser=surface.browser
        func destination(_ source:URL) throws -> String {
            let saved=browser?.actionView.configuration.websiteDataStore.isPersistent == true
            if engine=="chrome" {
                guard ChromeSession.available else {throw Problem("Install Google Chrome or choose WebKit in Abilities.")}
                guard ResearchRecovery.publicPage(source) else {throw Problem("Chrome research requires a public, unprotected HTTPS page.")}
                return "a temporary Chrome profile. The Browser pane stays on its current page."
            }
            let tab=browser == nil ? "a new private tab" : (saved ? "the current saved tab" : "the current private tab") + (surface.showingBrowser ? "" : " (reopens Browser)")
            var description=tab+" in WebKit."
            if engine=="auto",!saved,ChromeSession.available,ResearchRecovery.publicPage(source) {
                description+="\nIf this public page stalls or has no readable results, retry once in a temporary Chrome profile without copying cookies."
            }
            return description
        }
        let detail:String
        switch action {
        case "webAction":
            guard engine=="webkit" else {throw Problem("Browser controls require the visible WebKit pane.")}
            guard surface.showingBrowser,let browser else {throw Problem("Open a page with webRead or the Browser pane before inspecting it.")}
            detail=try "WebKit · "+browser.reviewAction(args)
        case "webSearch":
            guard args.count==1,let term=args["query"] as? String,term.count<=500,!term.isEmpty,
                  let source=ReflectBrowser.searchURL(term) else {throw Problem("Missing search terms.")}
            detail=try "Send to "+ReflectBrowser.providerName+" in "+destination(source)+"\n"+term
        case "webRead":
            guard args.count==1,let value=args["url"] as? String,value.utf8.count<=4096,let url=URL(string:value),
                  url.scheme?.lowercased()=="https",url.host != nil,url.user==nil,url.password==nil else {throw Problem("Enter an HTTPS address without credentials.")}
            detail=try "Open in "+destination(url)+"\n"+value
        default: throw Problem("Invalid browser request.")
        }
        return WebReview(action:action,args:args as NSDictionary,pane:browser.map{ObjectIdentifier($0)},
                         tab:browser.map{ObjectIdentifier($0.actionView)},generation:browser?.actionGeneration,
                         url:browser?.actionView.url,provider:ReflectBrowser.provider,engine:engine,detail:detail)
    }
    private func validateWeb(_ action:String,_ args:[String:Any],_ token:String?,engine:String="webkit") throws {
        let prior=grant
        grant=nil
        let now=try reviewWeb(action,args,engine:engine)
        guard let prior,prior.token==token,prior.args==now.args,prior.action==action,prior.provider==now.provider,prior.engine==now.engine,
              prior.generation==now.generation,prior.pane==now.pane,prior.tab==now.tab,prior.url==now.url,prior.detail==now.detail else {
            throw Problem("The browser changed after review. Inspect the active tab and request a fresh review.")
        }
    }
    private var theme="graphite"
    private func presentBrowser(){
        surface.showBrowser(onShare:{[weak self] text in
            self?.web.callAsyncJavaScript("window.reviewContext('Browser', text)",arguments:["text":text],in:nil,in:.page,completionHandler:nil)
        },onClose:{[weak self] in self?.closeBrowser()})
        surface.browser?.applyTheme(theme)
    }
    private func closeBrowser(){
        clearDiscovery()
        cancelWeb()
        surface.closeBrowser()
        web.callAsyncJavaScript("window.setBrowser(false)",arguments:[:],in:nil,in:.page,completionHandler:nil)
    }
    // A file picker creates one short-lived read capability bound to two pinned
    // folders. The page cannot supply a filename to either follow-up operation.
    private struct LinkedContext {
        let token = UUID().uuidString
        let root, ownerID, folder, folderID, file: String
        var reviewed: String?
    }
    private var linkedContext: LinkedContext?
    private var workspace: Workspace? { didSet { linkedContext=nil } }
    private var projectAccess=ProjectAccess() {
        didSet {
            if let pending=linkedContext,
               projectAccess.active != pending.root || !projectAccess.folders.contains(pending.folder) {
                linkedContext=nil
            }
        }
    }

    private func checkLinkedContext(_ item: LinkedContext) throws {
        guard !item.root.isEmpty, !item.folder.isEmpty, item.folder != item.root,
              workspace?.root.path==item.root, projectAccess.active==item.root,
              allowedRoots.contains(item.root), allowedRoots.contains(item.folder),
              projectAccess.identifier(item.root)==item.ownerID,
              projectAccess.identifier(item.folder)==item.folderID,
              projectAccess.folders.contains(item.folder),
              projectAccess.permits("read",automatic:false), activity==nil, live==nil else {
            throw Problem("Reopen the project and choose a file from an attached folder.")
        }
        try projectAccess.verify(item.root)
        try projectAccess.verify(item.folder)
    }

    private func previewLinkedContext(_ item: LinkedContext) throws -> [String:Any] {
        try checkLinkedContext(item)
        let readOnly=try Workspace(root:URL(fileURLWithPath:item.folder,isDirectory:true))
        guard readOnly.root.path.utf8.elementsEqual(item.folder.utf8) else {
            throw Problem("The attached folder changed. Select the file again.")
        }
        // Workspace validates protected names, walks with O_NOFOLLOW and only
        // reads bounded, single-link regular UTF-8 files. No undo directory.
        let file=try readOnly.perform("read",["path":item.file,"count":2000])
        guard let actual=file["path"] as? String,actual.utf8.elementsEqual(item.file.utf8),
              file["truncated"] as? Bool==false,let digest=file["digest"] as? String,
              let content=file["content"] as? String,!content.isEmpty,content.utf8.count<=8192 else {
            throw Problem("Choose a nonempty text file up to 8 KiB and 2,000 lines.")
        }
        try checkLinkedContext(item)
        return ["token":item.token,"folder":item.folder,"file":item.file,"content":content,"digest":digest]
    }

    private func pickLinkedContext(_ path:String, _ body:[String:Any]) async throws -> [String:Any]? {
        guard let ownerID=body["rootID"] as? String, let folder=body["folder"] as? String,
              let folderID=projectAccess.identifier(folder), let space=workspace else {
            throw Problem("Choose an attached folder first.")
        }
        try checkLinkedContext(LinkedContext(root:path,ownerID:ownerID,folder:folder,folderID:folderID,file:""))
        let panel=NSOpenPanel()
        panel.canChooseDirectories=false
        panel.canChooseFiles=true
        panel.allowsMultipleSelection=false
        panel.resolvesAliases=false
        panel.directoryURL=URL(fileURLWithPath:folder,isDirectory:true)
        panel.prompt="Preview file"
        panel.message="Choose a small text file inside \(folder) for one Agent request. You will review it before sharing."
        guard await panel.beginSheetModal(for:window) == .OK, let url=panel.url else { return nil }
        let prefix=folder+"/"
        guard workspace===space, url.isFileURL,
              url.path.utf8.starts(with:prefix.utf8),
              url.standardizedFileURL.resolvingSymlinksInPath().path.utf8.elementsEqual(url.path.utf8) else {
            throw Problem("Select a regular file inside the attached folder. Links are unavailable.")
        }
        let file=String(decoding:url.path.utf8.dropFirst(prefix.utf8.count),as:UTF8.self)
        let item=LinkedContext(root:path,ownerID:ownerID,folder:folder,folderID:folderID,file:file)
        let result=try previewLinkedContext(item)
        linkedContext=item
        return result
    }
    private func commitOptions(_ options:ProjectAccess) throws {
        try save(options.stored,"project-options.json")
        projectAccess=options
    }
    private var allowedRoots = [String]()
    private var trustedCLI = Set<String>()
    private var repairNode:String?
    private func chooseRepairNode() async throws -> String {
        let fm=FileManager.default
        let options=[repairNode,"/opt/homebrew/bin/node","/usr/local/bin/node","/usr/bin/node"].compactMap{$0}
        if let node=options.first(where:fm.isExecutableFile(atPath:)) {return node}
        #if QA && PROJECT_QA
        if WindowQA.repairTrial,let path=ProcessInfo.processInfo.environment["FORGE_QA_NODE"],
           URL(fileURLWithPath:path).lastPathComponent=="node",fm.isExecutableFile(atPath:path) {return path}
        #endif
        let panel=NSOpenPanel()
        panel.message="Choose a trusted Node.js executable to run this project’s tests. Forge will remember this choice until you quit."
        panel.prompt="Choose Node"
        panel.canChooseDirectories=false
        panel.canChooseFiles=true
        panel.allowsMultipleSelection=false
        guard await panel.beginSheetModal(for:window) == .OK,let url=panel.url else {return ""}
        guard url.isFileURL,url.lastPathComponent=="node",fm.isExecutableFile(atPath:url.path),
              (try url.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile==true else {
            throw Problem("Select a trusted executable named node.")
        }
        repairNode=url.path
        return url.path
    }
    private lazy var abilities=AbilityHost()
    private var escapeMonitor:Any?
    private var trustedBonsai = Set<String>()
    private var model = Models()
    private var runtime = GGUF()
    private var localConfig: [String:Any]?
    private let queue = DispatchQueue(label:"dev.reflect.forge.tools", qos:.userInitiated)
    private var activity:NSObjectProtocol?
    private var storage: URL!
    private var files:ProjectFiles {ProjectFiles(directory:storage)}
    // Workspace recovery follows the remembered folder identity across
    // a relink. A changed or replaced directory never inherits a checkpoint.
    private func workspaceKey(_ path:String)throws -> String {
        guard path==(workspace?.root.path ?? ""),path==(projectAccess.active ?? "") else {
            throw Problem("Select the current project again before reviewing this objective.")
        }
        if path.isEmpty {return "no project"}
        guard allowedRoots.contains(path),let key=projectAccess.identifier(path),!key.isEmpty else {
            throw Problem("Open the project folder first.")
        }
        try projectAccess.verify(path)
        return "folder "+key
    }
    private var finishing=false
    private var readyToQuit=false
    private var profileLoaded=false

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if QA && PROJECT_QA
        storage=WindowQA.profile()
        #elseif QA && FARE_QA
        storage=WindowQA.residentProfile ?? URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/qa-session-\(UUID().uuidString)")
        #elseif QA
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
        #if QA && LIVE_QA
        WindowQA.prepareWindow(window)
        #endif
        window.center()
        #if QA
        window.setContentSize(NSSize(width:1270,height:824))
        #else
        window.setFrameAutosaveName("ReflectForge")
        #endif
        positionTrafficLights()
        configureMenu()
        for event in [NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.willSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(suspendLive(_:)),name:event,object:nil)
        }
        index = Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"UI")!
        web.loadFileURL(index,allowingReadAccessTo:index.deletingLastPathComponent())
        #if QA && (PROJECT_QA || FARE_QA)
        // Repeated launch checks interact only with this fixture's WebKit
        // document and permission sheet. Leave the user's keyboard focus alone.
        window.orderBack(nil)
        #else
        window.makeKeyAndOrderFront(nil)
        #endif
        // Local events only. No global keyboard listener or input-monitoring permission.
        escapeMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown){[weak self] event in
            if let self,event.keyCode==53,!event.isARepeat,self.live != nil {
                self.endLive()
                self.web.callAsyncJavaScript("window.stopLive()",arguments:[:],in:nil,in:.page,completionHandler:nil)
                return nil
            }
            guard let self,event.keyCode==53,!event.isARepeat,self.abilities.escape(at:event.timestamp) else{return event}
            self.web.callAsyncJavaScript("window.endComputerSession()",arguments:[:],in:nil,in:.page,completionHandler:nil)
            return nil
        }
        #if !PROJECT_QA && !FARE_QA
        NSApp.activate(ignoringOtherApps:true)
        #endif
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
    // Cmd-Q and closing the final window both drain the last unsent draft.
    // Only a snapshot is saved. Live tools and authorizations never restart.
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if readyToQuit || !profileLoaded {return true}
        NSApp.terminate(nil)
        return false
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard !readyToQuit,profileLoaded,let web else {return .terminateNow}
        guard !finishing else {return .terminateCancel}
        finishing=true
        // terminateLater enters a nested event loop that can starve the main
        // actor responsible for WebKit replies. Finish on the normal run loop.
        web.callAsyncJavaScript("if (window.reflectReady) await save(true); return true",arguments:[:],in:nil,in:.page) { [weak self] result in
            guard let self,self.finishing else {return}
            if case .failure(let error)=result {
                let alert=NSAlert()
                alert.messageText="Forge could not finish saving."
                alert.informativeText="Your latest changes may be missing after reopening. "+error.localizedDescription
                alert.addButton(withTitle:"Keep working")
                alert.addButton(withTitle:"Quit anyway")
                guard alert.runModal() == .alertSecondButtonReturn else {self.finishing=false;return}
            }
            self.readyToQuit=true
            sender.terminate(nil)
        }
        return .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) { cancelWeb(); weather.cancel(); endLive(); speech.cancel(); speech.cancelInstall(); abilities.close(); model.cancel(); workspace?.cancel(); trainer.cancel(); mlx.stop(); nativeGGUF.stop();runtime.stop(); surface?.closeBrowser() }

    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { cancelWeb();weather.cancel();endLive();speech.cancel();abilities.close() }
    func windowWillMiniaturize(_ notification:Notification) { endDictation();endComputerSession() }
    func applicationWillHide(_ notification:Notification) { endDictation();endComputerSession() }
    @objc private func suspendLive(_ notification:Notification){
        if notification.name != NSWorkspace.screensDidSleepNotification {
            web.callAsyncJavaScript("if (window.reflectReady) ForgeBackground.suspend()",arguments:[:],in:nil,in:.page,completionHandler:nil)
        }
        cancelWeb()
        endLive()
        web.callAsyncJavaScript("window.stopLive()",arguments:[:],in:nil,in:.page,completionHandler:nil)
    }
    private func endComputerSession(){
        endLive()
        web.callAsyncJavaScript("window.stopLive()",arguments:[:],in:nil,in:.page,completionHandler:nil)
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
        action(view,"Toggle Browser Preview","P","browserPeek")
        view.items.last?.keyEquivalentModifierMask=[.command,.shift]
        action(view,"New Private Browser Tab","t","browserTab")
        action(view,"Focus Browser Address","l","browserAddress")
        action(view,"Close Browser Tab","W","browserCloseTab")
        action(view,"Review Screenshot…","4","screenshot")
        action(view,"Agent Flows","5","flows")
        action(view,"Abilities","6","abilities")
        action(view,"Models","7","models")
        action(view,"Computer Use","8","computer")
        action(view,"Continuous Computer Use","8","live")
        view.items.last?.keyEquivalentModifierMask=[.command,.shift]
        action(view,"Training","9","training")
        let win = submenu("Window")
        win.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"Zoom",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }
    @objc private func menuAction(_ item:NSMenuItem) {
        if surface.showingBrowser,let browser=surface.browser,let command=item.representedObject as? String {
            if ["browserTab","browserAddress","browserCloseTab"].contains(command) {
                guard live==nil else {NSSound.beep();return}
                surface.setCorner(false)
            }
            switch command {
            case "browserTab":browser.addTab();return
            case "browserAddress":browser.focusAddress();return
            case "browserCloseTab":browser.closeTab(browser.activeIndex);return
            default:break
            }
        }
        if item.representedObject as? String=="browserCloseTab" {return}
        if ["browserTab","browserAddress"].contains(item.representedObject as? String ?? "") {
            web.callAsyncJavaScript("window.action('browser')",arguments:[:],in:nil,in:.page,completionHandler:nil)
            return
        }
        web.callAsyncJavaScript("window.action(command)",arguments:["command":item.representedObject as! String],in:nil,in:.page, completionHandler:nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor nav:WKNavigationAction, decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        let url = nav.request.url?.standardizedFileURL
        decisionHandler(nav.targetFrame?.isMainFrame == true && url == index.standardizedFileURL ? .allow : .cancel)
    }
    func webView(_ webView:WKWebView, didFinish nav: WKNavigation!) {
        positionTrafficLights()
        #if QA && LIVE_QA
        WindowQA.run(webView,window,storage,surface)
        #elseif QA && INTERACTION_QA
        WindowQA.run(webView, window, storage, surface, mlx)
        #elseif QA
        WindowQA.run(webView, window, storage, surface)
        #endif
    }

    private func save(_ obj:Any, _ name:String) throws {try files.write(obj,name)}
    private func install(_ options:ProjectAccess,roots:[String],history:[String:Any]?=nil) throws {
        try files.publish(options.stored,roots:roots,history:history)
        projectAccess=options
        allowedRoots=roots
    }
    private func openRoot(_ path:String,adding:Bool=false) throws -> [String:Any] {
        guard adding || allowedRoots.contains(path) else { throw Problem("Choose this project with Open Folder.") }
        var options=projectAccess
        let pinned=try options.remember(path)
        let next = try Workspace(root:URL(fileURLWithPath:path),undoDirectory:storage.appendingPathComponent("Undo",isDirectory:true))
        guard next.root.path == path else { throw Problem("This directory has moved. Choose the folder again.") }
        try options.verify(path)
        options.select(path)
        if adding {
            try install(options,roots:[path]+allowedRoots.filter{$0 != path})
        } else if pinned {try commitOptions(options)}
        else {projectAccess=options}
        workspace = next
        return options.presentation.merging(["path":path,"rootID":options.identifier(path) ?? "","undo":next.restorableIDs]){$1}
    }

    private func choose(_ folder:Bool, project:Bool=false, image:Bool=false) async -> URL? {
        #if QA && PROJECT_QA
        if project {return WindowQA.nextFolder()}
        #endif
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
            try await authorize("Use Bonsai "+kit.name+"?", "The built-in CPU engine reads these local weights and receives conversation and tool text. Any resident Forge model will unload. Trust lasts until you quit.\n\n"+key+"\n\n"+kit.checkpoint.path,"Use Bonsai")
            trustedBonsai.insert(key)
        }
        return kit
    }

    // Chat and reviewed research use the same server mapping, trust prompts,
    // native workers and local inference clients. An externally launched GGUF
    // server uses Forge's private, per-launch endpoint and key.
    private func chatProvider(_ config:[String:Any]) throws -> [String:Any] {
        if config["kind"] as? String == "gguf", !nativeGGUF.isRunning {
            guard let running=localConfig,runtime.isRunning else {throw Problem("Start your GGUF model in Models first.")}
            return running
        }
        return config
    }
    private func trustChat(_ config:[String:Any]) async throws {
        if config["kind"] as? String=="bonsai" {
            guard !trainingActive && !mlx.isRunning && !runtime.isRunning && !nativeGGUF.isRunning else {throw Problem("Finish training and unload any resident model before running Bonsai.")}
            _=try await trustBonsai(config)
        }
        if config["kind"] as? String=="cli" {
            guard let exe=config["endpoint"] as? String,exe.hasPrefix("/"),
                  exe==exe.trimmingCharacters(in:.whitespacesAndNewlines) else {throw Problem("Choose a local CLI adapter first.")}
            if !trustedCLI.contains(exe) {
                try await authorize("Trust this local adapter?", "This executable will receive your conversation and can access your Mac and network with your permissions. Trust applies until you quit Reflect Forge.\n\n\(exe)","Trust adapter")
                trustedCLI.insert(exe)
            }
        }
    }
    private func chat(_ config:[String:Any],messages:[[String:String]],meter:ModelMeter,draft:DraftBudget? = nil,onToken:@escaping(String)->Void) async throws -> String {
        try Task.checkCancellation()
        if let kind=config["kind"] as? String,kind=="gguf" || kind=="mlx" {
            let worker=kind=="gguf" ? nativeGGUF:mlx
            guard let name=config["model"] as? String,loadedModel==residentIdentity(config,model:name) else {
                throw Problem("The selected weights changed. Choose the model again.")
            }
            let scope=kind=="gguf" && ggufCache ? meter.scope : ""
            let start=ProcessInfo.processInfo.systemUptime
            let elapsed={Int(((ProcessInfo.processInfo.systemUptime-start)*1000).rounded())}
            var row=[String:Int]()
            if kind=="gguf",let setup=ggufLoadMS, meter.rows.isEmpty {row["setupMS"]=setup}
            defer {row["wallMS"]=elapsed();meter.add(row)}
            do {
                return try await worker.chat(messages:messages,cacheScope:scope,draft:draft,onMetrics:{values in
                    if kind=="gguf" {row.merge(values,uniquingKeysWith:{a,_ in a})}
                }) { token in
                    if row["firstTokenMS"]==nil {row["firstTokenMS"]=elapsed()}
                    onToken(token)
                }
            } catch {row["failed"]=1;throw error}
        }
        return try await model.chat(config,messages:messages,draft:draft,onTiming:meter.add,onToken:onToken)
    }
    private func deliverPartialTiming(_ meter:ModelMeter,id:String,hold:Int=0) async {
        guard !meter.rows.isEmpty else {return}
        _=try? await web.callAsyncJavaScript("window.partialTiming?.(id, rows, hold)",
            arguments:["id":id,"rows":meter.rows,"hold":hold],in:nil,contentWorld:.page)
    }
    private func researchChat(_ client:[String:Any],_ messages:[[String:String]],meter:ModelMeter) async throws -> String {
        try Task.checkCancellation()
        guard researchInference==nil else {throw Problem("A research decision is already in progress.")}
        let call=Task { @MainActor in try await chat(client,messages:messages,meter:meter,onToken:{_ in}) }
        researchInference=call
        defer {researchInference=nil}
        do {
            return try await withTaskCancellationHandler(operation:{try await call.value},onCancel:{call.cancel()})
        } catch {
            if call.isCancelled || error is CancellationError {throw CancellationError()}
            // Server errors can contain credentials, addresses or raw output.
            throw Problem("The selected model could not respond. Check its connection in Models.")
        }
    }
    private func residentIdentity(_ config:[String:Any],model:String)->[String:String] {
        var identity=["model":model]
        for field in ["kind","endpoint","file","adapter"] {identity[field]=config[field] as? String ?? ""}
        return identity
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
                if ["start","startMLX","restoreGGUF","stopRuntime","selectBonsai"].contains(op) {
                    guard !restoringModel else {throw Problem("A saved model is loading.")}
                    guard fareSession==nil,publicResearch==nil else {throw Problem("Stop research before changing models.")}
                    fareGrant=nil
                }
                switch op {
                case "weatherSearch":
                    reply(try await weather.search(body["query"]),nil)
                case "weatherCurrent":
                    reply(try await weather.current(latitude:body["latitude"],longitude:body["longitude"]),nil)
                case "weatherCancel":
                    weather.cancel()
                    reply(true,nil)
                case "weatherCredit":
                    let sources=["forecast":"https://open-meteo.com/","cities":"https://www.geonames.org/"]
                    guard let source=body["source"] as? String,let address=sources[source],
                          let url=URL(string:address),NSWorkspace.shared.open(url) else {
                        throw Problem("Could not open the weather source.")
                    }
                    reply(true,nil)
                case "liveOptions":
                    var options=LiveDesktop().status()
                    options["capture"]=CGPreflightScreenCaptureAccess()
                    options["tab"]=surface.showingBrowser && surface.browser?.actionClosed==false
                    if let key=try? workspaceKey(path) {
                        options["workspace"]=try WorkspaceJournal(root:storage,project:key).current()?.summary
                    }
                    reply(options,nil)
                case "workspaceDiscard":
                    if let token=body["token"] as? String,token==discovery?.token {clearDiscovery()}
                    reply(true,nil)
                case "workspaceDiscover":
                    guard live==nil,activity==nil,window.isVisible,!window.isMiniaturized,
                          let plan=body["plan"] as? String,let pids=body["pids"] as? [String:Int32],
                          let include=body["web"] as? Bool,
                          !include || (surface.showingBrowser && surface.browser != nil) else {
                        throw Problem("Choose visible targets and finish the current run before inspecting.")
                    }
                    let key=try workspaceKey(path)
                    guard try WorkspaceJournal(root:storage,project:key).current()==nil else {
                        throw Problem("Restore or forget the saved objective first.")
                    }
                    clearDiscovery()
                    let stamp=UUID()
                    liveEpoch=stamp
                    let scan=try await LiveDiscovery.prepare(goal:plan,project:key,pids:pids,browser:include ? surface.browser:nil)
                    do {
                        guard stamp==liveEpoch,live==nil,try workspaceKey(path)==key else {throw Problem("Selection changed.")}
                        discovery=scan
                        let result=try await scan.inspect()
                        guard stamp==liveEpoch,discovery===scan,try workspaceKey(path)==key,window.isVisible,!window.isMiniaturized else {
                            throw Problem("Selection changed. Inspect the windows again.")
                        }
                        reply(result,nil)
                    } catch {
                        scan.cancel()
                        if discovery===scan {discovery=nil}
                        throw error
                    }
                case "workspaceForget":
                    guard activity==nil,live==nil,let id=body["id"] as? String else {throw Problem("Close the active review first.")}
                    try WorkspaceJournal(root:storage,project:workspaceKey(path)).forget(id)
                    reply(true,nil)
                case "livePrepare","adaptivePrepare","workspacePrepare":
                    guard live==nil,let plan=body["plan"] as? String,
                          let pids=body["pids"] as? [String:Int32],let include=body["web"] as? Bool,
                          window.isVisible,!window.isMiniaturized else {throw Problem("Live run unavailable.")}
                    guard !include || surface.showingBrowser else {throw Problem("Open the browser tab first.")}
                    let stamp=UUID()
                    liveEpoch=stamp
                    let routine:LiveControl
                    let discoveryToken=body["discovery"] as? String
                    if discoveryToken==nil {clearDiscovery()}
                    if op=="adaptivePrepare" || op=="workspacePrepare" {
                        guard (!include || surface.browser != nil),!trainingActive,!runtime.isRunning,
                              let kind=config["kind"] as? String else {
                            throw Problem("Select a local engine and open the selected browser tab first.")
                        }
                        let ask:LiveAdaptive.Ask
                        let name:String
                        if kind=="bonsai",!mlx.isRunning,!nativeGGUF.isRunning {
                            let kit=try await trustBonsai(config)
                            let local=config,engine=Models()
                            name=kit.name
                            ask={messages in try await engine.chat(local,messages:messages,onToken:{_ in})}
                        } else if (kind=="mlx" && mlx.isRunning) || (kind=="gguf" && nativeGGUF.isRunning) {
                            let worker=kind=="mlx" ? mlx:nativeGGUF
                            name=kind=="mlx" ? "Loaded MLX model":"Built-in GGUF model"
                            ask={messages in
                                try await withTaskCancellationHandler(operation:{
                                    try Task.checkCancellation()
                                    return try await worker.chat(messages:messages,onToken:{_ in})
                                },onCancel:{worker.stop()})
                            }
                        } else {throw Problem("Use Bonsai, a loaded MLX model or the built-in GGUF engine.")}
                        guard stamp==liveEpoch else {throw Problem("Stopped.")}
                        if op=="workspacePrepare" {
                            guard let scope=body["scope"] as? String,let resume=body["resume"] as? String else {
                                throw Problem("Review the workspace controls first.")
                            }
                            let key=try workspaceKey(path)
                            let journal=WorkspaceJournal(root:storage,project:key)
                            let inspected=discovery
                            if let discoveryToken {
                                guard inspected?.token==discoveryToken,inspected?.project==key else {
                                    throw Problem("The selection changed. Inspect the windows again.")
                                }
                                discovery=nil
                            }
                            defer {inspected?.cancel()}
                            routine=try await LiveControl.prepareWorkspace(goal:plan,scope:scope,pids:pids,
                                browser:include ? surface.browser:nil,modelName:name,journal:journal,resume:resume,
                                discovery:inspected,discoveryToken:discoveryToken,
                                validateProject:{[weak self] in
                                    guard let self,stamp==self.liveEpoch,try self.workspaceKey(path)==key else {
                                        throw Problem("The project changed. Review the saved objective again.")
                                    }
                                },ask:ask)
                        } else {
                            guard include,let browser=surface.browser else {throw Problem("Open the dashboard in Browser first.")}
                            let open=body["open"] as? Bool == true
                            if let discoveryToken {
                                let key=try workspaceKey(path)
                                guard open,let inspected=discovery,inspected.token==discoveryToken,inspected.project==key,
                                      try WorkspaceJournal(root:storage,project:key).current()==nil else {
                                    throw Problem("The selection changed. Inspect the windows again.")
                                }
                                discovery=nil
                                defer {inspected.cancel()}
                                routine=try await LiveControl.prepareAdaptive(goal:plan,pids:pids,browser:browser,
                                    modelName:name,open:true,discovery:inspected,discoveryToken:discoveryToken,
                                    project:key,validateProject:{[weak self] in
                                        guard let self,stamp==self.liveEpoch,try self.workspaceKey(path)==key else {
                                            throw Problem("The project changed. Review the objective again.")
                                        }
                                    },ask:ask)
                            } else {
                                routine=try await LiveControl.prepareAdaptive(goal:plan,pids:pids,browser:browser,
                                    modelName:name,open:open,ask:ask)
                            }
                        }
                    }else{
                        routine=try await LiveControl.prepare(plan,pids:pids,browser:include ? surface.browser:nil)
                    }
                    guard stamp==liveEpoch else {routine.cancel();throw Problem("Stopped.")}
                    live=routine
                    #if QA && LIVE_QA
                    WindowQA.attach(routine)
                    #endif
                    reply(["token":routine.token,"detail":routine.review,"count":routine.steps.count],nil)
                case "liveDismiss":
                    if let live,body["token"] as? String==live.token {endLive()}
                    reply(true,nil)
                case "liveRun":
                    guard let routine=live,let token=body["token"] as? String,token==routine.token,
                          window.isVisible,!window.isMiniaturized else {throw Problem("Review the routine again.")}
                    defer {if live===routine {endLive()}}
                    routine.update={ [weak self] slot,index,total in
                        self?.web.callAsyncJavaScript("window.liveProgress(slot,index,total)",arguments:["slot":slot,"index":index,"total":total],in:nil,in:.page,completionHandler:nil)
                    }
                    reply(try await routine.run(token),nil)
                case "hideResearchPreview":
                    fareSession?.previewHidden=body["hidden"] as? Bool==true
                    reply(true,nil)
                case "appearance":
                    let light=body["light"] as? Bool == true
                    theme=body["theme"] as? String ?? (light ? "paper":"graphite")
                    window.appearance=NSAppearance(named:light ? .aqua : (theme=="contrast" ? .accessibilityHighContrastDarkAqua:.darkAqua))
                    surface.browser?.applyTheme(theme)
                    web.underPageBackgroundColor=light ? .white : .black
                    reply(true,nil)
                case "repairNode":
                    guard activity != nil,workspace?.root.path==path,projectAccess.active==path,
                          projectAccess.permits("run",automatic:false) else {throw Problem("The project cannot run tests.")}
                    try projectAccess.verify(path)
                    reply(try await chooseRepairNode(),nil)
                case "runActivity":
                    let running=body["running"] as? Bool == true
                    if let old=activity {ProcessInfo.processInfo.endActivity(old);activity=nil}
                    if running {activity=ProcessInfo.processInfo.beginActivity(options:.userInitiatedAllowingIdleSystemSleep,reason:"Running a Forge request")}
                    web.configuration.preferences.inactiveSchedulingPolicy = running ? .none : .throttle
                    reply(true,nil)
                case "load":
                    #if QA && FARE_QA
                    if !WindowQA.ollama && WindowQA.ggufFile==nil {
                        let fixtureKit=try BonsaiInstallation(WindowQA.weights,WindowQA.bonsaiName)
                        trustedBonsai.insert(fixtureKit.file.path)
                    }
                    #endif
                    try files.recover()
                    allowedRoots=try files.read("projects.json",default:[String]())
                    let options=try files.read("project-options.json",default:ProjectFiles.Record())
                    projectAccess=ProjectAccess(options,allowed:allowedRoots)
                    // Upgrade available 0.9.3 folders once. Never update a saved identity
                    // just because another directory appeared in its old location.
                    var changed=false
                    for root in allowedRoots {
                        if (try? projectAccess.remember(root))==true {changed=true}
                    }
                    if changed {try commitOptions(projectAccess)}
                    var state=try files.read("sessions.json",default:ProjectFiles.Record())
                    if var chats=state["sessions"] as? [ProjectFiles.Record] {
                        for i in chats.indices where chats[i]["rootID"]==nil {
                            if let root=chats[i]["path"] as? String,let id=projectAccess.identifier(root) {
                                chats[i]["rootID"]=id
                            }
                        }
                        state["sessions"]=chats
                    }
                    var result:[String:Any] = ["projects":allowedRoots,"names":projectAccess.names,"state":state]
                    profileLoaded=true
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
                    let checkpoints=BonsaiInstallation.available(nearby.path)
                    if let first=checkpoints.first {
                        result["bonsaiVersions"]=checkpoints
                        result["bonsai"]=["endpoint":nearby.path,"model":first]
                    }

                    let compact=root.appendingPathComponent("Reflect Models/LFM3-Omni-2B-Compact-Q8_0.gguf")
                    let hasCompact=fm.fileExists(atPath:compact.path)
                    if hasCompact {result["compactFile"]=compact.path}
                    let weight = hasCompact ? compact : nearby.appendingPathComponent("small/original/Qwen3.5-0.8B-Q8_0.gguf")
                    if FileManager.default.fileExists(atPath:weight.path) {
                        result["suggestion"] = ["endpoint":"","file":weight.path]
                    }
                    #if QA && !PROJECT_QA
                    try FileManager.default.createDirectory(at:storage,withIntermediateDirectories:true)
                    let fixture = storage.appendingPathComponent("Sample")
                    try FileManager.default.createDirectory(at:fixture,withIntermediateDirectories:true)
                    try Data("# Sample\nA tiny project for testing Reflect Forge.\n".utf8).write(to:fixture.appendingPathComponent("README.md"))
                    allowedRoots = [fixture.path]
                    if CommandLine.arguments.contains("--reading-qa") {result["projects"]=allowedRoots}
                    trustedCLI.insert(FileManager.default.currentDirectoryPath + "/Examples/reflect-demo.py")
                    trustedCLI.insert(FileManager.default.currentDirectoryPath + "/Tests/multistep.py")
                    #endif
                    reply(result,nil)
                case "save":
                    guard profileLoaded,let state = body["state"] as? [String:Any] else { throw Problem("Missing history.") }
                    try save(state,"sessions.json")
                    reply(true,nil)
                case "pick":
                    reply(await choose(body["folder"] as? Bool ?? false)?.path ?? "",nil)
                case "open":
                    guard activity==nil,live==nil else {throw Problem("Wait for the current run to finish.")}
                    guard let url = await choose(true,project:true) else { reply(NSNull(),nil);return }
                    guard live==nil,activity==nil else {throw Problem("Wait for the current run to finish.")}
                    reply(try openRoot(url.path,adding:true),nil)
                case "locateFolder":
                    guard activity==nil,live==nil,allowedRoots.contains(path) else {throw Problem("Select a saved project.")}
                    guard let url=await choose(true,project:true) else {reply(NSNull(),nil);return}
                    guard activity==nil,live==nil,allowedRoots.contains(path),
                          let identity=projectAccess.identifier(path) else {throw Problem("The original folder identity is unavailable.")}
                    var options=projectAccess
                    guard !allowedRoots.contains(url.path) else {throw Problem("That folder is already in Projects.")}
                    try options.relink(path,to:url.path)
                    let state=try files.read("sessions.json",default:ProjectFiles.Record())
                    let updated=ProjectFiles.moving(state,from:path,to:url.path,identity:identity)
                    try install(options,roots:allowedRoots.map{$0==path ? url.path:$0},history:updated)
                    if workspace?.root.path==path {workspace=nil}
                    reply(["path":url.path,"rootID":identity,"names":options.names],nil)
                case "linkedContextPick":
                    if let selected=try await pickLinkedContext(path,body){reply(selected,nil)}
                    else {reply(NSNull(),nil)}
                case "linkedContextDrop":
                    if let token=body["token"] as? String, linkedContext?.token==token {linkedContext=nil}
                    reply(true,nil)
                case "linkedContextReview","linkedContextShare":
                    guard var item=linkedContext, body["token"] as? String==item.token,
                          path==item.root, body["rootID"] as? String==item.ownerID else {
                        throw Problem("The context selection expired. Choose the file again.")
                    }
                    linkedContext=nil
                    let result=try previewLinkedContext(item)
                    if op=="linkedContextReview" {
                        guard item.reviewed==nil else {throw Problem("Choose the file again for another request.")}
                        item.reviewed=result["digest"] as? String
                        linkedContext=item
                    } else {
                        guard let approved=item.reviewed,body["digest"] as? String==approved,
                              result["digest"] as? String==approved else {
                            throw Problem("The file changed during review. Select it again before sharing.")
                        }
                    }
                    reply(result,nil)
                case "attachFolder","detachFolder","projectAccess":
                    guard let space=workspace,space.root.path==path,projectAccess.active==path,activity==nil,live==nil else {throw Problem("Return to the open project after the current run.")}
                    try projectAccess.verify(path)
                    var options=projectAccess
                    var roots=allowedRoots
                    if op=="attachFolder" {
                        guard let url=await choose(true,project:true) else {reply(NSNull(),nil);return}
                        guard workspace===space,activity==nil else {throw Problem("Project changed during selection.")}
                        let root=try Workspace(root:url).root.path
                        guard root != path else {throw Problem("Choose a different folder.")}
                        try options.remember(root)
                        if !roots.contains(root) {roots.append(root)}
                        options.link(path,root)
                    } else if op=="detachFolder" {
                        guard let other=body["folder"] as? String,options.folders.contains(other) else {throw Problem("This folder is not attached.")}
                        options.detach(path,other)
                    } else {
                        guard let code=body["value"] as? String,let level=ProjectAccess.Level(rawValue:code) else {throw Problem("Unknown access level.")}
                        if let label=body["label"] as? String {try options.rename(path,to:label)}
                        if let raw=body["commands"] as? String {
                            guard let rule=ProjectAccess.CommandPolicy(rawValue:raw) else {throw Problem("Unknown command policy.")}
                            options.setCommands(rule)
                        }
                        if level.elevated {
                            let full=level == .full && options.commandPolicy == .access
                            let detail=full ? "The agent may edit files and run shell commands without asking again. Commands can change or delete files anywhere your account can access and can use the network. Only enable this for trusted work." : "The agent may apply proposed file changes inside this folder without asking. "+(options.commandPolicy == .block ? "Shell commands are blocked.":"Commands still require review.")
                            try await authorize(full ? "Allow full coding access?" : "Allow automatic edits?",path+"\n\n"+detail+"\n\nThis grant expires when you change folders or quit.",full ? "Allow full access":"Allow edits")
                            guard workspace===space,activity==nil,live==nil else {throw Problem("Project changed. Choose permissions again.")}
                        }
                        options.set(level)
                    }
                    try options.verify(path)
                    if roots != allowedRoots {try install(options,roots:roots)}
                    else {try commitOptions(options)}
                    reply(options.presentation,nil)
                case "switch":
                    guard activity==nil,live==nil else {throw Problem("Wait for the current run to finish.")}
                    if path.isEmpty { workspace = nil;projectAccess.select(nil); reply(NSNull(),nil) }
                    else { reply(try openRoot(path),nil) }
                case "forget":
                    guard activity==nil,live==nil else {throw Problem("Wait for the current run to finish.")}
                    var options=projectAccess
                    options.forget(path)
                    try install(options,roots:allowedRoots.filter{$0 != path})
                    if workspace?.root.path == path { workspace = nil }
                    reply(true,nil)
                case "exportEvidence":
                    guard activity==nil,live==nil,let text=body["text"] as? String else {throw Problem("Review the export after the run finishes.")}
                    reply(try await RunExport.save(text,in:window),nil)
                case "copy":
                    NSPasteboard.general.clearContents()
                    reply(NSPasteboard.general.setString(body["text"] as? String ?? "",forType:.string),nil)
                case "drag":
                    if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseDragged { window.performDrag(with:event) }
                    reply(true,nil)
                case "zoom":window.performZoom(nil);reply(true,nil)
                case "browserPeek":
                    guard live==nil,surface.showingBrowser else {throw Problem("Open Browser before using its preview.")}
                    surface.setCorner(body["on"] as? Bool == true)
                    reply(surface.corner,nil)
                case "openReference":
                    guard live==nil,grant==nil,let address=body["url"] as? String,address.utf8.count<=4096,
                          let url=URL(string:address),url.absoluteString==address,
                          ReflectBrowser.researchLink(url) != nil,ReflectBrowser.destination(address)==url else {
                        throw Problem("Cannot open this link. Use an HTTPS address without credentials.")
                    }
                    let exists=surface.browser != nil
                    guard (surface.browser?.tabCount ?? 0)<6 else {throw Problem("Close a browser tab first.")}
                    if !surface.showingBrowser {presentBrowser()}
                    surface.setCorner(false)
                    guard let browser=surface.browser else {throw Problem("Could not open Browser.")}
                    if exists {browser.addTab()}
                    guard !browser.actionView.configuration.websiteDataStore.isPersistent else {throw Problem("Could not create a private tab.")}
                    browser.navigate(address)
                    reply(true,nil)
                case "hideBrowser":
                    cancelWeb()
                    surface.hideBrowser()
                    reply(false,nil)
                case "browser":
                    if surface.showingBrowser {
                        closeBrowser()
                        reply(false,nil)
                    } else {
                        presentBrowser()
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
                        guard !mlx.isRunning && !runtime.isRunning && !nativeGGUF.isRunning else {throw Problem("Unload the active local model in Models before training.")}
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
                    endLive();cancelWeb();model.cancel();workspace?.cancel();abilities.cancel();surface.browser?.cancelResearch()
                    if config["kind"] as? String == "mlx" {mlx.stop()}
                    if config["kind"] as? String == "gguf" {nativeGGUF.stop()}
                    reply(true,nil)
                case "startMLX":
                    guard !trainingActive, let python=config["endpoint"] as? String, let folder=config["file"] as? String else {throw Problem("Choose Python and the MLX model folder.")}
                    let adapter=config["adapter"] as? String ?? ""
                    if python.isEmpty {
                        guard let archive=Bundle.main.resourceURL?.appendingPathComponent("mlx-runtime.tar.xz") else {throw Problem("Missing offline MLX runtime.")}
                        try await authorize("Load with built-in MLX?", "Forge unpacks MLX temporarily and reads the selected model on this Mac. This replaces the current local model.\n\n"+folder+"\n"+adapter,"Load model")
                        try modelResume.clear()
                        nativeGGUF.stop();runtime.stop();mlx.stop();localConfig=nil
                        let name=try await mlx.startBundled(archive:archive,folder:folder,adapter:adapter)
                        loadedModel=residentIdentity(config,model:name)
                        reply(name,nil)
                        return
                    }
                    try await authorize("Load a local MLX model?", "Reflect Forge runs this Python environment with your user permissions. Use only trusted environments and weights. This replaces the current local model.\n\n"+python+"\n\n"+folder+(adapter.isEmpty ? "" : "\n\nAdapter\n"+adapter),"Load model")
                    try modelResume.clear()
                    nativeGGUF.stop();runtime.stop();localConfig=nil
                    let name=try await mlx.start(python:python,folder:folder,adapter:adapter)
                    loadedModel=residentIdentity(config,model:name)
                    reply(name,nil)
                case "runtimeStatus":reply(["mlx":mlx.isRunning,"gguf":runtime.isRunning || nativeGGUF.isRunning],nil)
                case "stopRuntime":
                    nativeGGUF.stop();runtime.stop();mlx.stop();localConfig=nil;loadedModel=nil
                    try modelResume.clear()
                    reply(true,nil)
                case "restoreGGUF":
                    guard profileLoaded,!attemptedRestore,!trainingActive,activity==nil,
                          !nativeGGUF.isRunning,!mlx.isRunning,!runtime.isRunning else {throw Problem("Open Models to load the selected model.")}
                    attemptedRestore=true;restoringModel=true
                    defer {restoringModel=false}
                    let approved=try modelResume.consume(config)
                    reply(try await loadBuiltIn(config,file:approved.path,approval:approved),nil)
                case "start":
                    guard !trainingActive, let server = config["endpoint"] as? String, let file = config["file"] as? String else { throw Problem("Select a GGUF file.") }
                    if server.isEmpty {
                        let reopen=config["reopen"] as? Bool==true
                        let approval=reopen ? try ModelResume.Identity(file,cache:config["cache"] as? Bool != false) : nil
                        let note=reopen ? " Forge will also reopen this file at launch until you unload it or switch models." : ""
                        #if QA && FARE_QA
                        let fixture=WindowQA.ggufFile==file && (!reopen || WindowQA.residentStep=="--resident-load")
                        #elseif QA && PROJECT_QA
                        let fixture=WindowQA.repairTrial && !reopen && file==WindowQA.repairModel
                        #else
                        let fixture=false
                        #endif
                        if !fixture {
                            try await authorize("Load with built-in llama.cpp?", "Forge reads the selected weights locally, without opening a port. This replaces the current model."+note+"\n\n"+file,"Load model")
                        }
                        reply(try await loadBuiltIn(config,file:file,approval:approval),nil)
                        return
                    }
                    try await authorize("Start a local model?", "Reflect Forge will run this program with your user permissions. Only use a trusted executable.\n\n\(server)\n\nModel\n\(file)\n\nThe server listens on this Mac until stopped or Reflect Forge quits.","Start model")
                    try modelResume.clear()
                    nativeGGUF.stop();mlx.stop();localConfig = nil
                    let started = try await runtime.start(server:server,file:file)
                    localConfig = started
                    let name=started["model"] as? String ?? "Local model"
                    loadedModel=residentIdentity(config,model:name)
                    reply(name,nil)
                case "selectBonsai":
                    guard !trainingActive else {throw Problem("Finish training before switching to Bonsai.")}
                    let kit=try await trustBonsai(config)
                    try modelResume.clear()
                    nativeGGUF.stop();runtime.stop();mlx.stop();localConfig=nil
                    loadedModel=nil
                    reply(kit.name,nil)
                case "models","chat":
                    config=try chatProvider(config)
                    if op == "models" { reply(try await model.list(config),nil);return }
                    try await trustChat(config)
                    guard let messages = body["messages"] as? [[String:String]], let id = body["id"] as? String else { throw Problem("Missing messages.") }
                    let sink:(String)->Void = { [weak self] token in
                        DispatchQueue.main.async {
                            self?.web.callAsyncJavaScript("window.receiveToken(id, token)",arguments:["id":id,"token":token],in:nil,in:.page,completionHandler:nil)
                        }
                    }
                    // Separate caches by chat and project. Only a small opaque identifier reaches the worker.
                    var scope=UUID().uuidString
                    if let sid=body["sessionID"] as? String,UUID(uuidString:sid) != nil {
                        let workspaceID=projectAccess.active.flatMap{projectAccess.identifier($0)} ?? "no-project"
                        scope="chat/"+workspaceID+"/"+sid
                    }
                    let meter=ModelMeter(scope:scope)
                    do {
                        let draft:DraftBudget? = body["codingDraft"] as? Bool == true ? .coding : nil
                        let output=try await chat(config,messages:messages,meter:meter,draft:draft,onToken:sink)
                        if body["includeTiming"] as? Bool==true {
                            reply(["text":output,"modelTiming":meter.rows] as [String:Any],nil)
                        }else {reply(output,nil)}
                    }catch{
                        await deliverPartialTiming(meter,id:id)
                        throw error
                    }
                case "fareReview","fareRun":
                    let preceding=fareGrant
                    fareGrant=nil
                    let labels=["bonsai":"Bonsai","gguf":"GGUF","mlx":"MLX","ollama":"Ollama",
                                "openai":"Local OpenAI-compatible server","llama":"llama.cpp","cli":"Local CLI adapter"]
                    guard fareSession==nil,publicResearch==nil,!trainingActive,
                          body["webEnabled"] as? Bool==true,body["mode"] as? String=="Agent",
                          let goal=body["goal"] as? String,let engine=body["engine"] as? String,
                          ["auto","webkit","chrome"].contains(engine),
                          let id=body["id"] as? String,!id.isEmpty,id.utf8.count<100,
                          let settings=config as? [String:String],let kind=settings["kind"],let label=labels[kind],
                          let name=settings["model"],!name.isEmpty else {
                        throw Problem("Choose a model in Agent mode and enable web access before starting research.")
                    }
                    if kind=="mlx" || kind=="gguf" {
                        guard loadedModel==residentIdentity(config,model:name),
                              kind=="mlx" ? mlx.isRunning : (nativeGGUF.isRunning || runtime.isRunning) else {
                            throw Problem("Load the selected model in Models first.")
                        }
                    }
                    let provider=ReflectBrowser.provider
                    let prefix=goal.range(of:#"^/(?:research|browse)(?:\s+|$)"#,options:[.regularExpression,.caseInsensitive])
                    let topic=prefix.map{String(goal[$0.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)}
                    let interactive=try goal.lowercased().hasPrefix("/browse") && topic != nil ? BrowserObjective.parse(topic ?? "") : nil
                    if let topic {
                        guard engine=="auto" else {throw Problem("Choose Automatic in Abilities for public research.")}
                        if interactive != nil && !ChromeSession.available {throw Problem("Public browser interaction needs Google Chrome in Applications.")}
                        guard !topic.isEmpty,topic.count<=500 else {throw Problem("Add a public topic of up to 500 characters after /research.")}
                    }
                    if op=="fareReview" {
                        let query=topic==nil ? try FareQuery.parse(goal) : nil
                        let token=UUID().uuidString
                        if engine=="chrome" && !ChromeSession.available {throw Problem("Install Google Chrome or choose WebKit for this fare search.")}
                        let browser=engine=="auto" ? "Private WebKit with isolated Chrome recovery" : (engine=="chrome" ? "Isolated Chrome":"Private WebKit")
                        let scope:String
                        if let query {
                            scope=query.description+"\n"+browser+"\nCompare public fares on www.etihad.com and digital.etihad.com." +
                                (engine=="auto" ? "\n"+FareSources.review : "")
                        } else {
                            scope=interactive?.scope ?? ((topic ?? "")+"\n"+browser+"\n"+PublicResearch.review)
                        }
                        fareGrant=(token,goal,engine,provider,settings,id,query)
                        reply(["detail":scope+"\nSelected provider · "+label,"token":token],nil)
                        return
                    }
                    guard let approval=preceding,approval.token==body["token"] as? String,approval.goal==goal,
                          approval.mode==engine,approval.id==id,approval.provider==provider,approval.config==settings
                    else {throw Problem("The research approval expired. Review the request again.")}
                    let client=try chatProvider(config)
                    let meter=ModelMeter()
                    let ask:@MainActor ([[String:String]]) async throws -> String = { [weak self] messages in
                        guard let self,ReflectBrowser.provider==provider else {throw CancellationError()}
                        return try await self.researchChat(client,messages,meter:meter)
                    }
                    let status:(String)->Void = { [weak self] line in
                        self?.web.callAsyncJavaScript("window.fareStatus(id,line)",arguments:["id":id,"line":line],in:nil,in:.page,completionHandler:nil)
                    }
                    var evidence:URL?
                    #if QA && FARE_QA
                    evidence=WindowQA.output
                    #endif
                    defer {fareSession=nil;publicResearch=nil}
                    do {
                        var result:[String:Any]
                        if let query=approval.query {
                            let search=FareSearch(query,previewHost:surface)
                            fareSession=search
                            try await trustChat(client)
                            result=try await search.run(goal:goal,mode:engine,evidence:evidence,ask:ask,status:status)
                            result["readinessMS"]=search.readinessMS
                        } else if let topic {
                            let search=PublicResearch()
                            publicResearch=search
                            try await trustChat(client)
                            result=try await search.run(goal:topic,interactive:interactive,evidence:evidence,ask:ask,status:status)
                        } else {throw Problem("Missing research topic.")}
                        result["modelTiming"]=meter.rows
                        reply(result,nil)
                    }catch{
                        await deliverPartialTiming(meter,id:id,hold:fareSession?.readinessMS ?? 0)
                        throw error
                    }
                case "fareDismiss":
                    if fareGrant?.token==body["token"] as? String {fareGrant=nil}
                    reply(true,nil)
                case "webQuickReview":
                    grant=nil
                    guard surface.showingBrowser,let browser=surface.browser,let steps=body["steps"] as? [[String:Any]] else {throw Problem("Open a browser tab first.")}
                    let request=try await browser.quickRequest(steps)
                    guard browser===surface.browser else {throw Problem("Tab closed.")}
                    let plan=try reviewWeb("webAction",request)
                    grant=plan
                    reply(["detail":plan.detail,"token":plan.token],nil)
                case "webQuickRun":
                    guard let args=grant?.args as? [String:Any],let browser=surface.browser else {throw Problem("Browser request expired.")}
                    try validateWeb("webAction",args,body["token"] as? String)
                    reply(try await browser.interact(args),nil)
                case "chromeStatus":
                    reply(["available":ChromeSession.available],nil)
                case "webReview":
                    grant=nil
                    if body["name"] as? String=="webAction",args["op"] as? String=="observe",
                       surface.showingBrowser,surface.browser?.actionView.isLoading==true {
                        reply(["loading":true],nil)
                        return
                    }
                    let plan=try reviewWeb(body["name"] as? String ?? "",args,engine:body["engine"] as? String ?? "webkit")
                    grant=plan
                    reply(["token":plan.token,"detail":plan.detail],nil)
                case "webDismiss":
                    if grant?.token==body["token"] as? String {grant=nil}
                    reply(true,nil)
                case "ability":
                    let action=body["name"] as? String ?? ""
                    if ["webSearch","webRead","webAction"].contains(action) {
                        let engine=body["engine"] as? String ?? "webkit"
                        try validateWeb(action,args,body["token"] as? String,engine:engine)
                        if engine != "chrome",!surface.showingBrowser {
                            presentBrowser()
                            web.callAsyncJavaScript("window.setBrowser(true)",arguments:[:],in:nil,in:.page,completionHandler:nil)
                        }
                        // Chrome is a disposable reader. Never navigate the user's
                        // WebKit page or suggest that the pane controls Chrome.
                        let temporary=engine=="chrome" && surface.browser==nil ? ReflectBrowser(frame:.zero) : nil
                        defer {temporary?.shutdown()}
                        guard let view=surface.browser ?? temporary else {throw Problem("Open the browser and retry.")}
                        if action=="webAction" {
                            reply(try await view.interact(args),nil)
                        } else {
                            if engine=="chrome" {view.actionState.invalidate()}
                            reply(try await researchRecovery.run(action,args,browser:view,mode:engine),nil)
                        }
                    } else {
                        guard ["mcpList","mcpCall","desktop"].contains(action) else {throw Problem("Unsupported ability.")}
                        reply(try await abilities.handle(action,args,approve:authorize),nil)
                    }
                case "tool":
                    guard let space = workspace, space.root.path == path else { throw Problem("Open the project folder first.") }
                    let name = body["name"] as? String ?? ""
                    try projectAccess.verify(path)
                    guard projectAccess.active==path,let automatic=body["automatic"] as? Bool,
                          projectAccess.permits(name,automatic:automatic) else {
                        throw Problem("Project permissions prevent this action. Review the folder’s access level.")
                    }
                    if name=="gameCheck" {
                        guard let file=args["path"] as? String, ["html","htm"].contains((file as NSString).pathExtension.lowercased()) else {throw Problem("Choose a saved HTML file.")}
                        let read=try space.perform("read",["path":file,"count":2000])
                        guard let html=read["content"] as? String,read["truncated"] as? Bool==false else {throw Problem("Only complete, standalone pages up to 64 KiB can be tested.")}
                        guard let steps=(args["steps"] ?? [[String:Any]]()) as? [[String:Any]] else {throw Problem("Invalid play steps.")}
                        let result=await GameCheck.run(html:html,paddle:args["paddle"] as? Bool == true,steps:steps)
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
