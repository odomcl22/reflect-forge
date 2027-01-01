// ./build.command --interaction-qa
// "./build/InteractionQA.app/Contents/MacOS/Reflect Forge" --reading-qa
// The permissions test uses the QA app's private Sample directory. The
// transcript is fictional and its references never load a URL.
#if QA && INTERACTION_QA && READING_QA
import AppKit
import WebKit

@MainActor enum ReadingQA {
    // This runs while the real native bridge is installed. Bind every tool
    // check to this launch's disposable project, never a recent user folder.
    static func checkPreferences(_ web:WKWebView,_ window:NSWindow,_ storage:URL,
                                 capture:@MainActor (String) async throws -> Void) async throws {
        guard storage.lastPathComponent.hasPrefix("qa-session-"),
              storage.deletingLastPathComponent().lastPathComponent=="build" else {
            throw App.Problem("Expected an isolated QA profile.")
        }
        let sample=storage.appendingPathComponent("Sample")
        guard sample.resolvingSymlinksInPath().path==sample.standardizedFileURL.path else {
            throw App.Problem("The QA sample must not be redirected.")
        }
        @MainActor func js(_ code:String) async throws {
            do {
                _=try await web.callAsyncJavaScript(code,arguments:["sample":sample.path],in:nil,contentWorld:.page)
            } catch {
                let reason=(error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                throw App.Problem("Project settings QA failed. "+reason)
            }
        }
        try await js(#"""
          if(project || projects[0]!==sample || active || modal.open)throw Error('Expected only the isolated Sample project')
          window.qaInitialMode=mode
          await changeProject(projects[0])
          if(project?.path!==sample || project.access!=='review')throw Error('Incorrect initial project or access')
          window.qaDialog=selector=>{
            const field=modal.querySelector(selector)
            if(!modal.open || !field || field.disabled || !modal.contains(document.activeElement))throw Error('Missing focused dialog for '+selector)
            if(modal.scrollWidth>modal.clientWidth+1 || modal.getBoundingClientRect().bottom>innerHeight+1)throw Error('Overflow in '+selector)
            field.focus({preventScroll:true})
            if(document.activeElement!==field)throw Error('Cannot focus '+selector)
          }
          window.qaAccess=async level=>{
            const select=modal.querySelector('#projectAccess'),button=modal.querySelector('[data-action=accessSave]')
            if(!['read','review'].includes(level) || project?.path!==sample || !button)throw Error('Invalid QA access change')
            select.value=level
            select.dispatchEvent(new Event('change',{bubbles:true}))
            if(button.disabled || select.value!==level)throw Error('Cannot select '+level)
            await action('accessSave','',button)
            if(modal.open || project.access!==level)throw Error('Could not save '+level)
          }
          await action('projectSettings')
          qaDialog('#projectAccess')
          const select=modal.querySelector('#projectAccess')
          if(select.value!=='review' || [...select.options].map(o=>o.value).sort().join()!=='edit,full,read,review')
            throw Error('Unexpected access choices')
        """#)
        try await capture("ReadingProjectSettings")
        try await js(#"""
          await qaAccess('read')
          await changeProject('')
          await changeProject(sample)
          if(project?.path!==sample || project.access!=='read')throw Error('Read-only did not survive reopening the fixture')
          const read=await tool('read',{path:'README.md'})
          if(!read.content?.includes('A tiny project for testing Reflect Forge.'))throw Error('Sample read failed')
          try {
            for(const [name,args] of [['propose',{path:'qa-unused.txt',content:'unused',createOnly:true}],['run',{command:'true'}]]){
              if(project?.path!==sample || project.access!=='read')throw Error('QA project changed')
              try {await tool(name,args)}
              catch(error){
                if(String(error?.message||error).includes('Project permissions'))continue
                throw error
              }
              throw Error('Native bridge allowed '+name+' while read-only')
            }
          }finally{
            await action('projectSettings')
            await qaAccess('review')
          }
          await changeProject('')
          await changeProject(sample)
          if(project?.path!==sample || project.access!=='review')throw Error('Review access was not restored')
          clearTimeout(toastTimer)
          $('#toast').hidden=true
        """#)
        print("PASS QA project settings, read-only persistence, reading allowed, native proposal and command denied, review restored.")
        window.setContentSize(NSSize(width:860,height:580))
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(220))
        try await js(#"""
          if(innerWidth>880)throw Error('Expected a compact window')
          await action('settings')
          qaDialog('#appearance')
          const save=modal.querySelector('[data-action=saveSettings]')
          if(!save)throw Error('Settings actions missing')
          save.scrollIntoView({block:'nearest'})
          const r=save.getBoundingClientRect()
          if(!save.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)))throw Error('Settings save is inaccessible')
          modal.scrollTop=0
        """#)
        try await capture("ReadingSettings")
        try await js(#"""
          modal.close()
          models('gguf',{file:'',endpoint:''})
          qaDialog('#gguf')
          const tabs=modal.querySelectorAll('.seg [data-action=provider]')
          if(!tabs.length || [...tabs].some(b=>b.scrollWidth>b.clientWidth+1 || b.clientHeight<28))throw Error('Model picker tabs clipped')
        """#)
        try await capture("ReadingModels")
        try await js(#"""
          modal.close()
          await openAbilities()
          qaDialog('#abilityHub nav button')
          const panel=modal.querySelector('.abBody')
          if(!panel || !panel.clientHeight || panel.scrollWidth>panel.clientWidth+1)throw Error('Abilities panel clipped')
        """#)
        try await capture("ReadingAbilities")
        try await js(#"""
          modal.close()
          mode=window.qaInitialMode
          await changeProject('')
          delete window.qaInitialMode
          delete window.qaAccess
          delete window.qaDialog
          if(project!==null || modal.open || studio || active || browserOpen)throw Error('Project UI not reset')
        """#)
        print("PASS Compact settings, model picker, abilities, modal focus and reachable controls.")
    }

    // Even a regression in the confirmation dialog cannot open a browser,
    // write to the clipboard, save a session or reach the network.
    private final class Offline:NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        var unexpected=[String]()
        func userContentController(_ controller:WKUserContentController, didReceive message:WKScriptMessage,
                                   replyHandler reply:@escaping (Any?,String?)->Void) {
            let op=(message.body as? [String:Any])?["op"] as? String ?? "unknown"
            if op=="appearance" {reply(true,nil);return}
            unexpected.append(op)
            reply(nil,"Reading QA is offline.")
        }
        func webView(_ webView:WKWebView, decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            unexpected.append("navigation")
            decisionHandler(.cancel)
        }
    }

    static func check(_ web:WKWebView,_ window:NSWindow,
                      capture:@MainActor (String) async throws -> Void) async throws {
        let gate=Offline(), bridge=web.configuration.userContentController
        web.navigationDelegate=gate
        bridge.removeScriptMessageHandler(forName:"reflect",contentWorld:.page)
        bridge.addScriptMessageHandler(gate,contentWorld:.page,name:"reflect")
        @MainActor func js(_ body:String,_ args:[String:Any]=[:]) async throws {
            do {_=try await web.callAsyncJavaScript(body,arguments:args,in:nil,contentWorld:.page)}
            catch {
                let detail=(error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                throw App.Problem("Reading QA failed. "+(detail ?? error.localizedDescription))
            }
            if !gate.unexpected.isEmpty {throw App.Problem("Unexpected operation in reading QA. "+gate.unexpected.joined(separator:", "))}
        }
        @MainActor func scene(_ name:String, _ target:String) async throws {
            try await js(#"""
              const top=target && log.querySelector(target)
              if(target && !top)throw Error('Missing scene '+target)
              log.scrollTop=top ? log.scrollTop+top.getBoundingClientRect().top-log.getBoundingClientRect().top-20 : 0
              document.activeElement?.blur()
            """#,["target":target])
            try await capture("Reading"+name)
        }

        try await js(fixture)
        for compact in [false,true] {
            let size=compact ? NSSize(width:860,height:580):NSSize(width:1270,height:824)
            window.setContentSize(size)
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(220))
            for theme in ["graphite","paper","ocean","contrast"] {
                window.appearance=NSAppearance(named:theme=="paper" ? .aqua:.darkAqua)
                try await js(layout,["theme":theme,"compact":compact])
                switch (theme,compact) {
                case ("graphite",false):
                    try await scene("Overview","")
                    try await js(#"""
                      const group=log.querySelector('.activityGroup'), refs=log.querySelector('.sourceList')
                      const copy=group.querySelector('[data-action=copyCommand][aria-label]')
                      qaReading.require(copy && group.querySelectorAll('.activityItem').length===2,'Incomplete command grouping')
                      qaReading.open(copy)
                      qaReading.open(refs)
                      qaReading.require(group.innerText.includes('swift test') && group.innerText.includes('12 tests passed') &&
                                        group.innerText.includes('Exit 0'),'Missing command, exit status or captured output')
                      qaReading.require(refs.querySelectorAll('[data-action=openReference]').length===1 &&
                                        refs.innerText.includes('Design'),'Reference list included an unvisited page')
                      render(false)
                      qaReading.require(log.querySelector('.activityGroup[open] .activityItem details[open]') &&
                                        log.querySelector('.sourceList[open]'),'Activity or sources collapsed during refresh')
                    """#)
                    try await scene("Activity","")
                    try await js("log.querySelectorAll('details').forEach(el=>el.open=false)")
                case ("paper",false):
                    try await scene("Chart",".markdown > h3")
                case ("ocean",false):
                    try await scene("Flow",".markdown > h3:last-of-type")
                case ("paper",true):
                    try await scene("Compact",".markdown > h2")
                case ("contrast",true):
                    try await js(#"""
                      qaReading.wrap().click()
                      render(false)
                      qaReading.require(qaReading.wrap().closest('.source.wrap'),'Code wrapping was lost during refresh')
                    """#)
                    try await scene("Code",".markdown > .source")
                    try await js("qaReading.wrap().click()")
                default:break
                }
            }
        }
        print("PASS Offline conversation, activity, checklists, table, quote, figures, source controls and wrapping in four themes at two window sizes.")
        window.setContentSize(NSSize(width:1270,height:824))
        window.appearance=NSAppearance(named:.darkAqua)
        try await Task.sleep(for:.milliseconds(200))
        try await js(#"""
          prefs.theme='graphite';applyTheme()
          const {require}=qaReading
          const table=log.querySelector('.readingTable'),row=table.querySelector('thead tr')
          const headings=row.innerHTML
          row.insertAdjacentHTML('beforeend',headings.repeat(4))
          require(table.scrollWidth>table.clientWidth && log.scrollWidth<=log.clientWidth+1,'Wide table escaped its scroll region')
          table.scrollLeft=200
          require(table.scrollLeft>0,'Wide table cannot scroll')
          row.innerHTML=headings
          const chart=log.querySelector('.forgeFigure')
          chart.querySelector('summary').click()
          require(chart.querySelector('tbody tr:last-child td').innerText==='12','Missing chart data equivalent')
          chart.querySelector('summary').click()
          const source=chart.querySelector('details:last-child')
          source.querySelector('summary').click()
          require(source.open && source.querySelector('code').textContent===qaReading.chart,'Figure source changed')
          source.querySelector('summary').click()
          document.documentElement.style.fontSize='18px'
          require(log.scrollWidth<=log.clientWidth+1,'Large text broke the reading column')
          document.documentElement.style.removeProperty('font-size')
        """#)
        for selector in [".readingLink",".sourceList [data-action=openReference]"] {
            try await js(#"""
              const link=log.querySelector(selector)
              if(!link)throw Error('Missing reference control '+selector)
              qaReading.open(link)
              link.scrollIntoView({block:'center'})
              link.focus()
              qaReading.require(document.activeElement===link,'Reference cannot receive focus')
              link.click()
              await new Promise(resolve=>setTimeout(resolve,80))
              qaReading.require(modal.open && modal.querySelector('#confirm') && modal.innerText.includes(link.dataset.url),
                                'Confirmation missing or incorrect destination')
              qaReading.require(!browserOpen && modal.contains(document.activeElement),'Lost modal focus or opened browser')
            """#,["selector":selector])
            if selector==".readingLink" {try await capture("ReadingReference")}
            try await js(#"""
              const cancel=modal.querySelector('.actions [data-action=close]')
              if(!cancel)throw Error('Missing Cancel')
              cancel.click()
              await new Promise(resolve=>setTimeout(resolve,80))
              qaReading.require(!modal.open && !browserOpen && !active,'Cancellation left the browser or task running')
            """#)
        }
        print("PASS Scroll containment, enlarged text, figure data and source, focus, both link confirmations and cancellation without navigation.")
    }

    private static let fixture=#"""
      if(active||approval||browserOpen||modal.open)throw Error('Close previous QA surfaces before the reading scene')
      const chart=JSON.stringify({type:'bar',title:'Time to restore focus',unit:'ms',
        labels:['Build 1','Build 2','Build 3','Build 4','Build 5'],values:[46,36,29,21,12]})
      const code=['func testFocusAfterDismissal() {','    openSettings()','    dismissSettings()',
        '    XCTAssertTrue(settingsButton.hasKeyboardFocus, "Closing the sheet should return focus to the Settings button that opened it.")','}'].join('\n')
      window.qaReading={
        chart,code,
        require(ok,message){if(!ok)throw Error(message)},
        wrap:()=>log.querySelector('.markdown > .source [data-action=wrapCode]'),
        open(el){for(let d=el;d&&d!==log;d=d.parentElement)if(d.tagName==='DETAILS')d.open=true}
      }
      const text=[
        '# Keyboard focus is back',
        '**All 12 tests passed.** One VoiceOver check remains before release.',
        '- [x] Return focus to Settings after dismissal.','- [ ] Confirm the announcement with VoiceOver.',
        '| Check | Before | Now |','|:---|---:|---:|','| Focus delay | 46 ms | 12 ms |','| Failed tests | 3 | 0 |',
        '## Focus across five builds',
        'The delay fell by **34 ms** between the first build and the last.',
        '~~~chart',chart,'~~~',
        '## Keyboard path',
        '~~~mermaid','flowchart LR','A[Open Settings] --> B[Dismiss sheet] --> C[Restore focus]','~~~',
        '~~~swift',code,'~~~',
        '> After closing the sheet, press Tab once.','> Focus should move to the next control.',
        'See [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/).'
      ].join('\n')
      config={kind:'cli',model:'Offline example'}
      session={id:'reading-qa',title:'Keyboard focus review',mode:'Agent',events:[
        {type:'user',text:'Is the Settings sheet ready to ship? Show me what changed.'},
        {type:'tool',kind:'run',command:'swift test',text:'Command swift test',detail:'12 tests passed in 0.18 seconds.',exitCode:0},
        {type:'tool',kind:'webRead',text:'Read page',detail:'Apple Design',
          sources:[{kind:'read',url:'https://developer.apple.com/design/',title:'Design'}]},
        {type:'assistant',model:'Offline example',text}
      ]}
      sessions=[session];projects=[];project=null;mode='Agent'
      resetSession(session)
      log.scrollTop=0
    """#

    private static let layout=#"""
      const {require,wrap,code}=qaReading
      prefs.theme=theme;applyTheme()
      await new Promise(resolve=>setTimeout(resolve,60))
      require(document.documentElement.dataset.theme===theme,'Wrong theme '+theme)
      require(compact ? innerWidth<=880 : innerWidth>1000,'Unexpected window width '+innerWidth)
      require(log.querySelector('.activityGroup') && log.querySelector('.sourceList'),'Missing grouped activity or sources')
      const md=log.querySelector('.markdown'),figures=md.querySelectorAll('.forgeFigure')
      require(md.querySelectorAll('.readingTask > svg[role=img][aria-label]').length===2,'Task status unavailable')
      require(md.querySelectorAll('.readingTable th[scope=col]').length===3,'Table lost headers')
      require(md.querySelectorAll('blockquote').length===1 && md.querySelector('blockquote').innerText.includes('next control'),'Quote grouping')
      require(!md.querySelector('a,script,iframe,img,[onclick],[href]'),'Active external content')
      require(figures.length===2 && figures[0].querySelectorAll('rect.bar').length===5 &&
              figures[1].querySelectorAll('path.connector').length===2,'Missing chart or flowchart')
      for(const figure of figures){
        const box=figure.querySelector('.figureView[tabindex="0"] svg')?.getBoundingClientRect()
        require(box && box.width>200 && box.height>60,'Unreadable figure')
      }
      const button=wrap(), pre=button.closest('.source').querySelector('pre')
      require(pre.querySelector('code').textContent===code,'Code changed during rendering')
      require(pre.tabIndex===0 && pre.scrollWidth>pre.clientWidth,'Expected a scrollable code sample')
      require(button.closest('.source').querySelector('[data-action=copyCode][aria-label]'),'Missing accessible copy action')
      button.focus({preventScroll:true})
      require(document.activeElement===button,'Wrap cannot receive focus')
      button.click()
      require(button.ariaPressed==='true' && button.closest('.source.wrap') && pre.scrollWidth<=pre.clientWidth+1,'Wrap did not contain the long line')
      button.click()
      require(button.ariaPressed==='false' && !button.closest('.source.wrap') && pre.scrollWidth>pre.clientWidth,'Cannot restore horizontal scrolling')
      require(log.scrollWidth<=log.clientWidth+1 && md.scrollWidth<=md.clientWidth+1,'Horizontal overflow in '+theme)
    """#
}
#endif
