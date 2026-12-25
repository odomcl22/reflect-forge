import AppKit
import WebKit

// Compiled only into ForgeQA.app. No production JavaScript automation surface.
@MainActor
enum WindowQA {
    static func run(_ web:WKWebView, _ window:NSWindow, _ storage:URL, _ surface:DesktopSurface){
        let build=storage.deletingLastPathComponent()
        let root=storage.appendingPathComponent("Sample")
        let adapter=FileManager.default.currentDirectoryPath+"/Examples/reflect-demo.py"
        let multiStep=FileManager.default.currentDirectoryPath+"/Tests/multistep.py"
        let note=root.appendingPathComponent("reflect-note.md")
        let page=root.appendingPathComponent("trail.html")
        Task { @MainActor in
            @MainActor func js(_ script:String) async throws -> Any? {
                try await web.callAsyncJavaScript(script, arguments:["fixture":root.path,"executable":adapter,"pageAdapter":multiStep],in:nil,contentWorld:.page)
            }
            @MainActor func wait(_ condition:String) async throws {
                for _ in 0..<100 {
                    if try await js("return !!("+condition+")") as? Bool == true {return}
                    try await Task.sleep(for:.milliseconds(90))
                }
                let text=try await js("return document.body.innerText") as? String ?? ""
                throw App.Problem("Timed out waiting for \(condition)\n\(text.prefix(2200))")
            }
            @MainActor func snap(_ name:String) async throws {
                try await Task.sleep(for:.milliseconds(300))
                let settings=WKSnapshotConfiguration()
                settings.snapshotWidth=NSNumber(value:Double(web.bounds.width))
                let image=try await web.takeSnapshot(configuration:settings)
                let png=NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                try png.write(to:build.appendingPathComponent(name+".png"))
            }
            do{
                try await wait("window.reflectReady")
                for dx in [205.0,285.0,web.bounds.width-35] {
                    let point=NSPoint(x:dx,y:web.bounds.height-26)
                    if let hit=web.superview?.hitTest(point){
                        print("Title bar hit",dx,type(of:hit))
                    }
                }
                guard window.title=="Reflect Forge",Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String=="Reflect Forge" else { throw App.Problem("Incorrect app name") }
                try await wait("document.title==='Reflect Forge' && document.querySelector('.brand').textContent.trim()==='Reflect Forge' && input.getAttribute('aria-label')==='Message Reflect Forge'")
                print("PASS Reflect Forge window and interface identity")
                try await snap("Home")
                _=try await js("""
                  draft('Please check my work.')
                  input.setSelectionRange(input.value.length,input.value.length)
                  await action('dictate')
                  if(!voice.busy)throw Error('Could not start the speech test')
                  window.waveTest=setInterval(()=>window.voiceLevel(.65+.33*Math.sin(performance.now()*.02)),60)
                  """)
                try await Task.sleep(for:.milliseconds(2300))
                try await snap("Voice")
                _=try await js("""
                  clearInterval(window.waveTest)
                  await action('dictate')
                  """)
                try await wait("!voice.busy && !session && input.value.startsWith('Please check my work. Open Reflect Forge') && input.value.toLowerCase().includes('do not edit any files')")
                try await snap("Transcript")
                _=try await js("""
                  const before=input.value
                  await action('dictate')
                  await action('dictateCancel')
                  if(input.value!==before || voice.busy || session)throw Error('Cancel changed the draft')
                  draft('')
                  """)
                print("PASS Local speech transcription, negation, editable draft, cancellation and no automatic send")
                _=try await js("await action('models')")
                try await snap("Models")
                _=try await js("""
                    modal.close()
                    await openAbilities()
                    document.querySelector('#abilityHub [data-key=training]').click()
                    """)
                try await wait("document.querySelector('#abilityHub [data-key=training]').ariaChecked==='true'")
                _=try await js("""
                    modal.close()
                    await action('training')
                    if(trainConfig.model)await trainAction('trainInspect')
                    """)
                try await wait("!trainConfig.model || trainingPreview?.count===4")
                try await snap("Training")
                _=try await js("closeStudio();await action('browser')")
                guard let browser=surface.browser else {throw App.Problem("Browser did not open")}
                _=try await browser.qaShare()
                try await wait("input.value.includes('Scoped page excerpt') && mode==='Chat' && !session")
                try await snap("Shared")
                _=try await js("await action('browser');draft('');mode='Agent';nav()")
                let read=try await Task.detached {try ScreenshotReview.text(at:build.appendingPathComponent("Home.png"))}.value
                guard read.lowercased().contains("session") else {throw App.Problem("Screenshot OCR failed")}
                print("PASS Browser share and local screenshot OCR")
                _=try await js("""
                    modal.close()
                    await changeProject(fixture)
                    models('cli')
                    document.querySelector('#endpoint').value=executable
                    await connect('cli',false)
                    draft('Create a workspace note')
                    send()
                    """)
                try await wait("approval")
                try await snap("Review")
                guard !FileManager.default.fileExists(atPath:note.path) else { throw App.Problem("Changed before confirmation") }
                _=try await js("document.querySelector('[data-action=reject]').click()")
                try await wait("!active")
                guard !FileManager.default.fileExists(atPath:note.path) else { throw App.Problem("Changed after rejection") }
                _=try await js("await action('new');draft('Create a workspace note');send()")
                try await wait("approval")
                _=try await js("document.querySelector('[data-action=approve]').click()")
                try await wait("!active && document.querySelector('[data-action=undo]')")
                guard try String(contentsOf:note,encoding:.utf8).contains("Sample") else {throw App.Problem("Unexpected output")}
                _=try await js("await action('changes')")
                try await snap("Changes")
                _=try await js("document.querySelector('[data-action=undo]').click();document.querySelector('#confirm').click()")
                try await wait("!undoable.size")
                guard !FileManager.default.fileExists(atPath:note.path) else { throw App.Problem("Undo failed") }
                _=try await js("""
                  await panel('terminal')
                  document.querySelector('#command').value='printf "Reflect Forge OK"'
                  await action('runCommand')
                  document.querySelector('[data-action=runOnce]').click()
                  """)
                try await wait("commandLog[0]?.out.includes('Reflect Forge OK')")
                _=try await js("""
                  active={cancelled:false}
                  window.commandTest=perform('run',{command:'printf "Reviewed"'})
                  """)
                try await wait("approval")
                _=try await js("document.querySelector('[data-action=approve]').click();const result=await window.commandTest;active=null;return result.output").map { out in
                  if out as? String != "Reviewed" {throw App.Problem("Reviewed command failed")}
                }
                _=try await js("await action('new')")
                _=try await js("await action('new');await panel('file','README.md');await action('add','README.md')")
                try await wait("attached[0]==='README.md'")
                _=try await js("""
                  await editFile('README.md')
                  document.querySelector('#editor').value='# Changed'
                  document.querySelector('#previewEdit').click()
                  """)
                try await wait("document.querySelector('#applyEdit')")
                _=try await js("document.querySelector('#applyEdit').click()")
                try await wait("!modal.open && undoable.size===1")
                guard try String(contentsOf:root.appendingPathComponent("README.md"),encoding:.utf8)=="# Changed" else {throw App.Problem("Manual edit failed")}
                _=try await js("""
                  await action('skills', '', document.body)
                  await action('skillEdit','',document.body)
                  document.querySelector('#skillName').value='triage'
                  document.querySelector('#skillText').value='Read the test log.'
                  writeSkill('')
                  await action('skillUse','triage',document.body)
                  """)
                try await wait("input.value.includes('Read the test log.') && mode==='Plan'")
                _=try await js("await action('flows')")
                try await snap("AgentFlows")
                _=try await js("document.querySelector('[data-f=run]').click()")
                try await wait("!active && session?.events.filter(e=>e.type==='assistant').length===3")
                try await snap("FlowResult")
                try await wait("session.events.filter(e=>e.type==='assistant').map(e=>e.agent).join(',')==='Planner,Coder,Reviewer' && !session.events.some(e=>e.type==='error')")
                print("PASS Planner, Coder and Reviewer completed in order")
                _=try await js("await action('resume',sessions[2].id);await panel('files')")
                window.setContentSize(NSSize(width:870,height:600))
                try await snap("Compact")
                print("PASS: desktop bridge, CLI, list/read, review, decline, approve, undo, command, attachments, manual edit, skills, history, resize")

                // Reproduce a model that replies with only an intention on its first call.
                // Send the task exactly once. The only subsequent user input is approval.
                window.setContentSize(NSSize(width:1270,height:824))
                _=try await js("""
                    await action('new')
                    await action('setMode','Agent')
                    models('cli')
                    document.querySelector('#endpoint').value=pageAdapter
                    document.querySelector('#modelName').value='Web page fixture'
                    await connect('cli',false)
                    if(config.endpoint!==pageAdapter) throw Error('Could not load web page fixture')
                    draft('Design a self-contained hiking web page in trail.html and read it back to check the heading.')
                    send()
                    """)
                try await wait("approval && document.querySelector('.review')?.innerText.includes('trail.html')")
                guard !FileManager.default.fileExists(atPath:page.path) else { throw App.Problem("Page written before approval") }
                _=try await js("document.querySelector('[data-action=approve]').click()")
                try await wait("!active && session?.events.some(e=>e.type==='assistant' && e.text.includes('Silver Lake Trail'))")
                _=try await js("""
                    const events=session.events
                    if(events.filter(e=>e.type==='user').length!==1 || events.some(e=>e.type==='error'||e.fail))
                        throw Error('Unexpected error or extra user request')
                    const edits=events.filter(e=>e.type==='tool' && e.editPath==='trail.html')
                    if(edits.length!==1 || !events.slice(events.indexOf(edits[0])+1).some(e=>e.type==='tool' && e.text.includes('trail.html') && e.detail.includes('<h1>Silver Lake Trail</h1>')))
                        throw Error('Missing edit or read-back evidence')
                    """)
                let html=try String(contentsOf:page,encoding:.utf8)
                guard html.hasPrefix("<!doctype html>"), html.contains("<h1>Silver Lake Trail</h1>"), html.hasSuffix("</html>\n") else { throw App.Problem("Wrong contents in trail.html") }
                try await snap("MultiStep")
                print("PASS Multi-step Agent continued after a promise, waited for approval, wrote trail.html, read it back and summarized the verified heading")
                _=try await js("await action('new');draft('Create first.txt and second.txt');send()")
                try await wait("approval && document.querySelector('.review')?.innerText.includes('first.txt')")
                _=try await js("await action('approve')")
                try await wait("!active && document.querySelector('[data-action=continueRun]') && session.events.at(-1).text.includes('second.txt')")
                try await snap("Paused")
                _=try await js("""
                    const sid=session.id
                    await save()
                    await action('new')
                    sessions=(await rpc('load')).state.sessions
                    await action('resume',sid)
                    draft('Keep this draft')
                    document.querySelector('[data-action=continueRun]').click()
                    """)
                try await wait("approval && document.querySelector('.review')?.innerText.includes('second.txt')")
                _=try await js("await action('approve')")
                try await wait("!active && session.events.at(-1).stats?.paths.length===2 && !session.events.at(-1).paused && input.value==='Keep this draft'")
                for file in ["first.txt","second.txt"] {
                    guard try String(contentsOf:root.appendingPathComponent(file),encoding:.utf8)==file else { throw App.Problem("Missing approved file") }
                }
                try await snap("Continued")
                print("PASS Paused on false completion, restored the saved session and continued with the second file after fresh approval")
                NSApp.terminate(nil)
            } catch {
                print("QA error:",error as NSError,(error as NSError).userInfo)
                try? await snap("Error")
                exit(1)
            }
        }
    }
}
