'use strict'
// UI state belongs to the harness. Selecting another model does not transfer
// credentials or create grants. Live server/desktop sessions are never saved.
const ForgeAbilities=(()=>{
  const defaults={web:true,training:false,desktop:false,fieldNotes:true}
  const browsers={auto:'Automatic',webkit:'WebKit only',chrome:'Google Chrome only'}
  let settings={...defaults,engine:'auto'},profiles=[],packages=[],connected=[],preset='',pending=null,view=0
  const engine=()=>settings.engine
  const R=AbilityRegistry
  const tools=()=>R.live({...settings,desktop:!!ForgeComputer.target()},connected,!!ForgeComputer.target(),ForgeComputer.previewing())
  const allSkills=includeDisabled=>[...skills,...packages.filter(p=>p.enabled||includeDisabled).flatMap(p=>p.manifest.skills),
    ...((settings.fieldNotes||includeDisabled)?R.research.skills.filter(s=>!skills.some(x=>x.name===s.name)):[])]
  const available=()=>new Set([...tools().map(t=>t.name),...connected.map(s=>'mcp:'+s.id),...(project?['list','read','search','git','propose','run','gameCheck']:[])])
  const expand=key=>R.expand(key,allSkills(),available())
  const paintRail=()=>{$('#rail [data-action="training"]').hidden=!settings.training}
  function restore(saved){
    const selected=saved?.settings?.engine
    settings={...defaults,engine:typeof selected==='string'&&Object.hasOwn(browsers,selected)?selected:'auto'}
    for(const k of Object.keys(defaults))if(typeof saved?.settings?.[k]==='boolean')settings[k]=saved.settings[k]
    profiles=Array.isArray(saved?.profiles)?saved.profiles.filter(p=>p&&typeof p.id==='string'&&typeof p.executable==='string'&&Array.isArray(p.args)).slice(0,16):[]
    packages=[]
    for(const entry of Array.isArray(saved?.packages)?saved.packages.slice(0,24):[]){
      try{packages.push({enabled:entry.enabled===true,manifest:R.parsePlugin(entry.manifest)})}catch{}
    }
    paintRail()
  }
  const serialize=()=>({settings,profiles,packages})
  const standalone=text=>settings.web&&(/^(?:use (?:the )?browser|open (?:the browser|https:\/\/)|visit |go to https:\/\/)/i.test(text)||browserOpen&&/^(?:click|press|scroll|inspect|read|fill|type|check|describe)\b/i.test(text))||/^(?:search (?:the )?web|search for primary documentation|look up|research\b|browse\b|ask me\b|use (?:mcp|freefall|desktop)|find online\b)/i.test(text)
  const button=(act,label,value='',style='outline')=>'<button data-ab="'+act+'" data-key="'+esc(value)+'" class="'+style+'">'+esc(label)+'</button>'
  const toggle=(key,enabled)=>'<button class="abSwitch" data-ab="toggle" data-key="'+key+'" aria-label="Toggle '+key+'" role="switch" aria-checked="'+!!enabled+'"><span></span></button>'
  const card=(pic,name,summary,end='',sub='')=>'<div class="abRow"><span class="abIcon">'+icon(pic)+'</span><div class="abCopy"><b>'+esc(name)+'</b><p>'+esc(summary)+'</p>'+sub+'</div><div class="abActions">'+end+'</div></div>'
  const heading=(name,count='')=>'<h3>'+esc(name)+'<small>'+esc(String(count))+'</small></h3>'
  const tabs={overview:'Overview',connections:'Connections',skills:'Skills',plugins:'Plugins',tools:'Tools'}
  function frame(tab,content){
    show('Abilities','<section id="abilityHub"><nav>'+Object.entries(tabs).map(([id,name])=>button('tab',name,id,tab===id?'chosen':'')).join('')+'</nav><div class="abBody">'+content+'</div><div class="abNote" role="status"></div></section>')
    modal.classList.add('abilityDialog')
    $('#abilityHub').onclick=async e=>{
      const b=e.target.closest('[data-ab]')
      if(!b||b.disabled)return
      b.disabled=true
      try{await handle(b.dataset.ab,b.dataset.key,tab)}
      catch(err){if($('.abNote'))$('.abNote').textContent=err.message||String(err);else error(err)}
      finally{if(b.isConnected)b.disabled=false}
    }
  }
  function browserPicker(chrome){
    const options=Object.entries(browsers).map(([value,label])=>'<option value="'+value+'"'+(engine()===value?' selected':'')+(value==='chrome'&&chrome?.available===false?' disabled':'')+'>'+label+'</option>').join('')
    return '<label for="researchEngine">Research browser</label><select id="researchEngine" class="field" aria-describedby="browserHelp"'+(settings.web?'':' disabled')+'>'+options+'</select><p id="browserHelp" role="status">'+browserHelp(chrome)+'</p>'
  }
  function browserHelp(chrome){
    if(engine()==='webkit')return 'Search and read in the Browser pane without switching browsers.'
    if(chrome?.available===false)return engine()==='chrome'?'Chrome is unavailable. Choose Automatic or WebKit to continue.':'Forge will use WebKit. Install Google Chrome to enable recovery.'
    return engine()==='chrome'?'Public reads use a fresh Chrome profile that closes after each request.':'WebKit can retry a stalled public read once in isolated Chrome. In Agent, use /browse to explore public pages, /research to read sources or /fare to compare Etihad flights.'
  }
  function overview(speech,chrome){
    const count=connected.reduce((n,c)=>n+c.tools.length,0)
    return '<div class="abSummary"><div><strong>Available to your agents</strong><p>Switch models without rebuilding your workflows.</p></div><div><b>'+connected.length+'</b> connected · <b>'+count+'</b> MCP tools</div></div>'+
      heading('Access')+
      card('flow','Connections','Connect local MCP servers, including Freefall.',button('tab','Manage','connections'))+
      card('browser','Web search & browser controls','Review each request. Interactive controls always use the WebKit pane.',toggle('web',settings.web),browserPicker(chrome))+
      card('screen','Computer use',ForgeComputer.target()?'Selected app · '+ForgeComputer.target().name:'Preview one window, guide a click or control a Mac app.',button('desktop','Open'))+
      heading('Workflows')+
      card('skills','Skills',allSkills().length+Object.keys(templates).length+' shortcuts and reusable workflows.',button('tab','Open','skills'))+
      card('mic','Voice input',speech?.engine==='parakeet'?'Parakeet v3 · 25 languages':speech?.installed?'Moonshine · Parakeet v3 ready to use':'Moonshine · Optional Parakeet v3 download',button('voice','Manage'))+
      card('train','Training',settings.training?'Available in the sidebar.':'Optional Soup fine-tuning and LoRA adapters.',toggle('training',settings.training))
  }
  function connections(){
    const rows=profiles.map(p=>{
      const live=connected.find(c=>c.id===p.id)
      const detail=live?'<details><summary>'+live.tools.length+' tools</summary>'+live.tools.map(t=>'<details><summary><code>'+esc(t.name)+'</code></summary><p>'+esc((t.description||'').slice(0,750))+'</p><pre>'+esc(JSON.stringify(t.inputSchema||{},null,2))+'</pre></details>').join('')+'</details>':''
      return card('flow',p.id,(live?'Connected':'Disconnected')+' · '+base(p.executable),live?
        button('disconnect','Disconnect',p.id):button('connect','Connect',p.id)+button('forget','Remove',p.id),detail)
    })
    return heading('MCP servers',connected.length+' connected')+(rows.join('')||'<p class="help">Connect a local server to discover its tools. Connections start only when you choose Connect. Every call asks for review.</p>')+
      '<div class="actions">'+button('add','Add MCP server','','primary')+'</div>'+heading('Computer use')+
      card('screen','Freefall','Connect the installed Freefall CLI over standard input and output. Its companion app manages live screen access.',button('freefall','Set up'))+
      card('screen','Mac accessibility','Work with controls in one selected application through macOS Accessibility.',button('desktop','Configure'))
  }
  function catalog(){
    return heading('My skills')+(skills.map(s=>card('skills','/'+s.name,s.text.slice(0,135),button('use','Use',s.name)+button('edit','Edit',s.name))).join('')||'<p class="help">Save instructions for repeated tasks. Review them in the composer before sending.</p>')+
      '<div class="actions">'+button('newSkill','New skill','','primary')+'</div>'+heading('From plugins')+
      (allSkills().filter(s=>!skills.includes(s)).map(s=>card('flow','/'+s.name,s.text.slice(0,150),button('use','Use',s.name),s.includes?.length?'<small>Includes '+esc(s.includes.map(k=>'/'+k).join(' · '))+'</small>':'')).join('')||'<p class="help">Enable a skill package in Plugins.</p>')+
      heading('Built in')+Object.entries(templates).map(([k,[mode,text]])=>card('plan','/'+k+' · '+mode,text,button('builtin','Use',k))).join('')
  }
  function plugins(){
    return heading('Built in')+card('browser','Field notes','Research primary sources and compare them with a project. Adds /source-check and /compare-project.',toggle('fieldNotes',settings.fieldNotes))+
      card('train','Training','Show the optional local fine-tuning workspace.',toggle('training',settings.training))+
      heading('Installed',packages.length)+packages.map(({manifest:p,enabled})=>card('skills',p.title,p.description,toggle('package:'+p.id,enabled)+button('remove','Remove',p.id),'<small>'+esc(p.skills.map(s=>'/'+s.name).join(' · '))+'</small>')).join('')+
      '<p class="help">Packages add editable prompt workflows and dependency references. They cannot launch programs, connect accounts or grant permissions.</p>'+
      '<div class="actions">'+button('import','Import package','','primary')+'</div>'
  }
  function toolList(){
    return heading('Project permissions')+
      card('files','List, read, search and Git','Plan and Agent · Limited to the selected project')+
      card('edit','Edits, commands and game checks','Agent · Requires approval')+
      heading('Enabled tools')+tools().map(t=>card('flow',t.name,t.mode==='Plan'?'Plan and Agent':'Agent only')).join('')+
      connected.map(c=>heading(c.id)+c.tools.map(t=>card('cube',t.name,(t.description||'Connected tool').slice(0,220))).join('')).join('')
  }
  async function open(tab='overview'){
    if(active||trainingActive)return toast('Finish or stop the current run first.')
    const current=++view
    const [state,speech,chrome]=await Promise.all([rpc('mcpStatus').catch(()=>null),rpc('speechStatus').catch(()=>null),tab==='overview'?rpc('chromeStatus').catch(()=>null):null])
    if(current!==view||active)return
    if(state){connected=connected.filter(c=>state.connected.includes(c.id));preset=state.freefall||''}
    frame(tab,tab==='connections'?connections():tab==='skills'?catalog():tab==='plugins'?plugins():tab==='tools'?toolList():overview(speech,chrome))
    const picker=$('#researchEngine')
    if(picker)picker.onchange=()=>{
      if(active||picker.disabled||!Object.hasOwn(browsers,picker.value)){picker.value=engine();return}
      settings.engine=picker.value
      $('#browserHelp').textContent=browserHelp(chrome)
      save()
    }
  }
  function add(isFreefall){
    frame('connections',heading(isFreefall?'Freefall · computer use':'New MCP server')+
      (isFreefall?'<p class="help">Choose the freefall command from a trusted installation. Start its companion app separately for screen interaction. Use dry-run or guide first. Configure a local provider in Freefall to keep its data on this Mac. Stopping Forge cannot stop a task already delegated to another app.</p>':'<p class="help">Supply a trusted local executable and one argument per line. The profile is saved on this Mac. Keep passwords and tokens out of these fields.</p>')+
      '<label for="serverID">Connection name</label><input class="field" id="serverID" maxlength="48" placeholder="my-server" value="'+(isFreefall?'freefall':'')+'">'+
      '<label for="serverPath">Executable</label><div class="row"><input class="field" id="serverPath" placeholder="/absolute/path/to/program" value="'+esc(isFreefall?preset:'')+'">'+button('pick','Browse')+'</div>'+
      '<label for="serverArgs">Arguments</label><textarea class="field" id="serverArgs" rows="3" '+(isFreefall?'readonly':'')+'>'+(isFreefall?'mcp':'')+'</textarea>'+
      '<div class="actions">'+button('tab','Back','connections')+button(isFreefall?'saveFreefall':'save','Save profile','','primary')+'</div>')
  }
  async function handle(act,key,tab){
    if(act==='tab')return open(key)
    if(act==='voice')return window.openVoiceSettings()
    if(act==='desktop'){modal.close();return ForgeComputer.open()}
    if(act==='toggle'){
      if(key.startsWith('package:')){
        const item=packages.find(p=>p.manifest.id===key.slice(8))
        item.enabled=!item.enabled
      }else if(Object.hasOwn(defaults,key))settings[key]=!settings[key]
      paintRail();save();return open(tab)
    }
    if(act==='edit'||act==='newSkill')return skillEditor(key)
    if(act==='use'){
      const s=expand(key)
      mode=s.mode;modal.close();nav();draft(s.text+(input.value?'\n\n'+input.value:''));return
    }
    if(act==='builtin'){modal.close();return action(key)}
    if(act==='add'||act==='freefall')return add(act==='freefall')
    if(act==='pick'){const file=await rpc('pick',{folder:false});if(file&&$('#serverPath'))$('#serverPath').value=file;return}
    if(act==='save'||act==='saveFreefall'){
      const p={id:$('#serverID').value.trim(),executable:$('#serverPath').value.trim(),args:$('#serverArgs').value.split(/\r?\n/).filter(Boolean),freefall:act==='saveFreefall'}
      if(!/^[a-z][a-z0-9-]{0,47}$/.test(p.id)||profiles.some(x=>x.id===p.id)||profiles.length>=16)throw Error('Use a unique lowercase name with letters, numbers or dashes. Maximum 16 servers.')
      if(!p.executable.startsWith('/')||p.args.length>32||p.args.some(v=>v.length>4096||/api[-_]?key|bearer |password|token=|secret=|sk-[\w-]{10,}/i.test(v)))throw Error('Use an absolute executable path and short arguments without credentials.')
      profiles.push(p);save();return open('connections')
    }
    if(act==='connect'){
      const p=profiles.find(x=>x.id===key)
      const result=await rpc('mcpConnect',{args:{...p,server:key}})
      connected=connected.filter(c=>c.id!==key).concat([{id:key,tools:result.tools||[]}])
      return open('connections')
    }
    if(act==='disconnect'){await rpc('mcpDisconnect',{args:{server:key}});connected=connected.filter(c=>c.id!==key);return open('connections')}
    if(act==='forget'){profiles=profiles.filter(p=>p.id!==key);save();return open('connections')}
    if(act==='remove')return confirmAction('Remove this plugin?', 'This also removes the workflows it supplied.', 'Remove',()=>{packages=packages.filter(p=>p.manifest.id!==key);save();open(tab)})
    if(act==='import'){
      frame('plugins',heading('Import a plugin')+'<p class="help">Paste a Forge JSON manifest. Review its instructions and dependencies before enabling it. Packages install disabled.</p><textarea id="manifest" class="field" rows="12" maxlength="48000" placeholder="Paste a version 1 manifest"></textarea><div class="actions">'+button('tab','Cancel','plugins')+button('install','Install disabled','','primary')+'</div>')
      return
    }
    if(act==='install'){
      const p=R.parsePlugin($('#manifest').value)
      if(packages.length>=24||packages.some(x=>x.manifest.id===p.id)||p.id===R.research.id)throw Error('Use a unique plugin ID. Maximum 24 plugins.')
      const names=new Set([...allSkills(true).map(s=>s.name),...Object.keys(templates),'abilities','skills','models','files','terminal','new'])
      if(p.skills.some(s=>names.has(s.name)))throw Error('A slash command in this plugin is already taken.')
      packages.push({enabled:false,manifest:p});save();return open('plugins')
    }
  }
  function dismiss(){
    const pendingQuestion=pending
    pending=null
    if(active?.question){active.clock?.wait(false);active.question=false}
    const panel=$('#clarify')
    panel.hidden=true;panel.replaceChildren()
    pendingQuestion?.({rejected:true})
  }
  function question(args){
    return new Promise(resolve=>{
      pending=resolve;active.question=true;active.clock?.wait(true)
      const panel=$('#clarify')
      panel.innerHTML='<div><b>Quick question</b>'+button('skip','Skip and stop')+'</div><p>'+esc(args.question)+'</p><div class="abChoices">'+(args.options||[]).map((s,i)=>button('answer',s,String(i))).join('')+'</div>'
      panel.hidden=false
      panel.onclick=e=>{
        const b=e.target.closest('[data-ab]')
        if(!b||voice.busy)return
        if(b.dataset.ab==='skip'){active.declined=true;dismiss();return}
        complete(args.options[Number(b.dataset.key)])
      }
      status='Choose a response or type your own';render();input.focus()
    })
  }
  function complete(text){
    if(!pending)return
    const resolve=pending
    pending=null;dismiss()
    session.events.push({type:'guidance',label:'Clarification',text})
    resolve({answer:text});save();nav()
  }
  function steer(){
    if(!active||voice.busy||active.cancelled||active.declined)return
    if(approval)return toast('Review the pending action before updating the task.')
    const text=input.value.trim()
    if(!text){input.focus();return}
    const update=(active.steering?active.steering+'\n':'')+text
    if(update.length>3000)return toast('Keep the update under 3,000 characters.')
    if(pending){draft('');complete(text);return}
    if(active.manual||active.live||active.quickWeb)return toast('Wait for this action to finish or stop it.')
    // Research approval covers exactly one request. A change is a new turn.
    if(active.fare)return ForgeBackground.followUp(text)
    if(!session||(!stream&&!active.flow&&mode!=='Agent'&&mode!=='Plan'))
      return toast('Wait for the next model call or stop this action.')
    active.steering=update
    session.events.push({type:'guidance',label:'Update',text})
    draft('');save()
    // During a tool call keep the real activity visible and let the agent
    // consume steering at its next model call. Only supersede a live reply.
    if(stream)status='Using your update for the next reply…'
    render()
    if(stream&&config.kind!=='mlx')rpc('interruptModel').catch(()=>{})
  }
  const handles=name=>['desktop','windowText','webSearch','webRead','webAction','mcpList','mcpCall','askUser'].includes(name)
  async function perform(name,args){
    check()
    if(!tools().some(t=>t.name===name&&t.validate(args)))throw Error('This ability is unavailable. Check Abilities.')
    const web=['webSearch','webRead','webAction'].includes(name)
    const requestBody=web?{name,args,engine:name==='webAction'?'webkit':engine()}:{name,args}
    const label={askUser:'Question',webSearch:'Web search',webRead:'Read page',webAction:'Browser',desktop:'Desktop',windowText:'Window text',mcpCall:'Connected tool',mcpList:'Available tools'}[name]
    const title=label+' · '+(args.question||args.query||args.url||args.op||[args.server,args.name].filter(Boolean).join(' / '))
    status=label+'…';render()
    try{
      if(name==='askUser'){
        const response=await question(args)
        const entry={type:'tool',text:response.rejected?'Skipped question':title,detail:args.question,fail:!!response.rejected}
        session.events.splice(session.events.length-(response.rejected?0:1),0,entry)
        return response
      }
      let token
      if(web){
        // A click can start a new WebKit navigation on the next event loop.
        // Wait only for readiness, never repeat or preapprove an action.
        if(name==='webAction'&&args.op==='observe'&&active.webSettlesAt>Date.now()){
          await new Promise(resolve=>setTimeout(resolve,active.webSettlesAt-Date.now()))
          check()
        }
        let request=await rpc('webReview',requestBody)
        for(let n=0;request.loading&&n<40;n++){
          status='Waiting for the page to load…'
          await new Promise(resolve=>setTimeout(resolve,150))
          check()
          request=await rpc('webReview',requestBody)
        }
        if(request.loading)throw Error('The page is still loading. Inspect it once it finishes.')
        token=request.token
        check()
        const note=name==='webAction'?'':'The selected model receives a page excerpt and links.'
        if(!await reviewCard(name==='webAction'?'Review browser action':'Allow this browser research?',
          '<pre dir="auto">'+esc(request.detail)+'</pre>'+note,'Allow once')){
          await rpc('webDismiss',{token}).catch(()=>{})
          return {rejected:true}
        }
        check()
        if(!tools().some(t=>t.name===name&&t.validate(args))||(name!=='webAction'&&requestBody.engine!==engine())){
          await rpc('webDismiss',{token}).catch(()=>{})
          throw Error('Browser preferences changed. Review this request again.')
        }
        if(name!=='webAction'){
          status=requestBody.engine==='chrome'?'Reading in a temporary Chrome profile…':requestBody.engine==='webkit'?'Reading in WebKit…':'Reading the page…'
          render()
        }
      }
      if(name==='desktop'&&browserOpen){await hideBrowserForDesktop();check()}
      let data=name==='desktop'?await ForgeComputer.agent(args):name==='windowText'?await ForgeComputer.readForAgent():await rpc('ability',{...requestBody,...(token?{token}:{})})
      check()
      if(data?.rejected)return data
      if(name==='webAction'&&['click','back','forward','reload'].includes(data?.results?.at(-1)?.op))active.webSettlesAt=Date.now()+300
      // Keep the one-use token before the excerpt on small contexts.
      if(name==='webAction'&&args.op==='observe')data={page:data.page,origin:data.origin,controls:data.controls,text:data.text,...data}
      if(name==='mcpList'){
        const server=connected.find(c=>c.id===args.server)
        if(server)server.tools=data.tools
      }
      if(name==='desktop'){
        const effect=args.op==='observe'?(data.elements||[]).length+' controls':data.executed?'action sent':data.mode==='guide'?'highlight only':'checked only'
        const summary=[data.practice?'Practice pad':'Desktop',data.mode,args.op,effect].join(' · ')
        const detail=args.op==='sequence'?[summary,args.steps.length+' planned steps',data.note,Number.isFinite(data.elapsedMS)?data.elapsedMS+' ms':''].filter(Boolean).join('\n'):summary
        session.events.push({type:'tool',kind:name,text:summary,detail})
      }else if(name==='webAction'){
        const detail=args.op==='observe'?(data.controls?.length||0)+' controls on '+data.origin:compact(JSON.stringify(data,null,2))
        session.events.push({type:'tool',kind:name,text:title,detail})
      }else if(web){
        const method=data.engine==='chrome'?(data.recovered?'Recovered in Chrome':'Chrome'):'WebKit'
        const reason=data.recovered&&data.recoveryReason?data.recoveryReason+'\n':''
        if(data.recovered)toast('Chrome recovered this page. See Activity for details.')
        if(data.engine==='chrome')data={browserPane:'The temporary Chrome profile closed. Browser controls apply only to the separate WebKit pane.',...data}
        session.events.push({type:'tool',kind:name,text:method+' · '+title,detail:reason+compact(JSON.stringify(data,null,2)),fail:!!data.isError,sources:ForgeActivity.collect(name,data)})
      }else session.events.push({type:'tool',kind:name,text:title,detail:compact(JSON.stringify(data,null,2)),fail:!!data.isError,sources:ForgeActivity.collect(name,data)})
      return data
    }catch(e){
      if(/cancelled/i.test(e.message||'')&&!active?.cancelled){active.declined=true;return {rejected:true}}
      session.events.push({type:'tool',text:title,detail:e.message||String(e),fail:true})
      throw e
    }finally{status='';save();render()}
  }
  window.openAbilities=open
  return {serialize,restore,allSkills,expand,tools,standalone,handles,perform,steer,dismiss,engine,training:()=>settings.training}
})()
window.ForgeAbilities=ForgeAbilities
