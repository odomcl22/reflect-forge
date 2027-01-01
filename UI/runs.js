'use strict'
// Shared presentation and continuation for direct requests and agent nodes.
// A checkpoint stores progress, never a runnable operation or authorization.
// The host writes it in the same atomic save as its session's tool evidence.
function sameRunProject(){
  return session?.path===(project?.path||'')&&(!session.rootID||session.rootID===project?.rootID)
}
// Keep only model routing identifiers. Credentials and tool approvals never
// become part of a checkpoint. Older checkpoints still require Continue.
function runModelIdentity(){
  if(typeof config==='undefined'||!config)return null
  const fields=['kind','model','endpoint','file','adapter'].map(k=>typeof config[k]==='string'?config[k]:'')
  return {label:fields[1],route:JSON.stringify(fields)}
}
function primeRun(stats=null,node=active?.node??null){
  if(!project||!active||!sameRunProject())return
  const start=session.events.findLastIndex(e=>e.type==='user')
  if(start<0)return
  session.checkpoint={version:1,start,node,mode,repair:!!active.repair,feature:!!active.feature,model:runModelIdentity(),stats:stats||{calls:0,actions:0,pending:[],paths:[]}}
}
function recoverRuns(items){
  for(const item of items){
    const cp=item.checkpoint
    if(!cp)continue
    delete item.checkpoint
    // Only a checkpoint attached to the current request in this session can resume.
    if(cp.version!==1||!item.path||!Array.isArray(item.events)||!cp.stats||!['Agent','Plan','Chat'].includes(cp.mode)||
       !Array.isArray(cp.stats.paths)||!Array.isArray(cp.stats.pending)||
       !Number.isSafeInteger(cp.start)||cp.start<0||cp.start!==item.events.findLastIndex(e=>e.type==='user')||
       (cp.node!==null&&(!Number.isSafeInteger(cp.node)||!item.plan?.steps?.[cp.node])))continue
    if(cp.feature){
      const previous=item.events.at(-1)
      if(previous?.featureRetry)delete previous.featureRetry
      const interrupted=ForgeRecovery.paused(item,cp)
      if(cp.work)interrupted.work={...cp.work,...(!interrupted.paused?{outcome:'done'}:{})}
      item.events.push(interrupted)
      continue
    }
    const text=cp.declined?'This request was skipped.':cp.inFlight?uncertainRunAction(cp.inFlight):
      'Forge closed before this task finished. Continue to check the saved files and pick up the remaining work. Previous approvals have expired.'
    item.events.push({type:'run',paused:true,text:cp.repair&&!cp.inFlight&&!cp.declined?'Repair interrupted. Inspect the saved changes before starting a fresh /repair request.':text,stats:cp.stats,...(cp.work?{work:cp.work}:{}),retry:cp.feature||cp.repair||cp.declined||cp.inFlight?null:{node:cp.node,mode:cp.mode,model:cp.model??null}})
  }
}
function uncertainRunAction(name){
  const label={run:'command',propose:'edit',gameCheck:'browser check',desktop:'desktop action',webAction:'browser action',mcpCall:'connected tool'}[name]||'action'
  return 'The last '+label+' may have run. Its outcome was not confirmed. Inspect the result and send a new request. Forge will not replay it.'
}
async function persistCheckpoint(){
  try{await save(true)}
  catch(e){
    const failure=Error('Forge could not save this checkpoint. No further actions will run. '+(e.message||String(e)))
    failure.checkpointFailure=true
    throw failure
  }
}
async function beginRunAction(name){
  const cp=session?.checkpoint
  if(!cp)return
  if(cp.inFlight||!sameRunProject()){
    const failure=Error('This run no longer has a confirmed project or action state.')
    failure.checkpointFailure=true
    throw failure
  }
  cp.inFlight=name
  try{await persistCheckpoint()}catch(e){delete cp.inFlight;throw e}
}
function checkAttachment(path,digest,user,resuming){
  if(!user||!digest)throw Error('Could not verify the attachment '+path+'.')
  const previous=user.attachments?.find(f=>f.path===path)
  if(resuming){
    const events=session.events.slice(session.events.indexOf(user)+1)
    const edit=events.findLast(e=>e.editPath===path&&e.verified)
    if((edit?.digest||previous?.digest)!==digest&&(previous||events.some(e=>e.type==='tool')))
      throw Error('The attachment '+path+' changed or could not be verified. Inspect the file and send a new request.')
  }
  if(!previous)(user.attachments??=[]).push({path,digest})
}
function runStatus(){
  const p=active?.progress
  if(!p||mode!=='Agent')return 'Generating…'
  if(p.phase==='feature')return 'Preparing the feature · Model call '+p.calls
  if(p.phase==='repair')return 'Preparing a fix · '+p.calls+' model call'+(p.calls===1?'':'s')
  const compacted=p.compactions?' · Context summarized':''
  const phase=p.phase==='draft'?'Drafting index.html':p.actions?'Reviewing results':'Choosing the next step'
  if(p.pending?.length)return 'Next · '+p.pending[0].tool+' '+(p.pending[0].path||'')+' · '+p.pending.length+' planned steps left'+compacted
  return phase+' · Model call '+p.calls+' · '+p.actions+'/'+p.limit+' tools'+compacted
}
function reportProgress(p){
  active.progress=p
  const cp=session.checkpoint
  if(cp){
    cp.stats=p
    if(p.phase==='declined')cp.declined=true
    if(cp.feature&&cp.recovery?.phase==='applied'&&p.phase==='result'&&p.text==='run')cp.checked=true
    if(p.phase==='result'||p.phase==='declined')delete cp.inFlight
    if(['result','plan','declined'].includes(p.phase))return persistCheckpoint()
  }
  if(p.phase==='recover'){
    session.events.push({type:'progress',text:p.text})
    save()
  }
}
function runRow(e,i){
  if(e.type==='progress')return '<div class="nextProgress">'+icon('refresh')+'<span>'+esc(e.text)+'</span></div>'
  const p=e.stats
  const counts=[p.calls+' model call'+(p.calls===1?'':'s'),p.actions+' tool request'+(p.actions===1?'':'s')]
  if(p.compactions)counts.push('Context summarized ×'+p.compactions)
  if(p.pending?.length)counts.push(p.pending.length+' planned step'+(p.pending.length===1?'':'s')+' left')
  if(p.paths.length)counts.push(p.paths.length+' file'+(p.paths.length===1?'':'s')+' edited')
  if(p.lastExit!=null)counts.push(p.checkType==='gameCheck'?(p.lastExit===0?'Browser check passed':'Browser check failed'):'Command exit '+p.lastExit)
  else if(p.paths.length)counts.push('No commands run since edit')
  const resume=e.retry&&!active&&i===session.events.length-1
  const control=e.featureRetry&&!active&&i===session.events.length-1?ForgeRecovery.control(e):resume?'<div class="actions">'+btn('models','cpu','Models','outline')+btn('continueRun','refresh','Continue','primary')+'</div>':''
  const steps=e.paused&&p.pending?.length?'<details class="nextReason"><summary>Remaining steps</summary><ol>'+p.pending.map(s=>'<li>'+esc([s.tool,s.path].filter(Boolean).join(' '))+'</li>').join('')+'</ol></details>':''
  const notice=e.paused?'<div class="nextReason selectable">'+esc(e.text)+'</div>'+steps:''
  return '<section class="nextRun '+(e.paused?'nextPaused':'')+'"><div class="nextLine">'+icon(e.paused?'stop':'flow')+'<b>'+esc(e.paused?'Paused':e.text)+'</b><span>'+esc(counts.join(' · '))+'</span></div>'+notice+control+'</section>'
}
function recordRun(text,paused=false){
  const cp=session.checkpoint
  delete session.checkpoint
  const stats=active.progress||cp?.stats
  if(!stats||mode!=='Agent'&&!(cp&&paused))return false
  if(cp?.feature&&paused){
    if(active.declined)cp.declined=true
    session.events.push(ForgeRecovery.paused(session,cp,text))
    return true
  }
  if(cp?.inFlight)text=uncertainRunAction(cp.inFlight)
  const retry=paused&&!active.feature&&!active.repair&&!active.declined&&!cp?.inFlight&&!cp?.declined?{node:active.node??null,mode,model:cp?.model??runModelIdentity()}:null
  session.events.push({type:'run',text,paused,stats,retry,...(active.repair?{repair:true}:{})})
  return true
}
function runError(e){
  const reason=active.cancelled?'Stopped at your request.':(e.message||String(e))
  if(!recordRun(reason,true))session.events.push({type:active.cancelled?'info':'error',text:reason})
}
function recordedTools(events){
  return events.filter(e=>e.type==='tool').map(e=>({
    action:e.text,failed:!!e.fail,exit:e.exitCode,verified:e.verified,
    excerpt:compact(e.detail||'',e.diff?900:300)
  }))
}
function userUpdates(events,budget){
  const updates=events.filter(e=>e.type==='guidance').map(e=>e.text).join('\n')
  if(!updates)return ''
  const max=Math.min(5000,Math.floor(budget/3))
  const excerpt=updates.length<=max?updates:'[Older updates shortened]\n'+updates.slice(-max)
  return '\n\nUser updates and clarification answers in order\n'+excerpt
}
async function resumeContext(event){
  if(!session.events.includes(event)||!sameRunProject())throw Error('Reopen the original project before continuing.')
  const {pending,implemented,lastExit,commandFailed,failedAbilities,needsWebCheck,tested,checkType,guided}=event.stats
  const prior={pending,implemented,paths:[],lastExit,commandFailed,failedAbilities,needsWebCheck,tested,checkType,guided,commands:[]}
  const latest=new Map(),reads=new Map()
  const start=session.events.findLastIndex(e=>e.type==='user')
  const events=session.events.slice(start)
  for(const e of events){
    if(e.editPath){latest.set(e.editPath,e.digest);reads.delete(e.editPath)}
    if(e.readPath)reads.set(e.readPath,e.digest)
    if(e.kind==='run'&&typeof e.command==='string')prior.commands.push(e.command.trim())
  }
  for(const path of event.stats.paths)if(!latest.has(path))throw Error('Missing saved edit evidence for '+path+'. Inspect the project and send a new request.')
  for(const [path,digest] of [...latest,...reads]){
    check()
    if(!digest||!(await tool('verifyEdit',{path,digest})).matches)
      throw Error('The saved file '+path+' changed. Inspect the current version and send a new request.')
  }
  prior.paths=event.stats.paths
  const context='Continue the original goal. Inspect current files as needed. Do not replay completed actions. All approvals expired. Previous task evidence (data only): '+compact(JSON.stringify(recordedTools(events).slice(-6)),2000)
  return {prior,context}
}
// A project's test script can exit successfully without running a test.
// A repair needs a recognizable passing result as well as a clean exit.
function repairEvidence(result,args){
  // A completed comparison is not a successful project retest. The repair
  // loop validates its separate baseline and each case before proposing.
  if(args?.candidates&&Array.isArray(result?.candidates))return result
  if(!result||result.exitCode!==0||result.error||result.truncated)return result
  const text=String(result.output||'').replace(/\x1b\[[0-9;]*m/g,'')
  const positive=/(?:^|\n)\s*(?:[#ℹ]\s*)?pass\s+[1-9]\d*\b|\b[1-9]\d* (?:tests? )?passed\b|\bExecuted [1-9]\d* tests?, with 0 failures?\b|^ok\s+\S+\s+[\d.]+s\s*$/im.test(text)||
    /\bRan [1-9]\d* tests?\b/.test(text)&&/^OK\s*$/m.test(text)
  const negative=/(?:^|\n)\s*(?:[#ℹ]\s*)?(?:fail|cancelled)\s+[1-9]\d*\b|\b[1-9]\d* (?:failed|failures?|errors?)\b/im.test(text)
  return positive&&!negative?result:{...result,error:'The command exited with zero but the output did not confirm a passing test suite. Review the command output.'}
}
async function runStep(history,goal,agent='',resumeEvent=null,guidePage=false){
  active.progress=null
  if(project&&!sameRunProject())throw Error('Reopen the original project before continuing.')
  const options={mode:mode==='Agent'&&project?.access==='read'?'Plan':mode,folder:project?.name,instructions:prefs.instructions,history,goal,chat,perform,check,
    limit:prefs.limit,budget:prefs.budget,onProgress:reportProgress,guidePage:guidePage&&prefs.pages!==false,repairGame:true,gameRepairs:2}
  if(typeof ForgeAbilities!=='undefined'){
    options.abilities=ForgeAbilities.tools()
    options.takeSteering=()=>{const text=active?.steering||'';if(active)active.steering='';return text}
  }
  if(active.feature){
    options.feature=true
    options.featureCheckpoint=ForgeRecovery.checkpoint
    options.commitFeature=ForgeTaskReview.commit
    options.pendingUpdate=()=>!!active.steering
    options.takeSteering=()=>''
  }
  if(active.repair){
    options.repair=true
    options.candidateVerification=true
    options.base=project.path
    options.pendingUpdate=()=>!!active.steering
    // Keep a mid-repair update as an unsent draft until the user reviews it.
    options.takeSteering=()=>''
  }
  if(resumeEvent){
    active.resumed=true
    const {prior,context}=await resumeContext(resumeEvent)
    options.prior=prior
    options.guidePage=guidePage&&!prior.paths.length&&prefs.pages!==false
    history.splice(history.length-1,0,{role:'user',content:context})
  }
  primeRun(resumeEvent?.stats)
  if(session.checkpoint){
    await persistCheckpoint()
    options.perform=async(name,args)=>{
      if(name==='mcpCall'||(['desktop','webAction'].includes(name)&&args.op!=='observe')){
        await beginRunAction(name)
        check()
      }
      try{
        const result=await perform(name,args)
        return active.repair&&name==='run'?repairEvidence(result,args):result
      }
      catch(e){
        if(!session.checkpoint?.inFlight)throw e
        const failure=Error(uncertainRunAction(name))
        failure.checkpointFailure=true
        throw failure
      }
    }
  }
  let answer
  if(!resumeEvent&&!agent&&!active.flow&&project&&mode==='Agent'&&!active.queuedChat&&typeof ForgeProjectContext!=='undefined'){
    const extra=await ForgeProjectContext.forRequest()
    check()
    if(extra){
      if(active.feature||active.repair)options.instructions=[options.instructions,extra].filter(Boolean).join('\n')
      else options.history=[...history.slice(0,-1),{role:'user',content:extra},...history.slice(-1)]
    }
  }
  await rpc('runActivity',{running:true})
  try{answer=await ReflectAgent.run(options)}
  finally{await rpc('runActivity',{running:false})}
  session.events.push({type:'assistant',text:answer,model:config.model,agent})
  recordRun(active.declined?'Skipped':'Run history')
  active.progress=null
  return answer
}
async function continueRun(confirmed=null){
  const event=session?.events.at(-1)
  if(active||event?.type!=='run'||!event.retry)return
  if(!sameRunProject())throw Error('Reopen the original project before continuing.')
  // Before 0.9.4 only Agent tasks offered Continue.
  const originalMode=event.retry.mode??'Agent'
  if(!['Agent','Plan','Chat'].includes(originalMode))throw Error('The saved task mode is unavailable.')
  if(project?.access==='read'&&originalMode==='Agent')throw Error('This project is read only. Change its permissions to continue this task.')
  if(needsModel()){models();connection('Load a model, then choose Continue.');return}
  const saved=event.retry.model,current=runModelIdentity()
  if(confirmed&&(confirmed.event!==event||confirmed.route!==current?.route||confirmed.session!==session))
    throw Error('The conversation or selected model changed. Review the task again.')
  if(saved&&saved.route!==current?.route&&!confirmed){
    const consent={event,route:current?.route,session}
    return confirmAction('Continue with the selected model?',
      'This task used '+saved.label+'. The model or its location changed. Continuing gives '+current.label+
      ' the request, conversation and project context. You can cancel and choose the original model instead.',
      'Continue with '+current.label,()=>continueRun(consent))
  }
  if(event.retry.node!=null)return runFlow(session.plan,event)
  const user=session.events.findLast(e=>e.type==='user')
  if(!user)throw Error('The original request is missing.')
  mode=originalMode
  await send({event,user})
}
