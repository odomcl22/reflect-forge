import AppKit

struct DetectedControl:Equatable {
    let op:String
    let label:String
    let rect:CGRect
}

@MainActor protocol DiscoverySurface:WorkspaceSurface {
    func layout()async throws->[DetectedControl]
    func captureForDiscovery()async throws->CGImage
}
extension LiveMacSurface:DiscoverySurface {
    func layout()async throws->[DetectedControl] {
        try await driver.discoveryControls().map{DetectedControl(op:$0.0,label:$0.1,rect:$0.2)}
    }
    func captureForDiscovery()async throws->CGImage {try await discoveryFrame()}
}
extension LiveWebSurface:DiscoverySurface {
    func layout()async throws->[DetectedControl] {
        try await driver.discoveryButtons().map{DetectedControl(op:"press",label:$0.0,rect:$0.1)}
    }
    func captureForDiscovery()async throws->CGImage {try await frame()}
}

/// The only proposed actions come from vetted AX or WebKit metadata.
/// Pixels can corroborate a label but never create a clickable target.
struct DiscoveryInspection {
    struct Item:Equatable {
        let control:DetectedControl
        let matched:Bool
    }
    let items:[Item]
    init(slot:String,controls:[DetectedControl],words:[SightBox],
         extra:(corrected:[SightBox],fast:[SightBox])?=nil)throws {
        guard ["A","B","W"].contains(slot),controls.count<=128,words.count<=128,
              !(words+(extra?.corrected ?? [])+(extra?.fast ?? [])).contains(where:{DesktopPolicy.sensitive($0.label)}) else {
            throw LiveFailure("Choose a simpler window without sensitive content.")
        }
        let labels=Dictionary(grouping:controls){LiveVision.normalized($0.label)}
        let clean=controls.filter { control in
            let r=control.rect
            guard r.width>0,r.height>0,r.origin.x>=0,r.origin.y>=0,r.maxX<=1,r.maxY<=1,
                  r.size.width>0,r.size.height>0,
                  labels[LiveVision.normalized(control.label)]?.count==1,
                  control.op=="press" || (control.op=="type" && slot != "W"),
                  !control.label.contains(":"),DesktopPolicy.printable(control.label),
                  control.label==control.label.trimmingCharacters(in:.whitespacesAndNewlines) else {return false}
            // Use the same restrictions for display and execution. No
            // unvalidated label can smuggle in another field or rule.
            let value=control.op=="type" ? ":Example" : ""
            let line="\(slot) \(control.op) \(control.label)\(value)\n\(slot) see Ready"
            guard let plan=try? WorkspacePlan(goal:"Inspect",scope:line,selected:[slot]),
                  plan.actions.count==1,plan.actions[0].label==control.label else {return false}
            return true
        }
        guard clean.count<=24 else {throw LiveFailure("More than 24 controls are visible. Choose a simpler window.")}
        items=clean.sorted { a,b in
            if a.rect.minY != b.rect.minY {return a.rect.minY<b.rect.minY}
            if a.rect.minX != b.rect.minX {return a.rect.minX<b.rect.minX}
            return a.label<b.label
        }.map { c in
            let overlaps=clean.contains { other in
                guard other != c else {return false}
                let common=c.rect.intersection(other.rect)
                return !common.isNull && common.width*common.height>0.25*c.rect.width*c.rect.height
            }
            let primary=LiveSight.match(c.label,near:c.rect,in:words)
            let secondary=c.op=="type" && extra.map {
                LiveSight.pairedField(c.label,near:c.rect,primary:words,corrected:$0.corrected,fast:$0.fast)
            }==true
            return Item(control:c,matched:!overlaps && (primary || secondary))
        }
    }
}

@MainActor final class LiveDiscovery {
    let token=UUID().uuidString
    let project:String
    let goal:String
    private var targets:[String:any DiscoverySurface]
    private let created=ProcessInfo.processInfo.systemUptime
    private var inspections=[String:DiscoveryInspection]()
    private var visiting:Int32?
    private var browserLayout:[DetectedControl]?
    private var started=false
    private var claimed=false
    private let validateSession:()throws->Void
    private var expiry:Task<Void,Never>?
    private static let expired=LiveFailure("The inspection expired or changed. Inspect the selected windows again.")

    init(goal:String,project:String,targets:[String:any DiscoverySurface],
         validate:@escaping()throws->Void={try LiveSession.check()})throws {
        try Self.validate(goal:goal,slots:Set(targets.keys))
        guard Set(targets.values.map(\.pid)).count==targets.count else {
            throw LiveFailure("Select different windows for each target.")
        }
        self.project=project;self.goal=goal;self.targets=targets;validateSession=validate
        expiry=Task{[weak self] in
            do {try await Task.sleep(for:.seconds(180));self?.cancel()} catch {}
        }
    }

    static func validate(goal:String,slots:Set<String>)throws {
        _=try WorkspacePlan(goal:goal,scope:slots.sorted().map{$0+" see Ready"}.joined(separator:"\n"),selected:slots)
    }

    static func prepare(goal:String,project:String,pids:[String:Int32],browser:ReflectBrowser?)async throws->LiveDiscovery {
        try LiveSession.check()
        guard Set(pids.keys).isSubset(of:["A","B"]) else {throw DesktopError.stale}
        try validate(goal:goal,slots:Set(pids.keys).union(browser==nil ? []:["W"]))
        var devices=[String:any DiscoverySurface]()
        do {
            for (slot,pid) in pids {
                devices[slot]=try await LiveMacSurface(pid:pid,steps:[])
            }
            if let browser {devices["W"]=try LiveWebSurface(browser)}
            return try LiveDiscovery(goal:goal,project:project,targets:devices)
        } catch {devices.values.forEach{$0.cancel()};throw error}
    }
    func cancel(){
        expiry?.cancel()
        expiry=nil
        targets.values.forEach{$0.cancel()}
        targets.removeAll()
        inspections.removeAll()
        browserLayout=nil
    }

    private func check()throws {
        try Task.checkCancellation()
        try validateSession()
        if let visiting,NSWorkspace.shared.frontmostApplication?.processIdentifier != visiting {
            throw LiveFailure("Another app took focus during inspection. Review the selected windows again.")
        }
        guard !targets.isEmpty,ProcessInfo.processInfo.systemUptime-created<=180 else {throw Self.expired}
    }

    // A read-only visit starts from Forge and returns only if the same
    // selected app still owns focus. Never activate a replacement window.
    private func visit(_ target:any DiscoverySurface,initial:Bool)async throws {
        guard let mac=target as? LiveMacSurface else {return}
        try check()
        guard visiting==nil,NSApp.isActive,NSWorkspace.shared.frontmostApplication?.processIdentifier==getpid()
            else {throw LiveFailure("Bring Forge to the front before inspecting the windows.")}
        visiting=mac.pid
        if initial {try await mac.driver.prepareDiscovery()}
        else {try await mac.driver.activate()}
        try check()
    }

    private func restore()async throws {
        guard let pid=visiting else {return}
        visiting=nil
        try validateSession()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else {throw DesktopError.foreground}
        NSApp.activate(ignoringOtherApps:true)
        for _ in 0..<40 {
            let front=NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front==getpid(),NSApp.isActive {return}
            guard front==getpid() || front==pid else {throw DesktopError.foreground}
            try await Task.sleep(for:.milliseconds(40))
        }
        throw DesktopError.foreground
    }

    private var numeric:[String:String]? {
        guard browserLayout != nil,targets["W"] is LiveWebSurface,
              inspections.count==3 else {return nil}
        var roles=[String:String]()
        for slot in ["A","B"] {
            guard let mac=targets[slot] as? LiveMacSurface,let role=mac.driver.discoveryRole,
                  let controls=inspections[slot]?.items.map({$0.control}) else {return nil}
            if role=="calculator" {
                let keys=Set(controls.filter{$0.op=="press"}.map{$0.label})
                guard keys.contains("Equals"),keys.contains("0") else {return nil}
            } else if controls.filter({$0.op=="type"}).count != 1 {return nil}
            roles[role]=slot
        }
        return roles.count==2 ? roles:nil
    }

    func inspect(recognize:(CGImage)async throws->[SightBox]=LiveSight.read)async throws->[String:Any] {
        guard !started else {throw Self.expired}
        started=true
        var previews=[String:String]()
        do {
            let order=targets.keys.sorted()
            var choices=[ProposalControl]()
            for slot in order {
                try check()
                guard let device=targets[slot] else {throw Self.expired}
                try await visit(device,initial:true)
                let before=try await device.layout()
                try check()
                let image=try await device.captureForDiscovery()
                let words=try await recognize(image)
                try check()
                let unclear=before.contains{$0.op=="type" && !LiveSight.match($0.label,near:$0.rect,in:words)}
                let extra=unclear ? try await LiveSight.fieldPasses(image):nil
                try check()
                guard try await device.layout()==before else {throw Self.expired}
                try check()
                try await restore()
                try check()
                if slot=="W" {browserLayout=before}
                let result=try DiscoveryInspection(slot:slot,controls:before,words:words,extra:extra)
                inspections[slot]=result
                let jpeg=try await PreviewPixels.encode(image)
                previews[slot]="data:image/jpeg;base64,"+jpeg.base64EncodedString()
                choices+=result.items.map {
                    ProposalControl(slot:slot,op:$0.control.op,label:$0.control.label,
                                    matched:$0.matched,position:LiveSight.position($0.control.rect))
                }
            }
            try check()
            let proposal=LiveProposal(goal:goal,controls:choices,slots:Set(order))
            var index=0,rows=[[String:Any]]()
            for slot in order {
                guard let device=targets[slot],let result=inspections[slot] else {throw Self.expired}
                var entries=[[String:Any]]()
                for item in result.items {
                    let r=item.control.rect, suggestion=item.matched ? proposal.selected[index]:nil
                    entries.append(["label":item.control.label,"op":item.control.op,"matched":item.matched,
                                    "suggested":suggestion != nil,"value":suggestion ?? "",
                                    "x":r.minX,"y":r.minY,"width":r.width,"height":r.height])
                    index+=1
                }
                rows.append(["slot":slot,"name":device.name,"preview":previews[slot] ?? "",
                             "expected":proposal.expected[slot] ?? "","controls":entries])
            }
            var payload:[String:Any]=["token":token,"targets":rows]
            payload["numeric"]=numeric
            return payload
        } catch {try? await restore();cancel();throw error}
    }


    func positions(for plan:WorkspacePlan)->[Int:String] {
        var result=[Int:String]()
        for (index,action) in plan.actions.enumerated() {
            if let item=inspections[action.slot]?.items.first(where:{
                $0.matched && $0.control.op==action.op && $0.control.label==action.label
            }) {
                result[index]=LiveSight.position(item.control.rect)
            }
        }
        return result
    }

    private func beginClaim(_ token:String,_ project:String,_ goal:String,_ pids:[String:Int32],
                            _ browser:ReflectBrowser?)throws {
        try check()
        guard !claimed,token==self.token,project==self.project,goal.utf8.elementsEqual(self.goal.utf8),
              !inspections.isEmpty,Set(inspections.keys)==Set(targets.keys),
              Set(pids.keys)==Set(targets.keys).subtracting(["W"]),
              pids.allSatisfy({targets[$0.key]?.pid==$0.value}) else {throw Self.expired}
        if let web=targets["W"] as? LiveWebSurface {
            guard let browser,web.driver.uses(browser) else {throw Self.expired}
        } else if browser != nil {throw Self.expired}
        claimed=true
    }

    private func transfer()throws -> [String:any LiveSurface] {
        try check()
        let devices=targets.mapValues{$0 as any LiveSurface}
        targets.removeAll()
        cancel()
        return devices
    }

    func claimNumeric(token:String,project:String,goal:String,pids:[String:Int32],
                      browser:ReflectBrowser)async throws->[String:any LiveSurface] {
        try beginClaim(token,project,goal,pids,browser)
        do {
            guard numeric != nil,let web=targets["W"],let original=browserLayout else {throw Self.expired}
            for slot in ["A","B"] {
                try check()
                guard let mac=targets[slot] as? LiveMacSurface else {throw Self.expired}
                try await mac.driver.validateDiscoveryPin()
            }
            try check()
            guard try await web.layout()==original else {throw Self.expired}
            return try transfer()
        } catch {cancel();throw error}
    }

    /// The selected windows remain pinned from inspection through execution.
    /// Caller must still display the normal run review and supply a fresh grant.
    func claim(token:String,project:String,plan:WorkspacePlan,pids:[String:Int32],
               browser:ReflectBrowser?)async throws -> [String:any LiveSurface] {
        guard Set(inspections.keys)==Set(plan.expected.keys) else {throw Self.expired}
        try beginClaim(token,project,plan.goal,pids,browser)
        do {
            for slot in targets.keys.sorted() {
                guard let target=targets[slot],let inspection=inspections[slot] else {throw Self.expired}
                try check()
                try await visit(target,initial:false)
                let live=try await target.layout()
                try check()
                try await restore()
                var allowed=[String:CGRect]()
                for step in plan.actions where step.slot==slot {
                    guard let original=inspection.items.first(where:{
                        $0.control.op==step.op && $0.control.label.utf8.elementsEqual(step.label.utf8)
                    })?.control, live.filter({$0==original}).count==1 else {throw Self.expired}
                    allowed[step.label]=original.rect
                }
                if let web=target as? LiveWebSurface {web.driver.reviewedFrames=allowed}
            }
            return try transfer()
        } catch {try? await restore();cancel();throw error}
    }
}
