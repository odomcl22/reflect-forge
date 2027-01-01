import WebKit

/// A reviewed comparison has its own non-persistent browsing context. Nothing
/// from a logged-in tab or project can become an input to this workflow.
@MainActor final class FareSearch:NSObject,WKNavigationDelegate {
    typealias Object=[String:Any]
    private var privateView:WKWebView?
    private weak var previewHost:NSView?
    private var preview:AirlinePreview?
    var previewHidden=false {didSet{preview?.isHidden=previewHidden}}
    private var chrome:ChromeSession?
    private var unapproved=false, cancelled=false, routeForm=false, modelStopped=false
    private var start=ProcessInfo.processInfo.systemUptime
    private var events=[String]()
    private var report:(String)->Void={_ in}
    private var engine:String {chrome==nil ? "WebKit":"Chrome"}
    private var inference:ResearchAsk?
    private let discovery=PublicResearch()
    private var schedule=[String]()
    private var citations=[[String:String]]()
    private var comparison:Object?
    private var published:(Double,String)?
    private var observedOutbound:(FareSegment,Double)?
    private var observedReturn:(FareSegment,Double)?
    private var reader=""
    private var now:Double {ProcessInfo.processInfo.systemUptime}
    private var query:FareQuery
    private var stage="request"
    // Wall time spent confirming the interactive cards, excluding inference.
    private(set) var readinessMS=0
    private var output:URL?
    #if FARE_QA
    private var lastPage="",lastSample:Double=0
    private var airlineSample:Double=0
    #endif
    private var sequence=0
    private var lastLoadingReason:String?
    init(_ query:FareQuery,previewHost:NSView?=nil) {self.query=query;self.previewHost=previewHost}
    private func close(){
        privateView?.stopLoading();privateView?.navigationDelegate=nil;privateView?.removeFromSuperview();privateView=nil
        preview?.removeFromSuperview();preview=nil
        chrome?.close();chrome=nil
    }
    func cancel(){cancelled=true;discovery.cancel();close()}
    private func check()throws{
        try Task.checkCancellation()
        if cancelled {throw CancellationError()}
        guard !unapproved else {throw FareError("The airline declined the request or left the approved site.")}
        guard now-start<600 else {throw FareError("The fare comparison reached its ten-minute limit.")}
    }
    private func note(_ text:String){
        events.append(text);report(text)
        record(["status":text])
    }
    private func record(_ data:Object){
        #if FARE_QA
        guard let output else {return}
        sequence+=1
        let address=output.appendingPathComponent(String(format:"%03d.json",sequence))
        var obj=data
        obj["time"]=ISO8601DateFormatter().string(from:Date())
        try? JSONSerialization.data(withJSONObject:obj,options:[.prettyPrinted,.sortedKeys]).write(to:address,options:.atomic)
        #endif
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        if action.targetFrame?.isMainFrame==false {decisionHandler(.allow);return}
        guard webView===privateView,action.targetFrame != nil,!action.shouldPerformDownload,
              let u=action.request.url,u.scheme=="https",u.user==nil,u.password==nil,(u.port ?? 443)==443,
              (u.host==FareQuery.airlinesHost || (routeForm && u.host=="www.etihad.com")) else {
            if webView===privateView {unapproved=true};decisionHandler(.cancel);return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler:@escaping(WKNavigationResponsePolicy)->Void){
        if response.isForMainFrame,let status=(response.response as? HTTPURLResponse)?.statusCode,
           [401,403,429].contains(status),webView===privateView {unapproved=true;decisionHandler(.cancel);return}
        decisionHandler(response.canShowMIMEType ? .allow:.cancel)
    }
    private func script(_ name:String)throws->String{
        guard let url=Bundle.main.url(forResource:name,withExtension:"js") else {throw FareError("Missing airline reader. Rebuild Reflect Forge.")}
        return try String(contentsOf:url,encoding:.utf8)
    }
    private func evaluate(_ code:String,_ command:Object) async throws->Object{
        try check()
        let data=try JSONSerialization.data(withJSONObject:command)
        let expression="(\n"+code+"\n)("+String(decoding:data,as:UTF8.self)+")"
        let value:Any?
        if let chrome {value=try await chrome.evaluate(expression)}
        else if let view=privateView {
            guard view.url?.host==(routeForm ? "www.etihad.com":FareQuery.airlinesHost),!view.isLoading else {return ["state":"loading"]}
            value=try await view.callAsyncJavaScript("return "+expression,arguments:[:],in:nil,contentWorld:.defaultClient)
        }else{throw CancellationError()}
        try check()
        guard let result=value as? Object,let state=result["state"] as? String else {throw FareError("The flight page is unreadable.")}
        #if FARE_QA
        if (state=="loading" || state=="fare" || state=="restriction" || state=="outbound" || state=="return" || result["reason"] as? String=="Flight control is obscured." || result["reason"] as? String=="Flight control unavailable."),chrome==nil,let view=privateView,
           view.url?.host==FareQuery.airlinesHost,(now-airlineSample>7 || state=="blocked" || state=="loading" && result["reason"] as? String != lastLoadingReason) {
            airlineSample=now
            // Record only public offer diagnostics from the isolated QA visit.
            // Skip guest screens, account details, forms and field values.
            let inspect=#"""
            if(location.origin!=='https://digital.etihad.com'||!location.pathname.startsWith('/book/')||
               !document.body||document.querySelector('input[type=password],input[autocomplete^="cc-"]'))return null;
            const text=document.body.innerText;
            if(/captcha|verify (that )?you|security challenge|access denied|payment details|sign in to continue/i.test(text))return null
            const tokens=s=>(s.match(/\b(?:total(?: including taxes)?|taxes|including|fees|price breakdown|fare summary|economy|basic|baggage|view|value|comfort|deluxe|continue(?: with basic)?|accept|fare restrictions|checked|selected|close|connection|return flight|outbound flight|guest information|upgrade|confirmation|terms|consent|agree|pay|purchase|book now|extra|confirm|add|next|carry.on|check.in|information|confirm booking|USD\s*[\d,.]+|USD|EY\s*\d{1,4}|JFK|BKK|AUH|\d{1,2}\s*(?:Jan|Feb)|\d{1,2}:\d\d|\d+\s*(?:h|hours?|m|mins?|stop[s]?))\b/gi)||[])
            const visible=s=>[...document.querySelectorAll(s)].filter(e=>e.getClientRects().length&&getComputedStyle(e).visibility==='visible')
            const row=e=>({tag:e.tagName,role:e.getAttribute('role')==='checkbox'?'checkbox':'control',disabled:!!e.disabled,
              form:!!e.closest('form'),names:tokens(e.innerText||e.getAttribute('aria-label')||'').slice(0,8)})
            const panels=visible('dialog,[role=dialog]').slice(0,2).map(d=>({
              labels:tokens(d.innerText),inputs:d.querySelectorAll('form,input,select,textarea,[role=checkbox],[role=radio]').length,
              actions:[...d.querySelectorAll('button,[role=button]')].slice(0,6).map(row),
              selected:/selected\b.{0,28}\bBasic/i.test(d.innerText.replace(/\s+/g,' ')),checked:/checked baggage/i.test(d.innerText.replace(/\s+/g,' '))}))
            return {route:location.pathname.match(/\b(?:upsell|flight-selection|flights|select-flight|cart-new|search|guest|guests)\b/g)||[],
                    tokens:tokens(text).slice(-140),dialogs:panels,
                    controls:visible('button,[role=button],[role=checkbox],input[type=checkbox]').map(row).filter(r=>r.names.length||r.role==='checkbox'||r.tag==='INPUT').slice(-20),
                    characters:text.length,buttons:document.querySelectorAll('button').length,visibility:document.visibilityState,
                    frames:document.querySelectorAll('iframe').length,ready:document.readyState,
                    error:/unable to|something went wrong|temporarily unavailable|could not|cannot process|access denied|technical error/i.test(text),
                    loading:/loading|please wait|searching/i.test(text),amounts:/USD\s*[\d,]+/i.test(text),
                    verification:/captcha|verify (that )?you|security challenge/i.test(text)}
            """#
            if let counts=try? await view.callAsyncJavaScript(inspect,arguments:[:],in:nil,contentWorld:.defaultClient) as? Object {
                record(["stage":"airline status","observation":counts])
            }
            try check()
        }
        if command["from"] != nil && (["loading","outbound","return","summary"].contains(state) || result["reason"] as? String=="The result airports differ from the requested route."),let chrome,let output {
            let sample=now-lastSample>5 || lastPage != state
            if sample {
                lastPage=state;lastSample=now
                let inspect=#"""
                (() => {
                  const s=document.body?.innerText||""
                  if(location.origin!=="https://www.google.com"||!/^\/travel\/flights(?:\/search|\/booking)?\/?$/.test(location.pathname)||
                     document.querySelector('input[type=password]')||/captcha|unusual traffic|are you a robot|verify you are|sign in to continue/i.test(s))return null
                  const rows=Array.from(document.querySelectorAll('[role=link],button')).filter(e=>e.getClientRects().length)
                    .map(e=>e.getAttribute("aria-label")||e.innerText||"").filter(t=>/Etihad|Airlines|Retry|Reload|Select flight|Loading|more flights|Try again/.test(t))
                  const airports=Array.from(document.querySelectorAll('input[role=combobox]')).map(n=>n.getAttribute('aria-label')||'').filter(t=>/^Where (from|to)\?/.test(t)).map(t=>t.slice(0,85))
                  return {text:s.slice(0,2900),airports,controls:rows.slice(0,18).map(t=>t.slice(0,410))}
                })()
                """#
                if let row=try? await chrome.evaluate(inspect) as? Object {
                    let stem=output.appendingPathComponent("public-"+String(sequence)+"-"+state)
                    try? JSONSerialization.data(withJSONObject:row,options:[.prettyPrinted,.sortedKeys]).write(to:stem.appendingPathExtension("json"),options:.atomic)
                    if let shot=try? await chrome.screenshot() {try? shot.write(to:stem.appendingPathExtension("png"),options:.atomic)}
                }
                try check()
            }
        }
        #endif
        if state != "loading" || (result["reason"] as? String) != lastLoadingReason {
            record(["browser":engine,"action":command,"result":result])
        }
        lastLoadingReason=state=="loading" ? result["reason"] as? String:nil
        guard state != "blocked" else {throw FareError(result["reason"] as? String ?? "Stopped on an unexpected airline page.")}
        return result
    }
    private func page(_ op:String="observe", id:String?=nil, prepare:String?=nil, reviewed:FareScreen?=nil) async throws->FareScreen{
        var args:Object=["op":op]
        if let id {args["id"]=id}
        if let prepare {args["prepare"]=prepare}
        if let reviewed {
            // Bind the click to the full reviewed list. A cheaper card could
            // arrive without changing the previously selected card's ID.
            guard let offers=reviewed.offers,let minimum=reviewed.minUSD,let more=reviewed.more else {
                throw FareError("The airline list is incomplete.")
            }
            args["reviewed"]=offers.map{"\($0.id)|\($0.days)|\($0.stops)"}
            args["minimum"]=minimum
            args["more"]=more
        }
        let data=try await evaluate(reader,args)
        let result=try JSONDecoder().decode(FareScreen.self,from:JSONSerialization.data(withJSONObject:data))
        if op != "observe",result.state != "acted" {throw FareError("The page changed before \(op). No action was repeated.")}
        return result
    }
    private func wait(_ states:Set<String>, seconds:Double=23)async throws->FareScreen?{
        let until=now+seconds
        var dismissed=false
        repeat {
            try await Task.sleep(for:.milliseconds(650))
            let next=try await page()
            if next.cookies==true && !dismissed && next.state != "summary" {
                _=try await page("cookies");dismissed=true;continue
            }
            if states.contains(next.state) {return next}
        }while now<until
        return nil
    }
    private func expect(_ states:Set<String>)async throws->FareScreen{
        guard let result=try await wait(states,seconds:states.contains("return") || states.contains("summary") ? 48:23) else {throw FareError("Etihad did not show the expected \(states.sorted().joined(separator:" or ")) screen. No action was repeated.")}
        return result
    }
    private func openAirline(_ mode:String)async throws->FareScreen?{
        if mode != "chrome" {
            note("Opening Etihad in private WebKit")
            let config=WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            // The SPA can spend time arranging results after didFinish.
            // Keep it scheduled for this short visit even if the panel is hidden.
            config.preferences.inactiveSchedulingPolicy = .none
            let view=WKWebView(frame:CGRect(x:0,y:0,width:1280,height:960),configuration:config)
            privateView=view;view.navigationDelegate=self
            if let previewHost {
                preview=AirlinePreview(page:view,host:previewHost)
                preview?.isHidden=previewHidden
            }
            routeForm=query.from=="JFK" && query.to=="BKK"
            if routeForm {
                let link=URL(string:"https://www.etihad.com/en-us/flights/flights-from-new-york-to-bangkok")!
                view.load(URLRequest(url:link))
                let form=try script("etihad-form"),deadline=now+28
                var clicks=0
                while now<deadline && clicks<18 {
                    try await Task.sleep(for:.milliseconds(820))
                    let result=try await evaluate(form,["start":query.start,"end":query.end])
                    if result["state"] as? String=="submitted" {
                        note("Etihad search submitted for \(query.start) – \(query.end)")
                        routeForm=false
                        break
                    }
                    if result["state"] as? String=="acted" {clicks+=1}
                }
            } else {
                view.load(URLRequest(url:query.address))
            }
            if !routeForm,let result=try await wait(["outbound"],seconds:mode=="auto" ? 28:40){return result}
            try check();close()
            // Do not replay a submitted airline search against the same site.
            // In Automatic, a separate reviewed public listing is the only fallback.
            return nil
        }
        note("Opening Etihad in isolated Chrome")
        let browser=ChromeSession()
        chrome=browser
        try await browser.start()
        try await browser.restrictHosts([FareQuery.airlinesHost])
        try await browser.navigate(query.address)
        try check()
        return try await wait(["outbound"],seconds:mode=="auto" ? 17:35)
    }

    private func ask(_ content:String)async throws->String {
        try check()
        guard let inference else {throw CancellationError()}
        let answer=try await inference([["role":"user","content":content]])
        try check()
        let normalized=answer.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        let safe=normalized.range(of:#"^(?:[A-F]|STOP|[A-Z]{3} [A-Z]{3}|EY[0-9]{1,4}(?: EY[0-9]{1,4}){0,3})$"#,options:.regularExpression) != nil
        record(["decision":stage,"response":safe ? normalized:"unrecognized response"])
        let result=answer.trimmingCharacters(in:.whitespacesAndNewlines).uppercased()
        guard result != "STOP" else {modelStopped=true;throw FareError("The model stopped the comparison.")}
        return result
    }
    private func authorizeRoute(_ goal:String)async throws{
        note("Checking the route against your request")
        // Retry with the two approved fields only. Airline names, currency
        // codes and task labels can otherwise be mistaken for airport codes.
        for task in [goal+"\nReturn only the origin and destination airport codes separated by a space.",
                     "Origin airport: \(query.from)\nDestination airport: \(query.to)\nReturn only the two airport codes in order, separated by a space."] {
            let response=try await ask(task)
            if response.split(whereSeparator:\.isWhitespace).map(String.init)==[query.from,query.to] {return}
        }
        throw FareError("The model could not confirm the approved route. No search was sent.")
    }
    func choose(_ options:[FareOffer],_ label:String)async throws->FareOffer {
        stage=label
        let shortlist=FareOffer.lowestTier(options)
        guard !shortlist.isEmpty else {throw FareError("No matching fares.")}
        let facts=shortlist.map{"\($0.tag) USD \(String(format:"%.2f",$0.usd)) \($0.minutes) min"}.joined(separator:"\n")
        note("Comparing \(options.count) \(label) fares · \(shortlist.count) at the lowest price")
        for i in 0...1 {
            let instruction=shortlist.count==1 ? "This flight has the lowest USD price. Confirm it by copying only the flight numbers separated by a space." :
              i==0 ? "These flights tie at the cheapest price. Choose the shortest duration in minutes. Return only its flight numbers separated by a space." :
              "Which flight has the fewest minutes? Break ties by list order. Copy only its flight numbers."
            let answer=try await ask(instruction+"\n"+facts)
            if let pick=FareOffer.selection(answer,in:options){return pick}
        }
        throw FareError("The model could not verify the cheapest \(label) choice.")
    }
    // Probe without clicking. The selected action must own its hit target on
    // two successive, matching lists. Only the final guarded action can click.
    private func readyCard(_ action:String,_ pick:FareOffer,out:Bool,original:FareScreen,comparisonStart:Double)async throws->FareScreen {
        let began=now,deadline=began+14
        defer {readinessMS += Int(((now-began)*1000).rounded())}
        var previous:FareScreen?
        var interval=180
        while now<deadline {
            let sample=try await page(id:pick.id,prepare:action)
            if sample.state=="loading" {
                previous=nil
            }else{
                guard try sample.choices(query,out:out).first==pick else {
                    throw FareError("The lowest fare changed during review.")
                }
                if let prior=previous, now<deadline,
                   sample.stableForSelection(after:prior,original:original,openingDetails:action=="details",
                                             elapsed:now-comparisonStart) {
                    return sample
                }
                previous=sample
            }
            try await Task.sleep(for:.milliseconds(interval))
            interval=min(600,interval+80)
        }
        throw FareError("The selected flight control did not become ready. No action was repeated.")
    }
    private func segment(_ initial:FareScreen,out:Bool)async throws->(FareSegment,FareScreen){
        let label=out ? "outbound":"return"
        var list=initial
        for _ in 0..<4 where list.more==true {
            let previous=list.offers?.count ?? 0
            _=try await page("more")
            list=try await expect([label])
            if (list.offers?.count ?? 0)<=previous {break}
        }
        let choices=try list.choices(query,out:out)
        let comparisonStart=now
        let pick=try await choose(choices,label)
        let fresh=try await readyCard("details",pick,out:out,original:list,comparisonStart:comparisonStart)
        note("Checking \(pick.tag) times and connection details")
        _=try await page("details",id:pick.id,reviewed:fresh)
        let details=try await expect(["details"])
        _=try await page("close")
        _=try await expect([label])
        let current=try await readyCard("view",pick,out:out,original:fresh,comparisonStart:comparisonStart)
        _=try await page("view",id:pick.id,reviewed:current)
        let basic=try await expect(["fare"])
        let segment=try FareSegment(pick,out ? query.start:query.end,details,basic)
        // The fare carousel can switch tiers while it opens. Require the
        // same Basic card twice before the single selection.
        try await Task.sleep(for:.milliseconds(1300))
        let settledBasic=try await page()
        guard settledBasic.state=="fare",settledBasic.usd==basic.usd,settledBasic.cabinOnly==basic.cabinOnly else {
            throw FareError("The Basic fare panel changed during selection.")
        }
        if let calendarMinimum=current.minUSD {
            if out {observedOutbound=(segment,calendarMinimum)}
            else {observedReturn=(segment,calendarMinimum)}
            record(["stage":"airline "+label+" component","minimum":calendarMinimum,"id":pick.id,"url":query.address.absoluteString])
        }
        _=try await page("basic")
        let next=out ? "return":"summary"
        var result=try await expect(["restriction","notice",next])
        if result.state=="notice" {
            // A second observation prevents activating a transient modal
            // before the flight page has finished updating behind it.
            try await Task.sleep(for:.milliseconds(1400))
            let settled=try await expect(["notice","restriction",next])
            if settled.state=="notice" {
                _=try await page("keepbasic")
                result=try await expect(["restriction",next])
            }else{result=settled}
        }
        if result.state=="restriction" {
            guard result.accepted==false else {throw FareError("Unexpected Basic selection.")}
            _=try await page("ack")
            let form=try await expect(["restriction"])
            guard form.accepted==true else {throw FareError("Could not confirm Basic fare conditions.")}
            _=try await page("continue")
            result=try await expect([next])
        }
        return (segment,result)
    }
    func run(goal:String,mode:String,evidence:URL?,ask:@escaping ResearchAsk,status:@escaping(String)->Void)async throws->Object{
        start=now;inference=ask;report=status;output=evidence
        defer{close();discovery.cancel();inference=nil;report={_ in}}
        reader=try script("etihad")
        try await authorizeRoute(goal)
        do {return try await direct(mode)}
        catch {
            if cancelled || Task.isCancelled || error is CancellationError {throw CancellationError()}
            #if FARE_QA
            // Keep focused diagnostics from contacting unrelated listing sites.
            if CommandLine.arguments.contains("--airline-only"){throw error}
            #endif
            guard !modelStopped,mode=="auto",ChromeSession.available else {throw error}
            let reason=unapproved ? "Etihad did not authorize this page." : String(error.localizedDescription.prefix(150))
            close()
            unapproved=false
            try check()
            note(reason)
            return try await recover(ask:ask)
        }
    }
    private func direct(_ mode:String) async throws->Object {
        let first=try await openAirline(mode)
        guard let first else {throw FareError("Etihad did not display readable flight offers in \(engine). No fare or times could be verified.")}
        let (out,second)=try await segment(first,out:true)
        let (back,summary)=try await segment(second,out:false)
        let text=try FareSegment.receipt(query,out,back,summary)
        note("Verified both flights and the total on Etihad")
        return ["text":text,"engine":engine,"verified":true,"events":events,"url":query.address.absoluteString,"title":query.description]
    }
}

extension FareSearch {
    private func comparePublicListings()async throws->Object{
        note("Checking Google Flights in isolated Chrome")
        let browser=ChromeSession()
        chrome=browser
        try await browser.start()
        try await browser.restrictHosts(["www.google.com"])
        try await browser.navigate(query.comparison)
        let form=try script("google-flight-form")
        let deadline=now+43
        var ready=false,retried=false
        var refreshAt:Double?
        while now<deadline {
            try await Task.sleep(for:.milliseconds(850))
            // The site may replace the document on Reload. The retry budget
            // belongs to this request, independent of page and JavaScript state.
            var args=listingInput
            // Initial SPA renders can show a temporary loading error.
            // Re-observe before spending the single approved retry.
            args["mayRetry"] = !retried && browser.documentStatus==200 && refreshAt.map{now >= $0} == true
            let result=try await evaluate(form,args)
            if result["reason"] as? String=="Google Flights reported a problem loading the search." {
                if refreshAt==nil {refreshAt=now+3}
            } else {refreshAt=nil}
            if result["retried"] as? Bool==true {
                retried=true
                note("Google Flights reported a loading error. Retrying the same search once")
                try await Task.sleep(for:.seconds(3))
                continue
            }
            if result["state"] as? String=="ready" {ready=true;break}
            if retried,result["reason"] as? String=="Google Flights reported a problem loading the search.",let refreshAt,now>=refreshAt {
                throw FareError("Google Flights did not load the route after one refresh.")
            }
        }
        guard ready else {throw FareError(lastLoadingReason ?? "Google Flights did not confirm the search form.")}
        reader=try script("google-flight-results")
        let out=try await listingSegment(true)
        let back:FareSegment
        do {back=try await listingSegment(false,selectedOutbound:out.offer)}
        catch let error as ListingTimeout where error.label=="return" {
            // A dated outbound card advertises a round-trip price. Preserve
            // the public listing on timeout without attaching a return flight.
            try check()
            let price=out.offer.usd,link=query.comparison.absoluteString
            if published==nil || price < (published?.0 ?? .infinity) {published=(price,link)}
            citations.append(["url":link,"title":"Google Flights · "+query.description])
            record(["stage":"public listing","host":"www.google.com","datedPrice":true,
                    "usd":price,"url":link,"outboundID":out.offer.id])
            throw error
        }
        note("Verifying the airline price and both flights on Google Flights")
        let summary:FareListing
        do {
            summary=try await listingWait("summary",seconds:50)
        } catch {
            try check()
            // Never reinterpret a contradictory summary as a valid price.
            // Only an unavailable seller page allows a listings-only result.
            guard error is ListingTimeout else {throw error}
            let comparison=try FareListing.comparisonOnly(query,out,back)
            note("Two matching flight cards. Airline price unconfirmed.")
            return ["text":comparison,"engine":"Chrome · Google Flights","events":events,
                    "url":query.comparison.absoluteString,"title":"Google Flights · "+query.description,"verified":false]
        }
        let answer=try summary.receipt(query,out,back)
        note("Verified the Etihad booking option on Google Flights")
        return ["text":answer,"engine":"Chrome · Google Flights","verified":true,"events":events,"usd":summary.usd ?? 0,
                "url":query.comparison.absoluteString,"title":"Google Flights · "+query.description]
    }
    private var listingInput:Object {["from":query.from,"to":query.to,"start":query.start,"end":query.end]}
    private func listings(_ op:String="observe",id:String?=nil)async throws->FareListing{
        var input=listingInput
        input["op"]=op
        if let id {input["id"]=id}
        let result=try await evaluate(reader,input)
        if op != "observe",result["state"] as? String != "acted" {throw FareError("The visible listing changed. No selection was repeated.")}
        let bytes=try JSONSerialization.data(withJSONObject:result)
        do {return try JSONDecoder().decode(FareListing.self,from:bytes)}
        catch {throw FareError("Could not verify the Google Flights listing details.")}
    }
    private struct ListingTimeout:LocalizedError {
        let label:String
        var errorDescription:String? {"The "+label+" listing did not finish loading or could not be verified on Google Flights."}
    }
    private func listingWait(_ label:String,seconds:Double=28,expanded:FareOffer?=nil,selectedOutbound:FareOffer?=nil)async throws->FareListing{
        let deadline=now+seconds
        var firstError:Double?
        var refreshed=false
        repeat{
            try await Task.sleep(for:.milliseconds(750))
            let page=try await listings()
            // Only the initial return lookup may refresh, once, after the
            // outbound was verified and selected. Never select it again.
            if label=="return",let selectedOutbound,!refreshed,chrome?.documentStatus==200,
               page.state=="loading",page.retryable==true {
                if let firstError,now-firstError>=3 {
                    refreshed=true
                    _=try await listings("refreshReturn",id:selectedOutbound.id)
                    note("Google Flights could not load the return flights. Refreshing the return list once")
                }else if firstError==nil {firstError=now}
            }else{firstError=nil}
            if page.state==label {
                guard let expanded else {return page}
                if try page.expanded(expanded,query,out:label=="outbound") != nil {return page}
            }
        }while now<deadline
        throw ListingTimeout(label:label)
    }
    private func listingSegment(_ out:Bool,selectedOutbound:FareOffer?=nil)async throws->FareSegment{
        let label=out ? "outbound":"return"
        stage=label
        var page=try await listingWait(label,selectedOutbound:selectedOutbound)
        if page.more==true{
            _=try await listings("more")
            page=try await listingWait(label)
        }
        let options=try page.cards(query,out:out)
        note("Comparing \(options.count) Etihad \(label) option\(options.count==1 ? "":"s")")
        let pick=try await FareListing.choose(options,label:label,ask:ask)
        let fresh=try await listings()
        let checked=try fresh.cards(query,out:out)
        guard checked.contains(pick),checked.first?.usd==pick.usd,checked.first?.minutes==pick.minutes else{
            throw FareError("A Google Flights quote changed during comparison.")
        }
        note("Checking \(label) flight numbers and layover")
        _=try await listings("expand",id:pick.id)
        let expanded=try await listingWait(label,expanded:pick)
        guard let verified=try expanded.expanded(pick,query,out:out) else{throw FareError("Incomplete Etihad flight details.")}
        note("Verified \(verified.offer.tag) · \(verified.offer.duration)")
        _=try await listings("select",id:pick.id)
        return verified
    }
}

extension FareSearch {
    /// The planner sees a closed list of current origins and the last failure.
    /// Each reader has its own browser session and returns typed observations.
    /// A source failure cannot create a new approval, follow arbitrary links,
    /// bypass verification or turn a schedule into a confirmed fare.
    private func recover(ask:@escaping ResearchAsk) async throws->Object{
        let search=FareSources.search(query)
        note("Looking for other public sources with "+ReflectBrowser.providerName)
        var found=[SourceChoice]()
        do{
            found=try await discovery.discover(search,excluding:["etihad.com","google.com","flightconnections.com","booking.com"])
            record(["stage":"discovery","hosts":found.map(\.host)])
            found=FareSources.relevant(query,found:found)
            note("Found \(found.count) additional travel source\(found.count==1 ? "":"s")")
        }catch{
            try check()
            note("No readable search results. Checking the approved comparison and timetable sources")
        }
        var pool=FareSources.seed(query,found:found)
        var reason="We still need the round-trip total and flight times. Check a comparison site."
        var publicCount=0
        var lowest:(Double,Object)?
        while pool.hasNext {
            try check()
            let objective=query.description+(schedule.isEmpty ? " · lowest fare and flight times" : " · lowest fare, flight times already found")
            let choice:SourceChoice
            let rank:ResearchAsk={ [self] messages in
                try check()
                return try await PublicResearch.bounded(messages,ask:ask,seconds:min(110,600-(now-start)))
            }
            do{
                choice=try await pool.take(for:objective,after:reason,ask:rank,trace:{[self] step in
                    record(step)
                    if step["stage"] as? String=="source stop"{note("Model ended source selection");return}
                    note((step["by"] as? String=="model" ? "Model chose ":"Using search order · ")+(step["selected"] as? String ?? ""))
                })
            }catch{
                try check()
                guard !(error is CancellationError),lowest != nil || comparison != nil || !schedule.isEmpty || published != nil else{throw error}
                note("Source selection ended. Reporting only results already checked")
                break
            }
            try check()
            defer{close()}
            do{
                if choice.host=="www.google.com" {
                    let result=try await comparePublicListings()
                    if result["verified"] as? Bool==true {
                        if let (other,receipt)=lowest,let price=result["usd"] as? Double,other<price {
                            return receipt.merging(["events":events]){_,new in new}
                        }
                        return result
                    }
                    comparison=result
                    reason="Only the comparison listings were readable."
                } else if choice.host==FlightTimetable.host {
                    try await readTimetables()
                    if lowest==nil,let comparison {return comparison}
                    reason=schedule.isEmpty ? "Timetable was unavailable.":"Only schedules are confirmed. Need prices."
                } else {
                    if choice.host != "flights.booking.com" {
                        guard publicCount<2 else {continue}
                        publicCount+=1
                    }
                    note("Checking the route and both dates on "+choice.host)
                    let browser=ChromeSession()
                    chrome=browser
                    let objective=BrowserObjective(query:search,target:choice.url,trip:query)
                    let pages=try await UniversalBrowser.visit(choice,goal:objective,browser:browser,ask:ask,
                        check:check,note:note,record:record,done:{[self] page in
                            if page.text.lowercased().contains("find any flights that match"){return true}
                            return page.truncated==false && VisibleFare.inspect(page.ticketText,query:query) != nil
                        })
                    try check()
                    guard let last=pages.last else{throw FareError("No public results were visible.")}
                    let body=last.text,source=last.reference
                    if last.truncated==false,let verified=VisibleFare.inspect(last.ticketText,query:query),
                       let price=verified["usd"] as? Double,let message=verified["text"] as? String {
                        // The receipt, currency and all four flights must be present
                        // together in one stable view. Never join unrelated pages.
                        record(["stage":"visible receipt","host":choice.host,"url":last.url,"receipt":verified,
                                "stable":true,"truncated":false,"visible":last.ticketText])
                        if lowest==nil || price < (lowest?.0 ?? .infinity) {
                            lowest=(price,["text":message,"engine":"Chrome · "+choice.host,"verified":true,
                                           "sources":[source],"title":query.description])
                        }
                        note("Checked a complete public fare and four flights on "+choice.host)
                        reason="Compare other available round-trip listings."
                        continue
                    }
                    if choice.host=="flights.booking.com",body.lowercased().contains("find any flights that match") {
                        note("Booking.com returned no matching flights")
                        record(["stage":"public listing","host":choice.host,"datedPrice":false])
                        reason="No matching flights at Booking.com."
                        continue
                    }
                    let quote=last.truncated==false ? FareSources.publishedPrice(body,for:query):nil
                    if let quote,let url=source["url"] {
                        record(["stage":"public listing","host":choice.host,"datedPrice":true,"usd":quote,"url":url])
                        if published==nil || quote < (published?.0 ?? .infinity) {published=(quote,url)}
                        citations.append(source)
                        note("Found a matching published price. Checking for a live airline total")
                        reason="Published price only. Need airline confirmation."
                    }else{
                        record(["stage":"public listing","host":choice.host,"datedPrice":false])
                        reason="No exact-date round-trip price on "+choice.host;note(reason)
                    }
                }
            }catch{
                try check()
                if modelStopped || error is CancellationError {throw error}
                reason=choice.host+" was unavailable or could not verify the requested itinerary."
                note(choice.host+" · "+String(error.localizedDescription.prefix(150)))
            }
            if comparison != nil && !schedule.isEmpty {break}
        }
        if var result=lowest?.1 {result["events"]=events;return result}
        if var result=comparison {result["events"]=events;return result}
        guard !schedule.isEmpty || published != nil || observedOutbound != nil else {
            throw FareError("No source confirmed an Etihad fare or dated schedule for both requested airports.")
        }
        let head:String
        if let (value,url)=published {
            let total=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),value)
            head="**Published round-trip listing · USD \(total)**\n\n[Public listing](\(url)) · The airline did not confirm this price. It is not tied to any flight times below."
        }else if observedOutbound != nil {
            head="**No verified round-trip fare**\n\nEtihad did not confirm the final ticket total."
        }else{
            head="**Schedule only · No verified fare**\n\nThe booking sites did not provide an exact round-trip price. These timetable entries do not establish seat availability, through-ticket connections or the cheapest itinerary."
        }
        var parts=[head,query.description]
        if let (segment,minimum)=observedOutbound {
            let amount=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),minimum)
            let url=query.address.absoluteString
            if let (back,price)=observedReturn {
                let inbound=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),price)
                let sum=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),minimum+price)
                parts.append("[Etihad](\(url)) showed these two departure-day prices in one search. Their sum is **USD \(sum) before final verification**. The final price or availability may differ.")
                parts.append("**Outbound · from USD \(amount) · \(segment.offer.duration)**\n\n\(segment.lines)")
                parts.append("**Return · from USD \(inbound) · \(back.offer.duration)**\n\n\(back.lines)")
            }else{
                parts.append("**Outbound component only · from USD \(amount)**\n\n[Etihad](\(url)) showed this departure-day minimum as part of a round trip. The return still needs pricing.\n\n\(segment.lines)")
            }
            citations.append(["url":url,"title":"Etihad · Outbound flight details"])
            if !schedule.isEmpty {parts.append("**Other timetable information**\n\nThese scheduled connections do not establish availability or a combined ticket price.")}
        }
        parts+=schedule
        parts.append(schedule.isEmpty ? "All times are local. Nothing was booked.":"All times are local. Timetable arrival dates are inferred from flight durations and time zones. Nothing was booked.")
        let body=parts.joined(separator:"\n\n")
        return ["text":body,"partial":true,"verified":false,"scheduleOnly":published==nil && observedOutbound==nil,
                "events":events,"engine":"Automatic","sources":citations]
    }

    private func readTimetables()async throws{
        note("Checking dated Etihad schedules on "+FlightTimetable.host)
        let browser=ChromeSession()
        chrome=browser
        try await browser.start()
        try await browser.restrictHosts([FlightTimetable.host])
        for out in [true,false]{
            try check()
            let day=out ? query.start:query.end
            let heading=out ? "Outbound":"Return"
            do {
                let info=try await FlightTimetable.read(browser,query:query,out:out)
                try check()
                guard info["dated"] as? Bool==true,let lines=info["text"] as? String,!lines.isEmpty,
                      let ids=info["flights"] as? [String],!ids.isEmpty,
                      ids.allSatisfy({$0.range(of:#"^EY\s?\d{1,4}$"#,options:.regularExpression) != nil}) else{
                    throw FareError("No confirmed dated Etihad flights.")
                }
                let links=info["urls"] as? [String] ?? [info["url"] as? String ?? ""]
                guard !links.isEmpty, links.allSatisfy({URL(string:$0)?.host==FlightTimetable.host && $0.hasPrefix("https://")}) else {
                    throw FareError("Missing schedule sources.")
                }
                record(["stage":"timetable","day":day,"evidence":info])
                schedule.append("**\(heading) · \(day)**\n\n"+lines)
                citations += links.map{["url":$0,"title":"\(heading) · Etihad schedule · \(day)"]}
                note("Read \(heading.lowercased()) timetable for \(day)")
                if browser.documentStatus.map({[401,403,429].contains($0)})==true {break}
            }catch{
                try check()
                note(heading+" schedule · "+String(error.localizedDescription.prefix(120)))
                if browser.documentStatus.map({[401,403,429].contains($0)})==true || error is CancellationError {break}
            }
        }
    }
}

/// The private airline document stays a native sibling of the chat, with no
/// script bridge to the workspace. The only clickable control hides the preview.
@MainActor private final class AirlinePreview:NSVisualEffectView {
    private let dismiss=NSButton()
    init(page:WKWebView,host:NSView){
        let w:CGFloat=240,h:CGFloat=180
        super.init(frame:NSRect(x:host.bounds.width-w-24,y:host.bounds.height-h-116,width:w+8,height:h+40))
        autoresizingMask=[.minXMargin,.minYMargin]
        material = .popover;state = .active
        wantsLayer=true;layer?.cornerRadius=12;layer?.masksToBounds=true
        let title=NSTextField(labelWithString:"Etihad · Live preview")
        title.font = .systemFont(ofSize:13,weight:.semibold)
        title.frame=NSRect(x:12,y:h+11,width:w-44,height:20)
        addSubview(title)
        dismiss.frame=NSRect(x:w-28,y:h+6,width:32,height:32)
        dismiss.title="";dismiss.isBordered=false
        dismiss.image=NSImage(systemSymbolName:"xmark",accessibilityDescription:nil)
        dismiss.setAccessibilityLabel("Hide live preview")
        dismiss.toolTip="Hide preview and continue searching"
        dismiss.target=self;dismiss.action=#selector(hidePreview)
        addSubview(dismiss)
        let viewport=NSView(frame:NSRect(x:4,y:4,width:w,height:h))
        viewport.bounds=page.frame
        viewport.wantsLayer=true;viewport.layer?.masksToBounds=true
        viewport.setAccessibilityElement(false)
        viewport.setAccessibilityChildren([])
        viewport.addSubview(page)
        addSubview(viewport)
        host.addSubview(self)
    }
    required init?(coder:NSCoder){fatalError()}
    override func hitTest(_ point:NSPoint)->NSView?{
        guard let result=super.hitTest(point) else{return nil}
        return result===dismiss ? dismiss:self
    }
    @objc private func hidePreview(){removeFromSuperview()}
}
