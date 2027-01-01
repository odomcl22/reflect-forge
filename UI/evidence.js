'use strict'
// Evidence is assembled from selected event fields only. The native bridge gets
// the same plain text shown in the preview, without a path, manifest or session.
const ForgeEvidence=(()=>{
  const header='Reflect Forge · Selected evidence\n\n'
  const maxBytes=1024*1024
  const labels={user:'Request',assistant:'Reply',guidance:'User update',error:'Error',info:'Notice',step:'Flow step',progress:'Progress'}
  const tools={read:'File read',list:'File list',search:'Search',run:'Shell command',git:'Git',propose:'File edit',gameCheck:'Game check',
    webRead:'Page read',webSearch:'Web search',webAction:'Browser action',live:'Live run',desktop:'Desktop action',windowText:'Window text',mcpCall:'Connected tool',mcpList:'Connected tools'}
  function runs(events){
    const all=[]
    let current
    for(const event of events){
      if(!event||typeof event!=='object')continue
      const live=event.type==='tool'&&event.kind==='live'
      if(!current||live||event.type==='user'){
        current={title:live?'Live run':event.type==='user'?'Request':'Activity',number:all.length+1,events:[]}
        all.push(current)
      }
      current.events.push(event)
      if(live)current=null
    }
    return all.reverse()
  }
  // Treat content as untrusted even when it came from the assistant. A line
  // can contain a credential in an arbitrary position, so drop the entire line.
  function mask(raw){
    const text=String(raw).replace(/\p{Cs}/gu,'�').replace(/\r\n?|\u2028|\u2029/g,'\n').replace(/[\x00-\x08\x0b-\x1f\x7f-\x9f\p{Cf}]/gu,'')
    const secret=/authorization|(?:^|[^a-z])(?:bearer\s+|(?:api[ _-]?key|(?:access|refresh|auth|id)[ _-]?token|token|cookie|secret|password|passwd|passphrase|private[ _-]?key)(?=$|[^a-z])|sk-[a-z\d_-]{12}|gh[pousr]_|github_pat_|AKIA[A-Z\d]{16}|xox[baprs]-)|(?:\/Users\/|\/home\/|file:\/\/)|\S@\S/i
    let privateKey=false
    return text.split('\n').map(line=>{
      if(/-----BEGIN [^-]*PRIVATE KEY-----/i.test(line))privateKey=true
      if(privateKey){
        if(/-----END [^-]*PRIVATE KEY-----/i.test(line))privateKey=false
        return '[hidden]'
      }
      if(secret.test(line))return '[hidden]'
      return line.replace(/https?:\/\/[^\s<>"']+/gi,url=>{
        try{
          const link=new URL(url)
          if(!link.username&&!link.password&&link.hostname)return link.origin
        }catch{}
        return '[hidden]'
      })
    }).join('\n')
  }
  function items(run){
    const result=[]
    const records=run.events.filter(e=>e.type==='tool')
    const lines=[records.length+' recorded tool event'+(records.length===1?'':'s'),records.filter(e=>e.fail).length+' flagged as failed']
    const paused=run.events.at(-1)?.paused
    if(paused)lines.push('Paused')
    result.push({label:'Activity counts',value:lines.join('\n')})
    let number=0
    for(const e of run.events){
      const n=++number
      function add(label,value){
        if(typeof value==='string'&&value.trim())result.push({label:n+' · '+label,value})
      }
      if(Object.hasOwn(labels,e.type))add(labels[e.type],e.text)
      if(e.type==='run'&&e.paused)add('Pause reason',e.text)
      if(e.type!=='tool')continue
      const kind=Object.hasOwn(tools,e.kind)?tools[e.kind]:e.diff?'File edit':'Activity'
      if(e.kind==='run')add('Shell command',e.command)
      if(e.kind==='live')add('Live result',e.text)
      if(e.kind==='run'&&Number.isSafeInteger(e.exitCode))add('Exit status',String(e.exitCode))
      // No raw source-page payload, desktop capture, file preview, connector
      // response or file diff is included as a field.
      if(e.kind==='run'||e.kind==='gameCheck'||e.kind==='live')add(kind+' output',e.detail)
      if(e.diff)add('Edit status',e.fail?'Flagged as failed':e.verified?'Verified after writing':'Recorded')
      if(!e.fail&&['webSearch','webRead'].includes(e.kind)&&Array.isArray(e.sources)){
        const seen=new Set()
        for(const source of e.sources){
          if(source?.kind!==(e.kind==='webRead'?'read':'result'))continue
          const url=ForgeActivity.address(source.url)
          if(!url||seen.has(url.origin))continue
          seen.add(url.origin)
          const action=e.kind==='webRead'?'Read':'Search result'
          add(action+' · '+url.host,url.origin)
        }
      }
    }
    return result
  }
  function preview(available,selected){
    const rows=[]
    const encoder=new TextEncoder()
    let bytes=encoder.encode(header).length
    for(const [i,item] of available.entries()){
      if(!selected.has(i))continue
      // Prefix every line to distinguish quoted data from evidence headings.
      const part=item.label+'\n'+mask(item.value).replace(/^/gm,'  ')+'\n'
      bytes+=encoder.encode(part).length+(rows.length?1:0)
      if(bytes>maxBytes)throw Error('Choose fewer items. The export limit is 1 MiB.')
      rows.push(part)
    }
    return rows.length?header+rows.join('\n'):''
  }
  function open(id){
    if(active||modal.open)return
    const owner=sessions.find(item=>item.id===id)
    if(!owner)return
    const available=runs(owner.events)
    if(!available.length)return toast('There is no saved activity to export.')
    show('Export evidence',
      '<div id="runEvidence"><div class="evidenceBody">'+
      '<label for="evidenceRun">Saved run</label><div class="evidencePicker"><select class="field" id="evidenceRun">'+
      available.map((run,i)=>'<option value="'+i+'">'+run.title+' '+run.number+(i===0?' · Latest':'')+'</option>').join('')+'</select></div>'+
      '<p class="help" id="evidenceHelp">Choose individual items. Common secrets are masked, but private details can remain. Check the exact preview before saving.</p>'+
      '<div class="evidenceColumns"><div><div class="evidenceHeading"><h3 id="evidenceSelection">Include</h3><button type="button" id="evidenceClear">Clear</button></div>'+
      '<div id="evidenceItems" role="group" aria-labelledby="evidenceSelection" aria-describedby="evidenceHelp"></div></div>'+
      '<div><div class="evidenceHeading"><h3 id="evidenceHeading">Text preview</h3></div>'+
      '<pre id="evidencePreview" role="region" aria-labelledby="evidenceHeading" tabindex="0"></pre></div></div>'+
      '<p class="help">Only the preview will be written to a new, unencrypted .txt file. Select a local folder to keep it on this Mac.</p></div>'+
      '<p role="alert" id="evidenceError"></p><div class="actions"><span id="evidenceCount" role="status"></span>'+
      '<button type="button" class="outline" data-action="close">Cancel</button><button type="button" class="primary" id="evidenceSave" disabled>Save text…</button></div></div>')
    modal.setAttribute('aria-label','Export evidence')
    const picker=$('#evidenceRun'),list=$('#evidenceItems'),output=$('#evidencePreview')
    const clear=$('#evidenceClear'),saveButton=$('#evidenceSave'),count=$('#evidenceCount'),problem=$('#evidenceError')
    let choices=[],saving=false
    const selected=new Set()
    function update(){
      output.textContent=''
      output.scrollTop=0
      problem.textContent=''
      try{output.textContent=preview(choices,selected)}catch(e){problem.textContent=e.message}
      clear.disabled=!selected.size
      saveButton.disabled=saving||!output.textContent
      count.textContent=selected.size+' selected'
    }
    function selectRun(){
      selected.clear()
      choices=items(available[Number(picker.value)])
      list.innerHTML=choices.map((choice,i)=>'<label><input type="checkbox" value="'+i+'"><span>'+esc(choice.label)+'</span></label>').join('')
      list.scrollTop=0
      update()
    }
    picker.onchange=selectRun
    list.onchange=event=>{
      const field=event.target
      if(field.checked)selected.add(Number(field.value))
      else selected.delete(Number(field.value))
      update()
    }
    clear.onclick=()=>{selectRun();list.querySelector('input')?.focus()}
    saveButton.onclick=async()=>{
      if(saving||active||!modal.open||!output.textContent||!owner||!sessions.includes(owner))return
      saving=true
      const text=output.textContent
      saveButton.disabled=true
      problem.textContent=''
      try{
        if(await rpc('exportEvidence',{text})){
          if(output.isConnected)modal.close()
          toast('Saved the selected evidence.')
        }
      }catch(e){problem.textContent=e.message||String(e)}
      finally{
        saving=false
        if(output.isConnected&&modal.open){
          saveButton.disabled=!output.textContent
          saveButton.focus({preventScroll:true})
        }
      }
    }
    modal.addEventListener('close',()=>{
      selected.clear();choices=[];output.textContent=''
      if(modal.open)return
      modal.removeAttribute('aria-label')
      if(modal.contains(output))modal.replaceChildren()
      const button=[...document.querySelectorAll('#recent [data-action=manage]')].find(b=>b.dataset.value===id)
      const returnTo=button||input
      returnTo.focus({preventScroll:true})
    },{once:true})
    selectRun();picker.focus({preventScroll:true})
  }
  return {runs,items,preview,mask,open}
})()
if(typeof module!=='undefined')module.exports=ForgeEvidence
