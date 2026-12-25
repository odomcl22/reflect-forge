'use strict'
const $ = s => document.querySelector(s)
const esc = s => String(s??'').replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]))
const paths = {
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
const tool=(name,args={})=>rpc('tool',{name,args,path:project?.path||''})
const id=()=>crypto.randomUUID?.() || Date.now()+'-'+Math.random()
const base=p=>p.split('/').pop()
const input=$('#input'),modal=$('#modal'),pop=$('#popover'),drawer=$('#drawer'),log=$('#log')
let project=null, projects=[], sessions=[],session=null, mode='Agent',config=null, suggestion=null, bonsaiSuggestion=null
let prefs={instructions:'',budget:16000,limit:12}, profiles={},ready=false,attached=[],active=null,approval=null,focusPanel='',folder='.',toastTimer,stream=null,sticky=true
let undoable=new Set(), drawerRevision=0, status='',busySetup=false
const voice=makeDictation(rpc)
window.voiceLevel=voice.level
window.voiceLimit=voice.limit
const modes={Agent:'Work through the task and review each edit or command',Plan:'Investigate with read-only tools',Chat:'Answer without automatic tools'}
const templates={
  explore:['Plan','Explore this codebase. Explain the entry points, how the main pieces fit together, and how to run it.'],
  review:['Plan','Review the current Git changes. Look for regressions and missing tests. Cite specific files and lines.'],
  tests:['Agent','Find an important untested behavior. Propose a focused test and ask to run it.']
}
function toast(text) {
  const t=$('#toast');t.textContent=text;t.hidden=false
  clearTimeout(toastTimer);toastTimer=setTimeout(()=>t.hidden=true,3800)
}
function error(e){toast(e?.message||String(e))}
function save() {
  const strip = o=>{if(!o)return null;const {key,...rest}=o;return rest}
  const state={abilities:ForgeAbilities.serialize(),flows,trainConfig,lastJob,skills,prefs,mode,config:strip(config),profiles:Object.fromEntries(Object.entries(profiles).map(([k,v])=>[k,strip(v)])),sessions,project:project?.path||''}
  return rpc('save',{state}).catch(error)
}
function btn(what,ico,label='',style='',data='') {
  return '<button class="'+style+'" data-action="'+what+'" data-value="'+esc(data)+'" '+(!label?'aria-label="'+esc(what)+'"':'')+'>'+(ico?icon(ico):'')+(label?'<span class="truncate">'+esc(label)+'</span>':'')+'</button>'
}
function row(act,ico,title,sub='',value='') {
  return '<button class="match" data-action="'+act+'" data-value="'+esc(value)+'">'+icon(ico)+'<span class="truncate">'+esc(title)+(sub?'<small class="truncate">'+esc(sub)+'</small>':'')+'</span></button>'
}
function nav() {
  $('#projects').innerHTML=projects.length?projects.map(path=>'<div title="'+esc(path)+'" class="projectRow '+(project?.path===path?'current':'')+'">'+btn('switch','folder',base(path),'nav',path)+btn('forget','more','','more',path)+'</div>').join(''):btn('open','folder','Open folder','nav')
  $('#recent').innerHTML=sessions.length?sessions.map(s=>'<div class="sessionRow '+(s===session?'current':'')+'" title="'+esc(s.title)+'">'+btn('resume','chat',s.title,'nav',s.id)+btn('manage','more','','more',s.id)+'</div>').join(''):'<div class="railNote">Your sessions will appear here.</div>'
  $('#project').innerHTML=icon('folder')+'<span class="truncate">'+esc(project?.name||'Open folder')+'</span>'+icon('down')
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
  $('#steer').hidden=!active||!!approval
  $('#steer').textContent=active?.question?'Answer':'Update'
  $('#input').placeholder=active?.question?'Type or dictate an answer…':active?'Add instructions to this run…':'Describe a task, ask a question, or type / for commands'
  $('#attachments').innerHTML=attached.map(p=>btn('detach','file',p,'',p).replace('</button>',icon('x')+'</button>')).join('')
  $('#hint').textContent=status||(mode==='Chat'?'No automatic tools':mode==='Plan'?'Read-only tools':project?'Review edits and commands before they run':'Open a project to enable tools')
  $('#main').classList.toggle('empty',!session?.events.length)
  ForgeComputer.composer()
}
function markup(text) {
  return esc(text).split('```').map((part,i)=>i%2?'<pre>'+part.replace(/^[a-z0-9_+-]{0,20}\n/i,'')+'</pre>':part.replace(/^#{1,4} (.+)$/gm,'<h3>$1</h3>').replace(/\*\*([^*\n]+)\*\*/g,'<strong>$1</strong>').replace(/`([^`\n]+)`/g,'<code>$1</code>')).join('')
}
function diff(text){
  return '<pre>'+esc(text).split('\n').map(l=>/^[+-]/.test(l)?'<span class="'+(l[0]==='+'?'plus':'minus')+'">'+l+'</span>':l).join('\n')+'</pre>'
}
function entry(e,i) {
  if(e.type==='run'||e.type==='progress')return runRow(e,i)
  if(e.type==='guidance')return '<div class="message user selectable">'+esc(e.text)+'<small>'+esc(e.label||'Update')+'</small></div>'
  if(e.type==='user')return '<div class="message user selectable">'+esc(e.text)+(e.files?.length?'<small>'+esc(e.files.join(' · '))+'</small>':'')+'</div>'
  if(e.type==='step')return '<div class="flowStep">'+icon('flow')+esc(e.text)+'<small>'+esc(e.mode)+'</small></div>'
  if(e.type==='assistant')return '<div class="message"><div class="speaker">'+icon('logo')+esc(e.agent||'Reflect Forge')+' <small>'+esc(e.model)+'</small>'+btn('copy','copy','','',i)+'</div><div class="markdown">'+markup(e.text)+'</div></div>'
  if(e.type==='tool')return '<details><summary class="'+(e.fail?'toolFailed':'')+'">'+icon(e.fail?'x':'check')+'<span class="truncate">'+esc(e.text)+'</span>'+(e.verified?'<small class="diskOK">File matched</small>':'')+icon('down')+'</summary>'+(e.diff?diff(e.detail):'<pre>'+esc(e.detail)+'</pre>')+'</details>'+(undoable.has(e.id)?btn('undo','back','Undo edit','outline',e.id):'')
  return '<div class="result selectable '+(e.type==='error'?'error':'')+'">'+esc(e.text)+(e.type==='error'?' '+btn('retry','back','Restore prompt'):'')+'</div>'
}
function render(end=true) {
  nav()
  const open=[...log.querySelectorAll('details')].map(d=>d.open)
  log.innerHTML=session?.events.map(entry).join('')||''
  log.querySelectorAll('details').forEach((d,i)=>d.open=!!open[i])
  if(approval)log.insertAdjacentHTML('beforeend',approval.html)
  else if(active&&!active.question) log.insertAdjacentHTML('beforeend','<div id="partial" class="message markdown"></div><div class="working">'+esc(status||'Working')+'</div>')
  if(end) {log.scrollTop=log.scrollHeight;sticky=true}
}
log.onscroll=()=>sticky=log.scrollHeight-log.scrollTop-log.clientHeight<60
function closePop(){pop.hidden=true;pop.innerHTML='';delete pop.dataset.slash}
function menu(el,html,above=false){
  pop.innerHTML=html;pop.hidden=false
  const r=el.getBoundingClientRect()
  pop.style.left=Math.max(8,Math.min(innerWidth-pop.offsetWidth-10,r.x))+'px'
  pop.style.top=Math.max(8,(above||r.bottom+pop.offsetHeight>innerHeight?r.top-pop.offsetHeight-7:r.bottom+7))+'px'
}
function show(title,html) {
  closePop()
  modal.classList.remove('wide','modelDialog','abilityDialog')
  modal.innerHTML='<div class="heading"><h2>'+esc(title)+'</h2>'+btn('close','x')+'</div>'+html
  if(!modal.open)modal.showModal()
}
function confirmAction(title,desc,yes,fn) {
  show(title,'<div class="help selectable">'+esc(desc)+'</div><div class="actions">'+btn('close','','Cancel')+'<button class="primary" id="confirm">'+esc(yes)+'</button></div>')
  $('#confirm').onclick=()=>{modal.close();Promise.resolve(fn()).catch(error)}
}
function resizeInput(){
  input.style.height='auto';input.style.height=Math.min(input.scrollHeight+1,innerHeight*.2)+'px'
}
function draft(text) {input.value=text;resizeInput();input.focus()}
input.oninput=()=>{
  resizeInput()
  if(!active&&input.value.startsWith('/')&&!input.value.includes(' ')){
    let items=[['abilities','skills','Abilities'],['explore','compass','Explore codebase'],['review','diff','Review changes'],['tests','flask','Write tests'],['files','files','Files'],['terminal','terminal','Command runner'],['models','cube','Models'],['new','plus','New session'],['skills','skills','Manage skills']]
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
    else if(active)ForgeAbilities.steer()
    else action('send')
  }
}
function resetSession(next=null) {
  session=next;attached=[];status='';mode=session?.mode||mode
  hideDrawer();log.innerHTML='';render();draft('')
}
async function changeProject(path,open=false,next=null) {
  const pendingDraft=(!next&&!session)?input.value:''
  const p=path===project?.path&&!open?project:open?await rpc('open'):await rpc('switch',{path})
  if(!p&&open)return false
  if(p?.path!==project?.path||open)undoable.clear()
  project=p
  if(p)projects=[p.path,...projects.filter(k=>k!==p.path)]
  resetSession(next);if(pendingDraft)draft(pendingDraft);await save();return true
}
async function resume(sid){
  const s=sessions.find(x=>x.id===sid)
  if(!s)return
  modal.close()
  try{await changeProject(s.path,false,s)}catch(e){
    if(project)await rpc('switch',{path:''})
    project=null;undoable.clear();resetSession(s)
    toast('The original folder is unavailable. This session opens without tools.')
  }
}
function settings() {
  show('Settings','<label for="instructions">Personal instructions</label><textarea id="instructions" class="field" rows="4" maxlength="2500" placeholder="Coding conventions, preferred tools, or response style…">'+esc(prefs.instructions)+'</textarea><label for="budget">Conversation budget</label><select class="field" id="budget">'+[6000,12000,16000,32000,64000,128000].map(n=>'<option '+(n===prefs.budget?'selected':'')+' value="'+n+'">'+n.toLocaleString()+' characters</option>').join('')+'</select><label for="limit">Tool steps per request or flow node</label><input class="field" type="number" min="1" max="40" id="limit" value="'+prefs.limit+'"><label class="pageGuide"><input type="checkbox" id="pageGuide" '+(prefs.pages!==false?'checked':'')+'> Guide single-page builds in empty folders</label><p class="help">Agent can request a complete index.html directly and check its structure before review. When asked to build and test a browser game, it offers an offline WebKit check and can request one corrected draft after a failure. Other pages can retry an incomplete draft twice.</p><p class="help" style="margin-top:16px">History and settings are saved on this Mac. Keys stay in memory until you quit. The selected model receives conversation text, attachments and tool results.</p><div class="actions">'+btn('close','','Cancel')+btn('saveSettings','','Save settings','primary')+'</div>')
}
const types={bonsai:'Bonsai',gguf:'GGUF',mlx:'MLX',ollama:'Ollama',openai:'OpenAI API',cli:'CLI'}
const defaults={openai:'http://127.0.0.1:1234/v1',ollama:'http://127.0.0.1:11434',gguf:'',cli:''}
function providerTabs(kind){
  return '<div class="seg">'+Object.entries(types).map(([k,t])=>btn('provider','',t,k===kind?'active':'',k)).join('')+'</div>'
}
function bonsaiDialog(){
  const info=profiles.bonsai||bonsaiSuggestion||{}
  const path=info.endpoint||''
  show('Local models',providerTabs('bonsai')+
    '<section class="bonsaiIntro">'+icon('cpu')+'<div><b>Bonsai 2.5</b><p>Local CPU · 8,192 tokens of context</p></div></section>'+
    '<label for="bonsaiRoot">Bonsai-2.5 folder</label><div class="row"><input class="field" id="bonsaiRoot" placeholder="Choose the installation folder" value="'+esc(path)+'">'+btn('pick','folder','Browse','outline','bonsaiRoot')+'</div>'+
    '<label for="modelName">Checkpoint</label><div class="row"><select id="modelName" class="field" disabled><option value="">Choose a folder</option></select>'+btn('scanBonsai','refresh','Rescan','outline')+'</div>'+
    '<div class="status" id="connection" role="status"></div>'+
    '<p class="help">Forge runs the selected CPU client on demand. Long replies resume automatically in 512-token blocks, up to 4,096 tokens. A game can take hours. Stop with Esc.</p>'+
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
function models(kind=config?.kind||(bonsaiSuggestion?'bonsai':localPaths.python?'mlx':suggestion?'gguf':'openai'),override=null) {
  if(kind==='bonsai')return bonsaiDialog()
  const info=override||profiles[kind]||(kind==='mlx'?{endpoint:localPaths.python||'',file:localPaths.model||''}:null)||(kind==='gguf'?suggestion:null)||{endpoint:defaults[kind]}
  const local=kind==='gguf',cli=kind==='cli',apple=kind==='mlx'
  show('Local models',providerTabs(kind)+
    '<p class="help">'+(apple?'Run MLX-LM on Apple silicon. Select a Python environment with mlx-lm, a local model folder and an optional LoRA adapter.':local?'Load a GGUF file with a trusted llama.cpp server on this Mac. The server stops when you quit Reflect Forge.':cli?'Choose a trusted executable that reads a JSON chat request on stdin and writes plain text to stdout.':'Connect to '+(kind==='ollama'?'Ollama on this Mac.':'a local server such as LM Studio, llama.cpp, MLX or vLLM.'))+'</p>'+
    '<label for="endpoint">'+(apple?'MLX Python executable':local?'llama-server executable':cli?'Adapter executable':'Local base URL')+'</label><div class="row"><input class="field" id="endpoint" value="'+esc(info.endpoint)+'" placeholder="'+(cli||local||apple?'/absolute/path/to/executable':defaults[kind])+'">'+(cli||local||apple?btn('pick','folder','Browse','outline','endpoint'):'')+'</div>'+
    (apple?'<label for="mlxModel">MLX model folder</label><div class="row"><input class="field" id="mlxModel" value="'+esc(info.file||'')+'" placeholder="Folder with model.safetensors">'+btn('pick','folder','Browse','outline','mlxModel')+'</div><label for="adapter">LoRA adapter folder (optional)</label><div class="row"><input class="field" id="adapter" value="'+esc(info.adapter||'')+'" placeholder="Leave blank for the base model">'+btn('pick','folder','Browse','outline','adapter')+'</div>':local?'<label for="gguf">GGUF model file</label><div class="row"><input class="field" id="gguf" value="'+esc(info.file||'')+'" placeholder="Choose a .gguf file">'+btn('pick','folder','Browse','outline','gguf')+'</div>':
    (cli?'':'<label for="key">API key (optional, kept in memory)</label><input autocomplete="off" type="password" id="key" class="field" placeholder="Only if your server requires one" value="'+esc(info.key||'')+'">')+
    '<label for="modelName">Model ID'+(cli?' (optional)':'')+'</label><div class="row"><input id="modelName" class="field" value="'+esc(info.model||'')+'" placeholder="'+(cli?'Adapter default':'Enter a name or discover models')+'">'+(cli?'':btn('discover','refresh','Discover','outline',kind))+'</div><div id="found"></div>')+
    '<div class="status" id="connection" role="status"></div><div class="actions">'+(liveKind?btn('stopRuntime','stop','Unload '+liveKind.toUpperCase(),'outline'):'')+'<div class="spacer"></div>'+btn('close','','Cancel')+btn('connect','',apple?'Load model':local?(liveKind?'Restart model':'Start model'):'Use model','primary',kind)+'</div>')
  modal.classList.add('modelDialog')
  if(local||apple||cli)modal.querySelectorAll('#endpoint,#gguf,#mlxModel,#adapter').forEach(labelLocalPath)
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
  if(!c.endpoint)return connection('Enter an address or choose an executable.',true)
  busySetup=true
  modal.querySelectorAll('button,input').forEach(el=>el.disabled=true)
  try{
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
      body.insertAdjacentHTML('beforeend',(data.branch?'<span class="path">'+esc(data.branch)+'</span><pre>'+esc(data.status||'Working tree clean')+'</pre>'+(data.diff?diff(data.diff):''):'<p class="help">No Git repository at this project root.</p>')+'<label>Session edits</label>'+(changes.map(e=>entry(e,0)).join('')||'<p class="help">Edits you approve will appear here.</p>'))
    }else{
      body.innerHTML='<div class="path">'+esc(project.path)+'</div><p class="help">Runs a single zsh command as you. Commands can access files outside this folder and use the network.</p><textarea class="field" id="command" rows="3" placeholder="git status" aria-label="Command"></textarea><div class="actions">'+btn('runCommand','terminal','Review command','primary')+'</div>'+commandLog.filter(e=>e.path===project.path).map(e=>'<pre>$ '+esc(e.command)+'\n'+esc(e.out)+'</pre>').join('')
      $('#command').focus()
    }
  }catch(e){body.insertAdjacentHTML('beforeend','<p class="help error">'+esc(e.message)+'</p>')}
}
function reviewCard(title,body,label){
  return new Promise(resolve=>{
    status='Waiting for your review'
    approval={resolve,html:'<section class="review"><b>'+esc(title)+'</b>'+body+'<div class="actions">'+btn('reject','','Skip','outline')+btn('approve','check',label,'primary')+'</div></section>'}
    render()
  })
}
function check(){if(!active||active.cancelled)throw Error('Stopped.')}
function settle(yes){if(approval){if(!yes&&active)active.declined=true;const a=approval;approval=null;a.resolve(yes)}}
const commandWarning='This command runs with your Mac permissions. It can change files outside the project and use the network.'
function compact(text,n=12000){return text.length>n?text.slice(0,n)+'\n[truncated]':text}
async function perform(name,args){
  check()
  stream=null
  if(ForgeAbilities.handles(name))return ForgeAbilities.perform(name,args)
  const label={gameCheck:'Browser check',list:'Listed',search:'Searched for',read:'Read',git:'Inspected Git changes',run:'Command',propose:'Edit'}[name]
  const title=name==='list'&&(!args.path||args.path==='.')?'Listed project files':label+' '+(args.query||args.path||args.command||'')
  status='Using '+name+'…';render()
  try{
    let data,detail='',change=null
    if(name==='gameCheck'){
      if(!await reviewCard('Test the saved game?', '<pre>'+esc(args.path)+'</pre>Forge will run this page in a separate temporary WebKit view with external resources blocked. It checks for errors and samples frames while sending simulated input.','Run browser check'))return {rejected:true}
      check();status='Checking frames and input…';render()
      data=await tool('gameCheck',{path:args.path})
      detail=data.output
    }else if(name==='run'){
      if(typeof args.command!=='string'||!args.command.trim())throw Error('Missing command')
      if(/[\u0000-\u0008\u000b-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(args.command))throw Error('Command contains hidden control characters.')
      if(!await reviewCard('Run this command?','<pre>'+esc(args.command)+'</pre>'+commandWarning,'Run once'))return {rejected:true}
      check();status='Running command…';render()
      data=await tool('run',{command:args.command})
      detail=data.output+'\nExit '+data.exitCode+(data.truncated?' · Output truncated':'')
    }else if(name==='propose'){
      change=await tool('propose',Object.hasOwn(args,'content')?{...args,createOnly:true}:args)
      if(active.cancelled||!await reviewCard('Review edit · '+change.path,diff(change.diff)+'<span class="plus">+'+change.added+'</span>  <span class="minus">−'+change.removed+'</span>','Apply edit')){
        await tool('discard',{id:change.id});return {rejected:true}
      }
      check();status='Applying edit…';render()
      data=await tool('apply',{id:change.id});detail=change.diff
      trackEdit(change)
    }else {
      data=await tool(name,args)
      detail=name==='read'?data.content:name==='list'?data.entries.map(e=>e.name+(e.directory?'/':'')).join('\n'):name==='git'?[data.branch,data.status,data.diff].join('\n'):data.matches.map(m=>m.path+':'+m.line+' '+m.text).join('\n')
      if(data.truncated)detail+='\n[truncated]'
    }
    session.events.push({type:'tool',text:change?'Edited '+change.path:title,detail:compact(detail),fail:!!data.exitCode||data.verified===false,verified:data.verified,digest:data.digest,exitCode:data.exitCode,diff:!!change,editPath:change?.path||'',id:change?.id||''})
    if(focusPanel==='changes')panel('changes')
    if(focusPanel==='files'&&(change||name==='run'))panel('files',folder)
    save()
    return data
  }catch(e){
    session.events.push({type:'tool',text:title,detail:e.message,fail:true})
    throw e
  }finally{status='';render()}
}
window.receiveToken=(key,token)=>{
  if(!stream||stream.id!==key||!active||active.cancelled)return
  stream.text+=token
  const partial=$('#partial')
  if(!partial)return
  if(active.progress?.phase==='draft'){partial.textContent='Preparing page for review · '+stream.text.length.toLocaleString()+' characters';return}
  if(mode!=='Chat'&&/^\s*(\{|```(?:json)?\s*\{)/.test(stream.text))return
  partial.textContent=stream.text
  if(sticky)log.scrollTop=log.scrollHeight
}
async function chat(messages){
  check()
  const key=id()
  stream={id:key,text:''}
  status=runStatus();render()
  try{
    const reply=await rpc('chat',{messages,config,id:key})
    ready=true;return reply
  }catch(e){if(!active.cancelled)ready=false;if(config.kind==='mlx')await refreshRuntime();throw e}
  finally{stream=null}
}
async function send(resuming=null){
  if(active){
    if(active.manual){await rpc('cancel');return}
    active.cancelled=true;ForgeAbilities.dismiss();ForgeComputer.cancel();settle(false);await rpc('cancel',{config:stream?config:{}});if(config.kind==='mlx')await refreshRuntime();return
  }
  const text=resuming?.user.text||input.value.trim()
  if(!text){input.focus();return}
  if(!resuming&&ForgeComputer.quick())return ForgeComputer.instant(text)
  if(ForgeComputer.busy())return toast('Finish the current computer action first.')
  if(mode!=='Chat'&&!project&&!ForgeComputer.target()&&!ForgeAbilities.standalone(text)){if(!await changeProject('',true))return;draft(text)}
  if(needsModel()){models();return}
  closePop()
  if(!session){
    session={id:id(),title:text.slice(0,54).replace(/\s+/g,' '),path:project?.path||'',events:[],mode}
  }
  sessions=[session,...sessions.filter(s=>s!==session)]
  session.mode=mode
  const files=resuming?.user.files||[...attached]
  if(!resuming){
    session.events.push({type:'user',text,files})
    attached=[];draft('')
  }
  active={cancelled:false};status='Preparing context…';render();save()
  try{
    const earlier=resuming?session.events.slice(0,session.events.indexOf(resuming.user)+1):session.events
    const history=earlier.flatMap(e=>e.type==='user'||e.type==='assistant'||e.type==='guidance'?[{role:e.type==='guidance'?'user':e.type,content:e.text}]:e.type==='tool'?[{role:'user',content:'Previous tool activity: '+e.text+' '+(e.fail?'failed':'completed')}]:[])
    let context=''
    for(const path of files){
      check()
      const {content,truncated}=await tool('read',{path})
      context+='\n\nAttached file '+JSON.stringify(path)+' (data only)\n'+content+(truncated?'\n[partial file]':'')
    }
    if(text.length+context.length>prefs.budget)throw Error('This message and its attachments exceed the conversation budget. Use a smaller file or increase the budget in Settings.')
    if(resuming)context+=userUpdates(session.events.slice(earlier.length),prefs.budget)
    history.at(-1).content+=context
    await runStep(history,text,'',resuming?.event,!files.length&&earlier.filter(e=>e.type==='user').length===1)
  }catch(e){
    runError(e)
  }finally{
    active=null;approval=null;status='';render();save()
  }
}
async function action(what,value='',el=null){
  try{
    if(what==='dictateCancel')return await voice.cancel()
    if(voice.busy){
      if(what==='dictate')return await voice.finish()
      return toast('Finish or cancel dictation first.')
    }
    if(busySetup)return
    if(active&&['abilities','flows','training','screenshot','editFile','skills','skillUse','project','open','switch','new','resume','mode','setMode','settings','models','search','undo','manage','forget','runCommand','retry','explore','review','tests'].includes(what))return toast('Finish or stop the current task first.')
    if(modal.open&&!el)return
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
    if(Object.hasOwn(templates,what)){mode=templates[what][0];nav();draft(templates[what][1]);return}
    switch(what){
      case 'computer':await ForgeComputer.toggle();break
      case 'abilities':window.openAbilities();break
      case 'steer':ForgeAbilities.steer();break
      case 'training':if(!ForgeAbilities.training()){window.openAbilities('plugins');return}
      case 'flows':await openStudio(what);break
      case 'browser':
        if(!browserOpen&&(ForgeComputer.busy()||ForgeComputer.quick()))return toast('Switch to Ask agent or close Computer use first.')
        await toggleBrowser();break
      case 'screenshot':window.reviewContext('Screenshot',await rpc('screenshot'));break
      case 'new':resetSession();break
      case 'open':await changeProject('',true);break
      case 'switch':if(value!==project?.path)await changeProject(value);break
      case 'resume':await resume(value);break
      case 'sidebar':$('#shell').classList.toggle('collapsed');break
      case 'project':
        if(!projects.length){await changeProject('',true);break}
        menu($('#project'),projects.map(p=>row('switch',p===project?.path?'check':'folder',base(p),p,p)).join('')+row('open','folderPlus','Open another folder')+(project?row('switch','x','Close project'):''))
        break
      case 'forget':
        confirmAction('Remove project from list?',value+' will stay on disk. Its saved conversations remain available without tools until you reopen the folder.','Remove',async()=>{
          await rpc('forget',{path:value});projects=projects.filter(k=>k!==value)
          if(project?.path===value){project=null;undoable.clear();resetSession()}
          nav();save()
        });break
      case 'manage':menu(el,row('rename','edit','Rename session','',value)+row('delete','trash','Delete session','',value));break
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
      case 'search':{
        show('Search sessions','<input id="filter" type="search" class="field" placeholder="Search titles and messages" aria-label="Search sessions"><div id="matches" style="margin-top:8px"></div>')
        const filter=$('#filter')
        filter.oninput=()=>{const q=filter.value.toLowerCase();$('#matches').innerHTML=sessions.filter(s=>s.title.toLowerCase().includes(q)||s.events.some(e=>e.text.toLowerCase().includes(q))).map(s=>row('resume','chat',s.title,base(s.path)||'No project',s.id)).join('')||'<p class="help">No matching sessions.</p>'}
        filter.oninput();filter.focus();break
      }
      case 'attach':await panel('files');break
      case 'files':case 'changes':case 'terminal':if(focusPanel===what)hideDrawer();else await panel(what);break
      case 'dir':await panel('files',value);break
      case 'editFile':await editFile(value);break
      case 'preview':await panel('file',value);break
      case 'add':if(!attached.includes(value))attached.push(value);nav();hideDrawer();input.focus();break
      case 'detach':attached=attached.filter(p=>p!==value);nav();break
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
        body.innerHTML='<p class="working">Command running…</p>'+btn('send','stop','Stop','outline')
        try{
          const data=await tool('run',{command:value})
          commandLog.unshift({path:project.path,command:value,out:data.output+'\nExit '+data.exitCode+(data.truncated?' · Output truncated':'')});commandLog.length=Math.min(10,commandLog.length)
        }catch(e){toast(e.message)}finally{active=null;status='';nav();if(focusPanel==='terminal')panel('terminal')}
        break
      }
      case 'mode':menu($('#mode'),Object.entries(modes).map(([k,v])=>row('setMode',k.toLowerCase(),k,v,k)).join(''),true);break
      case 'setMode':mode=value;nav();save();input.focus();break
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
      case 'saveSettings':
        prefs={pages:$('#pageGuide').checked,instructions:$('#instructions').value,budget:Number($('#budget').value),limit:Math.round(Math.max(1,Math.min(40,Number($('#limit').value)||12)))}
        modal.close();save();break
      case 'models':models();break
      case 'provider':models(value);break
      case 'pick':{const p=await rpc('pick',{folder:['mlxModel','adapter','bonsaiRoot'].includes(value)});if(p){$('#'+value).value=p;$('#'+value).dispatchEvent(new Event('input'));if(value==='bonsaiRoot')await scanBonsai()}break}
      case 'scanBonsai':await scanBonsai($('#modelName')?.value);break
      case 'discover':case 'connect':await connect(value,what==='discover');break
      case 'stopRuntime':await rpc('stopRuntime');liveKind='';if(resident(config?.kind))ready=false;models();nav();connection('Model stopped.');break
      case 'continueRun':await continueRun();break
      case 'send':await send();break
      case 'approve':settle(true);break
      case 'reject':settle(false);break
      case 'undo':{
        const event=session.events.find(e=>e.id===value)
        confirmAction('Undo this edit?',event.text+' · Reflect Forge checks that the file has not changed since the edit.','Undo edit',async()=>{
          await tool('undo',{id:value});undoable.delete(value);event.text='Undone · '+event.text;render(false);save();if(focusPanel==='changes')panel('changes');else if(focusPanel==='file')panel('file',event.editPath)
        });break
      }
      case 'copy':await rpc('copy',{text:session.events[Number(value)].text});toast('Response copied');break
      case 'retry':{
        const last=session.events.filter(e=>e.type==='user').at(-1)
        if(last){draft(last.text);attached=last.files||[];nav()}break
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
new ResizeObserver(([e])=>$('#main').classList.toggle('narrow',e.contentRect.width<570)).observe($('#main'))
async function init(){
  const data=await rpc('load')
  projects=data.projects;suggestion=data.suggestion;bonsaiSuggestion=data.bonsai;restoreStudio(data)
  const saved=data.state
  skills=saved.skills||[];sessions=saved.sessions||[];mode=saved.mode||mode;config=saved.config||null;profiles=saved.profiles||{};prefs={...prefs,...saved.prefs}
  ForgeAbilities.restore(saved.abilities)
  if(saved.project&&projects.includes(saved.project)){
    try{project=await rpc('switch',{path:saved.project})}catch{toast('Reopen the project folder to enable tools.')}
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
            if(!session){session={id:id(),title:'Edit '+base(path),path:project.path,events:[],mode};sessions.unshift(session)}
            trackEdit(proposal)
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
