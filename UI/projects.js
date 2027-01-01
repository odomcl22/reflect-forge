'use strict'
// The native workspace owns the folder list and the scope of every grant.
const ProjectUI=(()=>{
  const levels={
    read:['Read only','Browse, search and inspect Git. File edits, undo, game checks and shell commands are blocked for this folder.'],
    review:['Ask every time','Review each proposed edit and shell command before it runs. This is the default.'],
    edit:['Auto-apply edits','Allow agent edits in this folder. Commands still need review. This grant ends when you close or switch folders, or quit.'],
    full:['Full coding access','The agent can change files and run shell commands without further review until you leave this folder or quit. Commands run with your Mac permissions and can affect other folders and the network.']
  }
  const level=()=>project?.access||'review'
  const policy=()=>project?.commands||'access'
  const readonly=()=>level()==='read'
  const blocked=()=>readonly()||policy()==='block'
  const automatic=kind=>mode==='Agent'&&(kind==='propose'?['edit','full'].includes(level()):kind==='run'&&level()==='full'&&policy()==='access')
  function hint(){
    if(readonly())return 'Read only · No project changes'
    const edits=level()==='review'?'Review edits':'Automatic edits'
    return edits+' · '+(blocked()?'Commands blocked':automatic('run')?'Automatic commands':'Review commands')
  }
  function navState(){
    const button=$('#projectAccessButton')
    button.hidden=!project
    if(!project)return
    const code=level(),label=code==='full'&&policy()!=='access'?'Auto-apply edits':levels[code][0]
    button.classList.toggle('elevated',code==='full'||code==='edit')
    button.innerHTML=icon(code==='read'?'eye':'sliders')+'<span>'+esc(label)+'</span>'
    button.title='Project folders and permissions · '+label+' · '+hint()
    button.setAttribute('aria-label',button.title)
  }
  function settings(){
    if(!project||active)return
    const linked=project.folders||[]
    const rows=linked.map(p=>'<div class="linkedFolder" title="'+esc(p)+'">'+row('useFolder','folder',ProjectMemory.title(p),p,p)+btn('detachFolder','','Detach','outline',p).replace('<button','<button aria-label="Detach '+esc(ProjectMemory.title(p))+'"')+'</div>').join('')
    const initial=ProjectMemory.custom(project.path),originalBrief=ProjectMemory.brief()
    const choices=(options,key)=>Object.entries(options).map(([value,label])=>'<option value="'+value+'" '+(value===key?'selected':'')+'>'+esc(label)+'</option>').join('')
    show('Project settings',
      '<div id="projectPrefs"><div class="projectContent"><div class="folderPath selectable">'+icon('folder')+'<bdi>'+esc(project.path)+'</bdi></div>'+
      '<label for="projectName">Project name</label><input class="field" id="projectName" maxlength="80" placeholder="'+esc(base(project.path))+'" value="'+esc(initial)+'">'+
      '<label for="projectBrief">Project brief</label><textarea rows="3" class="field" id="projectBrief" maxlength="1200" aria-describedby="briefHelp" placeholder="Goals, constraints and conventions for this project"></textarea>'+
      '<p class="help" id="briefHelp">Saved with this project. Shared with the selected model on new Agent requests. Up to 1,200 characters.</p>'+
      '<div class="policyPair"><div><label for="projectAccess">Coding permissions</label><select class="field" aria-describedby="scopeHelp" id="projectAccess">'+choices(Object.fromEntries(Object.entries(levels).map(([k,v])=>[k,v[0]])),level())+'</select></div>'+
      '<div><label for="commandPolicy">Shell commands</label><select class="field" id="commandPolicy" aria-describedby="scopeHelp">'+choices({access:'Use coding permissions',ask:'Always ask',block:'Block commands'},policy())+'</select></div></div>'+
      '<p id="scopeHelp" class="help" role="status"></p><p class="help">Manage browser and desktop permissions separately in Abilities.</p>'+
      '<div class="foldersTitle"><h3>Attached folders</h3>'+btn('attachFolder','plus','Attach folder','outline')+'</div>'+
      '<p class="help">Each folder keeps its own chats and permissions. Only the active folder allows edits.</p>'+rows+
      ForgeProjectContext.controls(linked)+
      '</div><div id="projectIssue" role="alert"></div><div class="actions">'+btn('close','','Close','outline')+btn('accessSave','check','Save changes','primary')+'</div></div>')
    const select=$('#projectAccess'),commands=$('#commandPolicy'),name=$('#projectName')
    const brief=$('#projectBrief')
    brief.value=originalBrief
    const context=ForgeProjectContext.mount(project)
    function describe(){
      const dirty=select.value!==level()||commands.value!==policy()||name.value.trim()!==initial||brief.value.trim()!==originalBrief
      context.disabled(dirty)
      const read=select.value==='read',auto=select.value==='full'&&commands.value==='access'
      commands.disabled=read
      let text=levels[select.value][1]
      if(!read&&!auto){
        text=select.value==='review'?'Review each proposed file edit.':'Automatic edits expire when you switch projects or quit.'
        text+=commands.value==='block'?' Shell commands are blocked.':' Review every command before it runs.'
      }
      $('#scopeHelp').textContent=text
      $('#scopeHelp').classList.toggle('elevated',auto)
      for(const b of document.querySelectorAll('#projectPrefs [data-action]')){
        if(!['close','accessSave'].includes(b.dataset.action))b.disabled=dirty
      }
      $('#projectPrefs [data-action=accessSave]').disabled=!dirty
    }
    select.onchange=commands.onchange=name.oninput=brief.oninput=describe;describe();select.focus({preventScroll:true})
    modal.scrollTop=0
  }
  let pending=false
  async function handle(op,value){
    if(active||!project||pending)return
    if(op==='projectSettings')return settings()
    const root=project
    if(!$('#projectPrefs'))return
    pending=true
    try{
      if(op==='useFolder'){
        if(!root.folders.includes(value))return
        await changeProject(value)
        modal.close()
        return
      }
      const saveLevel=op==='accessSave'
      const before=ProjectMemory.brief(root),next=saveLevel?$('#projectBrief').value.trim():before
      if(next.length>1200)throw Error('Use up to 1,200 characters for the project brief.')
      const data=await rpc(saveLevel?'projectAccess':op,{path:root.path,folder:value,value:$('#projectAccess').value,commands:$('#commandPolicy').value,label:$('#projectName').value})
      if(!data||project!==root)return
      Object.assign(project,data);ProjectMemory.updateNames(data.names)
      projects=[...new Set([...projects,...project.folders])]
      if(op==='detachFolder')ForgeProjectContext.clear(value)
      if(saveLevel){
        if(before!==next)ProjectMemory.setBrief(root,next)
        if(readonly()&&mode==='Agent')mode='Plan'
        try{await save(true)}
        catch(e){
          if(project===root&&before!==next)ProjectMemory.setBrief(root,before)
          throw e
        }
        hideDrawer();modal.close();toast('Saved settings for '+project.name)
      }else{
        if(modal.open)settings()
        await save()
      }
      nav()
    }catch(e){
      const issue=$('#projectIssue')
      if(issue)issue.textContent=e.message||String(e)
      else throw e
    }finally{pending=false}
  }
  return {level,readonly,blocked,hint,automatic,navState,settings,handle}
})()
