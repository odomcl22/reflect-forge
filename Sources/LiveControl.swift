import AppKit
import WebKit

enum LiveSession {
    static func check(_ info:[String:Any]? = CGSessionCopyCurrentDictionary() as? [String:Any]) throws {
        guard let info,info[kCGSessionOnConsoleKey as String] as? Bool == true,
              info["CGSSessionScreenIsLocked"] as? Bool != true else {
            throw LiveFailure("An unlocked Mac is required. Return to this session and review the run again.")
        }
    }
}

/// One reviewed run owns all its bindings. It never routes by app name
/// after approval and never supplies model code to an app or page.
@MainActor protocol LiveSurface:AnyObject {
    var name:String { get }
    var pid:Int32 { get }
    func prepare() async throws
    func activate() async throws
    func frame() async throws -> CGImage
    func perform(_ command:[String:Any]) async throws
    func cancel()
}

@MainActor final class LiveMacSurface:LiveSurface {
    let driver:LiveDesktop
    private let appName:String
    var name:String {
        if let id=driver.windowID,id>0 {return appName+" · Window "+String(id)}
        return appName+" · Current window in app "+String(pid)
    }
    let pid:Int32
    private let source=NativePreviewSource()
    private var target:PreviewWindow?
    init(pid:Int32,steps:[LiveStep]) async throws {
        guard CGPreflightScreenCaptureAccess() else {throw PreviewError.permission}
        let driver=LiveDesktop()
        var controls=steps.filter{!$0.checkpoint}.map{(op:$0.op,label:$0.label)}
        for step in steps {controls += (step.recovery?.buttons ?? []).map{(op:"press",label:$0)}}
        let state=try await driver.preflight(pid:pid,required:controls)
        guard driver.windowID != nil,let title=state["name"] as? String else {throw DesktopError.stale}
        self.driver=driver
        self.pid=pid
        self.appName=title
    }
    func discoveryFrame()async throws -> CGImage {
        guard let id=driver.windowID,id>0,
              let window=try await source.list(pid).first(where:{$0.id==id}) else {
            throw LiveFailure("Bring the chosen window onto this desktop and inspect it again.")
        }
        let rect=try source.verify(window)
        let image=try await source.capture(window,PreviewPixels.size(rect,ocr:true))
        guard driver.windowID==id,try source.verify(window)==rect else {throw PreviewError.stale}
        return image
    }
    func prepare() async throws {
        guard driver.windowID != nil else {throw DesktopError.stale}
    }
    func activate()async throws {
        // Stage Manager may not expose an inactive app to ScreenCaptureKit.
        // Activate the already pinned AX window, then verify the same ID.
        try await driver.activate()
        guard let id=driver.windowID,id>0,let item=try await source.list(pid).first(where:{$0.id==id}),
              driver.windowID==id else {throw PreviewError.unavailable}
        _=try source.verify(item)
        target=item
    }
    func frame()async throws -> CGImage {
        guard let item=target,item.id==driver.windowID else {throw PreviewError.stopped}
        let rect=try source.verify(item)
        let size=try PreviewPixels.size(rect,ocr:true)
        let image=try await source.capture(item,size)
        guard item.id==driver.windowID,try source.verify(item)==rect else {throw PreviewError.stale}
        return image
    }
    func perform(_ command:[String:Any]) async throws {
        guard let item=target,item.id==driver.windowID else {throw PreviewError.stopped}
        _=try source.verify(item)
        _=try await driver.perform(command)
    }
    func cancel(){target=nil; driver.cancel()}
}

@MainActor final class LiveWebSurface:LiveSurface {
    let driver:LiveBrowser
    let name:String
    var pid:Int32 {getpid()}
    init(_ browser:ReflectBrowser)throws{
        driver=try LiveBrowser(browser)
        name=driver.origin+(browser.actionView.configuration.websiteDataStore.isPersistent ? " · Saved tab":" · Private tab")
    }
    func prepare() async throws {try driver.validate()}
    func activate() async throws {try driver.validate()}
    func frame() async throws -> CGImage {try await driver.frame()}
    func perform(_ command:[String:Any]) async throws {_=try await driver.perform(command)}
    func cancel(){driver.finish()}
}

@MainActor final class LiveControl {
    let token=UUID().uuidString
    let steps:[LiveStep]
    let adaptive:LiveAdaptive?
    private(set) var workspaceRun:LiveWorkspaceRun?
    private let devices:[String:any LiveSurface]
    private let created=ProcessInfo.processInfo.systemUptime
    private var used=false
    private var stopped=false
    private var paused=false
    private var pausedAt=0.0, pausedDuration=0.0
    private var activeTime:Double {(paused ? pausedAt:now)-pausedDuration}
    private var feed:Task<Void,Never>?
    private var monitor:LiveMonitor?
    private var feedID=UUID()
    private var failure:Error?
    private var image:CGImage?
    private var captured=0.0
    private var captureStarted=0.0
    private var lastPause=0.0
    private var started=0.0
    private var owner:Int32=getpid()
    private var running=false
    private var maxDelay=0
    private var discardedFrames=0
    private(set) var completed=0, frames=0, inspections=0, checks=0
    private(set) var elapsed=0
    private(set) var inputs=0, recoveries=0, firstActionMS:Int?
    private func sent(at instant:Double){
        inputs+=1
        if firstActionMS==nil {firstActionMS=Int((instant-started)*1000)}
    }
    private var now:Double {ProcessInfo.processInfo.systemUptime}
    private(set) var current=""
    private let foreground:Bool
    private let readFrame:(CGImage)async throws->[String]
    var update:((String,Int,Int)->Void)?
    #if LIVE_QA || LIVE_CONTROL_TESTS
    var onFrame:((String,CGImage)->Void)?
    var onCheck:((String,[String],CGImage)->Void)?
    var monitorImage:CGImage? {monitor?.evidenceImage()}
    #endif
    init(_ route:LiveRoute,_ devices:[String:any LiveSurface],foreground:Bool=true,
         recognize:@escaping(CGImage)async throws->[String]=PreviewPixels.recognize) throws {
        guard Set(devices.keys)==route.slots,Set(devices.values.map(\.pid)).count==devices.count else {
            throw LiveFailure("Choose distinct targets for every step.")
        }
        self.devices=devices; self.steps=route.steps; self.adaptive=nil;self.foreground=foreground;readFrame=recognize
    }
    init(adaptive:LiveAdaptive,devices:[String:any LiveSurface],foreground:Bool=true,
         recognize:@escaping(CGImage)async throws->[String]=PreviewPixels.recognize) throws {
        guard Set(devices.keys)==["A","B","W"],Set(devices.values.map(\.pid)).count==3,
              adaptive.pids.allSatisfy({devices[$0.key]?.pid==$0.value}),
              devices["W"] is any AdaptivePage,devices[adaptive.calculator] is any AdaptiveMac,
              devices[adaptive.editor] is any AdaptiveMac else {throw LiveFailure("Adaptive targets changed.")}
        self.devices=devices;self.steps=[];self.adaptive=adaptive;self.foreground=foreground;readFrame=recognize
    }
    init(workspace:LiveWorkspaceRun,devices:[String:any LiveSurface],foreground:Bool=true,
         recognize:@escaping(CGImage)async throws->[String]=PreviewPixels.recognize) throws {
        guard Set(devices.keys)==Set(workspace.plan.expected.keys),
              Set(devices.values.map(\.pid)).count==devices.count,
              devices.values.allSatisfy({$0 is any WorkspaceSurface}) else {throw LiveFailure("Workspace targets changed.")}
        self.devices=devices;steps=[];adaptive=nil;workspaceRun=workspace
        self.foreground=foreground;readFrame=recognize
    }
    static func prepareWorkspace(goal:String,scope:String,pids:[String:Int32],browser:ReflectBrowser?,
                                 modelName:String,journal:WorkspaceJournal,resume:String,
                                 discovery:LiveDiscovery?=nil,discoveryToken:String?=nil,
                                 validateProject:@escaping()throws->Void,ask:@escaping LiveAdaptive.Ask)async throws->LiveControl {
        try LiveSession.check()
        var slots=Set(pids.keys)
        if browser != nil {slots.insert("W")}
        guard Set(pids.keys).isSubset(of:["A","B"]) else {throw LiveFailure("Unsupported app selection.")}
        let plan=try WorkspacePlan(goal:goal,scope:scope,selected:slots)
        let run=try LiveWorkspaceRun(plan,modelName:modelName,journal:journal,resume:resume,
                                     validateProject:validateProject,ask:ask)
        var devices=[String:any LiveSurface]()
        do {
            if let token=discoveryToken {
                guard let discovery,resume.isEmpty else {throw LiveFailure("Inspect the selected windows again.")}
                run.bindPositions(discovery.positions(for:plan))
                devices=try await discovery.claim(token:token,project:discovery.project,plan:plan,pids:pids,browser:browser)
            } else {
                for (slot,pid) in pids {devices[slot]=try await LiveMacSurface(pid:pid,steps:[])}
                if let browser {devices["W"]=try LiveWebSurface(browser)}
            }
            return try LiveControl(workspace:run,devices:devices)
        } catch {devices.values.forEach{$0.cancel()};throw error}
    }
    static func prepareAdaptive(goal:String,pids:[String:Int32],browser:ReflectBrowser,
                                modelName:String,open:Bool=false,discovery:LiveDiscovery?=nil,
                                discoveryToken:String?=nil,project:String?=nil,
                                validateProject:@escaping()throws->Void={},ask:@escaping LiveAdaptive.Ask)async throws -> LiveControl {
        try LiveSession.check()
        guard Set(pids.keys)==["A","B"],Set(pids.values).count==2 else {
            throw LiveFailure("Choose Calculator and TextEdit in separate slots.")
        }
        var devices=[String:any LiveSurface](), roles=[String:String]()
        do {
            if discoveryToken != nil || discovery != nil {
                guard open,let discovery,let discoveryToken,let project else {throw DesktopError.stale}
                try validateProject()
                devices=try await discovery.claimNumeric(token:discoveryToken,project:project,goal:goal,
                                                         pids:pids,browser:browser)
            } else {
                for (slot,pid) in pids {devices[slot]=try await LiveMacSurface(pid:pid,steps:[])}
                devices["W"]=try LiveWebSurface(browser)
            }
            for slot in pids.keys {
                guard let target=devices[slot] as? LiveMacSurface else {throw DesktopError.stale}
                roles[try target.driver.numericRole()]=slot
            }
            guard let calculator=roles["calculator"],let editor=roles["editor"],
                  let web=devices["W"] as? LiveWebSurface else {
                throw LiveFailure("Select the system Calculator and one blank TextEdit window.")
            }
            let buttons=try await web.buttonsNow()
            try validateProject()
            let scope=try LiveAdaptive(goal:goal,buttons:buttons,pids:pids,calculator:calculator,
                                       editor:editor,modelName:modelName,open:open,ask:ask)
            let run=try LiveControl(adaptive:scope,devices:devices)
            run.validateBinding=validateProject
            return run
        } catch {devices.values.forEach{$0.cancel()};throw error}
    }
    private var validateBinding:()throws->Void={}
    static func prepare(_ plan:String,pids:[String:Int32],browser:ReflectBrowser?)async throws->LiveControl{
        try LiveSession.check()
        var slots=Set(pids.keys)
        if browser != nil {slots.insert("W")}
        guard Set(pids.keys).isSubset(of:["A","B"]) else {throw LiveFailure("Unsupported app selection.")}
        let route=try LiveRoute(plan,selected:slots)
        var devices=[String:any LiveSurface]()
        for slot in pids.keys.sorted() {
            guard let pid=pids[slot] else {throw DesktopError.stale}
            do {devices[slot]=try await LiveMacSurface(pid:pid,steps:route.steps.filter{$0.slot==slot})}
            catch {throw LiveFailure("App "+slot+" · "+error.localizedDescription)}
        }
        if let browser {devices["W"]=try LiveWebSurface(browser)}
        return try LiveControl(route,devices)
    }
    var review:String {
        let apps=devices.keys.sorted().map{$0+"   "+devices[$0]!.name}
        let lines=steps.enumerated().map{String($0.offset+1)+".  "+$0.element.slot+"   "+$0.element.description}
        return apps.joined(separator:"\n")+"\n\n"+(workspaceRun?.review ?? adaptive?.review ?? lines.joined(separator:"\n"))
    }
    var report:[String:Any] {
        var result:[String:Any]=["completed":completed,"checks":checks,"frames":frames,"inspections":inspections,
                                 "elapsedMS":elapsed,"maxIntervalMS":maxDelay,"steps":steps.count]
        result["inputs"]=inputs
        result["recoveries"]=recoveries
        result["firstActionMS"]=firstActionMS
        if let w=workspaceRun {
            result["decisions"]=w.decisions;result["replans"]=w.replans;result["finished"]=w.finished
            result["resumed"] = !w.resumeID.isEmpty
            result["discardedFrames"]=discardedFrames
            result["steps"]=w.used.count
        }
        if let a=adaptive {
            result["decisions"]=a.decisions; result["recoveries"]=a.recoveries
            result["replans"]=a.replans;result["finished"]=a.finished
            if let plan=a.open {
                result["discardedFrames"]=discardedFrames
                result["outcomes"]=plan.outcomes
                result["finished"]=a.finished && plan.outcomes.values.allSatisfy{$0} && checks==3
            }
            result["steps"]=completed
            #if LIVE_QA || LIVE_CONTROL_TESTS
            if let open=a.open { result["trace"]=open.trace }
            #endif
        }
        return result
    }
    func cancel(){
        stopped=true
        adaptive?.cancel()
        workspaceRun?.cancel()
        endFeed()
        devices.values.forEach{$0.cancel()}
        monitor?.close()
        monitor=nil
    }
    func togglePause(){
        guard running && !stopped else {return}
        paused.toggle()
        if paused {pausedAt=now; image=nil;captured=0;monitor?.clear()}
        else {lastPause=now;pausedDuration+=lastPause-pausedAt}
        monitor?.pause(paused)
    }
    private func endFeed(){
        feedID=UUID();feed?.cancel();feed=nil;image=nil;captured=0
        monitor?.clear()
    }
    private func check(front:Bool=true)throws {
        try Task.checkCancellation()
        if let failure {throw failure}
        guard !stopped else {throw LiveFailure("Stopped. No further actions will run.")}
        guard now-started<(workspaceRun != nil ? 600 : (adaptive==nil ? 120:(adaptive?.open == nil ? 300:600))) else {throw LiveFailure("The live run reached its time limit.")}
        if foreground {try LiveSession.check()}
        try validateBinding()
        if foreground && front && NSWorkspace.shared.frontmostApplication?.processIdentifier != owner {
            #if LIVE_QA
            let front=NSWorkspace.shared.frontmostApplication
            print("FOCUS changed during",current,front?.bundleIdentifier ?? "Unknown", "Forge active",NSApp.isActive)
            #endif
            throw LiveFailure("Another app took focus. Inspect the last step before continuing.")
        }
    }
    private func ready() async throws {
        try check()
        while paused {try await Task.sleep(for:.milliseconds(70));try check()}
    }
    private func switchTo(_ target:any LiveSurface) async throws {
        try await ready()
        endFeed()
        if foreground && owner != getpid(){
            NSApp.activate(ignoringOtherApps:true)
            for _ in 0..<30 {
                try check(front:false)
                if NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier==getpid() {break}
                try await Task.sleep(for:.milliseconds(40))
            }
            owner=getpid()
            try await ready()
        }
        try await target.activate()
        owner=target.pid
        try await ready()
        let id=feedID
        feed=Task { @MainActor [weak self] in
            while let self,self.feedID==id,!self.stopped,!Task.isCancelled {
                do {
                    try await self.ready()
                    let start=self.now
                    let shot=try await target.frame()
                    guard self.feedID==id,!self.stopped else {return}
                    try self.check()
                    if self.paused || start<self.lastPause {continue}
                    let stamp=self.now
                    if stamp-start>2 {
                        // A successful but late background snapshot cannot
                        // support an action. While a decision is pending, drop
                        // one late frame and discard the associated proposal.
                        // Identity, focus, permission and capture errors always stop.
                        let waiting=self.workspaceRun?.deciding==true ||
                            (self.adaptive?.open != nil && self.adaptive?.deciding==true)
                        #if LIVE_QA
                        print("DELAYED PREVIEW",self.current,Int((stamp-start)*1000),"ms, waiting",waiting)
                        #endif
                        guard waiting,self.discardedFrames==0 else {throw PreviewError.stale}
                        self.discardedFrames+=1
                        self.image=nil;self.captured=0;self.monitor?.clear()
                        self.progress("Refreshing a delayed preview")
                        continue
                    }
                    if self.captured>0 {self.maxDelay=max(self.maxDelay,Int((stamp-self.captured)*1000))}
                    self.image=shot;self.captureStarted=start;self.captured=stamp;self.frames+=1
                    self.monitor?.frame(shot,count:self.frames)
                    #if LIVE_QA || LIVE_CONTROL_TESTS
                    self.onFrame?(self.current,shot)
                    #endif
                    try await Task.sleep(for:.milliseconds(max(15,(self.adaptive?.deciding==true || self.workspaceRun?.deciding==true ? 240:110)-Int((stamp-start)*1000))))
                } catch {
                    if id==self.feedID && !self.stopped {
                        self.failure=error;self.image=nil;self.captured=0
                        self.monitor?.clear();self.adaptive?.cancel();self.workspaceRun?.cancel()
                    }
                    return
                }
            }
        }
    }
    private func fresh(after:Double)async throws->CGImage{
        let start=activeTime
        while true {
            try await ready()
            if let image,captureStarted>after,now-captureStarted<1.5 {return image}
            if activeTime-start>3 {throw PreviewError.stale}
            try await Task.sleep(for:.milliseconds(22))
        }
    }
    private func verify(_ step:LiveStep,word:String?)async throws -> String? {
        var since=now
        let deadline=activeTime+8
        var candidate:String?
        while activeTime<deadline {
            let shot=try await fresh(after:since)
            since=captured
            let lines=try await readFrame(shot)
            inspections+=1
            try await ready()
            guard now-since<2,since>lastPause else {candidate=nil;continue}
            #if LIVE_QA || LIVE_CONTROL_TESTS
            onCheck?(current,lines,shot)
            #endif
            if step.op=="see" {
                if LiveVision.match(try step.resolve(word),in:lines) {return word}
            } else if let value=LiveVision.word(after:step.label,in:lines) {
                if value==candidate {return value}
                candidate=value
            } else {candidate=nil}
            try await Task.sleep(for:.milliseconds(90))
        }
        throw LiveFailure("Visual check timed out. No input was repeated.")
    }
    // Require two agreeing observations before branching. A successful
    // primary action needs no fallback. At most one alternative is sent,
    // even if the status remains unchanged or the button fails silently.
    private func recover(_ branch:LiveRecovery,target:any LiveSurface,step:Int)async throws {
        var dispatched=false
        var deadline=activeTime+8
        var candidate:Int?
        var observedAfter=lastPause
        while activeTime<deadline {
            let lines=try await freshLines()
            if lastPause != observedAfter {candidate=nil;observedAfter=lastPause}
            guard let state=try branch.match(lines) else {candidate=nil;continue}
            guard state==candidate else {candidate=state;continue}
            if dispatched && state != 0 {continue}
            let since=captured
            let web=target as? LiveWebSurface
            if let web {
                guard try await web.driver.contains(branch.states[state],exact:true) else {
                    throw LiveFailure("Page text and live preview disagree. Check the browser.")
                }
            }
            try await ready()
            guard observedAfter==lastPause,now-since<1.5 else {candidate=nil;continue}
            if state==0 {
                if dispatched {recoveries+=1}
                return
            }
            let button=branch.buttons[state-1]
            monitor?.step(step,total:steps.count,name:target.name,action:"Trying reviewed fallback · "+button)
            let command=["op":"press","label":button]
            let instant=now
            if let web {_=try await web.driver.perform(command,ifStatus:branch.states[state])}
            else {try await target.perform(command)}
            sent(at:instant)
            try check()
            dispatched=true;candidate=nil;deadline=activeTime+8
        }
        throw LiveFailure("No stable result for the reviewed recovery. No input was repeated.")
    }
    func run(_ grant:String,showPanel:Bool=true)async throws->[String:Any] {
        guard !used,!stopped,grant==token,now-created<=180 else {throw LiveFailure("Live review expired. Review the current targets again.")}
        used=true;running=true;started=now
        defer {running=false;cancel()}
        if showPanel {
            monitor=LiveMonitor(stop:{[weak self] in self?.cancel()},pause:{[weak self] in self?.togglePause()})
        }
        var word:String?
        do {
            try await ready()
            for target in devices.values {try await target.prepare();try await ready()}
            if let workspaceRun {
                try await executeWorkspace(workspaceRun)
                elapsed=Int((now-started)*1000)
                return report
            }
            if let adaptive {
                if let open=adaptive.open {try await executeOpen(adaptive,open)}
                else {try await executeObjective(adaptive)}
                elapsed=Int((now-started)*1000)
                return report
            }
            for (i,step) in steps.enumerated(){
                try await ready()
                guard let target=devices[step.slot] else {throw LiveFailure("Missing target.")}
                let changed=step.slot != current
                current=step.slot
                monitor?.step(i+1,total:steps.count,name:target.name,action:step.description)
                update?(current,i+1,steps.count)
                if changed {try await switchTo(target)}
                if let recovery=step.recovery {
                    try await recover(recovery,target:target,step:i+1)
                    checks+=1
                } else if step.checkpoint {
                    word=try await verify(step,word:word);checks+=1
                }else{
                    _=try await fresh(after:now)
                    try await ready()
                    let instant=now
                    try await target.perform(step.command(word))
                    sent(at:instant)
                }
                try check()
                completed+=1
            }
            elapsed=Int((now-started)*1000)
            return report
        }catch{
            elapsed=Int((now-started)*1000)
            if let w=workspaceRun {
                let note=stopped ? "Stopped." : (failure ?? error).localizedDescription
                throw LiveFailure("Workspace paused after \(w.used.count) confirmed inputs. "+note+" Inspect the windows and checkpoint before continuing.")
            }
            if adaptive != nil {
                let note=stopped ? "Stopped." : (failure ?? error).localizedDescription
                let unit=completed==1 ? "input":"inputs"
                throw LiveFailure("Adaptive run ended after \(completed) \(unit). "+note+" Check for partial changes.")
            }
            throw LiveFailure("\(completed) of \(steps.count) steps completed. "+error.localizedDescription+" Check for partial changes.")
        }
    }
}

// A decision expires as soon as its supporting observation changes.
// Only a verified calculation can be offered to the blank-document tool.
@MainActor private extension LiveControl {
    func progress(_ line:String) {
        if workspaceRun != nil {
            monitor?.workspace(name:devices[current]?.name ?? "",action:line,verified:checks,total:devices.count)
        } else {
            monitor?.adaptive(name:devices[current]?.name ?? "",action:line,verified:checks,open:adaptive?.open != nil)
        }
        update?(current,checks,0)
    }
    func visit(_ slot:String,_ message:String)async throws {
        try await ready()
        guard let target=devices[slot] else {throw DesktopError.stale}
        current=slot
        progress(message)
        #if LIVE_QA
        print("VISIT",slot,message)
        #endif
        try await switchTo(target)
        #if LIVE_QA
        print("ACTIVE",slot)
        #endif
    }
    func freshLines()async throws->[String] {
        let shot=try await fresh(after:now)
        let start=captured
        let lines=try await readFrame(shot)
        inspections+=1
        try await ready()
        // An OCR worker may need a cold start. Discard its late answer,
        // then let the bounded observation loop ask for a new image.
        guard now-start<2,start>lastPause else {return []}
        #if LIVE_QA || LIVE_CONTROL_TESTS
        onCheck?(current,lines,shot)
        #endif
        try check()
        return lines
    }
    func stablePage(_ a:LiveAdaptive,after previous:NumericPage?=nil)async throws->NumericPage {
        var last:NumericPage?
        let until=activeTime+7
        while activeTime<until {
            let reading=try await freshLines()
            if !reading.isEmpty,let state=try? NumericPage(reading,buttons:a.buttons),
               state != previous,previous==nil || state.failed || !state.numbers.isEmpty {
                if last==state {return state}
                last=state
            } else {last=nil}
            try await Task.sleep(for:.milliseconds(80))
        }
        throw LiveFailure("No stable page result. The last input was not repeated.")
    }
    func input(_ data:[String:Any])async throws {
        guard let target=devices[current],completed<(adaptive?.open == nil ? 12:32) else {throw LiveFailure("Input limit reached.")}
        _=try await fresh(after:now)
        try await ready()
        let instant=now
        try await target.perform(data)
        sent(at:instant)
        completed+=1
        try check()
    }
    func verifyNumber(_ value:String)async throws {
        let end=activeTime+8
        while activeTime<end {
            let lines=try await freshLines()
            if LiveVision.match(value,in:lines){return}
            try await Task.sleep(for:.milliseconds(100))
        }
        throw LiveFailure("The verified number was missing. No input was repeated.")
    }
    func selectCalculation(_ a:LiveAdaptive,web:any AdaptivePage)async throws->Calculation {
        try await visit("W","Reading the page")
        var state=try await stablePage(a)
        while true {
            try await ready()
            a.observed(state)
            let before=state
            let offers=try await web.buttonsNow()
            let calculations=state.operations
            let choices=calculations.isEmpty ? a.remaining(offers):calculations.map(\.expression)
            let recovery=state.failed && !a.attempts.isEmpty
            let action=recovery ? "Source failed · choosing an alternative" :
                (calculations.isEmpty ? "Choosing a source" : "Choosing a calculation")
            progress(action)
            let caption=state.lines.joined(separator:". ").capitalized
            try await ready()
            let choice=try await a.choose(screen:caption,choices:choices)
            try await ready()
            state=try await stablePage(a)
            let currentButtons=try await web.buttonsNow()
            guard state==before,offers==currentButtons else {
                a.discard()
                progress("Page changed · reconsidering")
                continue
            }
            if let calculation=calculations.first(where:{$0.expression==choice}) {
                checks+=1
                return calculation
            }
            guard a.remaining(currentButtons).contains(choice) else {throw DesktopError.stale}
            progress(recovery ? "Trying another source · "+choice : "Opening "+choice)
            try await input(["op":"press","label":choice])
            a.pressed(choice)
            progress("Checking for a result")
            state=try await stablePage(a,after:before)
        }
    }
    func executeObjective(_ a:LiveAdaptive)async throws {
        guard let web=devices["W"] as? any AdaptivePage,
              let calc=devices[a.calculator] as? any AdaptiveMac,
              let editor=devices[a.editor] as? any AdaptiveMac else {throw DesktopError.stale}
        let math=try await selectCalculation(a,web:web)
        let result=String(math.result)
        try await visit(a.calculator,"Checking arithmetic controls")
        let keys=try await calc.keysNow()
        let labels=try (math.expression+"=").map{key->String in
            guard let label=keys[String(key)] else {throw LiveFailure("A required Calculator key is unavailable.")}
            return label
        }
        for label in labels {
            progress("Calculator · "+label)
            try await input(["op":"press","label":label])
        }
        progress("Verifying the Calculator display")
        try await verifyNumber(result)
        checks+=1
        progress("Choosing whether to record the result")
        _=try await a.choose(screen:"Calculator shows "+result,choices:["Record"])
        try await ready()
        try await verifyNumber(result)
        try await visit(a.editor,"Checking for a blank document")
        let field=try await editor.blankField()
        progress("Recording the verified number")
        try await input(["op":"type","label":field,"text":result])
        progress("Checking the document")
        try await verifyNumber(result)
        checks+=1
        try check()
        a.finish()
    }
}

// The model owns the sequence. Each turn gets the same tools and a new
// observation, with no access to the page's internal state or test oracle.
@MainActor private extension LiveControl {
    func openScreen(_ web:any AdaptivePage, after prior:OpenObservation?=nil) async throws -> OpenObservation {
        var candidate:OpenObservation?
        let deadline=activeTime+8
        var epoch=lastPause
        while activeTime<deadline {
            try await ready()
            let buttons=try await web.buttonsNow()
            let lines=try await freshLines()
            if epoch != lastPause {candidate=nil; epoch=lastPause}
            if let state=try? OpenObservation(lines,buttons:buttons),
               state != prior,try await web.buttonsNow()==buttons {
                if state==candidate {
                    // Cross-check numeric pixels against the visible page,
                    // guarding against an OCR read of only part of a number.
                    if let page=web as? LiveWebSurface {
                        for row in state.page.lines where row.contains(where:{$0.isNumber}) {
                            guard try await page.driver.contains(row,exact:true) else {
                                throw LiveFailure("The page and the preview disagree about a number.")
                            }
                        }
                    }
                    try await ready()
                    if epoch==lastPause {return state}
                }
                candidate=state
            } else {candidate=nil}
        }
        throw LiveFailure("The page did not show a stable new result. No input was repeated.")
    }

    func executeOpen(_ a:LiveAdaptive,_ plan:LiveOpen) async throws {
        guard let web=devices["W"] as? any AdaptivePage,
              let calc=devices[a.calculator] as? any AdaptiveMac,
              let editor=devices[a.editor] as? any AdaptiveMac else {throw DesktopError.stale}
        try await visit("W","Observing the current page")
        var screen=try await openScreen(web)
        var display="0"
        while true {
            try await ready()
            plan.observe(screen)
            checks=plan.outcomes.values.filter{$0}.count
            a.observed(screen.page)
            progress(screen.page.failed ? "Source unavailable · reconsidering" : "Choosing the next action")
            let epoch=lastPause,drops=discardedFrames
            let reply=try await plan.decide(a,on:screen)
            try await ready()
            let currentPage=try await openScreen(web)
            guard screen==currentPage,epoch==lastPause,drops==discardedFrames else {
                plan.reconsider(drops==discardedFrames ? "The observation changed. Reassess the current page." :
                    "A delayed preview was discarded. Reassess the refreshed page.")
                a.discard();screen=currentPage
                continue
            }
            if plan.needsArguments {
                progress("Checking the requested tool arguments")
                continue
            }
            let action:LiveOpen.Action
            do { action=try plan.parse(reply,on:screen,used:a.attempts) }
            catch let refusal as LiveOpen.Rejected {
                plan.reconsider(refusal.reason)
                a.discard()
                progress("No input sent · reconsidering")
                continue
            }
            switch action {
            case .press(let button):
                progress("Browser · "+button)
                // Reinspect immediately before dispatch. The browser driver
                // pins the exact DOM node, page and button signature as well.
                guard try await web.buttonsNow().contains(button) else {throw DesktopError.stale}
                try await input(["op":"press","label":button])
                a.pressed(button)
                plan.invalidate()
                checks=0
                progress("Reading the result")
                screen=try await openScreen(web,after:screen)
                if screen.page.failed {a.discard()}
            case .calculate(let math):
                // A calculation is one tool invocation. Check each physical
                // key independently and never replay an uncertain keystroke.
                try await visit(a.calculator,"Checking the Calculator display")
                if display=="0",let native=calc as? LiveMacSurface {
                    try await native.driver.verifyInitialZero()
                } else {try await verifyNumber(display)}
                #if LIVE_QA
                print("CHECKED Calculator display")
                #endif
                let keys=try await calc.keysNow()
                let labels=try (math.expression+"=").map { key -> String in
                    guard let value=keys[String(key)] else {throw LiveFailure("Missing Calculator control.")}
                    return value
                }
                guard completed+labels.count+1<=32 else {throw LiveFailure("Insufficient input budget.")}
                for label in labels {
                    progress("Calculator · "+label)
                    #if LIVE_QA
                    print("DISPATCH Calculator",label)
                    #endif
                    try await input(["op":"press","label":label])
                }
                display=String(math.result)
                progress("Verifying the calculation")
                try await verifyNumber(display)
                plan.confirmed(math,on:screen)
                checks=2
                try await visit("W","Checking for updated source data")
                screen=try await openScreen(web)
            case .record(let result):
                try await visit(a.calculator,"Verifying the result again")
                try await verifyNumber(result)
                try await visit(a.editor,"Checking the blank note")
                let field=try await editor.blankField()
                progress("Writing the verified number")
                try await input(["op":"type","label":field,"text":result])
                progress("Checking the note")
                try await verifyNumber(result)
                try check()
                try plan.confirmedNote(result,on:screen)
                checks=plan.outcomes.values.filter{$0}.count
                guard checks==3 else {throw LiveFailure("The objective is incomplete. Check the windows.")}
                a.finish()
                progress("Source, Calculator and note verified")
                return
            }
        }
    }
}

// Collect the chosen target last during revalidation so dispatch never
// requires another switch. Demand both stable pixels and eligible controls.
@MainActor private extension LiveControl {
    func readWorkspace(_ slot:String,plan:WorkspacePlan)async throws -> WorkspaceReading {
        guard let device=devices[slot] as? any WorkspaceSurface,let expected=plan.expected[slot] else {
            throw DesktopError.stale
        }
        if current != slot {try await visit(slot,"Checking the visible result")}
        let indices=plan.actions.indices.filter{plan.actions[$0].slot==slot}
        var prior:WorkspaceReading?
        let deadline=activeTime+8
        while activeTime<deadline {
            let start=now
            let lines=try await freshLines().map(LiveVision.normalized).filter{!$0.isEmpty}
            guard !lines.isEmpty else {prior=nil;continue}
            guard lines.count<=100,!lines.contains(where:DesktopPolicy.sensitive) else {
                throw LiveFailure("Choose a simpler window without sensitive information.")
            }
            let found=LiveVision.match(expected,in:lines)
            if found {
                guard try await device.corroborates(expected) else {
                    throw LiveFailure("The browser and visible result disagree.")
                }
            }
            let enabled=try await device.offered(indices.map{plan.actions[$0]})
            guard enabled.count==indices.count else {throw DesktopError.stale}
            let state=WorkspaceReading(lines:lines,available:zip(indices,enabled).compactMap{$0.1 ? $0.0 : nil},
                                       verified:found,fingerprint:try device.fingerprint())
            try await ready()
            guard lastPause<start,now-start<2 else {prior=nil;continue}
            if prior==state {return state}
            prior=state
        }
        throw LiveFailure("Could not confirm two stable readings in "+slot+".")
    }

    func scanWorkspace(_ plan:WorkspacePlan,last:String?=nil)async throws->[String:WorkspaceReading] {
        var readings=[String:WorkspaceReading]()
        var order=devices.keys.sorted().filter{$0 != last}
        if let last {order.append(last)}
        for slot in order {readings[slot]=try await readWorkspace(slot,plan:plan)}
        checks=readings.values.filter(\.verified).count
        return readings
    }

    func executeWorkspace(_ run:LiveWorkspaceRun)async throws {
        var state=try await scanWorkspace(run.plan)
        try run.begin(state)
        completed=run.used.count
        let bindings=state.mapValues(\.fingerprint)
        while true {
            try await ready()
            guard bindings==state.mapValues(\.fingerprint) else {throw DesktopError.stale}
            if checks==devices.count {
                progress("Verifying all results again")
                let final=try await scanWorkspace(run.plan)
                try check()
                guard final.values.allSatisfy(\.verified),bindings==final.mapValues(\.fingerprint) else {
                    throw LiveFailure("One of the results changed during final verification.")
                }
                try run.finish()
                return
            }
            progress("Choosing a control · "+String(run.decisions+1))
            let pause=lastPause,drops=discardedFrames
            let index=try await run.choose(state,remaining:600-(now-started))
            try await ready()
            let slot=index.map{run.plan.actions[$0].slot}
            let fresh=try await scanWorkspace(run.plan,last:slot)
            let unchanged=state==fresh && pause==lastPause && drops==discardedFrames
            state=fresh
            guard unchanged else {
                run.reconsider("The screen changed. Reassess the current controls.")
                continue
            }
            guard let index else {continue}
            guard let slot,slot==current,let target=devices[slot] as? any WorkspaceSurface,
                  run.available(state).contains(index) else {throw DesktopError.stale}
            progress(run.plan.actions[index].description)
            try check()
            let instant=now
            try await run.dispatch(index,to:target)
            sent(at:instant)
            completed=run.used.count
            try await ready()
            progress("Checking the effect")
            let after=try await readWorkspace(slot,plan:run.plan)
            if after==state[slot] {run.reconsider("No visible change. Do not repeat the input.")}
            state=try await scanWorkspace(run.plan)
        }
    }
}
