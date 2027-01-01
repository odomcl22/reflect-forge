'use strict'
// Feature recovery is a separate action. Restoring a conversation never
// dispatches a model request, grants project access or runs project code.
const ForgeRecovery=(()=>{
  function original(item,cp){
    const i=cp?.start,user=item?.events?.[i]
    return !!cp?.feature&&!!cp.featureRoot&&cp.featureRoot===item?.rootID&&
      Number.isSafeInteger(i)&&i>=0&&i===item.events.findLastIndex(e=>e.type==='user')&&
      user?.type==='user'&&typeof user.text==='string'&&/^\/feature\s+\S/i.test(user.text)&&
      !user.files?.length&&!item.events.slice(i+1).some(e=>e.type==='guidance')
  }
  function receipts(item,cp){
    const rows=item.events.slice(cp.start+1).filter(e=>e.editPath)
    const {plan,inputs,phase}=cp.recovery
    if(!['applied','final'].includes(phase))return !rows.length
    const ids=rows.map(e=>e.id)
    return rows.length===2&&new Set(ids).size===2&&rows.every((e,i)=>
      e.type==='tool'&&e.kind==='propose'&&e.verified===true&&!e.undone&&!!e.id&&
      e.editPath===(i?plan.test:plan.source)&&e.digest===inputs[e.editPath]&&
      Array.isArray(e.taskIDs)&&e.taskIDs.length===2&&e.taskIDs.every((id,j)=>id===ids[j]))
  }
  async function checkpoint(phase){
    check()
    const cp=session?.checkpoint
    if(!cp?.feature||!active.feature||!sameRunProject()||!project?.rootID||
       session.rootID!==project.rootID||ProjectUI.blocked())throw Error('Reopen the original project with editing and tests enabled.')
    cp.featureRoot=project.rootID
    const recovery=ForgeInterruption.capture(phase)
    if(!receipts(session,{...cp,recovery}))throw Error('Check both saved edits before continuing.')
    if(phase.phase==='applied'){
      if(cp.inFlight&&cp.inFlight!=='propose')throw Error('A previous action is still pending.')
      cp.stats.paths=[phase.plan.source,phase.plan.test]
      delete cp.inFlight
    }
    cp.recovery=recovery
    await persistCheckpoint()
  }
  function paused(item,cp,reason=''){
    const info=ForgeInterruption.describe(cp)
    const row={type:'run',paused:true,stats:cp.stats,retry:null,text:reason||info.text}
    if(cp.inFlight){row.text=uncertainRunAction(cp.inFlight);return row}
    if(cp.declined||!cp.recovery)return row
    if(!info.action&&!info.complete)return row
    if(!original(item,cp)||!receipts(item,cp)){
      row.text='The request or its saved edits changed. Inspect the project before starting a new task.'
      return row
    }
    if(info.complete)return {...row,text:'Saved feature verified',paused:false}
    if(cp.checked){
      row.text=reason||'The final command returned. Inspect the saved test output before retrying.'
      return row
    }
    row.text=(reason?reason+' ':'')+info.text
    // The event owns the paused timing, not the retry payload.
    const {work,...payload}=cp
    row.featureRetry=payload
    return row
  }
  function control(e){
    const cp=e.featureRetry
    if(!cp||!original(session,cp))return ''
    const {action}=ForgeInterruption.describe(cp)
    if(!action||!receipts(session,cp))return ''
    return '<div class="actions">'+btn('recoverFeature','refresh',action==='verify'?'Verify saved files':'Review request','primary')+'</div>'
  }
  async function request(){
    const item=session,root=project,event=item?.events.at(-1),cp=event?.featureRetry
    if(active||approval||busySetup||!event?.paused||!cp||item.checkpoint)return
    if(!root||!original(item,cp)||!sameRunProject()||root.rootID!==cp.featureRoot||ProjectMemory.missing())
      throw Error('Reopen the original project and conversation.')
    if(mode!=='Agent')throw Error('Select Agent mode before recovering this task.')
    if(!control(event))throw Error('This feature is no longer available for recovery.')
    if(needsModel()){models();connection('Load the original model, then return to this task.');return}
    if(input.value||attached.length)throw Error('Keep or clear your current draft before recovering this task.')
    if(sessions.some(s=>s.queuedChat)||item.reviewChat||ProjectMemory.busy()||ForgeComputer.busy()||ForgeComputer.quick())
      throw Error('Finish other work and review any pending drafts first.')
    const user=item.events[cp.start],text=user.text,route=runModelIdentity()?.route
    const run={cancelled:false,feature:true,resumed:true,clock:ForgeActivity.begin(item.events.length)}
    const wasCurrent=()=>item===session&&root===project&&active===run&&sameRunProject()&&
      root.rootID===cp.featureRoot&&item.events.at(-1)===event&&event.featureRetry===cp&&
      original(item,cp)&&item.events[cp.start]===user&&user.text===text&&receipts(item,cp)
    let marker,attempted=false,activity=false,output,result,problem
    active=run
    status='Checking saved files…'
    render()
    try{
      await rpc('runActivity',{running:true})
      activity=true
      result=await ForgeInterruption.resume(cp,{
        userInitiated:true,
        check(){
          check()
          if(run.steering||input.value||attached.length)throw Error('The draft changed. Review it first.')
        },
        current:()=>({
          sameProject:wasCurrent()&&!ProjectMemory.missing()&&!ProjectMemory.busy()&&item.checkpoint===marker,
          model:!needsModel()&&route===runModelIdentity()?.route?runModelIdentity():null,
          allowed:mode==='Agent'&&!ProjectUI.blocked()
        }),
        async read(path){
          // The native digest tool reads the full file without returning its contents.
          const digest=cp.recovery.inputs[path]
          const r=await tool('verifyEdit',{path,digest})
          return r?.matches===true?{path,digest}:null
        },
        async absent(path){
          const parts=path.split('/'),name=parts.pop().toLowerCase()
          const listing=await tool('list',{path:parts.join('/')||'.'})
          return listing?.truncated===false&&Array.isArray(listing.entries)&&!listing.entries.some(e=>e.name.toLowerCase()===name)
        },
        approve:({command,source,test,added})=>reviewCard('Verify saved files?',
          'Only run checks in a trusted project. Forge runs the tests in a temporary copy with restricted writes and network access. No edits will be applied.<pre>'+
          esc([command,source,test,added].join('\n'))+'</pre>','Run checks'),
        async run(args,guard){
          status='Verifying saved files…'
          render()
          // A distinct marker is persisted before the one allowed native command.
          // A crash here retires the earlier button without inferring an outcome.
          marker=item.checkpoint={version:1,start:cp.start,node:null,feature:true,mode:'Agent',
            model:cp.model,stats:{calls:0,actions:1,pending:[],paths:[]}}
          await beginRunAction('run')
          guard()
          if(marker.inFlight!=='run')throw Error('Cannot confirm the saved test request.')
          attempted=true
          output=await tool('run',args,false)
          return output
        }
      })
      if(!wasCurrent()||input.value||attached.length||run.steering||run.cancelled)throw Error('The current task changed.')
    }catch(e){problem=e}
    try{
      if(attempted||run.declined||result||marker){
        delete event.featureRetry
        event.text='Interrupted feature'
        event.paused=false
        if(attempted){
          const detail=cp.recovery.command+'\n'+(output?.output||problem?.message||'No result')+
            (Number.isInteger(output?.exitCode)?'\nExit '+output.exitCode:'')
          item.events.push({type:'tool',kind:'verification',text:'Verify saved files',detail:compact(detail),
            exitCode:output?.exitCode,automatic:false,fail:!!problem})
        }
        if(problem)item.events.push({type:'info',text:problem.message,incomplete:true})
        else if(result.action==='draft'){
          mode='Agent'
          draft(text)
          item.events.push({type:'info',text:'Request restored to the composer. Review it before sending.'})
        }else{
          item.events.push({type:'assistant',agent:'Project checks',model:'',text:'Verified the saved files. All '+result.passed+
            ' tests passed, including `'+result.added+'`. No edits were repeated.'})
        }
        if(marker&&item.checkpoint===marker)delete item.checkpoint
      }else if(problem)toast(problem.message)
      run.clock.finish(item.events,run)
      await save(true)
    }finally{
      if(activity)await rpc('runActivity',{running:false}).catch(error)
      if(active===run){
        ForgeBackground.finish(run)
        active=null;approval=null;status=''
        render()
      }
    }
  }
  return {checkpoint,paused,control,request}
})()
