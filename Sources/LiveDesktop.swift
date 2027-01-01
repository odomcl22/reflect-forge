import AppKit
import ApplicationServices

/// One selected, reviewed target of a finite routine. The coordinator owns
/// consent, session lifetime and the list of requested actions. This object
/// owns one app instance, one AX window and its WindowServer capture identity.
@MainActor final class LiveDesktop {
    private typealias Pin = (target: DesktopTarget, view: DesktopView, id: UInt32)
    private let driver: DesktopDriver
    private let identify: @MainActor @Sendable (DesktopTarget, DesktopView, Bool) throws -> UInt32
    private let applicationPath: @MainActor @Sendable (DesktopTarget) -> String?
    private let emptyArea: @MainActor @Sendable (DesktopControl) -> Bool
    private enum NumericRole: String {case calculator,editor}
    private var numericScope:NumericRole?
    private var numericLabels=Set<String>()
    private var inserted=false
    private var workspaceMode=false

    // WindowServer IDs are tied to a live process. A newly launched app or
    // a replacement window requires a new objective, even with the same name.
    func workspaceIdentity() throws -> String {
        guard let scope=pin, scope.id>0 else {throw DesktopError.stale}
        try check(generation,scope.target,front:true)
        let target=scope.target
        return "\(target.bundle)|\(target.pid)|\(target.launched.timeIntervalSince1970.bitPattern)|\(scope.id)"
    }

    // Pin the foreground layout once, before presenting any controls.
    // Stage Manager may have supplied no geometry during dry-run preflight.
    func prepareDiscovery() async throws {
        try await withPin { scope,epoch in
            _ = try await foreground(scope,epoch:epoch)
            guard let resolved=pin,resolved.id>0 else {throw DesktopError.stale}
            try await Task.sleep(for:.milliseconds(720))
            let settled=try await checkedView(resolved,epoch:epoch,front:true)
            guard !settled.truncated else {throw DesktopError.stale}
            pin=(scope.target,settled,resolved.id)
        }
    }

    // Validate the AX window even when the OS hides its capture ID again.
    // Foreground activation and every input still require the exact ID.
    func validateDiscoveryPin() async throws {
        try await withPin { scope,epoch in
            guard scope.id>0 else {throw DesktopError.stale}
            _ = try await checkedView(scope,epoch:epoch,front:false)
        }
    }

    // Only geometry and the empty-field test are needed, never the value.
    func discoveryControls() async throws -> [(String,String,CGRect)] {
        try await withPin { scope,epoch in
            let view=try await checkedView(scope,epoch:epoch,front:false)
            guard scope.id>0,!view.truncated,
                  let row=(CGWindowListCopyWindowInfo(.optionIncludingWindow,scope.id) as? [[String:Any]])?.first,
                  row[kCGWindowOwnerPID as String] as? Int32==scope.target.pid,
                  row[kCGWindowIsOnscreen as String] as? Bool==true,
                  let bounds=row[kCGWindowBounds as String] as? NSDictionary,
                  let frame=CGRect(dictionaryRepresentation:bounds), !frame.isEmpty else {
                throw DesktopError("Show a single ordinary window with accessible controls, then inspect it again.")
            }
            let result=Self.visibleControls(view,original:scope.view,bounds:frame,empty:emptyArea)
            try check(epoch,scope.target,front:false)
            return result
        }
    }

    static func visibleControls(_ view:DesktopView,original:DesktopView,bounds:CGRect,
                                empty:(DesktopControl)->Bool) -> [(String,String,CGRect)] {
        guard !view.truncated,!original.truncated,!bounds.isEmpty else {return []}
        let groups=Dictionary(grouping:view.controls){$0.label.lowercased()}
        let pins=Dictionary(grouping:original.controls){$0.label.lowercased()}
        return view.controls.compactMap { node -> (String,String,CGRect)? in
            let name=node.label.lowercased()
            guard groups[name]?.count==1,let prior=pins[name],prior.count==1,
                  prior[0].sameIdentity(node),Self.allowed(node),bounds.contains(node.frame),
                  !node.frame.isEmpty else {return nil}
            let op:String
            if node.role==kAXButtonRole,node.actions.contains("press") {op="press"}
            else if [kAXTextFieldRole,kAXTextAreaRole].contains(node.role),
                    node.actions.contains(node.focused ? "type":"focus"),empty(node) {op="type"}
            else {return nil}
            let r=node.frame
            return (op,node.label,CGRect(x:(r.minX-bounds.minX)/bounds.width,y:(r.minY-bounds.minY)/bounds.height,
                                          width:r.width/bounds.width,height:r.height/bounds.height))
        }
    }

    // Only controls pinned at review and still visible may become candidates.
    // Never fetch field contents. AX character count must positively prove zero.
    func workspaceControls(_ requested:[(String,String)]) async throws -> [Bool] {
        workspaceMode=true
        return try await withPin { scope,epoch in
            let view=try await checkedView(scope,epoch:epoch,front:true)
            guard !view.truncated else {throw DesktopError.stale}
            let result=requested.map { op,label in
                guard let original=try? control(label,in:scope.view),
                      let node=try? control(label,in:view),original.sameIdentity(node) else {return false}
                if op=="type" {
                    return DesktopPolicy.fieldRoles.contains(node.role) && emptyArea(node) &&
                        (node.focused ? node.actions.contains("type") : node.actions.contains("focus"))
                }
                return op=="press" && node.actions.contains("press")
            }
            try check(epoch,scope.target,front:true)
            return result
        }
    }
    private var pin: Pin?
    private var generation: UInt64 = 0
    private var busy = false
    var windowID: UInt32? { pin?.id }

    nonisolated init() {
        driver = MacDesktop()
        identify = { try LiveWindowIdentity.resolve($0,$1,requireOnScreen:$2) }
        applicationPath = { NSRunningApplication(processIdentifier:$0.pid)?.bundleURL?.standardizedFileURL.path }
        emptyArea = { control in
            // Read only the field's length. No selected text or document
            // contents leave the editor. Missing metadata fails closed.
            guard CFGetTypeID(control.handle)==AXUIElementGetTypeID() else {return false}
            let field=control.handle as! AXUIElement
            var length:CFTypeRef?
            guard AXUIElementCopyAttributeValue(field,kAXNumberOfCharactersAttribute as CFString,&length) == .success,
                  let length, CFGetTypeID(length)==CFNumberGetTypeID() else {return false}
            return length as? Int == 0
        }
    }

    // A test double must supply both the AX driver and window identity source.
    init(driver: DesktopDriver, identify: @escaping @MainActor @Sendable (DesktopTarget, DesktopView, Bool) throws -> UInt32,
         applicationPath: @escaping @MainActor @Sendable (DesktopTarget) -> String? = {_ in nil},
         emptyArea: @escaping @MainActor @Sendable (DesktopControl) -> Bool = {_ in false}) {
        self.driver = driver
        self.identify = identify
        self.applicationPath = applicationPath
        self.emptyArea = emptyArea
    }

    func status() -> [String: Any] {
        ["trusted":driver.trusted, "targets":driver.targets().filter(eligible).map(\.description)]
    }

    func cancel() {
        generation &+= 1
        pin = nil
        numericScope=nil
        workspaceMode=false
        numericLabels.removeAll()
        inserted=false
    }

    private func eligible(_ candidate: DesktopTarget) -> Bool {
        candidate.pid > 0 && candidate.pid != getpid() && !DesktopPolicy.blocked(candidate.bundle)
    }

    private func check(_ epoch: UInt64, _ target: DesktopTarget, front: Bool) throws {
        try Task.checkCancellation()
        guard generation == epoch else {throw CancellationError()}
        guard driver.trusted else {throw DesktopError.permission}
        guard driver.alive(target) else {throw DesktopError.stale}
        if front && !driver.isFront(target) {throw DesktopError.foreground}
    }

    /// Does not activate any app or obtain field values. Return only metadata
    /// and ephemeral identifiers to the review screen, never control labels.
    func preflight(pid: Int32, required:[(op:String,label:String)]=[]) async throws -> [String:Any] {
        guard !busy else {throw DesktopError.busy}
        busy = true
        defer {busy = false}
        cancel()
        guard driver.trusted else {throw DesktopError.permission}
        guard let target = driver.targets().first(where: { $0.pid == pid && eligible($0) }) else {
            throw DesktopError("Choose a supported running app.")
        }
        let epoch = generation
        try check(epoch, target, front:false)
        var view = try await driver.inspect(target, mode:.dryRun) {
            try self.check(epoch,target,front:false)
        }
        try check(epoch,target,front:false)
        // An offstage app can take a moment to repopulate its controls.
        // Retry only a read, on the same window, before approving any input.
        for attempt in 0...4 where !required.isEmpty {
            if view.truncated || required.contains(where: { wanted in
                !view.controls.contains(where: { $0.label==wanted.label })
            }) {
                if attempt<4 {
                    try await Task.sleep(for:.milliseconds(130))
                    try check(epoch,target,front:false)
                    let next=try await driver.inspect(target,mode:.dryRun) {
                        try self.check(epoch,target,front:false)
                    }
                    guard view.sameWindow(next) else {throw DesktopError.stale}
                    view=next
                    continue
                }
            }
            for wanted in required {
                let node=try control(wanted.label,in:view)
                let field=DesktopPolicy.fieldRoles.contains(node.role)
                guard node.actions.contains(wanted.op) ||
                      (field && wanted.op=="focus" && node.focused) ||
                      (field && wanted.op=="type" && !node.focused && node.actions.contains("focus"))
                else {throw DesktopError("The selected control does not support that action.")}
            }
            break
        }
        try check(epoch,target,front:false)
        var id:UInt32
        do {
            id = try identify(target,view,driver.isFront(target))
            guard id != 0 else {throw DesktopError.stale}
        }catch is LiveWindowIdentity.Offstage {
            // Pin the AX window immediately. Stage Manager sometimes exposes
            // only a scaled thumbnail until the reviewed app is activated.
            guard !driver.isFront(target) else {throw DesktopError.stale}
            id=0
        }
        guard view.role == kAXWindowRole else {throw DesktopError.stale}
        try check(epoch,target,front:false)
        let selected: Pin = (target,view,id)
        pin = selected
        return report(selected,view,labels:false)
    }

    private func report(_ selected: Pin, _ view: DesktopView, labels: Bool) -> [String:Any] {
        var result = selected.target.description
        result["trusted"] = driver.trusted
        result["windowID"] = selected.id
        result["truncated"] = view.truncated
        result["elements"] = view.controls.enumerated().compactMap { index,node -> [String:Any]? in
            guard Self.allowed(node) else {return nil}
            var row:[String:Any] = ["ref":"e\(index+1)", "role":node.role, "focused":node.focused,
                                    "actions":node.actions.filter(DesktopCommand.operations.contains)]
            if labels {row["label"] = node.label}
            return row
        }
        return result
    }

    private static func allowed(_ node: DesktopControl) -> Bool {
        guard DesktopPolicy.allowed.contains(node.role), let label=DesktopPolicy.label(node.label),
              !label.isEmpty else {return false}
        let words=label.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],
                                locale:Locale(identifier:"en_US_POSIX"))
        // Routine playback never grants sensitive or consequential controls
        // just because their label happens to be an exact match.
        return words.range(of:#"\b(send|submit|publish|post|share|transfer|pay|buy|purchase|subscribe|checkout|order|delete|remove|erase|trash|uninstall|install|authorize|allow|approve|confirm|grant|unlock|sign in|log in|login|sign out|logout|password|payment|account|billing|security)\b"#,
                           options:.regularExpression) == nil
    }

    private func checkedView(_ scope:Pin, epoch:UInt64, front:Bool) async throws -> DesktopView {
        try check(epoch,scope.target,front:front)
        let view = try await driver.inspect(scope.target,mode:front ? .foreground : .dryRun) {
            try self.check(epoch,scope.target,front:front)
        }
        try check(epoch,scope.target,front:front)
        guard scope.view.sameWindow(view) else {throw DesktopError.stale}
        if front {
            guard scope.id != 0,try identify(scope.target,view,true)==scope.id else {throw DesktopError.stale}
        } else if scope.id != 0 {
            do {guard try identify(scope.target,view,false)==scope.id else {throw DesktopError.stale}}
            catch is LiveWindowIdentity.Offstage {
                // Still pinned to the original AX window and capture ID.
                // Both must match once the target appears.
            }
        }
        try check(epoch,scope.target,front:front)
        return view
    }

    private func withPin<T>(_ work:(Pin, UInt64) async throws -> T) async throws -> T {
        guard !busy else {throw DesktopError.busy}
        guard let pin else {throw DesktopError.stale}
        busy = true
        defer {busy = false}
        let epoch = generation
        do {return try await work(pin,epoch)}
        catch {
            if epoch==generation {cancel()}
            throw error
        }
    }

    private func foreground(_ scope:Pin,epoch:UInt64) async throws -> DesktopView {
        if !driver.isFront(scope.target) {
            _ = try await checkedView(scope,epoch:epoch,front:false)
            try await driver.bringForward(scope.target)
            if scope.id==0 {try await Task.sleep(for:.milliseconds(420))}
            else if numericScope != nil {
                // A pinned window can still be moving out of Stage Manager
                // when the app becomes active. Wait before the first AX hit
                // test, aborting on loss of focus. Never retry a dispatch.
                for _ in 0..<12 {
                    try check(epoch,scope.target,front:true)
                    try await Task.sleep(for:.milliseconds(60))
                }
            }
        }
        // Wait only for window placement, never repeat an action. The exact
        // reviewed AX object must still own the live on-screen window.
        for attempt in 0..<24 {
            try check(epoch,scope.target,front:true)
            let view=try await driver.inspect(scope.target,mode:.foreground) {
                try self.check(epoch,scope.target,front:true)
            }
            try check(epoch,scope.target,front:true)
            guard scope.view.sameWindow(view) else {throw DesktopError.stale}
            do {
                let id=try identify(scope.target,view,true)
                guard id != 0,scope.id==0 || id==scope.id else {throw DesktopError.stale}
                pin=(scope.target,scope.view,id)
                return view
            }catch is LiveWindowIdentity.Offstage {
                if attempt==23 {throw DesktopError("The reviewed window did not come on screen.")}
                try await Task.sleep(for:.milliseconds(60))
            }
        }
        throw DesktopError.stale
    }

    /// Only the host's approved run may call activate, inspect or perform.
    func activate() async throws {
        try await withPin { scope,epoch in
            _ = try await foreground(scope,epoch:epoch)
        }
    }

    func inspect() async throws -> [String:Any] {
        try await withPin { scope,epoch in
            let view=try await checkedView(scope,epoch:epoch,front:true)
            return report(scope,view,labels:true)
        }
    }

    // Identifying an eligible system app grants no authority to operate it.
    private var systemRole:NumericRole? {
        guard let scope=pin else {return nil}
        switch (scope.target.bundle,applicationPath(scope.target)) {
        case ("com.apple.calculator","/System/Applications/Calculator.app"):
            return .calculator
        case ("com.apple.TextEdit","/System/Applications/TextEdit.app"):
            return .editor
        default:return nil
        }
    }

    var discoveryRole:String? {systemRole?.rawValue}

    func numericRole() throws -> String {
        guard !busy,let scope=pin else {throw DesktopError.stale}
        try check(generation,scope.target,front:false)
        guard let role=systemRole else {
            cancel()
            throw DesktopError("Choose the system Calculator and TextEdit for this task.")
        }
        numericScope=role
        return role.rawValue
    }

    private static let arithmetic:[String:String] = [
        "0":"0","1":"1","2":"2","3":"3","4":"4","5":"5","6":"6","7":"7","8":"8","9":"9",
        "+":"Add","-":"Subtract","*":"Multiply","/":"Divide","=":"Equals"
    ]

    // Vision often omits a single zero. Read only the non-button elements
    // of the pinned system Calculator so the keypad can never prove zero.
    // No AX text from that window is returned to the model or transcript.
    static func isZeroDisplay(_ labels:[String])->Bool {
        let clean=labels.map{$0.trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{200e}\u{200f}")))}
        let numeric=clean.filter{$0.contains(where:{$0.isNumber})}
        return numeric==["0"]
    }

    static func displayIsClear(_ window:AXUIElement,check:() throws -> Void) async throws -> Bool {
        var nodes=[window],labels=[String]()
        func attribute(_ item:AXUIElement,_ key:String)->CFTypeRef? {
            var value:CFTypeRef?
            return AXUIElementCopyAttributeValue(item,key as CFString,&value) == .success ? value:nil
        }
        for index in 0..<120 {
            guard let item=nodes.popLast() else {break}
            if index%8==0 {await Task.yield(); try check()}
            guard let role=attribute(item,kAXRoleAttribute) as? String else {throw DesktopError.stale}
            if role==kAXButtonRole {continue}
            for key in [kAXValueAttribute,kAXDescriptionAttribute] {
                if let value=attribute(item,key) as? String {labels.append(value)}
            }
            nodes += attribute(item,kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        try check()
        return nodes.isEmpty && isZeroDisplay(labels)
    }

    func verifyInitialZero() async throws {
        try await withPin { scope,epoch in
            guard numericScope == .calculator else {throw DesktopError.invalid}
            let view=try await checkedView(scope,epoch:epoch,front:true)
            guard CFGetTypeID(view.window)==AXUIElementGetTypeID() else {throw DesktopError.stale}
            let clear=try await Self.displayIsClear(view.window as! AXUIElement) {
                try self.check(epoch,scope.target,front:true)
            }
            guard clear else {throw DesktopError("Calculator must show zero. No arithmetic was entered.")}
            _=try await checkedView(scope,epoch:epoch,front:true)
        }
    }

    func arithmeticLabels() async throws -> [String:String] {
        try await withPin { scope,epoch in
            guard numericScope == .calculator else {throw DesktopError.invalid}
            let view=try await checkedView(scope,epoch:epoch,front:true)
            guard !scope.view.truncated,!view.truncated else {throw DesktopError.stale}
            var labels=[String:String]()
            for (key,label) in Self.arithmetic {
                guard let original=try? control(label,in:scope.view),
                      let button=try? control(label,in:view),
                      button.role==kAXButtonRole,original.sameIdentity(button),
                      original.actions.contains("press"),button.actions.contains("press") else {continue}
                labels[key]=label
            }
            guard !labels.isEmpty else {throw DesktopError("No supported arithmetic keys are visible.")}
            numericLabels=Set(labels.values)
            return labels
        }
    }

    private func emptyEditor(in view:DesktopView,scope:Pin) throws -> DesktopControl {
        let fields=view.controls.filter{$0.role==kAXTextAreaRole}
        guard !inserted,fields.count==1,let field=fields.first,field.focused,field.actions.contains("type"),
              scope.view.controls.filter({$0.role==kAXTextAreaRole}).count==1,
              try control(field.label,in:scope.view).sameIdentity(field),
              try control(field.label,in:view).sameIdentity(field),emptyArea(field) else {
            throw DesktopError("Select one blank, focused and writable TextEdit document.")
        }
        return field
    }

    func emptyEditorLabel() async throws -> String {
        try await withPin { scope,epoch in
            guard numericScope == .editor else {throw DesktopError.invalid}
            let view=try await checkedView(scope,epoch:epoch,front:true)
            let field=try emptyEditor(in:view,scope:scope)
            try check(epoch,scope.target,front:true)
            numericLabels=[field.label]
            return field.label
        }
    }

    private func control(_ label:String, in view:DesktopView) throws -> DesktopControl {
        let matches = view.controls.filter { $0.label == label }
        guard !view.truncated else {throw DesktopError("The window inspection was incomplete. Choose a simpler window.")}
        guard !matches.isEmpty else {throw DesktopError("No visible control matches “"+label+"”. Check the label and window.")}
        guard matches.count == 1, let node=matches.first, Self.allowed(node) else {
            throw DesktopError("The requested control is ambiguous or restricted.")
        }
        return node
    }

    private func dispatch(_ command:DesktopCommand, to node:DesktopControl, in view:DesktopView,
                          scope:Pin,epoch:UInt64) throws {
        guard DesktopMode.foreground.allows(command.op,on:node) else {throw DesktopError.stale}
        try check(epoch,scope.target,front:true)
        guard try identify(scope.target,view,true)==scope.id else {throw DesktopError.stale}
        // The native driver repeats the hit test, window, metadata and ownership
        // checks on the concrete handle immediately before the AX request.
        try driver.validate(command,node:node,view:view,target:scope.target,mode:.foreground)
        try check(epoch,scope.target,front:true)
        if workspaceMode && command.op=="type" {
            guard emptyArea(node) else {throw DesktopError("The reviewed field is no longer empty.")}
            try check(epoch,scope.target,front:true)
        }
        if numericScope == .editor {
            // Recheck after hit testing, immediately before the only write.
            guard try emptyEditor(in:view,scope:scope).sameIdentity(node) else {throw DesktopError.stale}
            try check(epoch,scope.target,front:true)
            inserted=true
        }
        try driver.apply(command,to:node,target:scope.target,mode:.foreground)
    }

    private func afterFocus(_ node:DesktopControl,scope:Pin,epoch:UInt64) async throws -> DesktopView {
        for attempt in 0..<4 {
            try await Task.sleep(for:.milliseconds(attempt==0 ? 20 : 35))
            let view=try await checkedView(scope,epoch:epoch,front:true)
            let candidate=try control(node.label,in:view)
            guard candidate.sameIdentity(node) else {throw DesktopError.stale}
            if candidate.focused {return view}
        }
        throw DesktopError("The selected field did not gain focus. Nothing was typed.")
    }

    func perform(_ args:[String:Any]) async throws -> [String:Any] {
        try await withPin { scope,epoch in
            let start=ProcessInfo.processInfo.systemUptime
            guard let label=args["label"] as? String, DesktopPolicy.label(label)==label,
                  args["ref"]==nil, let op=args["op"] as? String, DesktopCommand.operations.contains(op)
            else {throw DesktopError.invalid}
            var raw=args
            raw.removeValue(forKey:"label")
            // A private synthetic reference is used solely to reuse native
            // payload validation. Routing always uses the approved exact label.
            raw["ref"]="e1"
            let command=try DesktopCommand(raw)
            if let numericScope {
                guard numericLabels.contains(label) else {throw DesktopError.invalid}
                switch numericScope {
                case .calculator:
                    guard op=="press" else {throw DesktopError.invalid}
                case .editor:
                    guard op=="type",!inserted,let value=command.text,(2...3).contains(value.utf8.count),
                          value.utf8.allSatisfy({(48...57).contains($0)}) else {throw DesktopError.invalid}
                }
            }
            // Only activate() may switch applications for the coordinator.
            // Loss of foreground during a run must stop before any mutation.
            let expected=try control(label,in:scope.view)
            var view=try await checkedView(scope,epoch:epoch,front:true)
            var node=try control(label,in:view)
            guard expected.sameIdentity(node) else {throw DesktopError.stale}
            if numericScope == .editor && !node.focused {throw DesktopError.stale}
            if op=="focus" && node.focused && DesktopPolicy.fieldRoles.contains(node.role) {
                return ["op":op,"mode":"foreground","executed":false,"accepted":true,
                        "scopeVerified":true,"focusVerified":true,"autoFocused":false,
                        "note":"The selected field already had focus.","windowID":scope.id,
                        "elapsedMS":Int((ProcessInfo.processInfo.systemUptime-start)*1000)]
            }
            var focused=false
            if op=="type" && !node.focused {
                guard DesktopPolicy.fieldRoles.contains(node.role) else {throw DesktopError.stale}
                let focus=try DesktopCommand(["op":"focus","ref":"e1"])
                try dispatch(focus,to:node,in:view,scope:scope,epoch:epoch)
                view=try await afterFocus(node,scope:scope,epoch:epoch)
                node=try control(label,in:view)
                focused=true
            }
            if op=="type" && !node.focused {throw DesktopError.stale}
            try dispatch(command,to:node,in:view,scope:scope,epoch:epoch)
            if op=="focus" {
                _ = try await afterFocus(node,scope:scope,epoch:epoch)
            } else {
                try await Task.sleep(for:.milliseconds(25))
                let after=try await checkedView(scope,epoch:epoch,front:true)
                if op=="type" {
                    let field=try control(label,in:after)
                    guard field.sameIdentity(node),field.focused else {throw DesktopError.stale}
                }
            }
            let evidence = op=="focus" ? "Field focus confirmed." :
                op=="type" ? "Insertion accepted. Field focus confirmed. Contents remain private." :
                "Action accepted. Foreground app and window rechecked. Verify the visible effect."
            return ["op":op,"mode":"foreground","executed":true,"accepted":true,"scopeVerified":true,
                    "focusVerified":op=="type" || op=="focus","autoFocused":focused,"note":evidence,
                    "windowID":scope.id,"elapsedMS":Int((ProcessInfo.processInfo.systemUptime-start)*1000)]
        }
    }
}

/// AX supplies no public WindowServer ID for every application. Match the
/// concrete AX bounds to one unique owner window or decline to bind. Stage
/// Manager may park an inactive window offscreen. Its ID can only be pinned
/// for review. Activation and every action require the same ID onscreen.
enum LiveWindowIdentity {
    struct Offstage:LocalizedError {var errorDescription:String? {"The reviewed window is not on screen."}}
    static func match(_ rows:[[String:Any]],pid:Int32,bounds:CGRect,requireOnScreen:Bool=true) throws -> UInt32 {
        let matching:[UInt32] = rows.compactMap { row in
            guard row[kCGWindowOwnerPID as String] as? Int32 == pid,
                  row[kCGWindowLayer as String] as? Int==0,
                  !requireOnScreen || row[kCGWindowIsOnscreen as String] as? Bool==true,
                  (row[kCGWindowAlpha as String] as? Double ?? 0)>0,
                  let dictionary=row[kCGWindowBounds as String] as? NSDictionary,
                  let frame=CGRect(dictionaryRepresentation:dictionary),frame==bounds,
                  let id=row[kCGWindowNumber as String] as? UInt32,id>0 else {return nil}
            return id
        }
        if matching.isEmpty {throw Offstage()}
        guard matching.count==1,let id=matching.first else {
            throw DesktopError("Could not uniquely match the selected window. Separate overlapping windows and try again.")
        }
        return id
    }

    static func resolve(_ target:DesktopTarget,_ view:DesktopView,requireOnScreen:Bool) throws -> UInt32 {
        guard CFGetTypeID(view.window)==AXUIElementGetTypeID() else {throw DesktopError.stale}
        let window=view.window as! AXUIElement
        var owner:pid_t=0,values:CFArray?
        guard AXUIElementGetPid(window,&owner) == .success,owner==target.pid,
              AXUIElementCopyMultipleAttributeValues(window,[kAXPositionAttribute,kAXSizeAttribute] as CFArray,[],&values) == .success,
              let geometry=values as? [Any], geometry.count==2,
              geometry.allSatisfy({CFGetTypeID($0 as CFTypeRef)==AXValueGetTypeID()}) else {throw DesktopError.stale}
        var origin=CGPoint.zero,size=CGSize.zero
        let options:CGWindowListOption = requireOnScreen ? [.optionOnScreenOnly,.excludeDesktopElements] : [.optionAll,.excludeDesktopElements]
        guard AXValueGetValue(geometry[0] as! AXValue,.cgPoint,&origin),
              AXValueGetValue(geometry[1] as! AXValue,.cgSize,&size),
              origin.x.isFinite,origin.y.isFinite,size.width>0,size.height>0,
              let rows=CGWindowListCopyWindowInfo(options,kCGNullWindowID) as? [[String:Any]]
        else {throw DesktopError.stale}
        return try match(rows,pid:target.pid,bounds:CGRect(origin:origin,size:size),requireOnScreen:requireOnScreen)
    }
}
