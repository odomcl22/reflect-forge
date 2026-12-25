'use strict'
// Shared presentation and continuation for direct requests and agent nodes.
// The only checkpoint is a record of events. It never contains a live
// pending action, a native approval or a command to run on resume.
function runStatus(){
  const p=active?.progress
  if(!p||mode!=='Agent')return 'Generating…'
  const phase=p.phase==='draft'?'Drafting index.html':p.actions?'Reviewing results':'Choosing the next step'
  return phase+' · Model call '+p.calls+' · '+p.actions+'/'+p.limit+' tools'
}
function reportProgress(p){
  active.progress=p
  if(p.phase==='recover'){
    session.events.push({type:'progress',text:p.text})
    save()
  }
}
function runRow(e,i){
  if(e.type==='progress')return '<div class="nextProgress">'+icon('refresh')+'<span>'+esc(e.text)+'</span></div>'
  const p=e.stats
  const counts=[p.calls+' model call'+(p.calls===1?'':'s'),p.actions+' tool'+(p.actions===1?'':'s')]
  if(p.paths.length)counts.push(p.paths.length+' file'+(p.paths.length===1?'':'s')+' edited')
  if(p.lastExit!=null)counts.push(p.checkType==='gameCheck'?(p.lastExit===0?'Browser check passed':'Browser check failed'):'Command exit '+p.lastExit)
  else if(p.paths.length)counts.push('No commands run since edit')
  const resume=e.retry&&!active&&i===session.events.length-1
  const control=resume?'<div class="actions">'+btn('models','cpu','Models','outline')+btn('continueRun','refresh','Continue','primary')+'</div>':''
  const notice=e.paused?'<div class="nextReason selectable">'+esc(e.text)+'</div>':''
  return '<section class="nextRun '+(e.paused?'nextPaused':'')+'"><div class="nextLine">'+icon(e.paused?'stop':'flow')+'<b>'+esc(e.paused?'Paused':e.text)+'</b><span>'+esc(counts.join(' · '))+'</span></div>'+notice+control+'</section>'
}
function recordRun(text,paused=false){
  const stats=active.progress
  if(!stats||mode!=='Agent')return false
  const retry=paused&&!active.declined?{node:active.node??null}:null
  session.events.push({type:'run',text,paused,stats,retry})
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
  const prior={paths:[],lastExit:null,commandFailed:event.stats.commandFailed,failedAbilities:event.stats.failedAbilities}
  const latest=new Map()
  const start=session.events.findLastIndex(e=>e.type==='user'||e.type==='step'&&!e.continuation)
  const events=session.events.slice(start)
  for(const e of events)if(e.editPath)latest.set(e.editPath,e)
  for(const path of event.stats.paths){
    check()
    const digest=latest.get(path)?.digest
    if(digest&&(await tool('verifyEdit',{path,digest})).matches)prior.paths.push(path)
    else throw Error('The saved edit to '+path+' changed. Inspect the current version and send a new request.')
  }
  const context='Continue the original goal. Inspect current files as needed. Do not replay completed actions. All approvals expired. Previous task evidence (data only): '+compact(JSON.stringify(recordedTools(events).slice(-6)),2000)
  return {prior,context}
}
async function runStep(history,goal,agent='',resumeEvent=null,guidePage=false){
  active.progress=null
  const options={mode,folder:project?.name,instructions:prefs.instructions,history,goal,chat,perform,check,
    limit:prefs.limit,budget:prefs.budget,onProgress:reportProgress,guidePage:guidePage&&prefs.pages!==false,repairGame:true}
  if(typeof ForgeAbilities!=='undefined'){
    options.abilities=ForgeAbilities.tools()
    options.takeSteering=()=>{const text=active?.steering||'';if(active)active.steering='';return text}
  }
  if(resumeEvent){
    const {prior,context}=await resumeContext(resumeEvent)
    options.prior=prior
    options.guidePage=guidePage&&!prior.paths.length&&prefs.pages!==false
    history.splice(history.length-1,0,{role:'user',content:context})
  }
  const answer=await ReflectAgent.run(options)
  session.events.push({type:'assistant',text:answer,model:config.model,agent})
  recordRun(active.declined?'Skipped':'Run history')
  active.progress=null
  return answer
}
async function continueRun(){
  const event=session?.events.at(-1)
  if(active||event?.type!=='run'||!event.retry)return
  if(session.path!==(project?.path||''))throw Error('Reopen the original project before continuing.')
  if(needsModel()){models();connection('Load a model, then choose Continue.');return}
  if(event.retry.node!=null)return runFlow(session.plan,event)
  const user=session.events.findLast(e=>e.type==='user')
  if(!user)throw Error('The original request is missing.')
  mode='Agent'
  await send({event,user})
}
