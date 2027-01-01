import AppKit

/// A local, nonactivating monitor. Screen pixels never cross the JS bridge.
@MainActor final class LiveMonitor:NSObject {
    private let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:336,height:300),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    private let preview=NSImageView()
    private let title=NSTextField(labelWithString:"Starting live run")
    private let operation=NSTextField(labelWithString:"Checking windows…")
    private let counter=NSTextField(labelWithString:"Live")
    private let expand=NSButton()
    private let toggle=NSButton()
    private let stopButton=NSButton()
    private let bar=NSProgressIndicator()
    private let onStop:()->Void
    private let onPause:()->Void
    private var expanded=false
    private var paused=false
    private var closed=false
    private var status:(title:String,action:String)?
    init(stop:@escaping ()->Void,pause:@escaping ()->Void) {
        onStop=stop;onPause=pause
        super.init()
        panel.isReleasedWhenClosed=false
        panel.title="Live computer use"
        panel.level = .floating
        panel.becomesKeyOnlyIfNeeded=true
        panel.hidesOnDeactivate=false
        panel.isMovableByWindowBackground=true
        panel.isExcludedFromWindowsMenu=true
        panel.collectionBehavior=[.transient,.fullScreenAuxiliary,.canJoinAllSpaces]
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow=true
        panel.sharingType = .none
        let body=NSVisualEffectView(frame:panel.frame)
        body.material = .hudWindow
        body.state = .active
        body.wantsLayer=true
        body.layer?.cornerRadius=16
        body.layer?.masksToBounds=true
        panel.contentView=body
        for view in [title,expand,operation,preview,bar,counter,toggle,stopButton] as [NSView] {body.addSubview(view)}
        for label in [title,operation,counter] {
            label.lineBreakMode = .byTruncatingTail;label.maximumNumberOfLines=1
            label.font = .systemFont(ofSize:13,weight:.medium)
        }
        title.font = .systemFont(ofSize:14,weight:.semibold)
        counter.textColor = .secondaryLabelColor
        counter.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        counter.setAccessibilityElement(false)
        operation.textColor = .secondaryLabelColor
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.wantsLayer=true
        preview.layer?.backgroundColor=NSColor.black.withAlphaComponent(0.32).cgColor
        preview.layer?.cornerRadius=8
        preview.layer?.masksToBounds=true
        preview.setAccessibilityLabel("Live preview of selected window")
        bar.isIndeterminate=false;bar.style = .bar;bar.minValue=0;bar.maxValue=1
        bar.setAccessibilityLabel("Live run progress")
        for button in [expand,toggle,stopButton] {
            button.bezelStyle = .rounded
            button.target=self
        }
        expand.action=#selector(expandPressed)
        toggle.title="Pause";toggle.action=#selector(togglePressed)
        toggle.setAccessibilityLabel("Pause live run")
        stopButton.title="Stop";stopButton.action=#selector(stopPressed)
        stopButton.bezelColor = .systemRed
        stopButton.setAccessibilityLabel("Stop live run")
        panel.initialFirstResponder=expand
        expand.nextKeyView=toggle;toggle.nextKeyView=stopButton;stopButton.nextKeyView=expand
        layout(initial:true)
        NotificationCenter.default.addObserver(self,selector:#selector(displaysChanged),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        panel.orderFrontRegardless()
    }
    // Resize the existing nonactivating panel around its dragged top-right corner.
    // Never change the target window, its focus or the capture resolution.
    private func layout(initial:Bool=false){
        let screen=initial ? NSScreen.main : (panel.screen ?? NSScreen.main)
        let bounds=screen?.visibleFrame.insetBy(dx:16,dy:16) ?? panel.frame
        let w=min(expanded ? 832 : 336,bounds.width)
        let h=min(expanded ? 608 : 300,bounds.height)
        let anchor=initial ? bounds : panel.frame
        let x=max(bounds.minX,min(anchor.maxX,bounds.maxX)-w)
        let y=max(bounds.minY,min(anchor.maxY,bounds.maxY)-h)
        panel.setFrame(NSRect(x:x,y:y,width:w,height:h),display:false)
        title.frame=NSRect(x:16,y:h-36,width:w-136,height:20)
        expand.frame=NSRect(x:w-112,y:h-44,width:96,height:36)
        operation.frame=NSRect(x:16,y:h-60,width:w-32,height:20)
        preview.frame=NSRect(x:16,y:68,width:w-32,height:max(0,h-136))
        bar.frame=NSRect(x:16,y:52,width:w-32,height:8)
        counter.frame=NSRect(x:16,y:16,width:max(0,w-232),height:24)
        toggle.frame=NSRect(x:w-208,y:8,width:96,height:36)
        stopButton.frame=NSRect(x:w-104,y:8,width:88,height:36)
        expand.title=expanded ? "Collapse" : "Expand"
        expand.toolTip=expand.title+" live preview"
        expand.setAccessibilityLabel(expand.toolTip)
        expand.setAccessibilityExpanded(expanded)
        panel.contentView?.needsDisplay=true
    }
    @objc private func displaysChanged(_ notification:Notification){layout()}
    @objc private func expandPressed(){
        guard !closed else {return}
        expanded.toggle()
        layout()
    }
    private func restoreStatus(){
        guard !closed,!paused,let status else {return}
        title.stringValue=status.title
        title.toolTip=status.title
        operation.stringValue=status.action
        operation.toolTip=status.action
    }
    func step(_ number:Int,total:Int,name:String,action:String){
        guard !closed else {return}
        status=("\(number) of \(total)   ·   "+name,action)
        restoreStatus()
        bar.doubleValue=Double(number)/Double(total)
    }
    func workspace(name:String,action:String,verified:Int,total:Int) {
        guard !closed else {return}
        status=("Workspace · "+name,action)
        restoreStatus()
        bar.doubleValue=Double(verified)/Double(max(1,total))
    }
    func adaptive(name:String,action:String,verified:Int,open:Bool=false) {
        guard !closed else {return}
        status=((open ? "Open objective · " : "Adaptive · ")+name,action)
        restoreStatus()
        bar.doubleValue=Double(verified)/3.0
    }
    func pause(_ yes:Bool){
        guard !closed else {return}
        paused=yes
        toggle.title=yes ? "Resume":"Pause"
        toggle.setAccessibilityLabel(toggle.title+" live run")
        if yes {clear()}
        else {counter.stringValue="Resuming";restoreStatus()}
    }
    func frame(_ image:CGImage,count:Int){
        guard !closed,!paused else {return}
        if preview.image==nil {restoreStatus()}
        preview.image=NSImage(cgImage:image,size:.zero)
        counter.stringValue="Live · Frame \(count)"
    }
    func clear(){
        preview.image=nil
        title.stringValue=paused ? "Live run paused" : "Waiting for preview…"
        title.toolTip=nil
        operation.stringValue=""
        operation.toolTip=nil
        counter.stringValue=paused ? "Paused" : "Waiting"
    }
    #if LIVE_QA || LIVE_CONTROL_TESTS || READING_QA
    func toggleExpansionForTesting(){expand.performClick(nil)}
    func evidenceImage() -> CGImage? {
        guard preview.image != nil,let view=panel.contentView,
              let pixels=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {return nil}
        view.cacheDisplay(in:view.bounds,to:pixels)
        return pixels.cgImage
    }
    #endif
    func close(){
        guard !closed else {return}
        closed=true
        NotificationCenter.default.removeObserver(self)
        status=nil
        clear();panel.orderOut(nil);panel.close()
    }
    @objc private func togglePressed(){onPause()}
    @objc private func stopPressed(){onStop()}
}
