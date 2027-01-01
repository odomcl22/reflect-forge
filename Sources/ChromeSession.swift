import Foundation
import Darwin
import Security

private struct ChromeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// A single browser child with a private directory. CDP travels over two
/// inherited pipes. No listening port, existing profile, debugging service
/// or user-supplied executable is needed.
private final class ChromeChild {
    typealias Object = [String:Any]
    static let executable = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
    private let profile: URL
    private var pid: pid_t = 0
    private let writer: FileHandle
    private let writes = DispatchQueue(label: "dev.reflect.forge.chrome.write")

    init(receive: @escaping @Sendable (Data?) -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("ReflectChrome-" + UUID().uuidString, isDirectory:true)
        try manager.createDirectory(at:folder, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
        profile = folder
        let input = Pipe(), output = Pipe()
        writer = input.fileHandleForWriting
        do {
            guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {throw ChromeError("Cannot open Chrome input.")}
            pid = try Self.launch(folder, input.fileHandleForReading.fileDescriptor, output.fileHandleForWriting.fileDescriptor)
        } catch {
            try? manager.removeItem(at:folder)
            throw error
        }
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        DispatchQueue.global(qos:.userInitiated).async { [reader = output.fileHandleForReading] in
            defer { try? reader.close(); receive(nil) }
            var frame = Data(), bytes = [UInt8](repeating:0, count:65536)
            while true {
                let n = Darwin.read(reader.fileDescriptor,&bytes,bytes.count)
                if n < 0 && errno == EINTR {continue}
                guard n > 0 else {return}
                var start = 0
                while start < n {
                    let end = bytes[start..<n].firstIndex(of:0) ?? n
                    frame.append(contentsOf:bytes[start..<end])
                    guard frame.count <= 16*1024*1024 else {return}
                    if end < n {receive(frame); frame = Data()}
                    start = end + 1
                }
            }
        }
    }

    private static func launch(_ profile:URL, _ input:Int32, _ output:Int32) throws -> pid_t {
        let failure = ChromeError("Could not start the isolated Chrome browser.")
        var code:SecStaticCode?, rule:SecRequirement?
        let bundle = URL(fileURLWithPath:executable).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let requirement = #"anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV""#
        guard SecStaticCodeCreateWithPath(bundle as CFURL,[],&code)==errSecSuccess,let code,
              SecRequirementCreateWithString(requirement as CFString,[],&rule)==errSecSuccess,let rule,
              SecStaticCodeCheckValidity(code,SecCSFlags(rawValue:kSecCSDoNotValidateResources),rule)==errSecSuccess else {
            throw ChromeError("Install a signed Google Chrome in Applications.")
        }
        // Either end of a pipe can already be fd 3 or 4. Duplicate the
        // sources first so the first mapping cannot overwrite the second.
        let request = fcntl(input,F_DUPFD_CLOEXEC,5)
        guard request >= 0 else {throw failure}
        defer {Darwin.close(request)}
        let reply = fcntl(output,F_DUPFD_CLOEXEC,5)
        guard reply >= 0 else {throw failure}
        defer {Darwin.close(reply)}
        var actions:posix_spawn_file_actions_t?, attributes:posix_spawnattr_t?
        func check(_ result:Int32)throws {if result != 0 {throw failure}}
        try check(posix_spawn_file_actions_init(&actions))
        defer {posix_spawn_file_actions_destroy(&actions)}
        try check(posix_spawnattr_init(&attributes))
        defer {posix_spawnattr_destroy(&attributes)}
        try check(posix_spawnattr_setflags(&attributes,Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        try check(posix_spawnattr_setpgroup(&attributes,0))
        try check(posix_spawn_file_actions_addchdir_np(&actions,profile.path))
        for fd in [STDIN_FILENO,STDOUT_FILENO,STDERR_FILENO] {
            try check(posix_spawn_file_actions_addopen(&actions,fd,"/dev/null",fd==0 ? O_RDONLY:O_WRONLY,0))
        }
        try check(posix_spawn_file_actions_adddup2(&actions,request,3))
        try check(posix_spawn_file_actions_adddup2(&actions,reply,4))
        let options = [executable,"--headless","--remote-debugging-pipe","--no-first-run",
                       "--no-default-browser-check","--disable-sync","--disable-extensions","--disable-component-update",
                       "--disable-background-networking","--use-mock-keychain","--mute-audio","--window-size=1440,1080",
                       "--user-data-dir="+profile.appendingPathComponent("Profile").path,"about:blank"]
        let environment = ["HOME="+profile.path,"TMPDIR="+NSTemporaryDirectory(),
                           "PATH=/usr/bin:/bin:/usr/sbin:/sbin","LANG=en_US.UTF-8"]
        var argv = options.map{strdup($0)}+[nil], env = environment.map{strdup($0)}+[nil]
        defer {argv.forEach{free($0)}; env.forEach{free($0)}}
        var pid:pid_t = 0
        try check(posix_spawn(&pid,executable,&actions,&attributes,&argv,&env))
        guard pid>1 else {throw failure}
        return pid
    }

    func send(_ packet:Object)throws {
        var frame = try JSONSerialization.data(withJSONObject:packet)
        guard frame.count <= 2*1024*1024 else {throw ChromeError("Chrome command exceeded the size limit.")}
        frame.append(0)
        writes.async { [writer,frame] in
            // An EOF or a failed write is also detected by the reader.
            // No CDP command is automatically replayed.
            try? writer.write(contentsOf:frame)
        }
    }

    func stop() {
        guard pid>1 else {return}
        let process = pid
        pid = 0
        writes.async { [writer] in try? writer.close() }
        // Only this isolated child and its own process group are eligible.
        // The pid cannot be recycled until we reap it.
        var status:Int32 = 0
        func stillRunning()->Bool {
            while true {
                let state=waitpid(process,&status,WNOHANG)
                if state<0 && errno==EINTR {continue}
                return state==0
            }
        }
        if stillRunning() {
            kill(process,SIGTERM)
            var running=true
            for _ in 0..<20 {
                usleep(8000)
                running=stillRunning()
                if !running {break}
            }
            if running {
                kill(-process,SIGKILL)
                while waitpid(process,&status,0)<0 && errno==EINTR {}
            }
        }
        // A Chrome helper can finish writing empty profile defaults just
        // after the browser exits. Retry only this launch's unique folder.
        for attempt in 0...3 {
            if attempt>0 {usleep(20000)}
            try? FileManager.default.removeItem(at:profile)
            if !FileManager.default.fileExists(atPath:profile.path) {break}
        }
    }
    deinit {stop()}
}

/// One private Chrome document. Only host-owned scripts may be evaluated.
/// Page observations, model replies and URL strings never become scripts.
@MainActor final class ChromeSession {
    private typealias Object = [String:Any]
    static var available:Bool {FileManager.default.isExecutableFile(atPath:ChromeChild.executable)}
    private(set) var documentStatus:Int?
    private var child:ChromeChild?
    private var closed=false
    private var serial=0
    private var target="", session="", frame=""
    private var allowed:Set<String>?
    private var navigationCheck:((URL)->Bool)?
    /// Install before the first interactive public visit. Once installed it
    /// can only be narrowed, even when a page starts a redirect itself.
    func requirePublicGET(_ check:@escaping (URL)->Bool) {
        let prior=navigationCheck
        navigationCheck={ url in (prior?(url) ?? true) && check(url) }
    }
    private var loaded:String?
    private var pending=[Int:CheckedContinuation<Object,Error>]()
    private var timers=[Int:Task<Void,Never>]()
    private var failure:Error?
    private var context:Int?

    func start() async throws {
        guard !closed,child==nil else {throw ChromeError("A Chrome session can be started only once.")}
        try Task.checkCancellation()
        do {
            child=try ChromeChild { [weak self] data in
                DispatchQueue.main.async { [weak self] in self?.receive(data) }
            }
            let privateContext=try await call("Target.createBrowserContext",["disposeOnDetach":true],browser:true)
            guard let container=privateContext["browserContextId"] as? String else {
                throw ChromeError("Could not create an isolated Chrome session.")
            }
            _=try await call("Browser.setDownloadBehavior",["behavior":"deny","browserContextId":container],browser:true)
            let initial=try await call("Target.createTarget",["url":"about:blank","browserContextId":container],browser:true)
            guard let id=initial["targetId"] as? String else {throw ChromeError("No empty Chrome tab was available.")}
            target=id
            let attach=try await call("Target.attachToTarget",["targetId":id,"flatten":true],browser:true)
            guard let sid=attach["sessionId"] as? String else {throw ChromeError("Could not bind the private Chrome tab.")}
            session=sid
            _=try await call("Target.setDiscoverTargets",["discover":true],browser:true)
            _=try await call("Page.enable")
            _=try await call("Page.setInterceptFileChooserDialog",["enabled":true])
            _=try await call("Page.setLifecycleEventsEnabled",["enabled":true])
            let tree=try await call("Page.getFrameTree")
            guard let root=tree["frameTree"] as? Object,let main=root["frame"] as? Object,let id=main["id"] as? String else {
                throw ChromeError("Could not identify Chrome's active document.")
            }
            frame=id
            _=try await call("Fetch.enable",["patterns":["Request","Response"].map {["resourceType":"Document","requestStage":$0]}])
        }catch{close();throw error}
    }

    /// Restrict full, top-level HTTPS navigations, including every redirect.
    /// This is a document boundary, not a network filter for page resources.
    func restrictHosts(_ hosts:Set<String>)async throws {
        try check()
        let next=Set(hosts.map{$0.lowercased()})
        guard !next.isEmpty, next.allSatisfy({!$0.isEmpty && $0.utf8.count<=253 && $0.range(of:#"^[a-z0-9.-]+$"#,options:.regularExpression) != nil}),
              allowed?.isSuperset(of:next) != false else {
            throw ChromeError("Invalid or expanded Chrome site permission.")
        }
        allowed=next
    }

    private func permits(_ url:URL)->Bool {
        guard url.scheme?.lowercased()=="https",url.user==nil,url.password==nil,(url.port ?? 443)==443,
              let host=url.host?.lowercased(),!host.isEmpty else {return false}
        return (allowed?.contains(host) ?? true) && (navigationCheck?(url) ?? true)
    }

    static func refusedDocument(status:Int?,mainFrame:Bool,resourceType:String?)->Bool {
        guard mainFrame,resourceType=="Document",let status else {return false}
        return [401,403,429].contains(status)
    }

    func navigate(_ url:URL) async throws {
        try check()
        guard permits(url),url.absoluteString.utf8.count<=8192 else {throw ChromeError("This address is outside Chrome's approved sites.")}
        loaded=nil; documentStatus=nil; context=nil
        let result=try await call("Page.navigate",["url":url.absoluteString],seconds:35)
        guard result["errorText"]==nil,result["isDownload"] as? Bool != true else {
            throw ChromeError("Chrome could not open the requested document.")
        }
        guard let loader=result["loaderId"] as? String else {return}
        let until=ProcessInfo.processInfo.systemUptime+25
        while loaded != loader {
            try check()
            if ProcessInfo.processInfo.systemUptime>=until {throw ChromeError("Chrome did not finish loading the document.")}
            do {try await Task.sleep(for:.milliseconds(45))}catch{close();throw error}
        }
        try check()
    }

    struct DocumentChanged:LocalizedError {
        var errorDescription:String? {"Chrome replaced the document. Inspect the new page."}
    }
    static func replacedDocument(_ message:String)->Bool {
        ["Cannot find context with specified id","Execution context was destroyed.",
         "Inspected target navigated or closed","Cannot find default execution context"].contains(message)
    }
    func evaluate(_ expression:String) async throws -> Any? {
        try check()
        if context == nil {
            let info=try await call("Page.createIsolatedWorld",["frameId":frame,"worldName":"Reflect Forge"])
            context=info["executionContextId"] as? Int
        }
        guard let world=context else {throw ChromeError("Chrome is changing pages. Inspect the new page.")}
        let result=try await call("Runtime.evaluate",["expression":expression,"contextId":world,"returnByValue":true,
                                                       "awaitPromise":true,"timeout":12000])
        guard result["exceptionDetails"]==nil,let remote=result["result"] as? Object else {
            throw ChromeError("Chrome could not evaluate that document. Inspect the page again.")
        }
        return remote["value"]
    }

    func screenshot()async throws->Data {
        let shot=try await call("Page.captureScreenshot",["format":"png","captureBeyondViewport":false])
        guard let source=shot["data"] as? String, let data=Data(base64Encoded:source),data.starts(with:[137,80,78,71]) else {
            throw ChromeError("Chrome returned no readable preview.")
        }
        return data
    }

    private func check()throws {
        if Task.isCancelled {close();throw CancellationError()}
        if let failure {throw failure}
        guard child != nil,!closed else {throw ChromeError("The isolated Chrome browser is closed.")}
    }

    private func packet(_ method:String,_ params:Object,_ browser:Bool)->Object {
        serial+=1
        var item:Object=["id":serial,"method":method,"params":params]
        if !browser {item["sessionId"]=session}
        return item
    }
    private func call(_ method:String,_ params:Object=[:],browser:Bool=false,seconds:Int=18)async throws->Object {
        try check()
        let item=packet(method,params,browser), ticket=serial
        let result:Object=try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[ticket]=continuation
                timers[ticket]=Task { [weak self] in
                    do {try await Task.sleep(for:.seconds(seconds))}catch{return}
                    if let self,self.pending[ticket] != nil {self.stop(ChromeError("Timed out waiting for Chrome ("+method+")."))}
                }
                do {try child?.send(item)} catch {stop(error)}
            }
        } onCancel:{
            Task { @MainActor [weak self] in self?.close() }
        }
        try check()
        return result
    }

    private func receive(_ data:Data?) {
        guard !closed else {return}
        guard let data,let event=try? JSONSerialization.jsonObject(with:data) as? Object else {
            stop(ChromeError("Chrome disconnected before the operation completed."));return
        }
        if let id=event["id"] as? Int {
            guard let callback=pending.removeValue(forKey:id) else {return}
            timers.removeValue(forKey:id)?.cancel()
            if let result=event["result"] as? Object {callback.resume(returning:result)}
            else if let issue=event["error"] as? Object,let message=issue["message"] as? String,Self.replacedDocument(message) {
                context=nil
                callback.resume(throwing:DocumentChanged())
            }
            else{callback.resume(throwing:ChromeError("Chrome rejected the operation. Inspect the current page again."))}
            return
        }
        guard let method=event["method"] as? String,let args=event["params"] as? Object else {return}
        do {
            if method=="Target.targetCreated",let info=args["targetInfo"] as? Object,
               info["type"] as? String=="page",let other=info["targetId"] as? String,other != target {
                try child?.send(packet("Target.closeTarget",["targetId":other],true))
                return
            }
            guard event["sessionId"] as? String==session else {return}
            switch method {
            case "Fetch.requestPaused":
                guard let id=args["requestId"] as? String else {throw ChromeError("Chrome navigation was interrupted.")}
                let main=args["frameId"] as? String==frame
                if main {
                    guard let request=args["request"] as? Object,let address=request["url"] as? String,let url=URL(string:address),permits(url) else {
                        throw ChromeError("Chrome stopped an unapproved destination.")
                    }
                    if navigationCheck != nil && request["method"] as? String != "GET" {
                        throw ChromeError("A public search cannot submit this form.")
                    }
                    documentStatus=args["responseStatusCode"] as? Int
                    // Inspect each document response before letting a redirect
                    // or script start another request. stop() keeps this
                    // refusal latched for the lifetime of this session.
                    if let status=documentStatus,Self.refusedDocument(status:status,mainFrame:main,resourceType:args["resourceType"] as? String) {
                        let site=url.host ?? "The site"
                        if status==429 {
                            let fields=args["responseHeaders"] as? [[String:Any]] ?? []
                            let value=fields.first{($0["name"] as? String)?.lowercased()=="retry-after"}?["value"] as? String
                            let wait=(value.flatMap(Int.init)).flatMap{(1...86400).contains($0) ? $0:nil}
                            let advice=wait.map{" Wait at least \($0) seconds before requesting another search."} ?? " Give the service time to reset before trying again."
                            throw ChromeError("\(site) limited requests (HTTP 429). Chrome stopped without retrying."+advice)
                        }
                        throw ChromeError("\(site) declined this request (HTTP \(status)). Chrome stopped without retrying.")
                    }
                }
                try child?.send(packet("Fetch.continueRequest",["requestId":id],false))
            case "Page.frameNavigated":
                if let main=args["frame"] as? Object,main["parentId"]==nil {
                    context=nil
                    guard let id=main["id"] as? String,id==frame,let value=main["url"] as? String,
                          let url=URL(string:value),permits(url) else {throw ChromeError("Chrome left the approved page.")}
                }
            case "Page.lifecycleEvent":
                if args["name"] as? String=="DOMContentLoaded",args["frameId"] as? String==frame {
                    loaded=args["loaderId"] as? String
                }
            case "Page.javascriptDialogOpening":
                try child?.send(packet("Page.handleJavaScriptDialog",["accept":false],false))
            case "Inspector.targetCrashed","Inspector.detached":
                throw ChromeError("Chrome closed the selected tab.")
            default:break
            }
        }catch{stop(error)}
    }
    private func stop(_ error:Error) {
        guard !closed else {return}
        closed=true
        failure=error
        timers.values.forEach{$0.cancel()}
        timers.removeAll()
        let replies=pending
        pending.removeAll()
        child?.stop();child=nil
        for reply in replies.values {reply.resume(throwing:error)}
    }
    func close(){stop(CancellationError())}
}
