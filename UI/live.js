'use strict'
// The user's slot choices come only from the local setup form.
// Objective modes give a local model short OCR excerpts. Only selected inspection previews enter this local dialog.
const ForgeLive=(()=>{
  let setup=null,lastGoal='',lastPlanning='',lastPath='',lastScope=''
  const adaptiveModel=()=>!needsModel()&&['bonsai','mlx','gguf'].includes(config?.kind)
  const projectPath=()=>project?.path||''
  function readyWeb(){return browserOpen&&ForgeAbilities.tools().some(t=>t.name==='webAction')}
  // Inspection never authorizes input. Keep preview pixels in the open
  // dialog only. A one-time native grant binds reviewed labels to this scan.
  const primary=()=>$('#liveForm [data-action="liveStart"]')
  const discard=token=>{if(token)rpc('workspaceDiscard',{token}).catch(()=>{})}
  function clearDiscovery(form,release=true){
    if(release)discard(form.scan?.token)
    if(form.expiry){clearTimeout(form.expiry);form.expiry=null}
    form.scan=null
    form.panel?.replaceChildren?.()
    if(form.panel)form.panel.onchange=null
    if(form.panel)form.panel.hidden=true
  }
  function lockSelection(form,lock){
    $('#liveMode').disabled=lock
    $('#liveGoal').readOnly=lock
    for(const slot of ['A','B'])$('#live'+slot).disabled=lock||!form.apps
    $('#liveW').disabled=lock||!form.web
  }
  const plainLine=s=>typeof s==='string'&&s===s.trim()&&!!s&&!/[$\x00-\x1f\x7f\u2028\u2029]/.test(s)
  function preview(t){
    if(!t.preview)return ''
    if(typeof t.preview!=='string'||!/^data:image\/jpeg;base64,[a-zA-Z0-9+/]+=*$/.test(t.preview))
      throw Error('Could not verify this local preview. Inspect the windows again.')
    const markers=t.controls.map(({x,y,width:w,height:h},i)=>{
      if(![x,y,w,h].every(Number.isFinite)||x<0||y<0||x>=1||y>=1||w<=0||h<=0)return ''
      const box='left:'+x*100+'%;top:'+y*100+'%;width:'+Math.min(w,1-x)*100+'%;height:'+Math.min(h,1-y)*100+'%'
      return '<span class="liveBox" aria-hidden="true" style="'+box+'"></span>'+
        '<label aria-hidden="true" for="liveAllow'+t.slot+i+'" style="--x:'+x*100+'%;--y:'+y*100+'%">'+(i+1)+'</label>'
    })
    return '<div class="livePreview"><img alt="Captured view of '+esc(t.name)+'" src="'+t.preview+'">'+markers.join('')+'</div>'
  }
  function permissionRow(slot,c,i){
    const id=slot+i,field=c.op==='type',matched=c.matched===true
    if(!plainLine(c.label)||c.label.includes(':')||!(c.op==='press'||(field&&slot!=='W')))
      throw Error('An unrecognized control was returned. Inspect the windows again.')
    const mark=matched?(c.suggested===true?'Suggested':'Visible label'):'Metadata only · Check the window'
    const checked=matched&&c.suggested===true&&(!field||plainLine(c.value))
    return '<div class="livePermission"><label>'+
      '<input type="checkbox" id="liveAllow'+id+'" '+(checked?'checked':'')+'>'+
      '<span class="liveNumber">'+(i+1)+'</span><span>'+(field?'Type in ':'Press ')+'<bdi>'+esc(c.label)+'</bdi>'+
      '<small class="'+(matched?'':'unconfirmed')+'">'+mark+'</small></span></label>'+
      (field?'<input class="field" type="text" id="liveText'+id+'" aria-label="Exact text for '+slot+' · '+esc(c.label)+'" maxlength="96" autocomplete="off" autocorrect="off" spellcheck="false" placeholder="Exact text to enter" '+(checked?'':'disabled')+'>':'')+'</div>'
  }
  function proposal(form,{token,targets,numeric},key){
    // Only the native inspection can identify and pin these two system apps.
    const eligible=targets.length===3&&['A','B'].includes(numeric?.calculator)&&
      ['A','B'].includes(numeric?.editor)&&numeric.calculator!==numeric.editor
    const limits=eligible?{
      [numeric.calculator]:'Start Calculator at zero. Forge can use arithmetic keys with numbers from the current tab and verify the displayed result.',
      [numeric.editor]:'Forge can type one verified number into an empty TextEdit document and check it on screen.',
      W:'Use a trusted page. Forge can press up to five distinct visible buttons, including newly revealed ones. These clicks can change site data.'
    }:null
    const rows=targets.map(t=>{
      const {slot,name,controls}=t
      if(!Array.isArray(controls)||typeof name!=='string')throw Error('Incomplete inspection.')
      const entries=controls.map((c,i)=>permissionRow(slot,c,i)).join('')
      return '<section class="liveTarget" aria-labelledby="liveName'+slot+'"><h4 id="liveName'+slot+'">'+slot+' · '+esc(name)+'</h4>'+
        '<div class="liveProposal">'+preview(t)+
        (eligible?'<p class="help liveLimit" id="liveLimit'+slot+'" hidden>'+limits[slot]+'</p>':'')+
        '<div class="liveRules" id="liveRules'+slot+'">'+
        '<label for="liveExpected'+slot+'">Expected line on screen</label>'+
        '<input class="field" id="liveExpected'+slot+'" maxlength="96" autocomplete="off" autocorrect="off" spellcheck="false" placeholder="Enter the exact visible result" required>'+
        (entries||'<p class="help">No eligible controls. Forge can only check the result here.</p>')+'</div></div></section>'
    })
    // Do not retain preview data in form state or copy it into the run history.
    form.scan={token,key,eligible,items:targets.map(t=>({slot:t.slot,controls:t.controls.map(({op,label})=>({op,label}))}))}
    const panel=form.panel
    panel.innerHTML='<h3 tabindex="-1" id="liveDetected">Review the selected windows</h3>'+
      (eligible?'<label class="liveWeb"><input type="checkbox" id="liveNumeric" aria-describedby="liveNumericHelp">Use an open numeric objective</label>'+
        '<p class="help" id="liveNumericHelp">Let the local model choose actions for a calculation without a preset plan. Use two whole numbers of up to three digits, one per line. The result must be 10–999.</p>'+
        '<p class="help" id="liveNumericChecks" hidden>Forge must confirm the browser data, Calculator result and TextEdit note to finish. Numbers in the previews are for reference only.</p>':'')+
      '<p class="help" id="liveManualHelp">Check each expected line. Only selected controls can be used, once each in any order. A window with no controls selected is read-only. Keep sensitive information out of saved rules.</p>'+
      '<div class="liveScanActions"><button type="button" id="liveReset" class="outline">Edit selection</button><button type="button" id="liveRescan">Inspect again</button></div>'+
      rows.join('')+'<p class="help" id="liveCount" role="status"></p>'
    panel.hidden=false
    // Scale the whole marked image together, including portrait windows.
    for(const img of panel.querySelectorAll?.('.livePreview img')||[]){
      const fit=()=>{
        if(img.naturalHeight>0)img.parentElement.style.setProperty('--preview-ratio',img.naturalWidth/img.naturalHeight)
      }
      if(img.complete)fit()
      else img.addEventListener('load',fit,{once:true})
    }
    for(const t of targets){
      $('#liveExpected'+t.slot).value=plainLine(t.expected)?t.expected:''
      t.controls.forEach((c,i)=>{
        const input=$('#liveText'+t.slot+i)
        if(input)input.value=plainLine(c.value)?c.value:''
      })
    }
    const refresh=()=>{
      let n=0
      const useNumeric=eligible&&$('#liveNumeric').checked
      $('#liveManualHelp').hidden=useNumeric
      if(eligible)$('#liveNumericChecks').hidden=!useNumeric
      $('#liveProblem').textContent=''
      for(const {slot,controls} of form.scan.items){
        $('#liveRules'+slot).hidden=useNumeric
        $('#liveExpected'+slot).disabled=useNumeric
        if(eligible)$('#liveLimit'+slot).hidden=!useNumeric
        controls.forEach((c,i)=>{
          const input=$('#liveAllow'+slot+i)
          input.disabled=useNumeric
          const selected=!useNumeric&&input.checked
          const marker=panel.querySelector?.('.livePreview label[for="liveAllow'+slot+i+'"]')
          marker?.classList.toggle('selected',selected)
          if(selected)n++
          if(c.op==='type')$('#liveText'+slot+i).disabled=!selected
        })
      }
      $('#liveCount').textContent=n>10?'Choose no more than 10 controls.':
        (useNumeric?'Open numeric objective':n+' of 10 controls selected')+' · Inspection expires in 3 minutes.'
    }
    panel.onchange=refresh
    refresh()
    $('#liveReset').onclick=()=>{
      clearDiscovery(form)
      lockSelection(form,false)
      form.describe()
      $('#liveGoal').focus()
    }
    $('#liveRescan').onclick=()=>{
      clearDiscovery(form)
      lockSelection(form,false)
      form.describe()
      return start()
    }
    $('#liveDetected').focus()
    $('#liveDetected').scrollIntoView?.({block:'start'})
  }
  function scopeFromScan(scan){
    const rows=[]
    let count=0
    for(const {slot,controls} of scan.items){
      const result=$('#liveExpected'+slot)
      const line=result.value.trim()
      if(!plainLine(line)||line.length>96){
        result.focus()
        throw Error('Enter one exact result for '+slot+' using up to 96 characters, without variables.')
      }
      rows.push(slot+' see '+line)
      controls.forEach(({op,label},i)=>{
        if(!$('#liveAllow'+slot+i).checked)return
        if(++count>10)throw Error('Choose no more than 10 controls.')
        const value=$('#liveText'+slot+i)
        if(op==='type'&&(!plainLine(value.value)||value.value.length>96)){
          value.focus()
          throw Error('Specify exact text for '+label+' without variables or leading or trailing spaces.')
        }
        rows.push(slot+' '+op+' '+label+(op==='type'?':'+value.value:''))
      })
    }
    return rows.join('\n')
  }
  async function inspect(form,request,key,warn){
    const expires=Date.now()+180000
    form.inspecting=true
    lockSelection(form,true)
    primary().disabled=true
    $('#liveHelp').textContent='Inspecting selected windows on this Mac… No input will be sent.'
    $('#liveProblem').textContent=''
    const here=()=>modal.open&&setup===form&&$('#liveDiscovery')===form.panel
    let response
    try{
      response=await rpc('workspaceDiscover',request)
      if(!here()){discard(response?.token);return}
      const selected=Object.keys(request.pids).concat(request.web?['W']:[]).sort()
      if(form.path!==projectPath()||!adaptiveModel()||active||!plainLine(response?.token)||
         !Array.isArray(response.targets)||response.targets.length!==selected.length||
         response.targets.map(t=>t.slot).sort().some((s,i)=>s!==selected[i]))
        throw Error('The selected windows or project changed. Close this dialog and try again.')
      proposal(form,response,key)
      form.describe()
      const draft=form.scan
      form.expiry=setTimeout(()=>{
        if(!here()||form.scan!==draft)return
        clearDiscovery(form)
        lockSelection(form,false)
        form.describe()
        warn('Inspection expired. Inspect the selected windows again.')
        primary().focus()
      },Math.max(0,expires-Date.now()))
    }catch(e){
      discard(response?.token)
      if(here()){
        clearDiscovery(form,false)
        lockSelection(form,false)
        form.describe()
        warn(e.message||String(e))
      }
    }finally{
      form.inspecting=false
      if(here())primary().disabled=false
    }
  }
  function recoveryCard(saved){
    if(!saved)return ''
    return '<section id="liveSaved" aria-labelledby="liveSavedTitle"><strong id="liveSavedTitle">Interrupted workspace objective</strong>'+
      '<p>'+esc(saved.goal)+'</p><p class="help">'+Number(saved.inputs)+' of 10 inputs · '+Number(saved.decisions)+' of 12 decisions</p>'+
      '<p id="liveSavedHelp" class="help" role="status">'+(saved.uncertain?
        'An action may have run. Inspect the windows manually. Forge cannot resume while the outcome is unknown.':
        'To continue, reselect the same targets and review access again.')+'</p>'+
      '<div class="liveSavedActions">'+
      (saved.uncertain?'':'<button type="button" class="outline" id="liveRestore">Restore objective</button>')+
      '<button type="button" id="liveForget">Forget checkpoint…</button></div>'+
      '<div id="liveForgetConfirm" hidden><p class="help">Forget this checkpoint permanently? Earlier changes will remain.</p>'+
      '<div class="liveSavedActions"><button type="button" class="outline" id="liveKeep">Keep checkpoint</button>'+
      '<button type="button" id="liveForgetNow">Forget permanently</button></div></div></section>'
  }
  function installRecovery(form,describe){
    const saved=form.saved
    const card=$('#liveSaved'),prompt=$('#liveForgetConfirm'),forget=$('#liveForget'),keep=$('#liveKeep')
    const restore=$('#liveRestore'),help=$('#liveSavedHelp')
    if(restore)restore.onclick=()=>{
      if(!adaptiveModel()){help.textContent='Load Bonsai, MLX or built-in GGUF to resume.';return}
      form.resume=saved.id
      $('#liveMode').value='workspace'
      $('#liveMode').disabled=true
      $('#liveGoal').value=saved.goal
      $('#liveScope').value=saved.scope
      $('#liveGoal').readOnly=$('#liveScope').readOnly=true
      $('#liveA').value=$('#liveB').value=''
      $('#liveW').checked=false
      restore.hidden=true
      help.textContent='Objective restored. Reselect each target below. Close this dialog to leave the checkpoint for later.'
      describe()
      const first=['#liveA','#liveB','#liveW','#liveGoal'].map($).find(field=>!field.disabled)
      first.focus()
    }
    forget.onclick=()=>{
      prompt.hidden=false
      forget.hidden=true
      if(restore)restore.hidden=true
      keep.focus()
    }
    keep.onclick=()=>{
      prompt.hidden=true
      forget.hidden=false
      if(restore)restore.hidden=!!form.resume
      forget.focus()
    }
    const confirm=$('#liveForgetNow')
    confirm.onclick=async()=>{
      if(form!==setup||form.forgetting||!modal.open||form.path!==projectPath())return
      form.forgetting=confirm.disabled=keep.disabled=true
      try{
        await rpc('workspaceForget',{id:saved.id,path:form.path})
        if(lastPlanning==='workspace'&&lastPath===form.path)lastGoal=lastScope=lastPlanning=''
        if(setup!==form||!modal.open||$('#liveSaved')!==card)return
        form.saved=null
        if(form.resume){
          form.resume=''
          $('#liveGoal').value=$('#liveScope').value=''
          $('#liveGoal').readOnly=$('#liveScope').readOnly=$('#liveMode').disabled=false
        }
        card.hidden=true
        describe()
        $('#liveMode').focus()
      }catch(e){
        help.textContent=e.message||String(e)
      }finally{form.forgetting=confirm.disabled=keep.disabled=false}
    }
  }
  function validateScope(scope,targets){
    const results=new Set()
    for(const line of scope.split(/\r?\n/).map(value=>value.trim()).filter(Boolean)){
      const match=/^([ABW]) +(press|type|see) +(.+)$/.exec(line)
      if(!match||line.includes('$'))return 'Use one literal see, press or type rule per line. Variables are unavailable.'
      const [,slot,op,arg]=match
      if(!targets[slot])return 'Select target '+slot+' or remove its rules.'
      if(slot==='W'&&op==='type')return 'Browser rules support press and see only.'
      if(op==='type'&&!/^[^:]+:.+/.test(arg))return 'Give the field label and exact text, for example A type Topic:Orion.'
      if(op==='see'){
        if(results.has(slot))return 'Use only one see rule for '+slot+'.'
        results.add(slot)
      }
    }
    for(const slot of Object.keys(targets))if(!results.has(slot))return 'Add one see rule for '+slot+' with its exact expected line.'
    return ''
  }
  async function open(text='',retry=null){
    if(active||voice.busy||trainingActive||ForgeComputer.busy())return toast('Finish the current task first.')
    if(ForgeComputer.target())return toast('Disconnect the single-app session before starting a live run.')
    if(ForgeComputer.opened())await ForgeComputer.close()
    if(studio)closeStudio()
    const path=projectPath()
    const info=await rpc('liveOptions',{path})
    if(active||modal.open||path!==projectPath())return
    const apps=info.trusted&&info.capture
    const web=info.tab&&readyWeb()
    setup={apps,targets:apps?info.targets||[]:[],web,path,saved:info.workspace,resume:''}
    const choices='<option value="">None</option>'+setup.targets.map(t=>'<option value="'+Number(t.pid)+'">'+esc(t.name)+' · '+t.pid+'</option>').join('')
    const select=key=>'<div><label for="live'+key+'">App '+key+'</label><select class="field" id="live'+key+'" '+(apps?'':'disabled')+'>'+choices+'</select></div>'
    const permissions=(!info.trusted?['Accessibility']:[]).concat(!info.capture?['Screen Recording']:[])
    show('Continuous computer use',
      '<div id="liveForm"><div class="liveFields"><p class="help">Pick visible windows and review what Forge may do. Forge brings each app forward and watches for the result. Pause or stop from the floating preview.</p>'+
      recoveryCard(setup.saved)+'<div class="liveTargets">'+select('A')+select('B')+'</div>'+
      (apps?'':'<p class="help">For Mac apps, allow '+esc(permissions.join(' and '))+' for Forge in System Settings → Privacy &amp; Security. Reopen Forge afterward.</p>')+
      '<label class="liveWeb"><input id="liveW" type="checkbox" '+(web?'':'disabled')+'> W · Current browser tab</label>'+
      (web?'':'<p class="help">Open a page with ⇧⌘B and enable browser controls in Abilities to include a tab.</p>')+
      '<label for="liveMode">Planning</label><select id="liveMode" class="field">'+
      '<option value="model" '+(needsModel()?'disabled':'')+'>Plan with '+esc(config?.model||'a loaded model')+'</option>'+
      '<option value="manual" '+(needsModel()?'selected':'')+'>Enter exact steps locally</option>'+
      '<option value="adaptive" '+(!adaptiveModel()?'disabled':'')+'>Adaptive · Numeric objective (local)</option>'+
      '<option value="open" '+(!adaptiveModel()?'disabled':'')+'>Open objective (local)</option>'+
      '<option id="liveDiscoverOption" value="discover" '+(!adaptiveModel()||setup.saved?'disabled':'')+'>Discover from goal (local)</option>'+
      '<option value="workspace" '+(!adaptiveModel()?'disabled':'')+'>Workspace objective (local)</option></select>'+
      '<label for="liveGoal" id="liveGoalLabel">Task</label><textarea class="field" id="liveGoal" aria-describedby="liveHelp" maxlength="2200" rows="4"></textarea>'+
      '<p class="help" id="liveHelp" aria-live="polite"></p>'+
      '<div id="liveScopePanel" hidden><label for="liveScope">Expected results and allowed controls</label>'+
      '<p class="help" id="liveScopeHelp">Use one <code>see</code> rule per target with the exact line to verify. Allow up to 10 controls in any order. Only empty Mac fields support typing.</p>'+
      '<details><summary>Example rules</summary><pre tabindex="0">A see READY ORION\nA press Preview\nA type Topic:Orion\nW see READY\nW press Today</pre>'+
      '<p class="help">This allows the model to enter Orion in the Topic field and press Preview in app A, and to press Today in the browser. Omit controls to check a result without interacting.</p></details>'+
      '<textarea class="field" id="liveScope" aria-describedby="liveScopeHelp" rows="5" maxlength="4096" spellcheck="false" autocorrect="off" autocapitalize="none" placeholder="A see READY ORION&#10;A press Preview&#10;A type Topic:Orion"></textarea></div>'+
      '<p id="livePositionHint" class="help" hidden>Try a position when you don’t know the label. <em>Open the top right report. Verify “Report ready”.</em></p>'+
      '<div id="liveDiscovery" hidden></div>'+
      '<p id="liveProblem" role="alert"></p></div>'+
      '<div class="actions">'+btn('close','','Cancel','outline')+btn('liveStart','check','Review plan','primary')+'</div></div>')
    const form=setup
    form.panel=$('#liveDiscovery')
    form.describe=describe
    modal.addEventListener?.('close',()=>{
      if(modal.open&&$('#liveDiscovery')===form.panel)return
      clearDiscovery(form)
      if(setup===form)setup=null
    },{once:true})
    const draft=!text&&lastPath===path&&lastGoal&&!(setup.saved&&['workspace','discover'].includes(lastPlanning))
    $('#liveGoal').value=text||(draft?lastGoal:'')
    $('#liveScope').value=draft&&lastPlanning==='workspace'?lastScope:''
    // A declined or interrupted local objective must not reopen as a request
    // to the currently selected external model. Reconfirm the targets each time.
    if(draft&&lastPlanning!=='model')$('#liveMode').value=lastPlanning
    if(retry){
      for(const [slot,pid] of Object.entries(retry.pids)){
        if(apps&&setup.targets.some(t=>t.pid===pid))$('#live'+slot).value=String(pid)
      }
      $('#liveW').checked=!!(web&&retry.web)
      if(retry.discover)$('#liveMode').value='discover'
      else if(retry.workspace){
        $('#liveMode').value='workspace'
        $('#liveScope').value=retry.scope
      }else if(retry.adaptive)$('#liveMode').value=retry.openObjective?'open':'adaptive'
      else if(!retry.model)$('#liveMode').value='manual'
    }
    function describe(){
      const planning=$('#liveMode').value,manual=planning==='manual'
      const workspace=planning==='workspace'
      const discover=planning==='discover'
      const objective=planning==='adaptive'||planning==='open'||workspace||discover
      $('#liveDiscoverOption').disabled=!adaptiveModel()||!!form.saved
      $('#livePositionHint').hidden=!discover||!!form.scan
      $('#liveScopePanel').hidden=!workspace
      $('#liveProblem').textContent=''
      $('#liveGoalLabel').textContent=objective?'Objective':'Task'
      $('#liveForm [data-action="liveStart"] span').textContent=setup.resume?'Review resume':objective?'Review access':'Review plan'
      if(discover){
        $('#liveGoal').placeholder='Set Topic to ORION and Caption to ATLAS. Open Briefing and verify “Briefing ready”.'
        if(!form.scan)$('#liveForm [data-action="liveStart"] span').textContent='Inspect selected windows'
        $('#liveHelp').textContent=form.scan?'Check the local previews below. During access review, Forge may bring the windows forward again to verify their layout, then return.':
          'Forge briefly brings selected Mac windows forward one at a time for local text and control analysis, then returns focus to Forge. This may happen again during access review. No input is sent during inspection. No screenshots are saved.'
        return
      }
      if(workspace){
        $('#liveGoal').placeholder='Prepare the Orion preview and check today’s dashboard.'
        $('#liveHelp').textContent='Choose any combination of apps and the current tab. The local model picks allowed controls as screens change. Forge checks each result and keeps interrupted work on this Mac for this project.'
        return
      }
      if(planning==='open'){
        $('#liveGoal').placeholder='I need today’s combined shipment count on Calculator and in a TextEdit note.'
        $('#liveHelp').textContent='Give one outcome. The local model chooses actions without a preset plan and can use newly visible buttons. Select Calculator at zero, a blank TextEdit document and a trusted dashboard. Use two whole numbers of up to three digits, one per line. The result must be 10–999.'
        return
      }
      if(planning==='adaptive'){
        $('#liveGoal').placeholder='I need the combined inventory count on Calculator and in my TextEdit note.'
        $('#liveHelp').textContent='Select Calculator at zero, a blank TextEdit document and a trusted dashboard tab. Use two labeled whole numbers, one per line. The local model can choose another reviewed button after a failure. The result must be 10–999.'
        return
      }
      $('#liveGoal').placeholder=manual?'A type Topic:Orion\nA press Preview\nA see READY ORION':'In A type Orion into Topic, press Preview, then verify READY ORION. In W press Show, then verify Done.'
      $('#liveHelp').textContent=manual?'Use one command per line. End each target with see and an exact visible line, or read and a label. For a fallback after a press use W recover Ready | Outage => Backup. Up to 25 steps.':'The model receives your task and target names. Use one sentence per app. End each with a visible result to verify. Captured images and recognized text stay on this Mac.'
    }
    $('#liveMode').onchange=describe
    if(setup.saved)installRecovery(setup,describe)
    describe()
    if(setup.saved)($('#liveRestore')||$('#liveForget')).focus()
    else $('#liveGoal').focus()
  }
  async function start(){
    if(!modal.open||!setup||setup.inspecting||active||!$('#liveGoal'))return
    const goal=$('#liveGoal').value.trim(),targets={},pids={},web=$('#liveW').checked
    const planning=$('#liveMode').value,model=planning==='model'
    const discover=planning==='discover'
    const numeric=!!(discover&&setup.scan?.eligible&&$('#liveNumeric')?.checked)
    const openObjective=planning==='open'||numeric
    const adaptive=planning==='adaptive'||openObjective
    const workspace=planning==='workspace'||(discover&&!numeric),objective=adaptive||workspace
    const {path,resume,saved}=setup
    let scope=workspace?$('#liveScope').value.trim():''
    const discovery=setup.scan?.token
    const warn=t=>{$('#liveProblem').textContent=t;$('#liveProblem').scrollIntoView?.({block:'nearest'})}
    if((discovery&&!discover)||(discover&&resume))return warn('Close the dialog and inspect the selected windows again.')
    if(setup.forgetting)return warn('Wait for Forge to finish removing the checkpoint.')
    if(path!==projectPath())return warn('The project changed. Close this dialog and try again.')
    if(resume&&(!workspace||resume!==saved?.id||goal!==saved.goal||scope!==saved.scope))
      return warn('The restored objective changed. Close this dialog and restore it again.')
    if((workspace||discover)&&saved&&(!resume||saved.uncertain))return warn(saved.uncertain?
      'Inspect the earlier action manually. Forget the uncertain checkpoint before starting a new workspace objective.':
      'Restore or forget the interrupted objective before starting another one in this project.')
    for(const slot of ['A','B']){
      const app=setup.targets.find(t=>t.pid===Number($('#live'+slot).value))
      if(app){pids[slot]=app.pid;targets[slot]=app.name}
    }
    if(web&&(!setup.web||!readyWeb()))return warn('Choose an open browser tab first.')
    if(web)targets.W='Browser'
    if(!Object.keys(targets).length||pids.A&&pids.A===pids.B)return warn('Choose at least one target. Use different apps for A and B.')
    if(!goal)return warn(objective?'Describe the outcome you need.':'Enter the actions and what Forge should look for.')
    if(objective&&(goal.length>320||/[\r\n]/.test(goal)))return warn('Use one line of up to 320 characters for the objective.')
    if(workspace||discover){
      if(!adaptiveModel())return warn('Load Bonsai, MLX or built-in GGUF for a workspace objective.')
      if(discover){
        const request={pids,web,plan:goal,path}
        const key=JSON.stringify(request)
        if(!setup.scan)return inspect(setup,request,key,warn)
        if(setup.scan.key!==key)return warn('The selection changed. Inspect the windows again.')
        if(!numeric){
          try{scope=scopeFromScan(setup.scan)}
          catch(e){return warn(e.message)}
        }
      }
      const issue=workspace&&validateScope(scope,targets)
      if(issue)return warn(issue)
    }
    if(adaptive&&(!pids.A||!pids.B||!web||!adaptiveModel()))return warn('Load Bonsai, MLX or built-in GGUF, select Calculator and TextEdit, and include the dashboard tab.')
    if(model&&needsModel())return warn('Load a model or enter exact steps.')
    lastGoal=resume?'':goal;lastPlanning=planning;lastPath=path;lastScope=resume||discover?'':scope
    if(discover)clearDiscovery(setup,false)
    modal.close();setup=null
    let token,started=false
    active={live:true,openObjective,workspace,numeric,cancelled:false}
    if(typeof ForgeActivity!=='undefined')active.clock=ForgeActivity.begin(session?.events.length||0)
    status=model?'Planning the live run…':'Checking targets…'
    render()
    try{
      await rpc('runActivity',{running:true})
      check()
      let plan=goal
      if(model){
        const spec=LivePlan.prepare(goal,targets)
        const response=await chat(spec.input)
        check()
        plan=LivePlan.resolve(spec,response)
      }
      status='Checking windows…';render()
      const request=workspace?await rpc('workspacePrepare',{pids,web,plan:goal,scope,config,path,resume,...(discover?{discovery}:{})}):
        adaptive?await rpc('adaptivePrepare',{pids,web,plan:goal,config,...(openObjective?{open:true}:{}),...(numeric?{discovery,path}:{})}):await rpc('livePrepare',{pids,web,plan})
      token=request.token
      check()
      const privacy=workspace?'Forge captures the selected windows in the foreground for up to 10 minutes per session. The local model receives text and chooses among the listed controls. Forge checks each expected line on screen. The objective allows 12 model decisions and 10 inputs across sessions. Inputs can change data. Stop cannot undo them.<p>Forge keeps a local checkpoint with the objective, rules, action history and target fingerprints until completion or removal. It saves no screenshots. Continuing after an interruption requires a new review.</p>':
        openObjective?'Forge can capture the selected windows for up to 10 minutes and make up to 10 model decisions. The local model receives text only. Forge may press up to 5 distinct buttons on this dashboard, including new ones. Clicks can change site data. Only one verified result may be entered in the blank TextEdit document. Forge must confirm the browser data, Calculator result and TextEdit note to finish. No screenshots are saved. Stop cannot undo completed inputs.':
        adaptive?'This Mac will capture the three selected windows for up to five minutes. The local model receives the objective, available choices, short visible page text and the verified result. No screenshots go to the model. Stop cannot undo completed inputs.':'Forge will capture each listed window locally and act in the foreground for up to two minutes. Earlier changes can remain if stopped.'+
        (plan.includes('$value')?' $value transfers one recognized word to the named field. Review the destination carefully.':'')
      const title=workspace?(resume?'Workspace objective · Review resume':'Workspace objective · Review access'):
        openObjective?'Open objective · Review access':adaptive?'Adaptive · Review allowed actions':'Review '+request.count+' live steps'
      if(!await reviewCard(title,'<pre tabindex="0">'+esc(request.detail)+'</pre>'+privacy,'Run once'))return
      check()
      if((workspace||discover)&&path!==projectPath())throw Error('The project changed. Review the objective again.')
      started=true
      status='Starting the live preview…';render()
      const result=await rpc('liveRun',{token})
      check()
      const seconds=(result.elapsedMS/1000).toFixed(1)
      if(objective){
        if(openObjective){
          const count=result.checks
          active.verified=Number.isInteger(count)&&count>=0&&count<=3?count:null
          if(result.finished!==true||!Number.isInteger(count)||count<3||(numeric&&count!==3))
            throw Error('Objective incomplete. Check the browser, Calculator and TextEdit before trying again.')
        }
        if(!result.finished)throw Error('Objective incomplete. Inspect the selected windows.')
        const replans=result.replans>0?' · '+result.replans+(result.replans===1?' replan':' replans'):''
        if(workspace)summary('Workspace objective completed · '+result.checks+(result.checks===1?' result verified':' results verified'),
          config.model+' · '+result.decisions+' model decisions'+replans+' · '+(result.steps??result.completed)+' inputs'+(result.resumed?' across sessions':'')+'\n'+seconds+' s this session · '+result.frames+' frames · '+result.inspections+' text inspections',false)
        else summary((openObjective?'Open objective':'Adaptive run')+' completed · '+result.checks+' checks · '+result.recoveries+(result.recoveries===1?' recovery':' recoveries'),
          (openObjective?'Browser data, Calculator result and TextEdit note verified.\n':'')+
          config.model+' · '+result.decisions+' model decisions'+replans+' · '+(result.inputs??result.completed)+' inputs · '+seconds+' s\n'+result.frames+' frames · '+result.inspections+' text inspections. Only this summary was saved.',false)
      }else summary('Completed '+result.completed+' live steps · '+result.checks+' visual checks'+(result.recoveries?' · '+result.recoveries+(result.recoveries===1?' recovery':' recoveries'):''),
        result.inputs+' inputs · '+result.frames+' frames in '+seconds+' s · '+result.inspections+' text inspections\n'+(model?config.model:'Local steps')+' · '+Object.keys(targets).join(', ')+'\nOnly this summary was saved. Check the final windows for details.',false)
      lastGoal='';lastPlanning='';lastScope=''
    }catch(e){
      const note=active?.cancelled?'Stopped. Check for partial changes.':e.message||String(e)
      if(started){
        const progress=openObjective&&Number.isInteger(active?.verified)?'\nLast reported verification · '+active.verified+' of 3 results.':''
        summary(workspace?'Workspace objective stopped':openObjective?'Open objective stopped':'Live run stopped',
          note+progress+(workspace?'\nOpen Continuous computer use to check for a saved objective.':''),true)
      }
      else if(!active?.cancelled){
        active=null;approval=null;status='';render()
        if(path!==projectPath()){toast(note);return}
        if(resume)await open()
        else await open(goal,{pids,web,model,adaptive,openObjective,workspace,scope,discover})
        if($('#liveProblem'))$('#liveProblem').textContent=note
        else toast(note)
      }
    }finally{
      if(discovery&&!token)discard(discovery)
      if(token)await rpc('liveDismiss',{token}).catch(()=>{})
      await rpc('runActivity',{running:false}).catch(()=>{})
      if(objective&&resident(config?.kind))await refreshRuntime().catch(()=>{})
      active=null;approval=null;status='';render()
    }
  }
  function summary(text,detail,fail){
    if(!session)session={id:id(),title:'Live computer use',path:project?.path||'',events:[],mode}
    sessions=[session,...sessions.filter(s=>s!==session)]
    session.events.push({type:'tool',kind:'live',text,detail,fail})
    active.clock?.finish(session.events,active)
    delete active.clock
    save()
  }
  return {open,start}
})()
window.liveProgress=(slot,index,total)=>{
  if(!active?.live||active.cancelled)return
  if(active.openObjective&&Number.isInteger(index)&&index>=0&&index<=3)active.verified=index
  status=active.workspace?'Workspace · '+slot+' · '+index+(index===1?' result verified':' results verified'):
    active.numeric?'Open objective · '+slot+' · '+index+' of 3 results verified':
    active.openObjective?'Open objective · '+slot+' · '+index+(index===1?' check':' checks'):
    total===0?'Adaptive · '+slot+' · '+index+' of 3 results checked':'Live · '+slot+' · Step '+index+' of '+total
  render()
}
window.stopLive=()=>{if(active?.live&&!active.cancelled)send().catch(error)}
