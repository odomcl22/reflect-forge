import AppKit
import WebKit

// Isolated WebKit inspection of the actual Forge UI. No profiles, workspaces,
// models, web destinations, global input events or desktop captures.
@main @MainActor struct SeasonQA {
    private struct Failure:LocalizedError {
        let reason:String
        init(_ reason:String){ self.reason=reason }
        var errorDescription:String? { reason }
    }

    @MainActor private final class Session:NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        let entry:URL
        var state=[String:Any]()
        var failures=[String]()
        var loads=0
        var searches=0,conditions=0
        // Synthetic weather for a public city. Reject extra fields so a chat
        // draft or a project identifier cannot silently travel with the query.
        static let city="Toronto, Ontario, Canada"
        static let latitude=43.7,longitude = -79.42
        init(_ entry:URL){self.entry=entry}
        func userContentController(_ controller:WKUserContentController, didReceive message:WKScriptMessage,
                                   replyHandler reply:@escaping (Any?,String?)->Void) {
            let body=message.body as? [String:Any] ?? [:]
            switch body["op"] as? String {
            case "load":
                loads+=1
                reply(["projects":[String](),"state":state],nil)
            case "switch" where (body["path"] as? String)=="":
                reply(NSNull(),nil)
            case "appearance":
                reply(true,nil)
            case "save":
                state=body["state"] as? [String:Any] ?? [:]
                reply(true,nil)
            case "weatherSearch":
                guard Set(body.keys)==["op","query"],body["query"] as? String=="Toronto" else {
                    failures.append("Unexpected city search");reply(nil,"Invalid fixture request");return
                }
                searches+=1
                reply([["name":Self.city,"latitude":Self.latitude,"longitude":Self.longitude],
                       ["name":"Toronto, Ohio, United States","latitude":40.46,"longitude":-80.60]],nil)
            case "weatherCurrent":
                guard Set(body.keys)==["op","latitude","longitude"],
                      body["latitude"] as? Double==Self.latitude,body["longitude"] as? Double==Self.longitude else {
                    failures.append("Unexpected forecast request");reply(nil,"Invalid fixture location");return
                }
                conditions+=1
                reply(["code":63,"wind":14,"gust":21,"precipitation":1.2,"snowfall":0,
                       "temperature":8,"time":Int(Date().timeIntervalSince1970)],nil)
            case "weatherCancel":
                reply(true,nil)
            default:
                let op=body["op"] as? String ?? "missing"
                failures.append(op)
                reply(nil,"Season QA is offline")
            }
        }
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            if action.request.url?.standardizedFileURL==entry.standardizedFileURL {
                decisionHandler(.allow)
            } else {
                failures.append("navigation")
                decisionHandler(.cancel)
            }
        }
    }

    static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run();exit(0) }
            catch {print("FAIL",error.localizedDescription);exit(1)}
        }
        app.run()
    }

    private static func run() async throws {
        let output=URL(fileURLWithPath:"build/season",isDirectory:true)
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let ui=URL(fileURLWithPath:"UI",isDirectory:true)
        let session=Session(ui.appendingPathComponent("index.html"))
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addScriptMessageHandler(session,contentWorld:.page,name:"reflect")
        config.userContentController.addUserScript(WKUserScript(source:"""
            window.seasonErrors=[]
            // The isolated panel cannot take focus from another app. Simulate
            // a visible, focused document for weather and motion eligibility.
            Object.defineProperty(document,'hasFocus',{value:()=>true})
            Object.defineProperty(document,'hidden',{get:()=>!window.testVisible})
            window.addEventListener('error',e=>window.seasonErrors.push([e.message,e.filename,e.lineno,e.error?.stack,document.readyState].join(' · ')))
            window.addEventListener('unhandledrejection',e=>window.seasonErrors.push(String(e.reason)))
            """,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let size=NSSize(width:1280,height:840)
        let frame=NSRect(origin:.zero,size:size)
        let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.ignoresMouseEvents=true
        panel.setFrameOrigin(NSPoint(x:-25000,y:0));panel.alphaValue=0.01
        let web=WKWebView(frame:frame,configuration:config)
        web.navigationDelegate=session
        panel.contentView=web;panel.orderBack(nil)
        defer {panel.orderOut(nil)}

        @MainActor func script(_ source:String,_ args:[String:Any]=[:])async throws -> Any? {
            guard session.failures.isEmpty else {throw Failure("Unexpected operations \(session.failures)")}
            do {
                return try await web.callAsyncJavaScript("""
                    if(window.seasonErrors?.length)throw Error(window.seasonErrors.join(' | '))
                    const check=(v,s)=>{if(!v)throw Error(s)}
                    \(source)
                    """,arguments:args,in:nil,contentWorld:.page)
            } catch {
                let detail=(error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                let status=try? await web.evaluateJavaScript("""
                    JSON.stringify([window.reflectReady,location.href,document.getElementById('toast')?.textContent,
                      document.documentElement.dataset.theme,document.querySelector('#seasonRim')?.outerHTML,
                      document.getElementById('input')?.value,document.getElementById('main')?.className,
                      typeof forgeSpring,typeof paintLandscape,typeof settings,typeof ForgeSeasons])
                    """)
                print("Session",session.loads,session.failures,status ?? "Missing")
                throw Failure("\(source.prefix(60)) · "+(detail ?? error.localizedDescription))
            }
        }
        @MainActor func load()async throws {
            let next=session.loads+1
            web.loadFileURL(session.entry,allowingReadAccessTo:ui)
            for _ in 0..<150 {
                try await Task.sleep(for:.milliseconds(80))
                if session.loads==next,!web.isLoading,try await script("return !!window.reflectReady") as? Bool==true {
                    _=try await script("window.testVisible=true;document.dispatchEvent(new Event('visibilitychange'))")
                    return
                }
            }
            let info=try? await web.evaluateJavaScript("window.seasonErrors?.join(' | ') || document.querySelector('#toast')?.textContent")
            throw Failure("UI not ready. \(info ?? "") \(session.failures)")
        }
        @MainActor func waitFor(_ check:String)async throws {
            for _ in 0..<50 {
                if try await script("return !!("+check+")") as? Bool==true {return}
                try await Task.sleep(for:.milliseconds(60))
            }
            let status=try await script("return JSON.stringify([prefs.season,prefs.weatherPlace,$('#seasonRim').dataset.season,document.hidden,document.hasFocus(),$('#weatherStatus')?.textContent,$('#toast')?.textContent])")
            throw Failure("Timed out waiting for \(check) · \(status ?? "")")
        }
        @MainActor func shot(_ name:String,crop:Bool=false)async throws {
            let settings=WKSnapshotConfiguration()
            var rect=web.bounds
            if crop {
                guard let box=try await script("""
                    const rim=$('#seasonRim').getBoundingClientRect(), bottom=$('#composer').getBoundingClientRect().bottom
                    return [rim.left-16,rim.top-8,rim.width+32,bottom-rim.top+24]
                    """) as? [Double],box.count==4 else {throw Failure("No composer bounds")}
                rect=CGRect(x:box[0],y:box[1],width:box[2],height:box[3]).integral.intersection(web.bounds)
            }
            settings.rect=rect
            settings.snapshotWidth=NSNumber(value:Double(rect.width/(panel.backingScaleFactor)))
            let image=try await web.takeSnapshot(configuration:settings)
            guard let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),
                  let png=bitmap.representation(using:.png,properties:[:]) else {throw Failure("Snapshot failed")}
            try png.write(to:output.appendingPathComponent(name+".png"))
        }
        let checkLayout="""
            const rim=$('#seasonRim'), art=rim.querySelector('canvas'), composer=$('#composer')
            const r=rim.getBoundingClientRect(), b=composer.getBoundingClientRect(), c=art.getBoundingClientRect()
            const txt=input.getBoundingClientRect()
            const info=[prefs.theme,prefs.season,innerWidth,innerHeight].join(' ')
            check(!rim.hidden && r.height>0 && art.width>0 && art.height>0,'Hidden '+info)
            check(Math.abs(c.left-b.left)<2 && Math.abs(c.width-b.width)<2 && Math.abs(r.bottom-b.top)<2,'Alignment '+info)
            check(c.bottom<=txt.top+1 && c.top>=0 && b.left>=0 && b.right<=innerWidth+1 && b.bottom<=innerHeight+1,'Clipping '+info)
            check(getComputedStyle(art).pointerEvents==='none','Decoration captures input')
            check(composer.scrollWidth<=composer.clientWidth+1 && document.documentElement.scrollWidth<=innerWidth+1,'Overflow '+info)
            const pixels=art.getContext('2d').getImageData(0,0,art.width,art.height).data
            let ink=0
            for(let i=3;i<pixels.length;i+=4)if(pixels[i])ink++
            check(ink>50,'Empty canvas '+info)
            check(input.value===expected,'Draft changed '+info)
            check($('#main').classList.contains('empty') ?
              $('h1').getBoundingClientRect().bottom<=c.top+1 : log.getBoundingClientRect().bottom<=c.top+1,'Overlap '+info)
            """
        let message="Build a small weather dashboard"
        try await load()
        _=try await script("""
            for(const name of ['winter','spring','summer','autumn','rain','wind']){
              const sample=document.createElement('canvas')
              const paint=ForgeSeasons.drawing(sample,name,'graphite',460,64)
              paint(0)
              const initial=sample.toDataURL()
              paint(1)
              const later=sample.toDataURL()
              paint(1,0.45,120)
              check(initial!==later && later!==sample.toDataURL(),'No movement or input response for '+name)
            }
            """)
        print("PASS four seasons, rain and wind change over time and react to input in WebKit")
        _=try await script("draft(text);input.dispatchEvent(new Event('input',{bubbles:true}))",["text":message])
        for theme in ["graphite","paper","ocean","contrast"] {
            panel.appearance=NSAppearance(named:theme=="paper" ? .aqua:.darkAqua)
            for season in ["winter","spring","summer","autumn"] {
                _=try await script("prefs.theme=theme;prefs.season=choice;prefs.seasonMotion=false;applyTheme()",["theme":theme,"choice":season])
                try await Task.sleep(for:.milliseconds(180))
                _=try await script(checkLayout,["expected":message])
                if theme=="graphite" {
                    try await shot(season,crop:true)
                    if season=="winter" {try await shot("overview")}
                }
            }
            print("PASS four visible decorations in",theme);fflush(stdout)
        }
        _=try await script("""
            prefs.theme='graphite';prefs.season='winter';applyTheme()
            settings()
            check(modal.open && modal.contains(document.activeElement),'Settings focus')
            const field=$('#seasonChoice')
            for(const key of ['auto','south','winter','spring','summer','autumn','off'])
              check([...field.options].some(o=>o.value===key),'Missing '+key)
            field.value='autumn';field.dispatchEvent(new Event('change',{bubbles:true}))
            """)
        try await Task.sleep(for:.milliseconds(220))
        try await shot("settings")
        _=try await script("""
            check($('#seasonSample canvas')?.getBoundingClientRect().height>0,'Settings preview')
            check(modal.scrollWidth<=modal.clientWidth+1,'Wide settings overflow '+[modal.scrollWidth,modal.clientWidth,...[...modal.children].map(i=>i.className+' '+i.scrollWidth+'/'+i.clientWidth)])
            """)
        _=try await script("""
            modal.querySelector('[data-action=close]').click()
            check(!modal.open && prefs.season==='winter' && input.value===text,'Cancel did not preserve settings or draft')
            settings()
            $('#seasonChoice').value='off'
            $('#seasonChoice').dispatchEvent(new Event('change',{bubbles:true}))
            modal.querySelector('[data-action=saveSettings]').click()
            await save(true)
            """,["text":message])
        try await Task.sleep(for:.milliseconds(150))
        _=try await script("""
            check($('#seasonRim').hidden && !modal.open && prefs.season==='off','Disable failed')
            settings()
            $('#seasonChoice').value='spring'
            $('#seasonChoice').dispatchEvent(new Event('change',{bubbles:true}))
            $('#seasonMotion').checked=false
            modal.querySelector('[data-action=saveSettings]').click()
            await save(true)
            """)
        try await load()
        try await Task.sleep(for:.milliseconds(200))
        _=try await script("check(prefs.season==='spring' && prefs.seasonMotion===false,'Saved choice did not survive reload')")
        _=try await script(checkLayout,["expected":message])
        let weatherSetup="""
            settings()
            const choice=$('#seasonChoice')
            for(const key of ['weather','rain','wind','winter'])check([...choice.options].some(o=>o.value===key),'Missing '+key)
            choice.value='weather'
            choice.dispatchEvent(new Event('change',{bubbles:true}))
            check($('#weatherSearch').getClientRects().length && $('#weatherFind').getClientRects().length,'City search not visible')
            """
        _=try await script(weatherSetup)
        _=try await script("""
            const query=$('#weatherSearch')
            query.value='Toronto'
            query.dispatchEvent(new Event('input',{bubbles:true}))
            """)
        try await Task.sleep(for:.milliseconds(400))
        guard session.searches==0,session.conditions==0 else {throw Failure("Weather lookup before consent")}
        _=try await script("$('#weatherFind').click()")
        try await waitFor("[...$('#weatherPlaces').options].some(o=>o.value && o.textContent.includes('Toronto'))")
        guard session.searches==1,session.conditions==0 else {throw Failure("Forecast request before confirmation of the city")}
        _=try await script("""
            const cities=$('#weatherPlaces')
            modal.querySelector('[data-action=saveSettings]').click()
            check(modal.open && prefs.season==='spring' && document.activeElement===cities,'Missing-city save should retain selection focus')
            cities.value=[...cities.options].find(o=>o.value).value
            check(cities.selectedOptions[0].textContent.includes('Ontario'),'Wrong city')
            cities.dispatchEvent(new Event('change',{bubbles:true}))
            $('#seasonMotion').checked=true
            $('#seasonMotion').dispatchEvent(new Event('change',{bubbles:true}))
            """)
        try await waitFor("$('#weatherStatus').textContent.includes('Rain') && $('#weatherStatus').textContent.includes('14 km/h')")
        try await Task.sleep(for:.milliseconds(200))
        _=try await script("""
            check(modal.scrollWidth<=modal.clientWidth+1,'Weather settings overflow')
            check($('#weatherStatus').textContent.trim().length,'Missing weather feedback')
            """)
        try await shot("weather-settings")
        _=try await script("""
            modal.querySelector('[data-action=saveSettings]').click()
            await save(true)
            """)
        let rainReady="!modal.open && prefs.season==='weather' && prefs.weatherPlace?.name==='Toronto, Ontario, Canada' && $('#seasonRim').dataset.season==='rain'"
        try await waitFor(rainReady)
        guard session.searches==1,session.conditions==1 else {throw Failure("Preview and initial display must share one weather reading")}
        let skyCheck="""
            const sky=$('#weatherSky')
            check(sky instanceof HTMLCanvasElement && sky.width && sky.height,'Weather canvas was not allocated')
            check(sky.width*sky.height<=1100000,'Sky exceeded its pixel budget')
            check(sky.getAttribute('aria-hidden')==='true' && getComputedStyle(sky).pointerEvents==='none','Sky must stay decorative')
            const px=sky.getContext('2d').getImageData(0,0,sky.width,sky.height).data
            check(px.some((c,i)=>i%4===3 && c>0),'Empty sky')
            """
        try await Task.sleep(for:.milliseconds(600))
        _=try await script(checkLayout,["expected":message])
        _=try await script(skyCheck)
        try await shot("rain")
        try await load()
        try await waitFor(rainReady)
        try await Task.sleep(for:.milliseconds(200))
        _=try await script(checkLayout,["expected":message])
        guard session.searches==1 else {throw Failure("Reopening must use the saved city without another search")}
        let readCount=session.conditions
        _=try await script("""
            settings()
            const backdrop=$('#weatherBackdrop')
            check(backdrop.checked && !backdrop.disabled,'Missing backdrop switch')
            backdrop.click()
            modal.querySelector('[data-action=saveSettings]').click()
            await save(true)
            """)
        try await waitFor("!prefs.weatherBackdrop && !$('#weatherSky').width && $('#seasonRim canvas').width>0")
        _=try await script(checkLayout,["expected":message])
        let manual="""
            settings()
            const theme=$('#appearance'),choice=$('#seasonChoice')
            $('#weatherBackdrop').checked=true
            theme.value=style
            choice.value=effect
            for(const el of [theme,choice])el.dispatchEvent(new Event('change',{bubbles:true}))
            $('#seasonMotion').checked=animate
            $('#seasonMotion').dispatchEvent(new Event('change',{bubbles:true}))
            modal.querySelector('[data-action=saveSettings]').click()
            await save(true)
            check(prefs.season===effect && !prefs.weatherPlace && !modal.open,'Manual mode retained location')
            """
        for (name,effect,style) in [("wind","wind","ocean"),("snow","winter","paper")] {
            panel.appearance=NSAppearance(named:style=="paper" ? .aqua:.darkAqua)
            _=try await script(manual,["style":style,"effect":effect,"animate":true])
            try await Task.sleep(for:.milliseconds(800))
            _=try await script(checkLayout,["expected":message])
            _=try await script(skyCheck)
            try await shot(name)
            if effect=="winter" {
                // Drive the production rim renderer at known times, independent
                // of WebKit's offscreen timer throttling and the host clock.
                _=try await script("""
                    prefs.seasonMotion=false
                    applyTheme()
                    const rim=$('#seasonRim'), canvas=rim.querySelector('canvas')
                    const paint=ForgeSeasons.drawing(canvas,'winter','paper',rim.clientWidth,rim.clientHeight)
                    function snowArea(t) {
                      paint(t)
                      const rgba=canvas.getContext('2d').getImageData(0,0,canvas.width,canvas.height).data
                      let area=0
                      for(let i=3;i<rgba.length;i+=4)area+=rgba[i]
                      return area
                    }
                    const first=snowArea(0), last=snowArea(60)
                    check(first>0 && last>first*1.5,'Snow failed to accumulate')
                    """)
                _=try await script(checkLayout,["expected":message])
                try await shot("snow-settled")
                print("PASS snow accumulation after 60 seconds of renderer time, with the input still clear")
            }
        }
        panel.appearance=NSAppearance(named:.darkAqua)
        _=try await script(manual,["style":"graphite","effect":"off","animate":false])
        try await Task.sleep(for:.milliseconds(150))
        _=try await script("""
            check($('#seasonRim').hidden && !$('#seasonRim canvas').width && !$('#weatherSky').width,'Off did not release canvases')
            check(input.value===expected,'Weather touched the draft')
            """,["expected":message])
        try await load()
        _=try await script("check(prefs.season==='off' && !prefs.weatherPlace,'Weather location persisted after disabling')")
        guard session.searches==1,session.conditions==readCount else {throw Failure("Manual or Off contacted weather service")}
        _=try await script(weatherSetup)
        _=try await script("""
            const search=$('#weatherSearch')
            search.value='Toronto'
            search.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}))
            """)
        try await waitFor("$('#weatherPlaces').options.length>1")
        _=try await script("""
            const choices=$('#weatherPlaces')
            choices.selectedIndex=1
            choices.dispatchEvent(new Event('change',{bubbles:true}))
            """)
        try await waitFor("$('#weatherStatus').textContent.includes('Rain')")
        _=try await script("""
            modal.querySelector('.actions [data-action=close]').click()
            check(!modal.open && prefs.season==='off' && !prefs.weatherPlace,'Cancelled preview changed preferences')
            await save(true)
            """)
        try await load()
        _=try await script("check(prefs.season==='off' && !prefs.weatherPlace && $('#seasonRim').hidden,'Cancelled city restored after reload')")
        guard session.searches==2,session.conditions==readCount+1 else {throw Failure("Cancelled city scheduled a reading")}
        print("PASS search by Return and cancel after a successful preview, including reload")
        _=try await script(manual,["style":"graphite","effect":"spring","animate":false])
        print("PASS private city search, selected weather, rain, saved location, wind, snow, unchanged draft, Off release and location removal")
        panel.setContentSize(NSSize(width:860,height:620))
        panel.contentView?.layoutSubtreeIfNeeded()
        _=try await script("document.documentElement.style.fontSize='115%';resizeInput()")
        try await Task.sleep(for:.milliseconds(300))
        _=try await script(checkLayout,["expected":message])
        try await shot("compact")
        _=try await script(weatherSetup)
        _=try await script("""
            const fields=$('.settingsFields')
            check(fields.scrollWidth<=fields.clientWidth+1,'Compact weather settings overflow')
            for(const el of [$('#weatherSearch'),$('#weatherFind')]){
              el.scrollIntoView({block:'center'})
              const r=el.getBoundingClientRect()
              check(el.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)),'Unreachable weather control '+el.id)
            }
            modal.close()
            check(prefs.season==='spring' && !prefs.weatherPlace,'Cancelled weather changes became active')
            """)
        try await Task.sleep(for:.milliseconds(100))
        _=try await script("""
            settings()
            check(modal.scrollWidth<=modal.clientWidth+1,'Compact settings overflow')
            for(const e of [$('#seasonChoice'),$('#seasonMotion'),modal.querySelector('[data-action=saveSettings]')]){
              e.scrollIntoView({block:'center'})
              const box=e.getBoundingClientRect()
              check(e.contains(document.elementFromPoint(box.x+box.width/2,box.y+box.height/2)),'Unreachable control '+e.id)
            }
            modal.close()
            resetSession({path:'',id:'sample',title:'Weather dashboard',mode:'Chat',events:[
              {type:'user',text:'Which weather measurements should I prioritize?'},
              {type:'assistant',text:'Start with temperature, the chance of rain and wind speed.'}
            ]},{text:message})
            """,["message":message])
        try await Task.sleep(for:.milliseconds(250))
        _=try await script(checkLayout,["expected":message])
        try await shot("conversation")
        print("PASS isolated settings preview, cancellation, disable, save and reload, unchanged draft, compact large text and conversation")
    }
}
