// Built only by ./build.command --game-qa. Keep fixture replies and projects
// isolated from the release app, personal sessions and the live model trial.
import AppKit
import WebKit
@MainActor enum WindowQA {
    static func run(_ web:WKWebView, _ window:NSWindow, _ storage:URL, _ surface:DesktopSurface) {
        Task { @MainActor in
            let project=storage.appendingPathComponent("Sample")
            let build=storage.deletingLastPathComponent()
            @MainActor func js(_ code:String) async throws -> Any? {
                try await web.callAsyncJavaScript(code,arguments:["projectPath":project.path],in:nil,contentWorld:.page)
            }
            @MainActor func wait(_ condition:String) async throws {
                for _ in 0..<160 {
                    if try await js("return !!("+condition+")") as? Bool == true{return}
                    try await Task.sleep(for:.milliseconds(120))
                }
                let snapshot=try await js("return document.body.innerText") as? String ?? ""
                throw App.Problem("Timeout checking "+condition+"\n"+String(snapshot.prefix(1800)))
            }
            @MainActor func capture(_ name:String) async throws {
                try await Task.sleep(for:.milliseconds(350))
                let config=WKSnapshotConfiguration()
                config.snapshotWidth=NSNumber(value:Double(web.bounds.width))
                let image=try await web.takeSnapshot(configuration:config)
                try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:build.appendingPathComponent(name+".png"))
            }
            do {
                try await wait("window.reflectReady")
                try await wait("document.title==='Reflect Forge' && document.querySelector('.brand').textContent.trim()==='Reflect Forge' && input.getAttribute('aria-label')==='Message Reflect Forge'")
                guard window.title=="Reflect Forge" else {throw App.Problem("Incorrect app title")}
                try await capture("Preview")
                _=try await js("await action('computer')")
                try await wait("document.querySelector('[data-pilot=practice]') && !ForgeComputer.target()")
                try await capture("ComputerStart")
                _=try await js("document.querySelector('[data-pilot=practice]').click()")
                try await wait("ForgeComputer.quick() && document.querySelector('#pcScratch')")
                _=try await js("draft('Click Pin note');await action('send')")
                try await wait("document.querySelector('.pcPin').ariaChecked==='false' && document.querySelector('#pcNotice').innerText.includes('Dry run')")
                _=try await js("""
                    document.querySelector('[data-pilot=mode][data-key=guide]').click()
                    draft('Click Pin note');await action('send');draft('Click Pin note')
                    """)
                try await wait("document.querySelector('.pcPin.pcHighlight')?.ariaChecked==='false' && document.querySelector('.pcTabs .isOn').dataset.key==='guide'")
                try await capture("ComputerUse")
                _=try await js("document.querySelector('[data-pilot=mode][data-key=background]').click();await action('send')")
                try await wait("document.querySelector('.pcPin').ariaChecked==='true'")
                _=try await js("document.querySelector('[data-pilot=mode][data-key=foreground]').click();draft('Type . into Note');await action('send')")
                try await wait("document.querySelector('#pcScratch').value.endsWith('.') && !input.value && document.querySelectorAll('#pcHistory>div').length===4")
                _=try await js("document.querySelector('[data-pilot=agent]').click()")
                try await wait("!ForgeComputer.quick() && mode==='Agent' && !document.querySelector('#main').classList.contains('pcQuick')")
                _=try await js("""
                    window.restorePracticeQA=(()=>{const originals={chat,config};return ()=>{chat=originals.chat;config=originals.config;resetSession()}})()
                    config={kind:'cli',model:'Window test fixture'}
                    const replies=['I will inspect the controls.', JSON.stringify({tool:'desktop',args:{op:'observe'}}),
                      JSON.stringify({tool:'desktop',args:{op:'press',ref:'e2'}}),'The practice checkbox was toggled.']
                    chat=async()=>{if(!replies.length)throw Error('Unexpected call');return replies.shift()}
                    draft('Inspect the practice pad and toggle the checkbox.')
                    send()
                    """)
                try await wait("approval && approval.html.includes('Pin note') && document.querySelector('.pcPin').ariaChecked==='true'")
                try await capture("PracticeAgent")
                _=try await js("document.querySelector('[data-action=approve]').click()")
                try await wait("!active && document.querySelector('.pcPin').ariaChecked==='false' && session.events.some(e=>e.type==='assistant' && e.text.includes('Practice pad only.'))")
                try await wait("session.events.filter(e=>e.type==='tool').length===2 && !session.events.some(e=>e.detail?.includes('Pin note'))")
                _=try await js("await action('computer'); window.restorePracticeQA()")
                try await wait("!ForgeComputer.opened() && !ForgeComputer.target() && !document.querySelector('#pcScratch')")
                print("PASS Standalone practice agent recovered from a plan, observed controls and waited for approval before a simulated press.")
                print("PASS Computer use practice pad, dry run, guide, background, foreground, agent switch and disconnect.")
                _=try await js("await window.openAbilities()")
                try await wait("document.querySelector('#abilityHub') && document.querySelector('#rail [data-action=training]').hidden")
                try await capture("Abilities")
                _=try await js("document.querySelector('#abilityHub [data-key=training]').click()")
                try await wait("!document.querySelector('#rail [data-action=training]').hidden && document.querySelector('#abilityHub [data-key=training]').ariaChecked==='true'")
                _=try await js("document.querySelector('#abilityHub [data-key=training]').click()")
                try await wait("document.querySelector('#abilityHub [data-key=training]').ariaChecked==='false'")
                _=try await js("document.querySelector('[data-ab=voice]').click()")
                try await wait("document.querySelector('#speechStatus') && !document.querySelector('#speechStatus').textContent.includes('Checking')")
                try await capture("VoiceModels")
                _=try await js("document.querySelector('#speechBack').click()")
                try await wait("document.querySelector('#abilityHub')")
                _=try await js("await openAbilities('connections')")
                try await capture("Connections")
                _=try await js("document.querySelector('[data-ab=freefall]').click()")
                try await wait("document.querySelector('#serverArgs').value==='mcp'")
                _=try await js("""
                    await openAbilities('plugins')
                    document.querySelector('[data-ab=import]').click()
                    document.querySelector('#manifest').value=JSON.stringify({version:1,id:'example',title:'Review',
                      description:'A test package',skills:[{name:'review-sample',mode:'Plan',includes:['source-check'],text:'Inspect the current example.'}]})
                    document.querySelector('[data-ab=install]').click()
                    """)
                try await wait("document.querySelector('[data-ab=remove]') && !ForgeAbilities.allSkills().some(s=>s.name==='review-sample')")
                _=try await js("document.querySelector('#abilityHub [data-key^=package]').click()")
                try await wait("ForgeAbilities.expand('review-sample').text.includes('primary documentation')")
                _=try await js("await openAbilities('skills');document.querySelector('[data-key=review-sample]').click()")
                try await wait("!modal.open && mode==='Plan' && input.value.includes('Inspect the current example.')")
                _=try await js("draft('');mode='Agent';nav()")
                print("PASS Abilities, training visibility, voice selection panel, Freefall preset and combined plugin preview.")
                _=try await js("models('bonsai')")
                if try await js("return !!bonsaiSuggestion") as? Bool == true {
                    try await wait("document.querySelector('#modelName').value===bonsaiSuggestion.model && !document.querySelector('#modelName').disabled")
                    try await capture("BonsaiModels")
                    print("PASS Discovered local Bonsai checkpoints without starting a model.")
                } else {
                    try await wait("document.querySelector('#modelName').disabled")
                    print("SKIP No adjacent Bonsai installation. Picker offers manual setup.")
                }
                _=try await js("""
                    modal.close()
                    await changeProject(projectPath)
                    await action('flows')
                    document.querySelector('[data-f=library]').click()
                    """)
                try await capture("FlowLibrary")
                _=try await js("""
                    document.querySelector('[data-f=gameQA]').click()
                    document.querySelector('[aria-label="Edit Output"]').click()
                    """)
                try await wait("document.querySelector('.rf-editor').innerText.includes('Report')")
                try await capture("GameNodes")
                _=try await js("document.querySelector('[aria-label=\"Edit Test\"]').click()")
                try await capture("TestNode")
                _=try await js("""
                    document.querySelector('[aria-label="Edit Inspect"]').click()
                    const picker=document.querySelector('[data-key=skill]')
                    picker.value='review-sample'
                    picker.dispatchEvent(new Event('change',{bubbles:true}))
                    document.querySelector('.rf-skill').open=true
                    """)
                try await wait("document.querySelector('.rf-skill p').textContent.includes('Inspect the current example.')")
                try await capture("LinkedSkill")
                _=try await js("""
                    const picker=document.querySelector('[data-key=skill]')
                    picker.value=''
                    picker.dispatchEvent(new Event('change',{bubbles:true}))
                    document.querySelector('[aria-label="Edit Test"]').click()
                    """)
                _=try await js("""
                    document.querySelector('[data-f=add]').click()
                    document.querySelector('[data-f=insert][data-v=reviewer]').click()
                    const name=document.querySelector('[data-key=name]')
                    name.value='Controls'
                    name.dispatchEvent(new Event('input',{bubbles:true}))
                    const prompt=document.querySelector('[data-key=instructions]')
                    prompt.value='Inspect the input handlers. Identify the keys and flag any untested controls.'
                    prompt.dispatchEvent(new Event('input',{bubbles:true}))
                    document.querySelector('[aria-label="Edit Output"]').click()
                    """)
                try await wait("document.querySelector('.rf-editor').innerText.includes('Controls')")
                try await capture("ExtendedNodes")
                _=try await js("""
                    document.querySelector('[aria-label="Edit Controls"]').click()
                    document.querySelector('[data-f=remove]').click()
                    """)
                try await wait("!document.querySelector('[aria-label=\"Edit Controls\"]')")
                print("PASS Game QA template, inspect, insert a reviewer, inspect order and remove.")
                try Data("<!doctype html><html><body><button onclick='this.textContent=String(Date.now())'>Click</button><script>setInterval(()=>document.querySelector('button').textContent=String(Date.now()),60)</script></body></html>".utf8).write(to:project.appendingPathComponent("index.html"))
                _=try await js("""
                    config={kind:'cli',model:'Window test fixture'}
                    const replies=[JSON.stringify({tool:'read',args:{path:'index.html'}}),'Inspected the test fixture.',
                      JSON.stringify({tool:'gameCheck',args:{path:'index.html'}}),'The fixture was checked.','Fixture handoff complete.']
                    chat=async()=>{if(!replies.length)throw Error("Unexpected call");return replies.shift()}
                    document.querySelector('[data-f=run]').click()
                    """)
                try await wait("approval && approval.html.includes('Test the saved game')")
                _=try await js("document.querySelector('[data-action=approve]').click()")
                try await wait("!active")
                try await wait("session.events.filter(e=>e.type==='assistant').map(e=>e.agent).join(',')==='Inspect,Test,Report' && session.events.some(e=>e.type==='tool' && e.exitCode===0 && e.detail.includes('WebKit'))")
                print("PASS Game QA ran using scripted role replies and a real native browser check.")
                _=try await js("""
                    resetSession()
                    mode='Agent'
                    let round=0
                    chat=async messages=>{
                      if(!round++)return JSON.stringify({tool:'askUser',args:{question:'Which controls should I check first?',options:['Arrow keys','Touch controls','Both']}})
                      if(!messages.some(m=>m.content.includes('clarification: Both')))throw Error('Lost the clarification')
                      return 'The demo received both control types.'
                    }
                    draft('Review the controls for Orbit Rally. Ask me which input methods to cover first.')
                    send()
                    """)
                try await wait("active?.question && !document.querySelector('#clarify').hidden")
                try await capture("Clarify")
                _=try await js("document.querySelectorAll('[data-ab=answer]')[2].click()")
                try await wait("!active && session.events.some(e=>e.type==='assistant' && e.text.includes('both control types'))")
                print("PASS Clarification was delivered to the same run.")
                if CommandLine.arguments.contains("--web"){
                    _=try await js("await toggleBrowser()")
                    guard let pane=surface.browser else{throw App.Problem("Browser missing")}
                    var readOK=false
                    for url in ["https://www.swift.org/","https://developer.apple.com/swift/"]{
                        do{
                            let ref=try await pane.research("webRead",["url":url])
                            let sample=String((ref["text"] as? String ?? "").prefix(220))
                            if sample.contains("Swift"){
                                print("PASS WebKit read the public page.",url)
                                readOK=true
                                break
                            }
                            print("Unexpected response from",url)
                        }catch{print("Web read error",error)}
                    }
                    let results=try await pane.research("webSearch",["query":"Swift Apple documentation developer.apple.com"])
                    let links=results["links"] as? [[String:String]] ?? []
                    guard links.contains(where:{$0["url"]?.contains("developer.apple.com")==true}) else{throw App.Problem("Search yielded no Apple documentation link. "+String((results["text"] as? String ?? "").prefix(160)))}
                    print("PASS Web search returned an Apple documentation link.")
                    guard readOK else{throw App.Problem("No readable public page.")}
                }
                fflush(stdout)
                exit(0)
            }catch{print("FAIL",error);fflush(stdout);exit(1)}
        }
    }
}
