'use strict'
if(typeof module!=='undefined'&&module.exports)require('./unittest.js')
// Only native web tool responses contribute to Sources. Links in the answer
// have their own review action and never imply that Forge opened the page.
const ForgeActivity=(()=>{
  function address(raw){
    if(typeof raw!=='string'||raw.length>4096||!/^https:\/\//i.test(raw)||/[\s\p{Cc}\p{Cf}<>"\\]/u.test(raw))return
    try {
      const url=new URL(raw)
      if(url.protocol!=='https:'||!url.hostname||url.username||url.password||url.port==='0'||url.href.length>4096)return
      return url
    }catch{}
  }
  function collect(kind,data){
    if(!data||data.redirected||data.isError)return []
    const rows=kind==='webRead'?[data]:kind==='webSearch'&&Array.isArray(data.links)?data.links:[]
    const found=new Map()
    for(const row of rows){
      const url=address(row?.url)
      if(!url||found.has(url.href))continue
      found.set(url.href,{kind:kind==='webRead'?'read':'result',url:url.href,title:String(row.title||url.hostname).replace(/[\p{Cf}\p{Cc}]/gu,' ').slice(0,160)})
      if(found.size===12)break
    }
    return [...found.values()]
  }
  function references(group,index){
    const found=new Map()
    for(const e of group){
      if(e.fail||!['webRead','webSearch'].includes(e.kind)||!Array.isArray(e.sources))continue
      for(const row of e.sources){
        if(row?.kind!==(e.kind==='webRead'?'read':'result'))continue
        const url=address(row.url)
        if(!url||found.get(url.href)?.read)continue
        found.set(url.href,{url,read:e.kind==='webRead'&&row.kind==='read',name:String(row.title||url.hostname).replace(/[\p{Cf}\p{Cc}]/gu,' ').slice(0,160)})
      }
    }
    if(!found.size)return ''
    const links=[...found.values()].sort((a,b)=>Number(b.read)-Number(a.read))
    const n=links.filter(l=>l.read).length
    const label=[n?n+' read':'',links.length>n?(links.length-n)+' found':''].filter(Boolean).join(' · ')
    return '<details class="sourceList" data-row="refs-'+index+'"><summary>'+icon('browser')+'<b>Sources</b><span>'+esc(label)+'</span>'+icon('down')+'</summary><div class="referenceRows">'+links.map(({url,name,read})=>
      '<button type="button" data-action="openReference" aria-label="'+esc((read?'Page read':'Search result')+', '+name+', '+url.host+'. Review link')+'" data-url="'+esc(url.href)+'" title="'+esc(url.href)+'"><span>'+esc(read?'Page read':'Search result')+'</span><bdi class="truncate">'+esc(name)+'</bdi><bdi dir="ltr">'+esc(url.host)+' ↗</bdi></button>'
    ).join('')+'</div></details>'
  }
  // Read the standard Node test footer. Keep the exit status when a
  // summary is partial, repeated, skipped or inconsistent.
  function nodeScore(e){
    if(![0,1].includes(e.exitCode)||typeof e.detail!=='string'||!/^(?:node|'\/[^'\r\n]+\/node') --test$/.test(e.command||''))return ''
    const rows=[...e.detail.replace(/\x1b\[[0-9;]*m/g,'').matchAll(/^(?:ℹ|#)\s+(tests|pass|fail)\s+(\d{1,8})\s*$/gm)]
    if(rows.length!==3)return ''
    const {tests,pass,fail}=Object.fromEntries(rows.map(([,name,n])=>[name,+n]))
    if(!tests||pass+fail!==tests||Number(fail>0)!==e.exitCode)return ''
    return pass+'/'+tests+' passed'
  }
  function pythonScore(e){
    if(!/^python3(?: -B)? -m unittest discover(?: -s tests)? -v$/.test(e.command||''))return ''
    const cases=globalThis.ForgeUnittest.cases(e.detail,e.exitCode)
    return cases?[...cases.values()].filter(Boolean).length+'/'+cases.size+' passed':''
  }
  function tool(e,index){
    const command=e.kind==='run'&&typeof e.command==='string'?e.command:''
    const glyph=command?'terminal':e.diff?'diff':e.kind?.startsWith('web')?'browser':['desktop','live'].includes(e.kind)?'cursor':'check'
    const verification=e.kind==='webRead'?(e.verification==='read'?'Read':'Verified'):'File matched'
    const outcome=(e.automatic?'Auto · ':'')+(command&&(nodeScore(e)||pythonScore(e))||(e.fail?'Failed':e.verified?verification:e.exitCode!=null?'Exit '+e.exitCode:''))
    // Keep the exact executable in the expanded command and Copy action.
    const title=/^'\/[^'\r\n]+\/node' --test$/.test(command)?'node --test':command||e.text
    const region='<pre tabindex="0" role="region" aria-label="'+(e.diff?'Edit diff':command?'Command output':'Tool output')+' · Step '+(index+1)+'">'
    return '<div class="activityItem"><details data-row="step-'+index+'"><summary class="'+(e.fail?'toolFailed':'')+'">'+icon(e.fail?'x':glyph)+'<span class="truncate'+(command?' isCommand':'')+'" title="'+esc(title)+'">'+esc(title)+'</span>'+(outcome?'<small>'+esc(outcome)+'</small>':'')+icon('down')+'</summary>'+
      (command?'<div class="commandLine"><code>'+esc(command)+'</code><button data-action="copyCommand" data-value="'+index+'" aria-label="Copy command">'+icon('copy')+'</button></div>':'')+
      (e.diff?diff(e.detail||'').replace(/^<pre>/,region):region+esc(e.detail)+'</pre>')+'</details>'+
      (e.taskIDs?(Array.isArray(e.taskIDs)&&e.taskIDs.at(-1)===e.id&&e.taskIDs.every(id=>undoable.has(id))?btn('undo','back','Undo task','outline',e.id):''):
        undoable.has(e.id)?btn('undo','back','Undo edit','outline',e.id):'')+'</div>'
  }
  // One invocation owns a span of existing events. Keeping just its timing
  // on the terminal event preserves transcript indexes, prompts and retries.
  function begin(first,now=()=>performance.now()){
    const start=now()
    let waiting=null,excluded=0,readinessMS=0
    const calls=[]
    function record(rows,hold){
      calls.push(...cleanCalls(rows).slice(0,128-calls.length))
      if(validTime(hold))readinessMS=hold
    }
    function wait(on){
      if(on && waiting===null)waiting=now()
      if(!on && waiting!==null){excluded+=Math.max(0,now()-waiting);waiting=null}
    }
    function timing(){
      const t=now(),pause=excluded+(waiting===null?0:Math.max(0,t-waiting))
      return {durationMS:Math.max(0,Math.round(t-start-pause)),waitMS:Math.round(pause),
        ...(calls.length?{calls:calls.slice()}:{}),...(readinessMS?{readinessMS}:{})}
    }
    function finish(events,run={}){
      if(events.length<=first)return
      const end=events.at(-1)
      const outcome=run.cancelled?'stopped':run.declined?'skipped':end.paused?'paused':
        end.type==='error'||end.fail||events.slice(first).some(e=>e.incomplete)?'incomplete':'done'
      end.work={...timing(),span:events.length-first,outcome}
    }
    return {first,wait,timing,finish,record}
  }
  function duration(ms){
    if(ms<1000)return ms<1?'0s':'<1s'
    const s=Math.round(ms/1000)
    return [s>=3600?Math.floor(s/3600)+'h':'',s>=60?Math.floor(s/60)%60+'m':'',s%60+'s'].filter(Boolean).join(' ')
  }
  const validTime=n=>Number.isSafeInteger(n)&&n>=0&&n<=86400000
  // Only numeric counters may enter a transcript. Never use a model name,
  // generated answer or a URL as markup in the timing panel.
  function cleanCalls(rows){
    const fields=['wallMS','loadMS','promptMS','generateMS','firstTokenMS','engineMS','blocks','promptTokens','generatedTokens','cachedTokens','setupMS','failed']
    if(!Array.isArray(rows))return []
    return rows.slice(0,128).filter(r=>validTime(r?.wallMS)).map(r=>
      Object.fromEntries(fields.filter(k=>validTime(r[k])).map(k=>[k,r[k]])))
  }
  function precise(n){
    if(n==null)return '—'
    if(n<1000)return n===0?'&lt;1 ms':n+' ms'
    return (n/1000).toFixed(2)+' s'
  }
  function timingPanel(work,first){
    const rows=cleanCalls(work.calls)
    if(!rows.length)return ''
    const sum=k=>rows.every(r=>validTime(r[k]))?rows.reduce((n,r)=>n+r[k],0):null
    const wall=sum('wallMS'),rest=Math.max(0,work.durationMS-wall)
    const hold=validTime(work.readinessMS)?Math.min(rest,work.readinessMS):0
    const cols=['loadMS','promptMS','generateMS','wallMS']
    const row=(label,r)=>'<tr><th scope="row">'+label+'</th>'+cols.map(k=>'<td>'+precise(r(k))+'</td>').join('')+'</tr>'
    const body=rows.map((r,i)=>row(String(i+1)+(r.failed?' · Failed':''),k=>r[k])).join('')
    const cached=sum('cachedTokens')
    const missing=cols.some(k=>sum(k)==null)
    return '<details data-row="timing-'+first+'" class="workTiming"><summary>'+icon('cpu')+
      '<span>Model time · '+precise(wall)+'</span><span>Other work · '+precise(rest)+'</span>'+icon('down')+'</summary>'+
      '<div class="timingScroll" tabindex="0" role="region" aria-label="Model timings by call">'+
      '<table aria-label="Model timings"><thead><tr><th scope="col">Call</th><th scope="col">Load</th><th scope="col">Prompt</th><th scope="col">Generate</th><th scope="col">Total</th></tr></thead><tbody>'+
      body+'</tbody>'+(rows.length>1?'<tfoot>'+row('All',sum)+'</tfoot>':'')+'</table></div>'+
      '<p>'+(validTime(rows[0].setupMS)?'Resident model loaded in '+precise(rows[0].setupMS)+' before this task. ':'Call totals include startup and communication. ')+
      (cached>0?cached.toLocaleString()+' prompt tokens reused. ':'')+'Other work includes tools and browser time.'+
      (hold?' Page readiness checks accounted for '+precise(hold)+' of that time.':'')+
      (missing?' A dash means the runtime supplied no measurement.':'')+'</p></details>'
  }
  function stages(lines){
    return Array.isArray(lines)?lines.filter(s=>typeof s==='string'&&s.trim()).slice(-64).map(s=>s.slice(0,480)):[]
  }
  function stageRows(lines){
    return '<ol class="workStages">'+lines.map(line=>'<li>'+icon('browser')+'<span>'+esc(line)+'</span></li>').join('')+'</ol>'
  }
  function liveText(status){
    if(!status||status==='Generating…'||status==='Preparing context…'||status.startsWith('Choosing the next step ·'))return 'Thinking'
    if(status.startsWith('Reviewing results ·'))return 'Reviewing results'
    return status
  }
  function workBlock(events,first,end,work,live){
    const items=events.slice(first,end)
    const list=[],outside=[],notes=[]
    const pending=live?stages(live.stages):[]
    // The current action already labels the live disclosure.
    if(pending.length&&pending.at(-1)===live.status)pending.pop()
    let steps=0,failures=0,commands=0
    for(let k=0;k<items.length;k++){
      const e=items[k],index=first+k
      if(e.type==='run'&&!e.paused){list.push(entry(e,index));continue}
      if(!['tool','progress'].includes(e.type)){
        outside.push(entry(e,index))
        continue
      }
      if(e.fail)failures++
      if(e.kind==='run')commands++
      const lines=e.kind==='webRead'?stages(e.stages):[]
      if(lines.length){
        steps+=lines.length
        list.push(stageRows(lines))
        if(e.fail)list.push('<div class="workNote error">'+esc(e.text)+'</div>')
      }else{
        steps++
        list.push(e.type==='tool'?tool(e,index):entry(e,index))
      }
    }
    if(pending.length)list.push(stageRows(pending))
    if(!live)list.push(timingPanel(work,first))
    if(work.waitMS>=1000)notes.push('Waited '+duration(work.waitMS)+' for your input')
    const count=(n,s)=>n+' '+s+(n===1?'':'s')
    // Live computer use deliberately stores only a summary. It is also
    // the answer, so keep it visible when the log is closed.
    const desktop=items.length===1&&items[0].kind==='live'?items[0].text:''
    const undo=items.some(e=>e.type==='tool'&&undoable.has(e.id)&&(!e.taskIDs||Array.isArray(e.taskIDs)&&e.taskIDs.every(id=>undoable.has(id))))
    const repaired=!live&&work.outcome==='done'&&items.some(e=>e.type==='run'&&e.repair&&e.stats?.lastExit===0)
    const details=[desktop||(steps?count(steps,'step'):''),commands?count(commands,'command'):'',repaired?'Tests passed':failures?failures+' failed':'',undo?'Undo available':''].filter(Boolean).join(' · ')
    const result={paused:'Paused after',stopped:'Stopped after',skipped:'Skipped after',incomplete:'Incomplete after'}[work.outcome]||'Worked for'
    const header=live?'<span class="workLabel" role="status">'+esc(liveText(live.status))+'</span><span class="workTime" aria-live="off">'+esc(duration(work.durationMS))+'</span>':
      '<span>'+esc(result+' '+duration(work.durationMS))+'</span>'
    const meta=!live&&details?'<span class="workCount'+(failures&&!repaired?' error':'')+'">'+esc(details)+'</span>':''
    const content=list.join('')+notes.map(n=>'<div class="workNote">'+esc(n)+'</div>').join('')
    const cls='activityGroup workHistory'+(live?' workActive':'')
    const row=content?'<details class="'+cls+'" data-row="'+(live?'now-':'work-')+first+'"><summary>'+header+meta+icon('down')+'</summary><div class="workBody">'+content+'</div></details>':
      '<div class="'+cls+' workBrief">'+header+'</div>'
    return row+references(items,first)+outside.join('')
  }
  function transcript(events,live=null,enabled=true){
    if(!enabled)return legacy(events)
    // Treat persisted metadata as untrusted. A malformed span cannot hide
    // a message, another request or an actionable pause.
    let html='',start=0
    for(let i=0;i<events.length;i++){
      const w=events[i].work
      if(!w||!Number.isSafeInteger(w.span)||w.span<1||w.span>i-start+1||
         !Number.isSafeInteger(w.durationMS)||w.durationMS<0||!Number.isSafeInteger(w.waitMS)||w.waitMS<0)continue
      const first=i+1-w.span
      if(events.slice(first,i+1).some(e=>e.type==='user'||e.type==='step'))continue
      html+=legacy(events,start,first)+workBlock(events,first,i+1,w)
      start=i+1
    }
    if(live&&live.clock.first>=start&&live.clock.first<=events.length){
      html+=legacy(events,start,live.clock.first)
      return html+workBlock(events,live.clock.first,events.length,live.clock.timing(),live)
    }
    return html+legacy(events,start)
  }
  function legacy(events,start=0,end=events.length){
    let html=''
    for(let i=start;i<end;){
      if(!['tool','progress'].includes(events[i].type)){html+=entry(events[i],i);i++;continue}
      const first=i
      while(i<end&&['tool','progress'].includes(events[i].type))i++
      const group=events.slice(first,i),failures=group.filter(e=>e.fail).length,commands=group.filter(e=>e.kind==='run').length
      const info=group.length===1&&group[0].kind==='live'?[group[0].text]:[group.length+' '+(group.length===1?'step':'steps'),commands?commands+' '+(commands===1?'command':'commands'):'',failures?failures+' failed':''].filter(Boolean)
      const content=group.map((e,k)=>e.type==='tool'?tool(e,k+first):entry(e,k+first)).join('')
      const open=failures||group.some(e=>undoable.has(e.id))
      html+='<details class="activityGroup" data-row="group-'+first+'"'+(open?' open':'')+'><summary>'+icon('flow')+'<b>Activity</b><span class="truncate'+(failures?' error':'')+'">'+esc(info.join(' · '))+'</span>'+icon('down')+'</summary>'+content+'</details>'+references(group,first)
    }
    return html
  }
  function review(raw){
    const url=address(raw)
    if(!url)throw Error('Only HTTPS links without credentials can be opened.')
    if(active||ForgeComputer.busy()||ForgeComputer.quick()||ForgeComputer.previewing())return toast('Finish the current task or preview before opening this link.')
    confirmAction('Open '+url.host+'?',url.href+'\n\nThis opens a private tab in Forge. The site will receive your request. Nothing on the page is sent to a model.','Open in Browser',async()=>{
      if(active||ForgeComputer.busy()||ForgeComputer.previewing())return
      window.setBrowser(await rpc('openReference',{url:url.href}))
    })
  }
  return {address,collect,transcript,review,begin,duration}
})()
if(typeof module!=='undefined')module.exports=ForgeActivity
