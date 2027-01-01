import WebKit

/// The trusted driver runs in WebKit's isolated client world. Only bounded data
/// crosses into it. No selector, expression or JavaScript is supplied by a game.
@MainActor enum GamePlay {
    static let script = #"""
    (() => {
      const visible = el => {
        const r = el.getBoundingClientRect()
        return el.checkVisibility({opacityProperty:true, visibilityProperty:true}) &&
          r.width && r.height && r.bottom>0 && r.right>0 && r.left<innerWidth && r.top<innerHeight
      }
      const label = b => (b.innerText || b.value || b.getAttribute('aria-label') || '').trim().slice(0,100)
      const buttons = () => [...document.querySelectorAll('button,[role=button],input[type=button],input[type=submit]')].filter(visible).slice(0,128)
      const surface = () => [...document.querySelectorAll('canvas')].find(visible)
      const norm = s => s.toLowerCase().replace(/\s+/g,' ').trim()
      const reset = b => /^(reset|restart|new game|try again|play again)\b/i.test(label(b))
      const seen = new Set()
      const snap = document.createElement('canvas')
      snap.width=96; snap.height=64
      const ctx=snap.getContext('2d',{willReadFrequently:true})
      let before, held, name, route=[], changed=0, checks=0, attempts=0, focus, trace=[], problem=''
      // Counter assertions require an unambiguous visible reading. Keep the
      // pre-action value too, so repairs can distinguish a bad delta from
      // a missing display. Never use variables supplied by the game.
      function counter(text,field){
        const re=new RegExp('(?:^|[^a-z0-9])'+norm(field)+'\\s*[:=]?\\s*(-?\\d+(?:\\.\\d+)?)\\b','g')
        const matches=Array.from(text.matchAll(re))
        return matches.length===1 ? Number(matches[0][1]):null
      }
      function observe(){
        const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT)
        const parts=[]
        for(let i=0;i<2048&&walker.nextNode();i++){
          const node=walker.currentNode
          if(node.data.trim()&&visible(node.parentElement))parts.push(node.data.trim())
        }
        const text=parts.join(' ').slice(0,4096)
        const board=buttons().map(b=>{
          const style=getComputedStyle(b)
          return [label(b),b.disabled,style.backgroundColor,style.color,b.getAttribute('aria-pressed')]
        })
        const canvas=surface()
        let pixels=0
        if(canvas && canvas.width && canvas.height){
          ctx.clearRect(0,0,96,64)
          ctx.drawImage(canvas,0,0,96,64)
          pixels=snap.toDataURL()
        }
        return {text,signature:JSON.stringify([text,board,pixels])}
      }
      const keyEvent=(node,type,key,code)=>node.dispatchEvent(new KeyboardEvent(type,{key,code,bubbles:true,cancelable:true}))
      const restart=()=>buttons().find(reset)
      function explore(n){
        const all=buttons()
        const start=all.find(b=>!b.disabled&&/^(start|play|launch|begin|serve)\b/i.test(label(b)))
        if(n===0 && start)return {button:all.indexOf(start)+1}
        if(n===17 && restart())return {button:all.indexOf(restart())+1}
        const choices=all.filter(b=>!b.disabled&&!reset(b)&&!/^quit|^exit/i.test(label(b)))
        if(choices.length && (!surface() || n%4===0)){
          const next=choices.find(b=>!seen.has(all.indexOf(b)))||choices[n%choices.length]
          return {button:all.indexOf(next)+1}
        }
        if(restart()&&!surface())return {button:all.indexOf(restart())+1}
        const keys=['ArrowRight','ArrowDown','ArrowLeft','ArrowUp','Space','w','a','s','d','Enter','r']
        if(surface() && n%3===1)return {point:[[.5,.5],[.2,.2],[.8,.8],[.8,.2],[.2,.8],[.5,.75]][Math.floor(n/3)]}
        return {key:keys[(n-(surface()?Math.floor((n+1)/3):0))%keys.length]}
      }
      function hit(node,x,y){
        const r=node.getBoundingClientRect(),clientX=r.left+r.width*x,clientY=r.top+r.height*y
        const target=document.elementFromPoint(clientX,clientY)
        if(!node.contains(target))throw Error('Target is covered or outside the viewport')
        const settings={clientX,clientY,bubbles:true,cancelable:true,pointerType:'mouse',pointerId:1,isPrimary:true}
        for(const type of ['pointermove','mousemove','pointerdown','mousedown','pointerup','mouseup','click']){
          const EventType=type.startsWith('pointer')?PointerEvent:MouseEvent
          target.dispatchEvent(new EventType(type,{...settings,buttons:type.endsWith('down')?1:0}))
        }
      }
      window.forgeAct=(step,n)=>{
        const a=step||explore(n)
        before=observe()
        name='observe';focus=null
        try{
          if(a.press!==undefined || a.button!==undefined){
            const all=buttons()
            const matches=a.press===undefined?[all[a.button-1]]:all.filter(b=>norm(label(b))===norm(a.press))
            const b=matches[0]
            name=a.press||'button '+a.button
            if(!b||matches.length!==1)throw Error('Expected one button named '+name+'. Found '+all.map(label).join(', ').slice(0,160))
            const index=all.indexOf(b)
            seen.add(index)
            name=label(b)||name
            if(!b.disabled){
              b.focus({preventScroll:true})
              if(document.activeElement===b)focus={b,index,count:all.length}
              hit(b,.5,.5)
            }else name+=' (disabled)'
          }else if(a.key){
            name=a.key
            const node=surface()||document.activeElement||document.body
            const key=a.key==='Space'?' ':a.key
            const code=key.length===1&&key!==' '?'Key'+key.toUpperCase():a.key
            keyEvent(node,'keydown',key,code)
            held=()=>keyEvent(node,'keyup',key,code)
          }else if(a.point){
            name='tap '+a.point.join(',')
            const canvas=surface()
            if(!canvas)throw Error('No visible canvas to tap')
            hit(canvas,...a.point)
          }
          if(name!=='observe')attempts++
        }catch(e){problem=String(e.message)}
        route.push(name)
        dispatchEvent(new Event('forge-frame'))
      }
      window.forgeRead=(a,n)=>{
        dispatchEvent(new Event('forge-frame'))
        if(held){held();held=null}
        const now=observe(), different=before.signature!==now.signature
        const all=buttons()
        if(different)changed++
        if(focus&&!focus.b.isConnected && document.activeElement===document.body &&
           all.length===focus.count && !all[focus.index].disabled && all.length>1)
          problem ||= 'Keyboard focus lost on re-render after '+name
        for(const b of all){
          const s=getComputedStyle(b)
          if(!b.disabled&&!b.children.length&&label(b)&&s.color===s.backgroundColor&&s.color.startsWith('rgb(')&&
             s.textShadow==='none'&&s.backgroundImage==='none'&&s.webkitTextFillColor===s.color)
            problem ||= 'Invisible button label '+label(b)+' matches its background'
        }
        function verify(ok,why){checks++;if(!ok)problem ||= why}
        const text=norm(now.text),counters=[]
        let counterFailure=null
        if(a){
          for(const word of a.expect||[])verify(text.includes(norm(word)),'Missing visible text '+word)
          for(const word of a.absent||[])verify(!text.includes(norm(word)),'Unexpected visible text '+word)
          for(const [field,value] of Object.entries(a.values||{})){
            const from=counter(norm(before.text),field),to=counter(text,field)
            const observation={field,from,to,expected:value}
            counters.push(observation)
            if(!problem&&to!==value&&from!==to&&(a.press||a.button)&&[from,to,value].every(Number.isSafeInteger))
              counterFailure=observation
            verify(to===value,field+' expected '+value+', saw '+(to??'no unique number')+(from===null?'':' after starting at '+from))
          }
          if(a.changed!==undefined)verify(different===a.changed,a.changed?'Expected a visible change':'Expected play to be frozen')
        }
        const runtime=window.forgeProbe(0).errors
        if(runtime.length){problem=runtime[0];counterFailure=null}
        trace.push({action:name,changed:different,text:now.text.slice(0,280),...(counters.length?{counters}:{})})
        const failure=problem?'Step '+(n+1)+' ['+route.slice(-7).join(' > ')+'] '+problem+'. Visible: '+now.text.slice(0,200):''
        return {failure:failure.slice(0,600),attempts,checks,changed,controls:seen.size,last:trace.at(-1),...(counterFailure?{counterFailure}:{})}
      }
    })()
    """#

    static func valid(_ steps: [[String:Any]]) -> Bool {
        guard steps.count <= 160, JSONSerialization.isValidJSONObject(steps),
              let bytes = try? JSONSerialization.data(withJSONObject:steps), bytes.count <= 48000 else { return false }
        var duration = 0
        for s in steps {
            let names = Set(s.keys)
            guard !names.isEmpty, names.isSubset(of:["press","button","key","point","expect","absent","values","changed","wait"]),
                  names.intersection(["press","button","key","point"]).count <= 1 else { return false }
            if let v=s["button"] {
                guard let n=v as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),
                      (1...128).contains(v as? Int ?? 0) else {return false}
            }
            if let v=s["point"] {
                guard let p=v as? [Double], p.count==2, p.allSatisfy({ $0>0 && $0<1 }) else { return false }
            }
            for k in ["press","key","expect","absent"] where names.contains(k) {
                let items = ["press","key"].contains(k) ? (s[k] as? String).map { [$0] } : s[k] as? [String]
                guard let items, !items.isEmpty, items.count<=16, items.allSatisfy({!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.count<=100}) else { return false }
            }
            if let v=s["values"] {
                guard let fields=v as? [String:NSNumber], !fields.isEmpty, fields.count<=16,
                      fields.values.allSatisfy({CFGetTypeID($0) != CFBooleanGetTypeID()}),
                      fields.keys.allSatisfy({$0.range(of:"^[a-zA-Z][a-zA-Z0-9 ]{0,38}$", options:.regularExpression) != nil}) else {return false}
            }
            if let v=s["changed"] {
                guard let n=v as? NSNumber,CFGetTypeID(n)==CFBooleanGetTypeID() else {return false}
            }
            if let v=s["wait"], !(20...1000).contains(v as? Int ?? 0) { return false }
            duration += s["wait"] as? Int ?? 40
        }
        return duration <= 12000
    }

    static func play(_ view:WKWebView, steps:[[String:Any]], capture: GameCheck.Capture?) async throws -> [String:Any] {
        _ = try await view.callAsyncJavaScript(script,arguments:[:],in:nil,contentWorld:.defaultClient)
        var report=[String:Any](), trace=[[String:Any]]()
        for n in 0..<(steps.isEmpty ? 18 : steps.count) {
            try Task.checkCancellation()
            let step = steps.isEmpty ? [:] : steps[n]
            let args:[String:Any]=["step":steps.isEmpty ? NSNull() as Any : step,"n":n]
            _ = try await view.callAsyncJavaScript("window.forgeAct(step,n)",arguments:args,in:nil,contentWorld:.defaultClient)
            try await Task.sleep(for:.milliseconds(step["wait"] as? Int ?? (steps.isEmpty ? 65 : 40)))
            guard let data=try await view.callAsyncJavaScript("return window.forgeRead(step,n)",arguments:args,in:nil,contentWorld:.defaultClient) as? [String:Any] else {throw CocoaError(.coderReadCorrupt)}
            report=data
            if let last=report.removeValue(forKey:"last") as? [String:Any] {trace.append(last)}
            if let capture { try await capture(view,n) }
            if (report["failure"] as? String) != "" {break}
        }
        report["trace"]=trace
        return report
    }
}
