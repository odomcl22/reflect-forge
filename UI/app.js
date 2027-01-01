'use strict'
const $ = s => document.querySelector(s)
const esc = s => String(s??'').replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]))
const paths = {
  sliders:'M3 7h4m4 0h10M3 17h10m4 0h4M11 7a2 2 0 1 1-4 0 2 2 0 1 1 4 0Zm6 10a2 2 0 1 1-4 0 2 2 0 1 1 4 0Z',
  pip:'M3 4h18v16H3zM11 11h7v6h-7z',
  cursor:'M4 3l6 18 2.7-7.3L20 11 4 3Z M14.5 15.5 20 21',
  pin:'M9 3h6l1 7 3 3v2H5v-2l3-3 1-7ZM12 15v7',
  eye:'M2 12Q12 -4 22 12Q12 28 2 12ZM15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z',
  mic:'M8.5 5.5a3.5 3.5 0 0 1 7 0V11a3.5 3.5 0 0 1-7 0ZM5 10v1a7 7 0 0 0 14 0v-1M12 18v4M9 22h6',
  browser:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM2 12h20M12 2c-6 6-6 14 0 20 6-6 6-14 0-20Z',
  screen:'M3 9V5q0-2 2-2h4m6 0h4q2 0 2 2v4m0 6v4q0 2-2 2h-4M9 21H5q-2 0-2-2v-4M7 9h10M7 12h10m-10 3h6',
  flow:'M2 3h7v6H2zM15 15h7v6h-7zM5.5 9v6q0 3 3 3H15M14 6h7m-3-3 3 3-3 3',
  train:'M2 18h3l4-7 4 4 5-10h4M3 5h4M3 9h2M17 19h4',

  arrow:'M12 20V4m-7 7 7-7 7 7',plus:'M12 4v16M4 12h16',x:'M6 6l12 12M6 18 18 6',down:'M5 9l7 7 7-7',back:'M20 12H4m7-7-7 7 7 7',
  panel:'M5 4h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V6q0-2 2-2ZM9 4v16', search:'M18 10a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0Zm-2 6 5 5',
  folder:'M3 7V6a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Zm0 3h18',
  folderPlus:'M3 7V6a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Zm6 6.5h6m-3-3v6',
  files:'M9 3h7l5 5v9H9zm7 0v5h5M5 7H3v14h13v-1',
  file:'M5 3h9l5 5v13H5zm9 0v5h5M9 13h6m-6 4h4',branch:'M6 3v12m0 6a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm12-12a3 3 0 1 0 0-6 3 3 0 0 0 0 6zm0 0q0 9-9 9',
  terminal:'M4 4h16q2 0 2 2v12q0 2-2 2H4q-2 0-2-2V6q0-2 2-2ZM6 9l3 3-3 3m6 0h5',
  cpu:'M5 5h14v14H5ZM9 9h6v6H9ZM9 2v3m6-3v3m-6 14v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3',
  settings:'M9 5l1-3h4l1 3 2 .9 3-.3 2 3.5-2 2v2l2 2-2 3.4-3-.4-2 1-1 3h-4l-1-3-2-1-3 .4-2-3.4 2-2v-2l-2-2 2-3.5 3 .3ZM15.4 12a3.4 3.4 0 1 1-6.8 0 3.4 3.4 0 1 1 6.8 0Z',
  skills:'M12 2 2 7l10 5 10-5zM2 12l10 5 10-5M2 17l10 5 10-5',
  agent:'M12 2Q13 11 22 12 13 13 12 22 11 13 2 12 11 11 12 2ZM19 2v4m-2-2h4',
  plan:'M9 5h12M9 12h12M9 19h12M3 5h1m-1 7h1m-1 7h1',
  chat:'M5 4h14q2 0 2 2v10q0 2-2 2h-9l-6 3v-3q-1-1-1-2V6q0-2 2-2Z',
  compass:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0ZM7 17l3-7 7-3-3 7Z',
  diff:'M5 3h14v18H5zm4 6h6m-3-3v6m-3 4h6',flask:'M9 3h6m-5 0v7L4 19q-1 2 2 2h12q3 0 2-2l-6-9V3M8 14h8',
  cube:'M12 2 3 7v10l9 5 9-5V7ZM3 7l9 5 9-5m-9 5v10M7.5 4.5l9 5',
  more:'M5 12h.3m6.5 0h.3m6.5 0h.3',stop:'M6 6h12v12H6Z',check:'M4 12l5 5L20 6',
  copy:'M8 8h12v13H8ZM4 15V3h11',refresh:'M20 10a8 8 0 1 0-.5 6M20 4v6h-6',
  edit:'M3 21l4-1L21 6l-4-4L3 16Zm11-16 4 4',trash:'M4 6h16M9 3h6M6 6l1 15h10l1-15m-8 4v7m4-7v7'
}
function icon(name) {
  if(name==='logo')return '<svg viewBox="0 0 32 32" aria-hidden="true"><path fill="#abf5da" d="M0 14.6 14.1 1.2h7.7L7.7 14.6zm11.2 0L23.3 3.2 32 14.6h-7.6L22.7 12l-2.5 2.6z"/><path fill="#48af99" d="M0 17.4 14.1 30.8h7.7L7.7 17.4zm11.2 0L23.3 28.8 32 17.4h-7.6L22.7 20l-2.5-2.6z"/></svg>'
  return '<svg viewBox="0 0 24 24" fill="'+(name==='stop'?'currentColor':'none')+'" stroke="currentColor" stroke-width="'+(name==='more'?3:1.7)+'" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="'+(paths[name]||paths.file)+'"/></svg>'
}
document.querySelectorAll('[data-icon]').forEach(el=>el.innerHTML=icon(el.dataset.icon))
paintLandscape()
const rpc=(op,payload={})=>window.webkit.messageHandlers.reflect.postMessage({op,...payload})
const tool=(name,args={},automatic=false)=>rpc('tool',{name,args,automatic,path:project?.path||''})
const id=()=>crypto.randomUUID?.() || Date.now()+'-'+Math.random()
const base=p=>p.split('/').pop()
const input=$('#input'),modal=$('#modal'),pop=$('#popover'),drawer=$('#drawer'),log=$('#log')
let project=null, projects=[], sessions=[],session=null, mode='Agent',config=null, suggestion=null, bonsaiSuggestion=null, bonsaiVersions=[], compactFile=null
let prefs={instructions:'',budget:16000,limit:12}, profiles={},ready=false,attached=[],active=null,approval=null,focusPanel='',folder='.',toastTimer,stream=null,sticky=true
let undoable=new Set(), drawerRevision=0, status='',busySetup=false
const seasonArt=ForgeSeasons.mount(rpc)
const voice=makeDictation(rpc)
window.voiceLevel=voice.level
window.voiceLimit=voice.limit
const modes={Agent:'Work through the task and review each edit or command',Plan:'Investigate with read-only tools',Chat:'Answer without automatic tools'}
const designBrief="Study these design systems and extract the best practices for professional UI. Use Apple HIG as the base and prioritize usability and accessibility. Pull spacing, grid, typography and responsive rules from the others into one consistent spec. Don't mix spacing scales. Apply it to every page and component, then review everything for inconsistencies."
const designSpec='Use Apple HIG as the base for familiar navigation, system type, descriptive labels and keyboard behavior. Use Fluent and Carbon semantic tokens on one 4px scale (4, 8, 12, 16, 20, 24, 32, 48). Use 8px rhythm between related controls, 16px padding, 24px between groups as in Atlassian. Align dashboard regions on 24 Ant columns, stacking secondary panes as available width decreases (Material 3). Use 15/24 body, 13/20 labels, 20/28 headings, scalable text, 28pt Mac targets or 44pt touch targets. Keep focus visible, pair color with text, respect reduced motion and use 4.5:1 text contrast. Check each page and component at narrow and wide widths, with larger text, keyboard only, in each theme and in empty, loading, error and success states. Report untested cases.'
const templates={
  'design-ui':['Agent',designBrief+' '+designSpec],
  'audit-ui':['Plan','Review the interface without editing. Prioritize accessibility problems and give file locations, evidence and fixes. '+designSpec],
  explore:['Plan','Explore this codebase. Explain the entry points, how the main pieces fit together, and how to run it.'],
  review:['Plan','Review the current Git changes. Look for regressions and missing tests. Cite specific files and lines.'],
  tests:['Agent','Find an important untested behavior. Propose a focused test and ask to run it.']
}
function toast(text) {
  const t=$('#toast');t.textContent=text;t.hidden=false
  clearTimeout(toastTimer);toastTimer=setTimeout(()=>t.hidden=true,3800)
}
function error(e){toast(e?.message||String(e))}
function save(required=false) {
  const strip = o=>{if(!o)return null;const {key,...rest}=o;return rest}
  if(session?.checkpoint&&active?.clock){
    // Snapshot only aggregate time to the last durable checkpoint. Never
    // count the time an interrupted session spent closed.
    session.checkpoint.work={...active.clock.timing(),span:session.events.length-active.clock.first+1,outcome:'paused'}
  }
  const state={abilities:ForgeAbilities.serialize(),flows,trainConfig,lastJob,skills,prefs,mode,config:strip(config),profiles:Object.fromEntries(Object.entries(profiles).map(([k,v])=>[k,strip(v)])),sessions,...ProjectMemory.serialize()}
  const writing=rpc('save',{state})
  return required===true?writing:writing.catch(error)
}
function btn(what,ico,label='',style='',data='') {
  return '<button class="'+style+'" data-action="'+what+'" data-value="'+esc(data)+'" '+(!label?'aria-label="'+esc(what)+'"':'')+'>'+(ico?icon(ico):'')+(label?'<span class="truncate">'+esc(label)+'</span>':'')+'</button>'
}
function row(act,ico,title,sub='',value='') {
  return '<button class="match" data-action="'+act+'" data-value="'+esc(value)+'">'+icon(ico)+'<span class="truncate">'+esc(title)+(sub?'<small class="truncate">'+esc(sub)+'</small>':'')+'</span></button>'
}
function nav() {
  ProjectMemory.sidebar()
  ProjectUI.navState()
  studioNav()
  $('#dot').classList.toggle('live',ready)
  $('#dot').title=ready?'Model ready':'No active connection'
  $('#model').innerHTML=icon('cube')+'<span class="truncate">'+esc(config?.model||'Choose model')+'</span>'+icon('down')
  const stopped=config&&needsModel()
  $('#model').classList.toggle('stopped',stopped)
  if(stopped)$('#model span').textContent='Start '+config.model
  $('#model').title=stopped?'Start '+config.model:config?.model||'Choose model'
  $('#mode').innerHTML=icon(mode.toLowerCase())+esc(mode)+icon('down')
  $('#send').innerHTML=icon(active?'stop':'arrow')
  $('#send').title=active?'Stop (Esc)':'Send (Return)'
  $('#send').setAttribute('aria-label',active?'Stop':'Send')
  $('#dictate').disabled=!!approval
  $('#steer').hidden=!active||!!approval||!!active?.live
  $('#steer').textContent=active?.question?'Answer':active?.fare?'Follow up':'Update'
  $('#steer').title=active?.fare?'Queue a text follow-up after this approved search':'Give the active run an update'
  $('#input').placeholder=active?.live?'Use Stop to end this run':active?.question?'Type or dictate an answer…':active?.fare?'Ask a follow-up after this search…':active?'Add instructions to this run…':'Describe a task, ask a question, or type / for commands'
  $('#attachments').innerHTML=attached.map(p=>btn('detach','file',p,'',p).replace('</button>',icon('x')+'</button>')).join('')
  $('#hint').textContent=(active?.clock&&prefs.workHistory!==false?'':status)||(mode==='Chat'?'No automatic tools':mode==='Plan'?'Read-only tools':project?ProjectUI.hint():browserOpen?'Browser actions need your review':ForgeComputer.target()?'Computer use is connected':'Open a project for file tools')
  $('#main').classList.toggle('empty',!session?.events.length&&!active?.quickWeb&&!active?.live)
  ForgeComputer.composer()
  seasonArt.setBusy(!!active||!!approval)
  ForgeBackground.sync()
}
function diff(text){
  return '<pre>'+esc(text).split('\n').map(l=>/^[+-]/.test(l)?'<span class="'+(l[0]==='+'?'plus':'minus')+'">'+l+'</span>':l).join('\n')+'</pre>'
}
function entry(e,i) {
  if(e.type==='run'||e.type==='progress')return runRow(e,i)
  if(e.type==='guidance')return '<div class="message user selectable">'+esc(e.text)+'<small>'+esc(e.label||'Update')+'</small></div>'
  if(e.type==='user')return '<div class="message user selectable">'+esc(e.text)+(e.files?.length?'<small>'+esc(e.files.join(' · '))+'</small>':'')+'</div>'
  if(e.type==='step')return '<div class="flowStep">'+icon('flow')+esc(e.text)+'<small>'+esc(e.mode)+'</small></div>'
  if(e.type==='assistant')return '<div class="message"><div class="speaker">'+icon('logo')+esc(typeof e.agent==='string'&&e.agent.trim()?e.agent:'Reflect Forge')+' <small>'+esc(e.model)+'</small>'+btn('copy','copy','','',i)+'</div><div class="markdown">'+markup(e.text)+'</div></div>'
  return '<div class="result selectable '+(e.type==='error'?'error':'')+'">'+esc(e.text)+(e.type==='error'?' '+btn('retry','back','Restore prompt'):'')+'</div>'
}
let workTick
function render(end=true) {
  nav()
  clearInterval(workTick)
  const same=log.dataset.session===session?.id
  const focused=same&&log.contains(document.activeElement)&&document.activeElement.matches('summary')?
    document.activeElement.parentElement.dataset.row:null
  const open=new Map(same?[...log.querySelectorAll('details[data-row]')].map(d=>[d.dataset.row,d.open]):[])
  const wrapped=same?[...log.querySelectorAll('.message:not(#partial) .source')].map(s=>s.classList.contains('wrap')):[]
  const expanded=same?[...log.querySelectorAll('.message:not(#partial) details')].map(d=>d.open):[]
  log.dataset.session=session?.id||''
  const live=prefs.workHistory!==false&&active?.clock?
    {clock:active.clock,status:active.cancelled?'Stopping…':status,stages:active.stages}:null
  log.innerHTML=ForgeActivity.transcript(session?.events||[],live,prefs.workHistory!==false)
  if(live&&!approval&&!active.question){
    // Update a single quiet text node. Re-rendering the log every second
    // would disturb keyboard focus, scrolling and partial responses.
    const label=log.querySelector('.workActive .workTime')
    if(label)workTick=setInterval(()=>{
      if(!label.isConnected||active?.clock!==live.clock){clearInterval(workTick);return}
      label.textContent=ForgeActivity.duration(live.clock.timing().durationMS)
    },1000)
  }
  log.querySelectorAll('details[data-row]').forEach(d=>{if(open.has(d.dataset.row))d.open=open.get(d.dataset.row)})
  log.querySelectorAll('.message details').forEach((d,i)=>{if(expanded[i])d.open=true})
  log.querySelectorAll('.message .source').forEach((s,i)=>{if(wrapped[i])wrapSource(s,true)})
  if(approval)log.insertAdjacentHTML('beforeend',approval.html)
  else if(active&&!active.question) log.insertAdjacentHTML('beforeend','<div id="partial" class="message markdown"></div>'+(live?'':'<div class="working" role="status">'+esc(status||'Working')+'</div>'))
  if(focused)log.querySelector('details[data-row="'+CSS.escape(focused)+'"]>summary')?.focus({preventScroll:true})
  if(end) {log.scrollTop=log.scrollHeight;sticky=true}
}
new ResizeObserver(()=>{
  if(approval)log.scrollTop=log.scrollHeight
}).observe(log)
log.onscroll=()=>sticky=log.scrollHeight-log.scrollTop-log.clientHeight<60
function closePop(){pop.hidden=true;pop.innerHTML='';delete pop.dataset.slash}
function menu(el,html,above=false){
  pop.innerHTML=html;pop.hidden=false
  const r=el.getBoundingClientRect()
  pop.style.left=Math.max(8,Math.min(innerWidth-pop.offsetWidth-10,r.x))+'px'
  pop.style.top=Math.max(8,(above||r.bottom+pop.offsetHeight>innerHeight?r.top-pop.offsetHeight-7:r.bottom+7))+'px'
}
function show(title,html) {
  if(browserCorner)rpc('browserPeek',{on:false}).catch(error)
  closePop()
  modal.classList.remove('wide','modelDialog','abilityDialog')
  modal.innerHTML='<div class="heading"><h2>'+esc(title)+'</h2>'+btn('close','x')+'</div>'+html
  if(!modal.open)modal.showModal()
  ForgeBackground.notice()
}
function confirmAction(title,desc,yes,fn) {
  show(title,'<div class="help selectable">'+esc(desc)+'</div><div class="actions">'+btn('close','','Cancel')+'<button class="primary" id="confirm">'+esc(yes)+'</button></div>')
  $('#confirm').onclick=()=>{modal.close();Promise.resolve(fn()).catch(error)}
}
function resizeInput(){
  input.style.height='auto';input.style.height=Math.min(input.scrollHeight+1,innerHeight*.2)+'px'
}
function draft(text) {input.value=text;resizeInput();input.focus();ProjectMemory.edited()}
input.oninput=()=>{
  ProjectMemory.edited()
  resizeInput()
  if(!active&&input.value.startsWith('/')&&!input.value.includes(' ')){
    let items=[['abilities','skills','Abilities'],['explore','compass','Explore codebase'],['review','diff','Review changes'],['tests','flask','Write tests'],['feature','flask','Add a tested function'],['repair','refresh','Fix failing tests and retest'],['files','files','Files'],['terminal','terminal','Command runner'],['models','cube','Models'],['new','plus','New session'],['skills','skills','Manage skills']]
    items.push(['browse','browser','Explore public pages in Agent'],['research','browser','Compare public sources'],['fare','browser','Compare Etihad round trips'],['live','cursor','Continuous computer use'],['web','browser','Run a quick browser command'],['design-ui','agent','Apply my design methodology'],['audit-ui','review','Audit my design methodology'])
    items=items.filter(([k])=>('/'+k).startsWith(input.value.trim().toLowerCase()))
    const personal=ForgeAbilities.allSkills().filter(s=>('/'+s.name).startsWith(input.value.trim().toLowerCase()))
    if(items.length||personal.length){menu($('#composer'),personal.map(s=>row('skillUse','plan','/'+s.name,s.mode,s.name)).join('')+items.map(([k,ico,label])=>row(k,ico,'/'+k,label)).join(''),true);pop.dataset.slash='1';return}
  }
  closePop()
}
input.onkeydown=e=>{
  if(e.key==='Enter'&&!e.shiftKey&&!e.isComposing){
    e.preventDefault()
    if(voice.busy||e.repeat)return
    if(pop.dataset.slash)pop.querySelector('button')?.click()
    else if(active?.live)toast('Use Stop to end the live run.')
    else if(active?.quickWeb)toast('Review or stop the current browser command.')
    else if(active)ForgeAbilities.steer()
    else action('send')
  }
}
function resetSession(next=null,composer=null) {
  session=next;attached=Array.isArray(composer?.files)?[...composer.files]:[];status='';mode=session?.mode||mode
  if(project?.access==='read'&&mode==='Agent')mode='Plan'
  hideDrawer();log.innerHTML='';render();draft(composer?.text||'')
}
const changeProject=ProjectMemory.change
async function resume(sid){
  const s=sessions.find(x=>x.id===sid)
  if(!s)return
  modal.close()
  await changeProject(s.path||'',false,s)
}
const appearances={graphite:'Graphite',paper:'Paper',ocean:'Ocean',contrast:'High contrast'}
function applyTheme(){
  document.documentElement.dataset.theme=Object.hasOwn(appearances,prefs.theme)?prefs.theme:'graphite'
  seasonArt.apply(prefs,document.documentElement.dataset.theme)
  rpc('appearance',{light:prefs.theme==='paper',theme:document.documentElement.dataset.theme}).catch(error)
}
function settings() {
  show('Settings','<div class="settingsFields"><label for="appearance">Theme</label><select id="appearance" class="field">'+Object.entries(appearances).map(([id,name])=>'<option value="'+id+'" '+(prefs.theme===id?'selected':'')+'>'+name+'</option>').join('')+'</select>'+ForgeSeasons.markup(prefs)+'<label class="pageGuide"><input type="checkbox" id="workHistory" '+(prefs.workHistory===false?'':'checked')+'> Compact work history</label><p class="help">See elapsed time and expand recorded steps above the answer. Turn off to use the previous Activity layout.</p><label class="pageGuide"><input type="checkbox" id="live" '+(prefs.live?'checked':'')+'> Show live Agent replies</label><p class="help">Keep this off for quiet progress. Chat always shows formatted replies as they arrive.</p><label for="instructions">Personal instructions</label><textarea id="instructions" class="field" rows="4" maxlength="2500" placeholder="Coding conventions, preferred tools, or response style…">'+esc(prefs.instructions)+'</textarea><label for="budget">Conversation budget</label><select class="field" id="budget">'+[6000,12000,16000,32000,64000,128000].map(n=>'<option '+(n===prefs.budget?'selected':'')+' value="'+n+'">'+n.toLocaleString()+' characters</option>').join('')+'</select><label for="limit">Tool steps per request or flow node</label><input class="field" type="number" min="1" max="40" id="limit" value="'+prefs.limit+'"><label class="pageGuide"><input type="checkbox" id="pageGuide" '+(prefs.pages!==false?'checked':'')+'> Guide standalone pages and games</label><p class="help">Agent can request a complete index.html directly and check its structure before review. Simple games default to a standalone browser game when index.html is free. Forge offers an offline WebKit check and can request up to two repairs after failed checks. Other pages can retry an incomplete draft twice.</p><p class="help" style="margin-top:16px">History and settings are saved on this Mac. Keys stay in memory until you quit. The selected model receives conversation text, attachments and tool results.</p></div><div class="actions">'+btn('close','','Cancel')+btn('saveSettings','','Save settings','primary')+'</div>')
  if(active){
    for(const selector of ['#instructions','#limit','#budget','#pageGuide'])$(selector).disabled=true
    $('#instructions').before(Object.assign(document.createElement('p'),{className:'help',textContent:'Task instructions, limits and page guidance unlock after this run.'}))
  }
  seasonArt.preview(prefs)
}
const types={bonsai:'Bonsai',gguf:'GGUF',mlx:'MLX',ollama:'Ollama',llama:'llama.cpp',openai:'OpenAI API',cli:'CLI'}
const defaults={llama:'http://127.0.0.1:8080/v1',openai:'http://127.0.0.1:1234/v1',ollama:'http://127.0.0.1:11434',gguf:'',cli:''}
function providerTabs(kind){
  const picks=[
    compactFile&&btn('compactModel','cube','Compact Q8','outline'),
    bonsaiVersions.includes('V21 Compass')&&btn('v21Model','cpu','V21 Compass','outline'),
    bonsaiVersions.includes('V22 Contour')&&btn('v22Model','cpu','V22 Contour','outline')
  ].filter(Boolean)
  const choices=picks.length>1&&['gguf','bonsai'].includes(kind)?
    '<div class="localChoices" role="group" aria-label="Local model shortcuts">'+picks.join('')+'</div>':''
  return '<div class="seg">'+Object.entries(types).map(([k,t])=>btn('provider','',t,k===kind?'active':'',k)).join('')+'</div>'+choices
}
function bonsaiDialog(override){
  const info=override||profiles.bonsai||bonsaiSuggestion||{}
  const path=info.endpoint||''
  show('Local models',providerTabs('bonsai')+
    '<section class="bonsaiIntro">'+icon('cpu')+'<div><b>Bonsai 2.5</b><p>Local CPU · 8,192 tokens of context</p></div></section>'+
    '<label for="bonsaiRoot">Bonsai-2.5 folder</label><div class="row"><input class="field" id="bonsaiRoot" placeholder="Choose the installation folder" value="'+esc(path)+'">'+btn('pick','folder','Browse','outline','bonsaiRoot')+'</div>'+
    '<label for="modelName">Checkpoint</label><div class="row"><select id="modelName" class="field" disabled><option value="">Choose a folder</option></select>'+btn('scanBonsai','refresh','Rescan','outline')+'</div>'+
    '<div class="status" id="connection" role="status"></div>'+
    '<p class="help">The built-in engine uses local weights and their build reports. Long replies resume automatically in 512-token blocks, up to 4,096 tokens. A game can take hours. Stop with Esc.</p>'+
    '<div class="actions">'+(liveKind?btn('stopRuntime','stop','Unload '+liveKind.toUpperCase(),'outline'):'')+'<div class="spacer"></div>'+btn('close','','Cancel')+btn('connect','','Use Bonsai','primary','bonsai')+'</div>')
  modal.classList.add('modelDialog')
  const root=$('#bonsaiRoot')
  labelLocalPath(root)
  root.addEventListener('input',()=>{
    $('#modelName').innerHTML='<option value="">Rescan the selected folder</option>'
    $('#modelName').disabled=true
    modal.querySelector('[data-action=connect]').disabled=true
    connection('')
  })
  modal.querySelector('[data-action=connect]').disabled=true
  if(path)scanBonsai(info.model)
}
async function scanBonsai(selected=''){
  const root=$('#bonsaiRoot'), select=$('#modelName')
  if(!root)return
  const endpoint=root.value.trim()
  const use=modal.querySelector('[data-action=connect]')
  use.disabled=select.disabled=true
  connection('Looking for complete checkpoints…')
  try{
    const names=await rpc('models',{config:{kind:'bonsai',endpoint}})
    if(!root.isConnected||root.value.trim()!==endpoint)return
    select.replaceChildren(...names.map(name=>new Option(name,name)))
    if(names.includes(selected))select.value=selected
    use.disabled=select.disabled=false
    connection(names.length+' available · '+names.join('  /  '))
  }catch(e){
    if(!root.isConnected||root.value.trim()!==endpoint)return
    select.replaceChildren(new Option('No checkpoints found',''))
    connection(e.message||String(e),true)
  }
}
function models(kind=config?.kind||(compactFile?'gguf':bonsaiSuggestion?'bonsai':localPaths.python?'mlx':suggestion?'gguf':'openai'),override=null) {
  if(kind==='bonsai')return bonsaiDialog(override)
  const info={...(override||profiles[kind]||(kind==='mlx'?{endpoint:'',file:localPaths.model||''}:null)||(kind==='gguf'?suggestion:null)||{endpoint:defaults[kind]})}
  if(resident(kind)&&!info.runtimeChoice&&!override)info.endpoint=''
  const local=kind==='gguf',cli=kind==='cli',apple=kind==='mlx'
  show('Local models',providerTabs(kind)+
    '<p class="help">'+(apple?'Built-in MLX · Choose local weights and an optional adapter. The offline runtime unpacks on demand.':local?'Built-in llama.cpp · Load a local GGUF directly. No server or network connection needed.':cli?'Choose a trusted executable that reads a JSON chat request on stdin and writes plain text to stdout.':'Connect to '+(kind==='ollama'?'Ollama on this Mac.':kind==='llama'?'an existing llama.cpp server. Discover lists its loaded models.':'a local server such as LM Studio, llama.cpp, MLX or vLLM.'))+'</p>'+
    (local||apple?'<details class="runtimeOptions" '+(info.endpoint?'open':'')+'><summary>Optional external runtime</summary><label for="endpoint">'+(apple?'Python with mlx-lm':'llama-server executable')+'</label><div class="row"><input class="field" id="endpoint" placeholder="Leave blank for built-in" value="'+esc(info.endpoint||'')+'">'+btn('pick','folder','Browse','outline','endpoint')+'</div>'+btn('builtinRuntime','','Use built-in','outline')+'</details>':
    '<label for="endpoint">'+(cli?'Adapter executable':'Local base URL')+'</label><div class="row"><input class="field" id="endpoint" value="'+esc(info.endpoint)+'" placeholder="'+(cli?'/absolute/path/to/executable':defaults[kind])+'">'+(cli?btn('pick','folder','Browse','outline','endpoint'):'')+'</div>')+
    (apple?'<label for="mlxModel">MLX model folder</label><div class="row"><input class="field" id="mlxModel" value="'+esc(info.file||'')+'" placeholder="Folder with model.safetensors">'+btn('pick','folder','Browse','outline','mlxModel')+'</div><label for="adapter">LoRA adapter folder (optional)</label><div class="row"><input class="field" id="adapter" value="'+esc(info.adapter||'')+'" placeholder="Leave blank for the base model">'+btn('pick','folder','Browse','outline','adapter')+'</div>':local?'<label for="gguf">GGUF model file</label><div class="row"><input class="field" id="gguf" value="'+esc(info.file||'')+'" placeholder="Choose a .gguf file">'+btn('pick','folder','Browse','outline','gguf')+'</div>':
    (cli?'':'<label for="key">API key (optional, kept in memory)</label><input autocomplete="off" type="password" id="key" class="field" placeholder="Only if your server requires one" value="'+esc(info.key||'')+'">')+
    '<label for="modelName">Model ID'+(cli?' (optional)':'')+'</label><div class="row"><input id="modelName" class="field" value="'+esc(info.model||'')+'" placeholder="'+(cli?'Adapter default':'Enter a name or discover models')+'">'+(cli?'':btn('discover','refresh','Discover','outline',kind))+'</div><div id="found"></div>')+
    (local?'<div id="ggufPreferences"><label class="pageGuide"><input id="cachePrompt" type="checkbox" '+(info.cache===false?'':'checked')+'> Reuse matching prompt text in memory</label>'+
      '<p class="help">Limited to this conversation or research task. Unload the model to clear the cache.</p>'+
      '<label class="pageGuide"><input id="reopenModel" type="checkbox" '+(info.reopen?'checked':'')+'> Reopen this model when Forge starts</label>'+
      '<p class="help">Keeps one model ready. Switching or unloading turns this off.</p></div>':'')+
    '<div class="status" id="connection" role="status"></div><div class="actions">'+(liveKind?btn('stopRuntime','stop','Unload '+liveKind.toUpperCase(),'outline'):'')+'<div class="spacer"></div>'+btn('close','','Cancel')+btn('connect','',apple?'Load model':local?(liveKind?'Restart model':'Start model'):'Use model','primary',kind)+'</div>')
  modal.classList.add('modelDialog')
  if(local||apple||cli)modal.querySelectorAll('#endpoint,#gguf,#mlxModel,#adapter').forEach(labelLocalPath)
  if(local){
    const update=()=>$('#ggufPreferences').hidden=!!$('#endpoint').value.trim()
    $('#endpoint').addEventListener('input',update);update()
    $('#gguf').addEventListener('input',()=>$('#reopenModel').checked=false)
  }
  if($('#key')){
    const key=$('#key')
    $('#endpoint').oninput=()=>{key.value='';$('#found').innerHTML='';connection('')}
  }
}
function connection(msg,failed=false){
  const el=$('#connection');if(!el)return
  el.textContent=msg;el.classList.toggle('error',failed)
}
async function connect(kind,discover) {
  const c={kind,endpoint:$(kind==='bonsai'?'#bonsaiRoot':'#endpoint').value.trim(),key:$('#key')?.value||'',model:$('#modelName')?.value.trim()||''}
  if(!c.endpoint&&!resident(kind))return connection('Enter an address or choose an executable.',true)
  busySetup=true
  modal.querySelectorAll('button,input').forEach(el=>el.disabled=true)
  try{
    if(resident(kind))c.runtimeChoice=true
    if(kind==='bonsai'){
      if(!c.model)throw Error('Choose a complete checkpoint first.')
      c.model=await rpc('selectBonsai',{config:c})
      liveKind=''
    }else if(kind==='mlx'){
      c.file=$('#mlxModel').value.trim();c.adapter=$('#adapter').value.trim()
      if(!c.file)throw Error('Select a model folder.')
      connection('Loading MLX…')
      c.model=await rpc('startMLX',{config:c})
      liveKind='mlx'
    }else if(kind==='gguf'){
      c.file=$('#gguf').value.trim()
      c.cache=!c.endpoint&&$('#cachePrompt').checked
      c.reopen=!c.endpoint&&$('#reopenModel').checked
      if(!c.file)throw Error('Select a model file.')
      connection('Starting llama.cpp…')
      c.model=await rpc('start',{config:c})
      liveKind='gguf'
    } else if(discover||kind==='cli'||!c.model) {
      connection('Checking connection…')
      const names=await rpc('models',{config:c})
      if(!names.length)throw Error('No models found. Load one in your local server first.')
      if(!c.model||discover)c.model=names[0]
      if(discover){
        $('#modelName').value=names[0];$('#found').innerHTML='<select style="margin-top:9px" class="field" aria-label="Available models">'+names.map(n=>'<option>'+esc(n)+'</option>').join('')+'</select>'
        $('#found select').onchange=e=>$('#modelName').value=e.target.value
        connection(names.length+' available. Choose a model and click Use model.');return
      }
    }
    if(liveKind&&!resident(kind)){await rpc('stopRuntime');liveKind=''}
    if(kind!=='gguf'&&profiles.gguf)profiles.gguf.reopen=false
    config=c;profiles[kind]=c;ready=resident(kind)||kind==='bonsai'||kind==='cli'||discover||!!$('#found select')
    modal.close();nav();save();input.focus()
  }catch(e){
    if(resident(kind))await refreshRuntime()
    connection(e.message||String(e),true)
  }finally{busySetup=false;modal.querySelectorAll('button,input').forEach(el=>el.disabled=false)}
}
function hideDrawer(){
  drawerRevision++;drawer.hidden=true;drawer.innerHTML='';focusPanel='';folder='.'
  document.querySelectorAll('.dock button:not(#browserBtn)').forEach(b=>b.classList.remove('active'))
}
let commandLog=[]
async function panel(name,dir='.',query=''){
  if(ForgeComputer.opened())return toast('Close Computer use before opening project panels.')
  if(!project){if(active)return toast('Wait for this run to finish.');if(!await changeProject('',true))return}
  const stamp=++drawerRevision
  focusPanel=name;drawer.hidden=false
  document.querySelectorAll('.dock button:not(#browserBtn)').forEach(b=>b.classList.toggle('active',b.dataset.action===name))
  const titles={files:'Project files',changes:'Changes',terminal:'Command runner',file:'File preview'}
  drawer.innerHTML='<div class="heading"><h2>'+titles[name]+'</h2>'+btn('closePanel','x')+'</div><div id="drawerContent"></div>'
  const body=$('#drawerContent')
  try{
    if(name==='files'){
      folder=dir
      body.innerHTML='<input id="query" type="search" class="field" placeholder="Search project text…" aria-label="Search project text"><div id="results"></div>'
      $('#query').value=query
      $('#query').onkeydown=e=>{if(e.key==='Enter')panel('files',dir,e.target.value)}
      $('#query').onsearch=e=>{if(!e.target.value)panel('files',dir)}
      const target=$('#results')
      const res=query?await tool('search',{query}):await tool('list',{path:dir})
      if(stamp!==drawerRevision)return
      target.innerHTML=(query?'<p class="help">'+res.matches.length+' matches</p>'+res.matches.map(m=>row('preview','file',m.path+' · '+m.line,m.text,m.path)).join(''):
      (dir!=='.'?btn('dir','back',dir,'match',dir.split('/').slice(0,-1).join('/')||'.'):'<div class="path">'+esc(project.name)+'</div>')+(res.entries.map(e=>btn(e.directory?'dir':'preview',e.directory?'folder':'file',e.name,'match',e.path)).join('')||'<p class="help">No visible files</p>'))+(res.truncated?'<p class="help">Showing the first results.</p>':'')
    }else if(name==='file'){
      body.innerHTML=btn('dir','back','All files','',folder)+'<span class="path">'+esc(dir)+'</span>'
      const data=await tool('read',{path:dir})
      body.insertAdjacentHTML('beforeend','<div class="row">'+btn('add','plus','Attach','outline',dir)+btn('editFile','edit','Edit','outline',dir)+'</div><pre>'+esc(data.content)+'</pre>'+(data.truncated?'<p class="help">Partial preview of '+data.lines+' lines. Only the preview will be attached.</p>':''))
    }else if(name==='changes'){
      body.innerHTML=btn('refreshGit','refresh','Refresh')
      const data=await tool('git')
      if(stamp!==drawerRevision)return
      const changes=session?.events.filter(e=>e.diff && !e.fail)||[]
      body.insertAdjacentHTML('beforeend',(data.branch?'<span class="path">'+esc(data.branch)+'</span><pre>'+esc(data.status||'Working tree clean')+'</pre>'+(data.diff?diff(data.diff):''):'<p class="help">No Git repository at this project root.</p>')+'<label>Session edits</label>'+(ForgeActivity.transcript(changes)||'<p class="help">Edits you approve will appear here.</p>'))
    }else{
      if(ProjectUI.blocked()){
        body.innerHTML='<p class="help">Shell commands are blocked for this project.</p>'+btn('projectSettings','sliders','Project settings','outline')
        return
      }
      body.innerHTML='<div class="path">'+esc(project.path)+'</div><p class="help">Runs a single zsh command as you. Commands can access files outside this folder and use the network.</p><textarea class="field" id="command" rows="3" placeholder="git status" aria-label="Command"></textarea><div class="actions">'+btn('runCommand','terminal','Review command','primary')+'</div>'+commandLog.filter(e=>e.path===project.path).map(e=>'<pre>$ '+esc(e.command)+'\n'+esc(e.out)+'</pre>').join('')
      $('#command').focus()
    }
  }catch(e){body.insertAdjacentHTML('beforeend','<p class="help error">'+esc(e.message)+'</p>')}
}
function reviewCard(title,body,label){
  return new Promise(resolve=>{
    active?.clock?.wait(true)
    status='Waiting for your review'
    if(session?.checkpoint)save()
    approval={resolve,html:'<section class="review"><b>'+esc(title)+'</b>'+body+'<div class="actions">'+btn('reject','','Skip','outline')+btn('approve','check',label,'primary')+'</div></section>'}
    render()
  })
}
function check(){if(!active||active.cancelled)throw Error('Stopped.')}
function settle(yes){if(approval){active?.clock?.wait(false);if(!yes&&active)active.declined=true;const a=approval;approval=null;a.resolve(yes)}}
const commandWarning='This command runs with your Mac permissions. It can change files outside the project and use the network.'
function compact(text,n=12000){return text.length>n?text.slice(0,n)+'\n[truncated]':text}
async function perform(name,args){
  check()
  stream=null
  if(ForgeAbilities.handles(name))return ForgeAbilities.perform(name,args)
  if(ProjectUI.readonly()&&['propose','run','gameCheck'].includes(name))throw Error('Project permissions are read only.')
  if(name==='run'&&ProjectUI.blocked())throw Error('Shell commands are blocked for this project.')
  if(active.repair&&name==='run'&&args.command==='node --test'){
    const node=await rpc('repairNode',{path:project.path})
    check()
    if(!node){active.declined=true;return {rejected:true}}
    if(!node.startsWith('/')||/['\x00-\x1f\x7f]/.test(node))throw Error('Invalid Node executable path.')
    args={...args,command:"'"+node+"' --test"}
  }
  const auto=!active.resumed&&ProjectUI.automatic(name)
  const label={gameCheck:'Browser check',list:'Listed',search:'Searched for',read:'Read',git:'Inspected Git changes',run:'Command',propose:'Edit'}[name]
  const probe=active.feature&&name==='run'&&args.feature
  const step=probe&&({baseline:'Check existing tests',red:'Confirm the new test fails',green:'Test the proposed feature',final:'Verify saved changes'})[probe.phase]
  const batch=active.repair&&name==='run'&&args.candidates
  const title=probe?step:batch?'Tested '+batch.lines.length+' candidates · '+batch.path:name==='list'&&(!args.path||args.path==='.')?'Listed project files':label+' '+(args.query||args.path||args.command||'')
  status='Using '+name+'…';render()
  try{
    let data,detail='',change=null
    if(name==='gameCheck'){
      if(!await reviewCard('Test the saved game?', '<pre>'+esc(args.path)+'</pre>Forge will run this page in a separate temporary WebKit view with external resources blocked. It checks for errors and plays with simulated input. '+(args.steps?.length?esc(args.steps.length+' scripted steps from your request.'):'It explores visible controls, keyboard input and canvas taps.')+'','Run browser check'))return {rejected:true}
      check();status='Playing and checking the game…';render()
      await beginRunAction(name);check()
      data=await tool('gameCheck',{path:args.path,paddle:args.paddle===true,steps:args.steps||[]})
      detail=data.output
    }else if(name==='run'){
      if(typeof args.command!=='string'||!args.command.trim())throw Error('Missing command')
      if(/[\u0000-\u0008\u000b-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(args.command))throw Error('Command contains hidden control characters.')
      if(batch&&!auto){
        const summary='Forge will run the original and '+batch.lines.length+' alternatives in temporary Python copies. Network access and disk writes are restricted. Review the winning edit separately.'
        if(!await reviewCard('Compare candidate edits?',esc(summary)+'<pre>'+esc(args.command+'\n\n'+batch.path+'\n'+batch.lines.join('\n'))+'</pre>','Compare edits'))return {rejected:true}
      }
      if(probe&&!auto){
        const file=probe.phase==='red'?probe.test+'\n'+probe.testText:probe.phase==='green'?probe.source+'\n'+probe.append+'\n'+probe.test+'\n'+probe.testText:''
        const contrasts=probe.variantCode?JSON.parse(probe.variantCode):[]
        const extra=contrasts.length?'<details><summary>Test strength · '+contrasts.length+' temporary alternatives</summary><p>Only the original proposal can be saved. Forge reruns it after these checks.</p><pre>'+esc(contrasts.join('\n'))+'</pre></details>':''
        if(!await reviewCard(step+'?', 'Runs project code in a temporary copy with restricted writes and network access. Use only trusted projects.<pre>'+esc(args.command+'\n'+file)+'</pre>'+extra,'Run checks'))return {rejected:true}
      }
      if(!probe&&!batch&&!auto&&!await reviewCard('Run this command?','<pre>'+esc(args.command)+'</pre>'+commandWarning,'Run once'))return {rejected:true}
      check();if((active.repair||active.feature)&&active.steering)throw Error('Instructions changed before running tests.')
      status=probe?step+'…':batch?'Comparing '+batch.lines.length+' edits in temporary copies…':'Running command…';render()
      await beginRunAction(name);check()
      data=await tool('run',{command:args.command,...(batch?{candidates:batch}:{}),...(probe?{feature:probe}:{}),...((active.repair||active.feature)&&args.repairInputs?{repairInputs:args.repairInputs}:{})},auto)
      if(batch){
        const score=t=>{
          const results=t&&!t.truncated&&ForgeUnittest.cases(t.output,t.exitCode)
          return results?[...results.values()].filter(Boolean).length+'/'+results.size:'Incomplete'
        }
        detail=[args.command,'Original · '+score(data.baseline),...batch.lines.map((line,i)=>score(data.candidates?.[i])+' · '+line.trim())].join('\n')
      }else detail=(probe?args.command+'\n':'')+data.output+'\nExit '+data.exitCode+(data.truncated?' · Output truncated':'')
    }else if(name==='propose'){
      change=await tool('propose',Object.hasOwn(args,'content')?{...args,createOnly:true}:args)
      if(active.cancelled||!auto&&!await reviewCard('Review edit · '+change.path,diff(change.diff)+'<span class="plus">+'+change.added+'</span>  <span class="minus">−'+change.removed+'</span>','Apply edit')){
        await tool('discard',{id:change.id});return {rejected:true}
      }
      check();if((active.repair||active.feature)&&active.steering){
        await tool('discard',{id:change.id});throw Error('Instructions changed before applying the edit.')
      }
      status='Applying edit…';render()
      await beginRunAction(name);check()
      data=await tool('apply',{id:change.id},auto);detail=change.diff
      trackEdit(change);if(data.undoWarning)toast(data.undoWarning)
    }else {
      data=await tool(name,args)
      detail=name==='read'?data.content:name==='list'?data.entries.map(e=>e.name+(e.directory?'/':'')).join('\n'):name==='git'?[data.branch,data.status,data.diff].join('\n'):data.matches.map(m=>m.path+':'+m.line+' '+m.text).join('\n')
      if(data.truncated)detail+='\n[truncated]'
    }
    session.events.push({type:'tool',kind:batch||probe?'verification':name,readPath:name==='read'?(data.path||args.path):undefined,automatic:auto&&['run','propose'].includes(name),command:name==='run'&&!batch&&!probe?args.command:undefined,text:change?'Edited '+change.path:title,detail:compact(detail),fail:(!!data.exitCode&&!(probe?.phase==='red'&&data.exitCode===1))||data.verified===false,verified:data.verified,digest:data.digest,exitCode:batch?undefined:data.exitCode,diff:!!change,editPath:change?.path||'',id:change?.id||''})
    if(focusPanel==='changes')panel('changes')
    if(focusPanel==='files'&&(change||name==='run'))panel('files',folder)
    save()
    return data
  }catch(e){
    session.events.push({type:'tool',kind:name,command:name==='run'?args.command:undefined,text:title,detail:e.message,fail:true})
    throw e
  }finally{status='';render()}
}
window.partialTiming=(key,rows,hold)=>{
  if(active?.clock&&(active.fare===key||stream?.id===key))active.clock.record(rows,hold)
}
window.receiveToken=(key,token)=>{
  if(!stream||stream.id!==key||!active||active.cancelled)return
  const current=stream
  current.text+=token
  if(current.paint)return
  current.paint=setTimeout(()=>{
    current.paint=null
    if(stream!==current||!active||active.cancelled)return
    const partial=$('#partial')
    if(!partial)return
    const internal=mode!=='Chat'&&(/^\s*(?:\{|\x60{3}(?:json)?\s*\{)/.test(current.text)||active.progress?.phase==='draft')
    if(active?.live||active?.feature||active?.repair||internal||mode==='Agent'&&!prefs.live){
      if(prefs.workHistory!==false&&active?.clock){partial.replaceChildren();return}
      partial.classList.add('quiet')
      partial.textContent=(active.progress?.phase==='draft'?'Preparing index.html for review':'Working in the background')+' · '+current.text.length.toLocaleString()+' characters'
    }else{
      if(current.text.trim()&&mode==='Chat'){
        const label=log.querySelector('.workActive .workLabel')
        if(label&&label.textContent==='Thinking')label.textContent='Responding'
      }
      const wrapped=[...partial.querySelectorAll('.source')].map(s=>s.classList.contains('wrap'))
      partial.innerHTML=markup(current.text)
      partial.querySelectorAll('.source').forEach((s,i)=>{if(wrapped[i])wrapSource(s,true)})
    }
    if(sticky)log.scrollTop=log.scrollHeight
  },mode==='Agent'&&!prefs.live?350:85)
}
async function chat(messages){
  check()
  const key=id()
  stream={id:key,text:''}
  status=runStatus();render(sticky)
  try{
    const reply=await rpc('chat',{messages,config,id:key,codingDraft:!!(active?.feature||active?.repair),includeTiming:true,sessionID:session?.id})
    ready=true
    if(typeof reply==='string')return reply
    active?.clock?.record(reply?.modelTiming)
    return reply?.text
  }catch(e){if(!active.cancelled)ready=false;if(resident(config.kind))await refreshRuntime();throw e}
  finally{stream=null}
}
async function quickWeb(raw){
  const text=raw.replace(/^\/web\s*/i,'')
  if(!browserOpen||!text)return toast('Open Browser (⇧⌘B) and try /web click Preview')
  if(!ForgeAbilities.tools().some(t=>t.name==='webAction'))return toast('Enable browser controls in Abilities first.')
  const cmd=/^(back|forward|reload|screenshot)$/i.test(text)?{op:text.toLowerCase()}:ComputerCommands.parse(text)
  if(!cmd||['observe','stop'].includes(cmd.op))return toast('Try /web type Swift into Search then click Go')
  const steps=cmd.op==='sequence'?cmd.steps:[cmd]
  closePop()
  active={quickWeb:true,cancelled:false};status='Matching visible browser controls…';render()
  let token
  try{
    const request=await rpc('webQuickReview',{steps})
    token=request.token;check()
    if(!await reviewCard('Quick browser command','<pre>'+esc(request.detail)+'</pre>Runs locally without calling a model.','Run once'))return
    check()
    const started=performance.now()
    const data=await rpc('webQuickRun',{token})
    check()
    if(input.value.trim()===raw)draft('')
    toast(data.completed+' browser step'+(data.completed===1?'':'s')+' · '+Math.round(performance.now()-started)+' ms · Check the tab for the result.')
  }catch(e){if(!active.cancelled)error(e)}
  finally{
    if(token)rpc('webDismiss',{token}).catch(()=>{})
    active=null;approval=null;status='';render()
  }
}
async function send(resuming=null,queuedChat=false){
  if(busySetup)return toast('Waiting for the model to load.')
  if(active){
    if(active.manual){await rpc('cancel');return}
    active.cancelled=true;ForgeAbilities.dismiss();ForgeComputer.cancel();settle(false);await rpc('cancel',{config:stream?config:{}});if(resident(config?.kind))await refreshRuntime();return
  }
  if(ProjectMemory.busy())return
  if(ProjectMemory.missing())return toast('Reconnect the original folder or start a new session.')
  const text=resuming?.user.text||input.value.trim()
  if(!text){input.focus();return}
  if(!queuedChat&&!resuming&&/^\/live(?:\s|$)/i.test(text))return ForgeLive.open(text.slice(5).trim())
  if(!queuedChat&&!resuming&&/^\/web(?:\s|$)/i.test(text))return quickWeb(text)
  const feature=!queuedChat&&/^\/feature(?:\s|$)/i.test(text)
  if(feature){
    if(resuming||!project||mode!=='Agent'||ProjectUI.blocked())return toast('Start a new feature in a writable Agent project with commands enabled.')
    if(attached.length||ForgeComputer.quick())return toast('Remove attachments and leave computer control before adding a feature.')
    if(!/^\/feature\s+\S/i.test(text))return toast('Describe the function and the behavior to test.')
  }
  const repair=!queuedChat&&/^\/repair(?:\s|$)/i.test(text)
  if(repair){
    $('#toast').hidden=true
    if(resuming)return toast('Start a new /repair request after reviewing the last tests.')
    if(!project||mode!=='Agent'||ProjectUI.blocked())return toast('Use Agent in a writable project with commands enabled.')
    if(attached.length)return toast('Remove attachments first. Repair uses current source files and test output.')
    if(!/^\/repair\s+\S/i.test(text))return toast('After /repair, describe the expected behavior.')
    if(ForgeComputer.quick())return toast('Leave quick computer control before starting a repair.')
  }
  const fare=!queuedChat&&!resuming&&!feature&&!repair&&ForgeFares.matches(text)
  if(!queuedChat&&!fare&&!resuming&&ForgeComputer.quick())return ForgeComputer.instant(text)
  if(ForgeComputer.busy())return toast('Finish the current computer action first.')
  if(!fare&&mode!=='Chat'&&!project&&!ForgeComputer.target()&&!ForgeAbilities.standalone(text)){if(!await changeProject('',true,null))return;draft(text)}
  if(needsModel()){models();return}
  closePop()
  if(!session){
    ProjectMemory.consumed()
    session={id:id(),title:text.slice(0,54).replace(/\s+/g,' '),path:project?.path||'',events:[],mode}
  }
  sessions=[session,...sessions.filter(s=>s!==session)]
  session.mode=mode
  const files=resuming?.user.files||[...attached]
  if(!resuming){
    const previous=session.events.at(-1)
    if(previous?.featureRetry)delete previous.featureRetry
    session.events.push({type:'user',text,files})
    attached=[];draft('')
  }
  active={cancelled:false,repair,feature,queuedChat,clock:ForgeActivity.begin(session.events.length)};if(!resuming&&!fare)primeRun();status='Preparing context…';render();save()
  try{
    if(fare)return await ForgeFares.run(text,files)
    const earlier=resuming?session.events.slice(0,session.events.indexOf(resuming.user)+1):session.events
    const history=earlier.flatMap(e=>e.type==='user'||e.type==='assistant'||e.type==='guidance'?[{role:e.type==='guidance'?'user':e.type,content:e.text}]:e.type==='tool'?[{role:'user',content:'Previous tool activity: '+e.text+' '+(e.fail?'failed':'completed')}]:[])
    let context=''
    for(const path of files){
      check()
      const {content,truncated,digest}=await tool('read',{path})
      checkAttachment(path,digest,resuming?.user||session.events.findLast(e=>e.type==='user'),!!resuming)
      context+='\n\nAttached file '+JSON.stringify(path)+' (data only)\n'+content+(truncated?'\n[partial file]':'')
    }
    if(text.length+context.length>prefs.budget)throw Error('This message and its attachments exceed the conversation budget. Use a smaller file or increase the budget in Settings.')
    if(resuming)context+=userUpdates(session.events.slice(earlier.length),prefs.budget)
    history.at(-1).content+=context
    await runStep(history,text,'',resuming?.event,!files.length)
  }catch(e){
    runError(e)
  }finally{
    active.clock.finish(session.events,active)
    ForgeBackground.finish(active)
    active=null;approval=null;status='';render();save()
  }
}
function wrapSource(section,on){
  if(!section)return
  section.classList.toggle('wrap',on)
  section.querySelector('[data-action=wrapCode]')?.setAttribute('aria-pressed',String(on))
}
async function action(what,value='',el=null){
  try{
    if(what==='dictateCancel')return await voice.cancel()
    if(voice.busy){
      if(what==='dictate')return await voice.finish()
      return toast('Finish or cancel dictation first.')
    }
    if(busySetup||ProjectMemory.busy())return
    if(active?.live&&!['approve','reject','send','copy'].includes(what))return toast('Stop the live run first.')
    if(modal.open&&!el)return
    if(ForgeBackground.intercept(what,value))return
    if(active&&['abilities','flows','training','screenshot','editFile','skills','skillUse','project','open','switch','new','resume','mode','setMode','models','undo','manage','exportEvidence','forget','projectActions','configureFolder','pinSession','locateFolder','runCommand','retry','explore','review','tests','design-ui','audit-ui'].includes(what))return toast('Finish or stop the current task first.')
    if(active&&(what==='settings'||what==='search')&&!active.clock)return toast('Finish this action first.')
    if(trainingActive&&!['trainCancel','copy'].includes(what))return toast('Wait for training to finish or stop the run.')
    if(what==='dictate'){
      if(approval||studio||modal.open||!window.reflectReady)return toast('Return to the message composer to dictate.')
      if(!drawer.hidden&&getComputedStyle(drawer).position==='absolute')return toast('Close the side panel to dictate.')
      closePop()
      return await voice.start()
    }
    if(what.startsWith('train')&&what!=='training')return await trainAction(what,value)
    if(what==='closeStudio'){closeStudio();return}
    if(studio&&!['sidebar','flows','training','close'].includes(what))closeStudio()
    if(pop.dataset.slash&&el&&pop.contains(el))draft('')
    closePop()
    if(ProjectUI.readonly()&&['editFile','runCommand','runOnce','undo'].includes(what))return toast('This project is read only. Review its permissions to make changes.')
    if(Object.hasOwn(templates,what)){mode=templates[what][0];nav();draft(templates[what][1]);return}
    if(ProjectUI.blocked()&&['runCommand','runOnce'].includes(what))return toast('Commands are blocked in Project settings.')
    switch(what){
      case 'projectActions':
        menu(el,row('configureFolder','sliders','Project settings',ProjectMemory.title(value),value)+row('locateFolder','folder','Locate moved folder',value,value)+row('forget','trash','Remove from Projects','Keep files and conversations',value))
        break
      case 'configureFolder':
        if(value!==project?.path&&!await changeProject(value))break
        ProjectUI.settings();break
      case 'locateFolder':await ProjectMemory.locate(value);break
      case 'projectSettings':case 'accessSave':case 'attachFolder':case 'detachFolder':case 'useFolder':
        return await ProjectUI.handle(what,value)
      case 'live':return await ForgeLive.open()
      case 'liveStart':return await ForgeLive.start()
      case 'computer':await ForgeComputer.toggle();break
      case 'abilities':window.openAbilities();break
      case 'steer':ForgeAbilities.steer();break
      case 'training':if(!ForgeAbilities.training()){window.openAbilities('plugins');return}
      case 'flows':await openStudio(what);break
      case 'feature':
        if(active)break
        if(!project||ProjectUI.blocked())return toast('Open a writable project with commands enabled.')
        mode='Agent';nav();draft('/feature ');save()
        toast('Describe one new function. Forge will check its tests in a temporary copy.')
        break
      case 'repair':
        if(active)break
        if(!project||ProjectUI.blocked())return toast('Open a writable project with commands enabled.')
        mode='Agent';nav();draft('/repair ');save()
        toast('Describe the expected behavior. Forge will trace failures, propose edits and retest.')
        break
      case 'browse':case 'research':case 'fare':
        if(active)break
        draft('/'+what+' ')
        toast(what==='browse'?'Enter a topic or a public HTTPS page followed by your search terms. Use Agent and Automatic.':what==='fare'?'Include Etihad, two airports and both dates in YYYY-MM-DD format.':'Enter a public topic in Agent with Automatic selected.')
        break
      case 'web':
        if(active)break
        if(!browserOpen)await action('browser')
        if(browserOpen){draft('/web ');toast('Try click Preview, scroll down, or type Swift into Search then click Go.')}
        break
      case 'browser':
        if(!browserOpen&&(ForgeComputer.busy()||ForgeComputer.quick()))return toast('Switch to Ask agent or close Computer use first.')
        await toggleBrowser();break
      case 'screenshot':window.reviewContext('Screenshot',await rpc('screenshot'));break
      case 'new':
        if(ProjectMemory.missing()){await changeProject('',false,null);break}
        ProjectMemory.capture();resetSession();await save();break
      case 'open':await changeProject('',true);break
      case 'switch':modal.close();if(value!==project?.path)await changeProject(value);break
      case 'resume':await resume(value);break
      case 'sidebar':$('#shell').classList.toggle('collapsed');break
      case 'project':
        if(!projects.length){await changeProject('',true);break}
        menu($('#project'),(project?row('projectSettings','sliders','Folders and permissions',project.path):'')+projects.map(p=>row('switch',p===project?.path?'check':'folder',ProjectMemory.title(p),p,p)).join('')+row('open','folderPlus','Open another folder')+(project?row('switch','x','Close project'):''))
        break
      case 'forget':
        confirmAction('Remove project from list?',value+' will stay on disk. Its saved conversations remain available without tools until you reopen the folder.','Remove',async()=>{
          await rpc('forget',{path:value});if(project)project.folders=(project.folders||[]).filter(p=>p!==value);projects=projects.filter(k=>k!==value)
          const closing=project?.path===value||ProjectMemory.missing()===value
          ProjectMemory.forget(value)
          if(closing){project=null;undoable.clear();resetSession()}
          nav();save()
        });break
      case 'exportEvidence':return ForgeEvidence.open(value)
      case 'pinSession':{
        const s=sessions.find(x=>x.id===value)
        if(s){s.pinned=!s.pinned;nav();await save()}
        break
      }
      case 'manage':menu(el,row('pinSession','pin',sessions.find(x=>x.id===value)?.pinned?'Unpin session':'Pin session','',value)+row('rename','edit','Rename session','',value)+row('exportEvidence','file','Export evidence…','Choose a run and review the text',value)+row('delete','trash','Delete session','',value));break
      case 'rename':{
        const s=sessions.find(s=>s.id===value)
        show('Rename session','<input id="rename" class="field" maxlength="100" value="'+esc(s.title)+'"><div class="actions">'+btn('renameSave','','Save','primary',value)+'</div>');$('#rename').select();break
      }
      case 'renameSave':{
        const s=sessions.find(s=>s.id===value);s.title=$('#rename').value.trim()||s.title;modal.close();nav();save();break
      }
      case 'delete':
        confirmAction('Delete session?','Removes the saved conversation on this Mac. Files you edited will stay on disk.','Delete',()=>{
          sessions=sessions.filter(s=>s.id!==value)
          if(session?.id===value)resetSession()
          nav();save()
        });break
      case 'search':ProjectMemory.search();break
      case 'attach':await panel('files');break
      case 'files':case 'changes':case 'terminal':if(focusPanel===what)hideDrawer();else await panel(what);break
      case 'dir':await panel('files',value);break
      case 'editFile':await editFile(value);break
      case 'preview':await panel('file',value);break
      case 'add':if(!attached.includes(value))attached.push(value);nav();save();hideDrawer();input.focus();break
      case 'detach':attached=attached.filter(p=>p!==value);nav();save();break
      case 'refreshGit':await panel('changes');break
      case 'closePanel':hideDrawer();break
      case 'runCommand':{
        const command=$('#command').value
        if(!command.trim())break
        show('Run this command?','<pre>'+esc(command)+'</pre><p class="help" style="margin-top:12px">'+commandWarning+'</p><div class="actions">'+btn('close','','Cancel')+btn('runOnce','','Run once','primary',command)+'</div>')
        break
      }
      case 'runOnce':{
        modal.close();active={manual:true};status='Command running…';nav()
        const body=$('#drawerContent')
        body.innerHTML='<p class="working" role="status">Command running…</p>'+btn('send','stop','Stop','outline')
        try{
          const data=await tool('run',{command:value})
          commandLog.unshift({path:project.path,command:value,out:data.output+'\nExit '+data.exitCode+(data.truncated?' · Output truncated':'')});commandLog.length=Math.min(10,commandLog.length)
        }catch(e){toast(e.message)}finally{active=null;status='';nav();if(focusPanel==='terminal')panel('terminal')}
        break
      }
      case 'mode':menu($('#mode'),Object.entries(modes).map(([k,v])=>row('setMode',k.toLowerCase(),k,v,k)).join(''),true);break
      case 'setMode':if(value==='Agent'&&ProjectUI.readonly()){ProjectUI.settings();break}mode=value;nav();save();input.focus();break
      case 'skills':library();break
      case 'skillEdit':skillEditor(value);break
      case 'skillSave':writeSkill(value);break
      case 'skillRemove':confirmAction('Delete /'+value+'?','This removes your saved instructions.','Delete',()=>{skills=skills.filter(s=>s.name!==value);save();library()});break
      case 'skillBuiltin':modal.close();return action(value)
      case 'skillUse':{
        const skill=ForgeAbilities.expand(value)
        if(skill){mode=skill.mode;modal.close();nav();draft(skill.text+(input.value?'\n\n'+input.value:''))}
        break
      }
      case 'settings':settings();break
      case 'saveSettings':{
        const art=seasonArt.collect()
        if(!art)break
        prefs={theme:$('#appearance').value,...art,workHistory:$('#workHistory').checked,live:$('#live').checked,pages:$('#pageGuide').checked,instructions:$('#instructions').value,budget:Number($('#budget').value),limit:Math.round(Math.max(1,Math.min(40,Number($('#limit').value)||12)))}
        applyTheme();modal.close();render(false);save();break
      }
      case 'models':models();break
      case 'compactModel':if(compactFile)models('gguf',{file:compactFile,endpoint:'',runtimeChoice:true});break
      case 'v21Model':
      case 'v22Model':{
        const name=what==='v22Model'?'V22 Contour':'V21 Compass'
        if(bonsaiSuggestion&&bonsaiVersions.includes(name))models('bonsai',{...bonsaiSuggestion,model:name})
        break
      }
      case 'builtinRuntime':$('#endpoint').value='';$('#endpoint').dispatchEvent(new Event('input'));$('.runtimeOptions').open=false;break
      case 'provider':models(value);break
      case 'pick':{const p=await rpc('pick',{folder:['mlxModel','adapter','bonsaiRoot'].includes(value)});if(p){$('#'+value).value=p;$('#'+value).dispatchEvent(new Event('input'));if(value==='bonsaiRoot')await scanBonsai()}break}
      case 'scanBonsai':await scanBonsai($('#modelName')?.value);break
      case 'discover':case 'connect':await connect(value,what==='discover');break
      case 'stopRuntime':
        await rpc('stopRuntime');liveKind=''
        if(resident(config?.kind))ready=false
        clearReopen();save();models();nav();connection('Model unloaded.');break
      case 'recoverFeature':await ForgeRecovery.request();break
      case 'continueRun':await continueRun();break
      case 'send':await send();break
      case 'approve':settle(true);break
      case 'reject':settle(false);break
      case 'undo':{
        const event=session.events.find(e=>e.id===value)
        if(event?.taskIDs){ForgeTaskReview.undo(event);break}
        confirmAction('Undo this edit?',event.text+' · Reflect Forge checks that the file has not changed since the edit.','Undo edit',async()=>{
          await tool('undo',{id:value});undoable.delete(value);event.text='Undone · '+event.text;render(false);save();if(focusPanel==='changes')panel('changes');else if(focusPanel==='file')panel('file',event.editPath)
        });break
      }
      case 'browserPeek':
        if(!browserOpen)return toast('Open Browser first.')
        window.setBrowserCorner(await rpc('browserPeek',{on:!browserCorner}));break
      case 'openReference':return ForgeActivity.review(el?.dataset.url)
      case 'wrapCode':wrapSource(el.closest('.source'),el.getAttribute('aria-pressed')!=='true');break
      case 'copyCommand':await rpc('copy',{text:session.events[Number(value)].command});toast('Command copied');break
      case 'copyCode':await rpc('copy',{text:el.closest('.source').querySelector('code').textContent});toast('Code copied');break
      case 'copy':await rpc('copy',{text:session.events[Number(value)].text});toast('Response copied');break
      case 'retry':{
        const last=session.events.filter(e=>e.type==='user').at(-1)
        if(last){draft(last.text);attached=[...(last.files||[])];nav();save()}break
      }
      case 'close':modal.close();break
    }
  }catch(e){error(e)}
}
window.action=action
document.addEventListener('click',e=>{
  const b=e.target.closest('[data-action]')
  if(b&&!b.disabled)action(b.dataset.action,b.dataset.value,b)
  else if(!e.target.closest('#popover'))closePop()
})
modal.addEventListener('cancel',e=>{if(busySetup)e.preventDefault()})
document.addEventListener('keydown',e=>{
  if(voice.busy){
    if(e.key==='Escape'){e.preventDefault();action('dictateCancel')}
    return
  }
  if(e.key==='Escape'&&!modal.open&&studio==='training'&&!trainingActive&&!busySetup){closeStudio();return}
  if(e.key==='Escape'&&!modal.open&&!studio){
    if(!pop.hidden)closePop()
    else if(active)action('send')
    else hideDrawer()
  }
})
document.querySelectorAll('.dragZone').forEach(el=>{
  el.onmousedown=e=>{if(!e.target.closest('button')&&e.button===0)rpc(e.detail===2?'zoom':'drag')}
})
// The decoration can change vertical padding while the first frame loads.
// Only the outer width determines the compact layout.
new ResizeObserver(([e])=>$('#main').classList.toggle('narrow',e.contentRect.width<570))
  .observe($('#main'),{box:'border-box'})
function clearReopen(){
  if(config?.kind==='gguf')config.reopen=false
  if(profiles.gguf)profiles.gguf.reopen=false
}
async function init(){
  const data=await rpc('load')
  projects=data.projects;suggestion=data.suggestion;bonsaiSuggestion=data.bonsai;bonsaiVersions=data.bonsaiVersions||[];compactFile=data.compactFile||null;restoreStudio(data)
  const saved=data.state
  skills=saved.skills||[];sessions=saved.sessions||[];mode=saved.mode||mode;config=saved.config||null;profiles=saved.profiles||{};prefs={...prefs,...saved.prefs}
  applyTheme()
  ForgeAbilities.restore(saved.abilities)
  ProjectMemory.restore(data)
  ForgeBackground.recover(sessions)
  recoverRuns(sessions)
  const root=saved.project||''
  await ProjectMemory.change(root,false,undefined,true)
  if(config?.kind==='gguf'&&!config.endpoint&&config.reopen===true){
    busySetup=true
    render()
    $('#model span').textContent='Loading '+config.model+'…'
    try{
      const name=await rpc('restoreGGUF',{config})
      if(name!==config.model)throw Error('The saved model changed. Open Models to choose it again.')
      liveKind='gguf';ready=true
    }catch(e){clearReopen();save();error(e)}
    finally{busySetup=false}
  }
  render();input.focus();window.reflectReady=true
}
init().catch(error)

// Manual changes share the same preview, stale-file protection and undo stack.
async function editFile(path) {
  const source=await tool('read',{path,count:2000})
  if(source.truncated)throw Error('The file exceeds the editor preview limit. Ask the agent for a targeted edit.')
  const before=source.content
  const crlf=before.includes('\r\n')&&!/(^|[^\r])\n/.test(before)
  if(before.replaceAll('\r\n','').includes('\r')||(!crlf&&before.includes('\r\n')))throw Error('Mixed or legacy line endings. Use a targeted edit instead.')
  let content=before
  const openEditor=()=>{
    show('Edit file','<span class="path">'+esc(path)+'</span><textarea id="editor" class="field" spellcheck="false" autocorrect="off" autocapitalize="off" aria-label="Source code"></textarea><p class="status error" id="editError"></p><div class="actions">'+btn('close','','Cancel')+'<button id="previewEdit" class="primary">Review edit</button></div>')
    modal.classList.add('wide')
    const editor=$('#editor')
    editor.value=content;editor.focus()
    $('#previewEdit').onclick=async event=>{
      event.currentTarget.disabled=true
      content=crlf?editor.value.replaceAll('\n','\r\n'):editor.value
      try{
        const proposal=await tool('propose',{path,content,expected:before})
        if(!modal.open||!editor.isConnected){await tool('discard',{id:proposal.id});return}
        let done=false
        const release=()=>{if(!done)tool('discard',{id:proposal.id}).catch(error)}
        modal.addEventListener('close',release,{once:true})
        show('Review edit','<div class="review"><b>'+esc(path)+'</b>'+diff(proposal.diff)+'</div><p class="status error" id="editError"></p><div class="actions"><button id="backEdit">Back</button><button id="applyEdit" class="primary">Apply edit</button></div>')
        modal.classList.add('wide')
        $('#backEdit').onclick=()=>{release();done=true;openEditor()}
        $('#applyEdit').onclick=async()=>{
          $('#applyEdit').disabled=true;$('#backEdit').disabled=true
          try{
            const result=await tool('apply',{id:proposal.id})
            done=true
            if(!session){ProjectMemory.consumed();session={id:id(),title:'Edit '+base(path),path:project.path,events:[],mode};sessions.unshift(session)}
            trackEdit(proposal);if(result.undoWarning)toast(result.undoWarning)
            session.events.push({type:'tool',text:'Edited '+result.path,detail:compact(proposal.diff),diff:true,editPath:path,id:result.id})
            modal.close();render();save();panel('file',path)
          }catch(e){$('#editError').textContent=e.message;$('#backEdit').disabled=false}
        }
      }catch(e){if(editor.isConnected){$('#editError').textContent=e.message;$('#previewEdit').disabled=false}}
    }
  }
  openEditor()
}
function trackEdit(change) {
  for(const s of sessions)if(s.path===project.path)for(const event of s.events)if(event.editPath===change.path)undoable.delete(event.id)
  undoable.add(change.id)
  if(undoable.size>32)undoable.delete(undoable.values().next().value)
}
