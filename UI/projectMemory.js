'use strict'
// Conversation identifiers only match inside their original working folder.
// New session has a separate draft so switching projects cannot send it elsewhere.
const ProjectMemory=(()=>{
  let names={},places=new Map(),missing='',timer,changing=false
  function restore(data){
    names=data.names||{}
    places=new Map((data.state.locations||[]).filter(p=>typeof p?.path==='string').map(p=>[p.path,p]))
  }
  function updateNames(next){if(next)names=next}
  const label=path=>names[path]||base(path)
  function title(path){
    const name=label(path)
    const peers=projects.filter(p=>label(p)===name&&p!==path)
    if(!peers.length)return name
    const parts=path.split('/').slice(0,-1)
    for(let i=1;i<parts.length;i++){
      const suffix=parts.slice(-i).join('/')
      if(!peers.some(p=>p.split('/').slice(0,-1).slice(-i).join('/')===suffix))return name+' · '+suffix
    }
    return name+' · '+path
  }
  // A location moves with its pinned folder in locate() and ProjectFiles.moving.
  // A replacement at the old path must never inherit the original brief.
  function brief(root=project){
    const loc=root?.rootID&&places.get(root.path)
    return loc?.rootID===root?.rootID&&root?.rootID&&typeof loc.brief==='string'&&loc.brief.length<=1200?loc.brief:''
  }
  function setBrief(root,text){
    if(root!==project||!root?.rootID||!root.path||missing||changing)
      throw Error('Return to the original project to save its brief.')
    if(typeof text!=='string'||text.length>1200)throw Error('Use up to 1,200 characters for the project brief.')
    const loc=places.get(root.path)||{path:root.path}
    if(loc.rootID&&loc.rootID!==root.rootID)throw Error('Project identity changed. Open the original folder.')
    loc.rootID=root.rootID
    if(text.trim())loc.brief=text.trim()
    else delete loc.brief
    places.set(root.path,loc)
  }
  const bind=(s,p)=>!s.rootID||!p?.rootID||s.rootID===p.rootID
  function capture(){
    clearTimeout(timer)
    const path=missing||project?.path||''
    if(session&&session.path!==path)return
    if(project?.rootID&&session&&!session.rootID)session.rootID=project.rootID
    const known=places.get(path)
    const place=known&&bind(known,project)?known:{path}
    if(!place.rootID)delete place.brief
    if(project?.rootID)place.rootID=project.rootID
    place.selected=session?.id||''
    const target=session||place
    const text=input.value
    if(text||attached.length)target.composer={text,files:[...attached]}
    else delete target.composer
    if(!active?.flow)target.mode=mode
    places.set(path,place)
  }
  function serialize(){
    capture()
    return {project:missing||project?.path||'',locations:[...places.values()]}
  }
  function edited(){
    if(!window.reflectReady||changing)return
    clearTimeout(timer)
    timer=setTimeout(()=>save(),400)
  }
  function select(path,specific){
    const loc=places.get(path)
    const known=loc&&bind(loc,project)
    const list=sessions.filter(s=>s.path===path&&bind(s,project))
    const next=specific===undefined?(known?list.find(s=>s.id===loc.selected):list[0]):specific
    if(next&&(next.path!==path||!bind(next,project)))throw Error('This conversation belongs to another folder.')
    const from=next||((specific===undefined&&known)?loc:null)
    if(project&&loc&&!known)places.delete(path)
    mode=from?.mode||(!places.size?mode:'Agent')
    resetSession(next||null,from?.composer)
  }
  function forget(path){
    places.delete(path);delete names[path];if(missing===path)missing=''
    if(typeof ForgeProjectContext!=='undefined')ForgeProjectContext.clear(path)
  }
  function consumed(){const loc=places.get(project?.path||'');if(loc)delete loc.composer}
  async function change(path,open=false,specific,initial=false){
    if(changing||active)throw Error('Finish the current task before switching projects.')
    changing=true
    const previous=project
    try{
      if(!initial)await save(true)
      let p
      try{
        p=path===project?.path&&!open?project:open?await rpc('open'):await rpc('switch',{path})
        if(!p&&open)return false
        if(p&&specific&&!bind(specific,p))throw Error('This saved conversation belongs to a different folder.')
      }catch(e){
        if(open||!path)throw e
        await rpc('switch',{path:''})
        if(typeof ForgeProjectContext!=='undefined')ForgeProjectContext.clear()
        project=null;missing=path;undoable.clear()
        select(path,specific)
        if(!initial)await save()
        return false
      }
      if((p!==previous||open)&&typeof ForgeProjectContext!=='undefined')ForgeProjectContext.clear()
      project=p;missing=''
      if(p!==previous||open)undoable=new Set(p?.undo||[])
      if(p){
        projects=[p.path,...projects.filter(k=>k!==p.path)]
        updateNames(p.names)
      }
      select(p?.path||'',specific)
      await save()
      return true
    }finally{changing=false}
  }
  async function locate(old){
    if(changing||active||!projects.includes(old))return
    changing=true
    let moved
    try{
      await save(true)
      moved=await rpc('locateFolder',{path:old})
      if(!moved)return
      if(typeof ForgeProjectContext!=='undefined')ForgeProjectContext.clear(old)
      const next=moved.path
      const place=places.get(old)
      for(const s of sessions)if(s.path===old&&bind(s,moved)){s.path=next;s.rootID=moved.rootID}
      if(place&&bind(place,moved)){
        places.delete(old)
        places.set(next,{...place,path:next,rootID:moved.rootID})
      }
      projects=projects.map(p=>p===old?next:p)
      updateNames(moved.names)
      if(project?.path===old){project=null;undoable.clear();missing=next}
      if(missing===old)missing=next
      modal.close()
    }finally{changing=false}
    if(await change(moved.path,false,undefined,true))toast('Reconnected '+title(moved.path))
  }
  function sidebar(){
    const current=missing||project?.path
    $('#projects').innerHTML=projects.length?projects.map(path=>{
      const name=title(path)
      return '<div title="'+esc(path)+'" class="projectRow '+(current===path?'current':'')+'">'+
        btn('switch',path===missing?'refresh':'folder',name,'nav',path)+
        btn('projectActions','more','','more',path).replace('aria-label="projectActions"','aria-label="Manage '+esc(name)+'"')+'</div>'
    }).join(''):btn('open','folder','Open folder','nav')
    const recent=sessions.filter(s=>!current||s.path===current&&bind(s,project)).sort((a,b)=>Number(!!b.pinned)-Number(!!a.pinned))
    $('#recentLabel').textContent=current?'Project sessions':'Recent sessions'
    $('#recent').innerHTML=recent.length?recent.map(s=>'<div class="sessionRow '+(s===session?'current':'')+'" title="'+esc(s.title+' · '+(s.path||'No project'))+'">'+btn('resume',s.pinned?'pin':s.events.at(-1)?.retry?'refresh':'chat',s.title,'nav',s.id)+btn('manage','more','','more',s.id).replace('aria-label="manage"','aria-label="Manage '+esc(s.title)+'"')+'</div>').join(''):'<div class="railNote">Your sessions will appear here.</div>'
    const banner=$('#missingProject')
    banner.hidden=!missing
    banner.innerHTML=missing?'<div><b>'+esc(title(missing))+' is disconnected</b><p>History only. Open the original folder to use tools.</p></div>'+(projects.includes(missing)?btn('locateFolder','folder','Locate folder','outline',missing):btn('open','folder','Open folder','outline')):''
    $('#project').innerHTML=icon('folder')+'<span class="truncate">'+esc(current?title(current):'Open folder')+'</span>'+icon('down')
    $('#project').title=current||'Open folder'
  }
  function search(){
    show('Search projects and sessions','<input id="filter" type="search" class="field" placeholder="Project, folder, session or message" aria-label="Search all projects and sessions"><div id="matches"></div>')
    const filter=$('#filter')
    filter.oninput=()=>{
      const q=filter.value.trim().toLowerCase()
      const contains=s=>String(s||'').toLowerCase().includes(q)
      const roots=projects.filter(p=>contains(p)||contains(label(p)))
      const matches=sessions.filter(s=>roots.includes(s.path)||contains(s.title)||s.events.some(e=>contains(e.text)))
      $('#matches').innerHTML=(roots.length?'<h3>Projects</h3>'+roots.map(p=>row('switch','folder',title(p),p,p)).join(''):'')+(matches.length?'<h3>Sessions</h3>'+matches.map(s=>row('resume',s.pinned?'pin':'chat',s.title,s.path?title(s.path):'No project',s.id)).join(''):'')||'<p class="help">No matches.</p>'
    }
    filter.oninput();filter.focus()
  }
  return {restore,serialize,brief,setBrief,capture,edited,change,locate,forget,consumed,sidebar,label,title,updateNames,search,custom:path=>names[path]||'',missing:()=>missing,busy:()=>changing}
})()
