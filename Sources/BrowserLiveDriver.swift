import AppKit
import WebKit

/// Local execution on one reviewed tab. The routine owner approves a sequence
/// or a bounded set of choices. It owns timing and any frame retention.
@MainActor final class LiveBrowser {
    // The browser delegate consults this only for the tab under review. Weak
    // references avoid retaining either a closed tab or its routine owner.
    private static let owners=NSMapTable<WKWebView,LiveBrowser>.weakToWeakObjects()
    private let browser: ReflectBrowser
    private let view: WKWebView
    private let generation: Int
    private let address: URL
    private let session=UUID().uuidString
    private var cancelled=false
    private var acting=false
    // nil is a fixed review. Once adaptive inspection begins, only one
    // exact button from the latest observation can be pressed.
    private var offered:[String]?
    // Only discovered actions have a spatial binding. Other modes continue
    // to enforce their original label and document constraints.
    var reviewedFrames=[String:CGRect]()
    var workspaceIdentity:String {
        (view.configuration.websiteDataStore.isPersistent ? "saved|" : "private|") + address.absoluteString
    }
    let origin: String
    let title: String

    private struct Failure: LocalizedError {
        let errorDescription:String?
        init(_ description:String){errorDescription=description}
    }

    init(_ browser:ReflectBrowser) throws {
        let view=browser.actionView
        guard let address=view.url else {throw Failure("Open a page in Browser first.")}
        // Validate the same HTTPS/loopback policy as the regular browser tool.
        _=try browser.reviewAction(["op":"observe"])
        guard let host=address.host, let scheme=address.scheme else {throw Failure("No active web address.")}
        self.browser=browser
        self.view=view
        self.address=address
        generation=browser.actionGeneration
        origin=scheme.lowercased()+"://"+host.lowercased()+(address.port.map{":\($0)"} ?? "")
        let name=(view.title ?? "").components(separatedBy:.controlCharacters.union(.newlines)).joined(separator:" ")
            .trimmingCharacters(in:.whitespacesAndNewlines)
        title=name.isEmpty ? host : String(name.prefix(120))
        try validate()
        if let prior=Self.owners.object(forKey:view) {
            if (try? prior.validate()) != nil {throw Failure("A routine is already reviewing this tab.")}
        }
        Self.owners.setObject(self,forKey:view)
    }

    static func vetoNavigation(_ view:WKWebView, action:WKNavigationAction) -> Bool {
        guard action.targetFrame?.isMainFrame != false || action.shouldPerformDownload,
              let owner=owners.object(forKey:view) else {return false}
        if owner.generation != owner.browser.actionGeneration || owner.browser.actionView !== view {
            owner.cancel()
            return false
        }
        owner.cancel()
        return true
    }

    func validate() throws {
        try Task.checkCancellation()
        guard !cancelled, !browser.actionClosed, view===browser.actionView,
              browser.actionGeneration==generation, view.url==address, !view.isLoading,
              let window=view.window, window.isVisible, !window.isMiniaturized,
              !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty else {
            cancel()
            throw Failure("The reviewed browser tab changed, stopped or was hidden. Start a new routine.")
        }
    }

    func uses(_ candidate:ReflectBrowser)->Bool {browser===candidate}
    func finish() { cancel() }

    func cancel() {
        guard !cancelled else {return}
        cancelled=true
        if Self.owners.object(forKey:view) === self {Self.owners.removeObject(forKey:view)}
        if acting && browser.actionGeneration==generation && view===browser.actionView {
            browser.actionState.invalidate()
        }
    }

    func frame() async throws -> CGImage {
        try validate()
        let size=view.bounds.size
        let configuration=WKSnapshotConfiguration()
        configuration.afterScreenUpdates=false
        let ratio=min(1,850/max(size.width,size.height))
        configuration.snapshotWidth=NSNumber(value:Double(max(1,floor(size.width*ratio))))
        let snapshot=try await view.takeSnapshot(configuration:configuration)
        try validate()
        guard let image=snapshot.cgImage(forProposedRect:nil,context:nil,hints:nil)
        else {throw Failure("No image was available for this browser page.")}
        // WebKit uses points. A Retina snapshot can still exceed the pixel cap.
        let largest=max(image.width,image.height)
        if largest<=850 {return image}
        let w=max(1,image.width*850/largest),h=max(1,image.height*850/largest)
        guard let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        else {throw Failure("Could not allocate the browser preview.")}
        context.interpolationQuality = .medium
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        guard let scaled=context.makeImage() else {throw Failure("Could not scale the browser preview.")}
        return scaled
    }

    /// Use the same visibility, hit-test and sensitivity checks as quick
    /// commands. Page excerpts and field contents stay out of the choice list.
    func buttonLabels() async throws -> [String] {
        try validate()
        guard !acting else {throw Failure("Wait for the previous browser action.")}
        acting=true
        offered=[]
        defer {acting=false}
        let snapshot=try await browser.interact(["op":"observe"])
        try validate()
        guard let page=snapshot["page"] as? String,
              let controls=snapshot["controls"] as? [[String:Any]] else {
            throw Failure("Could not inspect the current page.")
        }
        // A truncated control list cannot establish uniqueness. Count
        // competing links and other clickable controls before filtering.
        guard controls.count<48 else {return []}
        let clicks=controls.filter{($0["ops"] as? [String])?.contains("click")==true}
        let candidates=clicks.compactMap{ row -> String? in
            guard row["role"] as? String=="button", row["destination"]==nil,
                  let label=row["label"] as? String, Self.plainLabel(label),
                  clicks.filter({($0["label"] as? String)?.caseInsensitiveCompare(label) == .orderedSame}).count==1
            else {return nil}
            return row["ref"] as? String
        }
        let value=try await view.callAsyncJavaScript(Self.bind,
            arguments:["ref":candidates,"page":page,"session":session,"adaptive":true],in:nil,contentWorld:.defaultClient)
        try validate()
        guard let labels=value as? [String],labels.count<=8 else {
            throw Failure("Browser choices changed during inspection.")
        }
        offered=labels
        return labels
    }

    /// Query only the already vetted control handles in WebKit's isolated
    /// world. No page-supplied selector or coordinate is ever dispatched.
    func discoveryButtons()async throws -> [(String,CGRect)] {
        let labels=try await buttonLabels()
        guard !labels.isEmpty else {return []}
        let raw=try await view.callAsyncJavaScript("""
            const state=window.__forgeLive
            if(!state||state.id!==session||!innerWidth||!innerHeight)return []
            return labels.map(label=>{
              const el=state.refs.get('button '+label.toLowerCase())
              if(!el?.isConnected)return []
              const r=el.getBoundingClientRect()
              return [r.x/innerWidth,r.y/innerHeight,r.width/innerWidth,r.height/innerHeight]
            })
            """,arguments:["session":session,"labels":labels],in:nil,contentWorld:.defaultClient)
        try validate()
        guard let rows=raw as? [[Double]],rows.count==labels.count else {
            throw Failure("The visible controls changed. Inspect the tab again.")
        }
        return try zip(labels,rows).map { label,values in
            guard values.count==4,values.allSatisfy(\.isFinite) else {throw Failure("A button moved during inspection.")}
            return (label,CGRect(x:values[0],y:values[1],width:values[2],height:values[3]))
        }
    }

    private static func plainLabel(_ label:String)->Bool {
        guard label.range(of:#"^[\p{L}\p{N}][\p{L}\p{M}\p{N} .'\u2019()\-]{0,59}$"#,options:.regularExpression) != nil else {return false}
        let action=#"(?i)\b(send|submit|delete|remove|erase|transfer|purchase|buy|subscribe|checkout|order now|authorize|install|allow|pay|publish|post|share|approve|confirm|unlock|grant|sign in|log in|password|token|secret|payment|card|security|authentication|otp|passcode|verification)\b"#
        return label.range(of:action,options:.regularExpression)==nil
    }

    func perform(_ step:[String:Any],ifStatus:String?=nil) async throws -> String {
        try validate()
        guard !acting else {throw Failure("Wait for the previous browser action.")}
        guard let op=step["op"] as? String else {throw Failure("Missing browser action.")}
        let keys=Set(step.keys)
        switch op {
        case "type","focus","press":
            guard keys==(op=="type" ? ["op","label","text"] : ["op","label"]),
                  let label=step["label"] as? String, !label.isEmpty, label.count<=140,
                  label.rangeOfCharacter(from:.controlCharacters.union(.newlines))==nil
            else {throw Failure("Use the exact visible label for the requested control.")}
        case "scrollUp","scrollDown":
            guard keys==["op"] else {throw Failure("Scroll applies to the page.")}
        default:throw Failure("Unsupported live browser action.")
        }
        let adaptive=offered != nil
        if let labels=offered {
            offered=[]
            guard op=="press",let label=step["label"] as? String,labels.contains(label) else {
                throw Failure("Choose one button from the current browser observation.")
            }
        }
        acting=true
        defer {acting=false}
        let request=try await browser.quickRequest([step])
        try validate()
        guard let commands=request["steps"] as? [[String:Any]], commands.count==1,
              let token=request["page"] as? String else {throw Failure("The page did not return a current control.")}
        if let ref=commands[0]["ref"] as? String {
            // Match the observed element by identity across repeated uses.
            // The browser's own dispatcher rechecks label, value and visibility
            // again immediately before focusing, typing or clicking.
            var args:[String:Any]=["ref":ref,"page":token,"session":session,"adaptive":adaptive,"fallback":ifStatus != nil]
            if !reviewedFrames.isEmpty {
                guard let label=step["label"] as? String,let rect=reviewedFrames[label] else {
                    throw Failure("This button was outside the inspection.")
                }
                args["reviewed"]=[rect.minX,rect.minY,rect.width,rect.height]
            }
            let permitted=try await view.callAsyncJavaScript(Self.bind,
                arguments:args,in:nil,contentWorld:.defaultClient)
            try validate()
            guard permitted as? Bool==true else {
                throw Failure("The target changed, is a link or could submit a form. Review the page manually.")
            }
        } else if adaptive {throw Failure("The selected browser button is unavailable.")}
        if let ifStatus {
            guard op=="press",commands[0]["ref"] != nil,try await contains(ifStatus,exact:true) else {
                throw Failure("The browser status changed before the fallback. No further action was sent.")
            }
        }
        let result=try await browser.interact(request)
        try validate()
        guard result["completed"] as? Int==1,
              let rows=result["results"] as? [[String:Any]],let row=rows.first else {
            throw Failure("The browser action could not be verified.")
        }
        switch op {
        case "type" where row["filled"] as? Bool==true: return "Field updated"
        case "focus" where row["focused"] as? Bool==true: return "Control focused"
        case "press" where row["dispatched"] as? Bool==true:
            // Allow WebKit's navigation delegate to run before another action.
            try await Task.sleep(for:.milliseconds(45))
            try validate()
            return "Click dispatched"
        case "scrollUp","scrollDown":
            return row["scrolled"] as? Bool==true ? "Page scrolled" : "At page boundary"
        default:throw Failure("No confirmation for the browser action.")
        }
    }

    func contains(_ literal:String,exact:Bool=false) async throws -> Bool {
        try validate()
        guard !literal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              literal.utf8.count<=1000 else {throw Failure("Use a short, visible phrase for verification.")}
        let value=try await view.callAsyncJavaScript(Self.verify,arguments:["literal":literal,"exact":exact],in:nil,contentWorld:.defaultClient)
        try validate()
        guard let match=value as? Bool else {throw Failure("Could not verify the visible browser text.")}
        return match
    }

    private static let bind = #"""
    const seen=window.__forgeControlSession;
    if(!seen||seen.doc!==document||seen.page!==page||seen.url!==location.href)return false;
    if(!window.__forgeLive || window.__forgeLive.id!==session)
      window.__forgeLive={id:session,refs:new Map(),nodes:new WeakMap(),signatures:new Map()};
    const {refs,nodes,signatures}=window.__forgeLive;
    const listing=Array.isArray(ref);
    if(adaptive && (seen.map.size>=48 || document.querySelectorAll('a[href],button,input,textarea,[role=button]').length>1500))return listing?[]:false;
    function pin(match){
      if(!match||!match.el.isConnected||match.control.destination||match.el.closest('a[href]'))return false;
      const {el,control,signature}=match;
      if(!listing && typeof reviewed!=='undefined'){
        const r=el.getBoundingClientRect()
        const live=[r.x/innerWidth,r.y/innerHeight,r.width/innerWidth,r.height/innerHeight]
        if(live.some((n,i)=>!Number.isFinite(n)||Math.abs(n-reviewed[i])>0.002))return false
      }
      const key=control.role+' '+control.label.toLowerCase();
      if((refs.has(key)&&refs.get(key)!==el)||(nodes.has(el)&&nodes.get(el)!==key))return false;
      if(adaptive || (typeof fallback==="boolean" && fallback)){
        const native=el.localName==='button'&&(!el.hasAttribute('type')||el.type==='button');
        const input=el.localName==='input'&&el.type==='button';
        if((!native&&!input)||el.form||el.closest('form,[role=link],[download],[formaction],[form],[popovertarget],[commandfor]')||
           el.matches('[role]:not([role=button]),:disabled')||el.querySelector('a[href],[role=link]'))return false;
        const text=(input?el.value:el.innerText).trim().replace(/\s+/g,' ');
        if(text!==control.label)return false;
        if(listing&&!signatures.has(key))signatures.set(key,signature);
        if(adaptive&&(signatures.get(key)!==signature||(!listing&&refs.get(key)!==el)))return false;
      }
      refs.set(key,el);
      nodes.set(el,key);
      return true;
    }
    if(!listing)return pin(seen.map.get(ref));
    const labels=[];
    for(const id of ref){
      const match=seen.map.get(id);
      if(pin(match))labels.push(match.control.label);
      if(labels.length===8)break;
    }
    return labels;
    """#

    // Native code receives one Boolean, never field contents or the page text.
    private static let verify = #"""
    if(!document.body)return false;
    const clean=s=>s.toLowerCase().replace(/\s+/g,' ').trim();
    const wanted=clean(literal);
    if(!wanted)return false;
    const nodes=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
    const range=document.createRange();
    let text='';
    for(let n=0;n<8000&&text.length<16000&&nodes.nextNode();n++){
      const node=nodes.currentNode, el=node.parentElement;
      if(!el||!node.data.trim()||el.closest('script,style,noscript,template,input,textarea,select,[contenteditable],[role=textbox],[hidden],[aria-hidden=true],[inert]'))continue;
      if(!el.checkVisibility({opacityProperty:true,visibilityProperty:true,checkOpacity:true,checkVisibilityCSS:true}))continue;
      range.selectNodeContents(node);
      const visible=Array.from(range.getClientRects()).some(r=>{
        const left=Math.max(r.left,0),top=Math.max(r.top,0);
        const right=Math.min(r.right,innerWidth),bottom=Math.min(r.bottom,innerHeight);
        return left<right&&top<bottom&&el.contains(document.elementFromPoint((left+right)/2,(top+bottom)/2));
      });
      if(exact&&visible&&clean(node.data)===wanted)return true;
      if(visible)text+=' '+node.data.slice(0,16000-text.length);
    }
    return !exact&&clean(text).includes(wanted);
    """#
}
