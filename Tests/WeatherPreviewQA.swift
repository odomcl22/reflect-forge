import AppKit
import WebKit

// The standalone file never connects to application storage or takes focus.
@main @MainActor struct WeatherPreviewQA {
    static func main() {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {try await run();exit(0)}
            catch {print("FAIL",error.localizedDescription,(error as NSError).userInfo);exit(1)}
        }
        app.run()
    }
    static func run()async throws {
        let directory=URL(fileURLWithPath:"build/weather",isDirectory:true)
        let rect=NSRect(x:0,y:0,width:1024,height:768)
        let panel=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.ignoresMouseEvents=true
        panel.setFrameOrigin(NSPoint(x:-24000,y:0));panel.alphaValue=0.01
        let configuration=WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(source:"""
            Object.defineProperty(document,'hasFocus',{value:()=>true})
            Object.defineProperty(document,'hidden',{value:false})
            window.issues=[]
            window.addEventListener('error',e=>issues.push(e.message))
        """,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        let view=WKWebView(frame:rect,configuration:configuration)
        panel.contentView=view
        panel.orderBack(nil)
        defer {panel.orderOut(nil)}
        view.loadFileURL(directory.appendingPathComponent("Weather.html"),allowingReadAccessTo:directory)
        for _ in 0..<60 {
            try await Task.sleep(for:.milliseconds(120))
            if !view.isLoading,try await view.evaluateJavaScript("document.querySelectorAll('#suggestions button').length===7") as? Bool==true {break}
        }
        @MainActor func check(_ body:String)async throws {
            _=try await view.callAsyncJavaScript("""
                const assert=(v,name)=>{if(!v)throw Error(name)}
                const el=s=>document.querySelector(s)
                assert(!window.issues.length,window.issues.join(' / '))
                assert(!document.querySelector('[src],[href]'),'External resource')
                assert(document.body.scrollWidth<=innerWidth+1,'Page overflows')
                """+"\n"+body,arguments:[:],in:nil,contentWorld:.page)
        }
        @MainActor func capture(_ name:String)async throws {
            let cfg=WKSnapshotConfiguration()
            cfg.snapshotWidth=NSNumber(value:view.bounds.width/panel.backingScaleFactor)
            let shot=try await view.takeSnapshot(configuration:cfg)
            guard let data=shot.tiffRepresentation,let raw=NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try raw.write(to:directory.appendingPathComponent(name+".png"))
        }
        try await check("""
            assert(el('#seasonRim').dataset.season==='rain' && el('#weatherSky').width>0,'First scene')
            el('#input').value='Testing the splash'
            el('#input').dispatchEvent(new Event('input'))
            """)
        try await Task.sleep(for:.milliseconds(180))
        try await capture("preview")
        try await check("""
            for(const opt of el('#theme').options){
              el('#theme').value=opt.value
              el('#theme').dispatchEvent(new Event('change'))
              for(const button of document.querySelectorAll('#suggestions button')){
                button.click()
                assert(button.getAttribute('aria-pressed')==='true'&&el('#seasonRim').dataset.season===button.value,'Scene '+button.value)
                const style=getComputedStyle(button)
                const sample=document.createElement('span')
                sample.style.color='var(--mint)'
                document.body.append(sample)
                assert(style.backgroundColor===getComputedStyle(sample).color,'Selected scene lost its fill')
                sample.remove()
                assert(el('#input').value==='Testing the splash','Draft changed')
                if(button.value==='off')assert(!el('#weatherSky').width&&!el('#seasonRim canvas').width,'Release')
              }
            }
            el('#theme').value='paper';el('#theme').dispatchEvent(new Event('change'))
            el('[value=winter]').click()
            el('#sky').click()
            assert(el('#weatherSky').width===0,'Background control')
            el('#sky').click()
            el('#clear').click()
            assert(!el('#input').value,'Clear')
            """)
        panel.setContentSize(NSSize(width:390,height:750))
        try await Task.sleep(for:.milliseconds(300))
        try await check("""
            assert(innerWidth<400,'Narrow resize')
            assert([...document.querySelectorAll('#suggestions button')].every(b=>b.getBoundingClientRect().width>=44&&b.getBoundingClientRect().height>=44),'Small buttons')
            """)
        try await capture("narrow")
        print("PASS standalone weather preview, 28 combinations, draft, clear, sky, Off, width and touch targets.")
    }
}
