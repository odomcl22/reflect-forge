// One native preflight and one durable history group for each tested task.
// Permissions remain with the open workspace, never with a saved transcript.
const ForgeTaskReview=(()=>{
  function verified(batch,ids,paths,applying){
    return batch?.verified===true&&Array.isArray(batch.results)&&batch.results.length===ids.length&&
      batch.results.every((row,i)=>row?.verified===true&&row.applied===applying&&row.id===ids[i]&&
        row.path===paths[i]&&typeof row.digest==='string'&&(!applying||row.digest.length>0))
  }
  async function commit({edits,plan,baseline,added,command,inputs,guard}){
    if(!project||!active?.feature||mode!=='Agent'||ProjectUI.blocked()||!sameRunProject())
      throw Error('Reopen this task with write and command access.')
    const paths=[plan?.source,plan?.test]
    if(!Array.isArray(edits)||edits.length!==2||new Set(paths).size!==2||
       !paths.every((path,i)=>typeof path==='string'&&path&&edits[i]?.path===path))
      throw Error('The task needs two distinct reviewed files.')
    const pending=[],previews=new Set(),owner=session,root=project,run=active
    const visible=()=>owner===session&&root===project&&sameRunProject()
    const current=()=>{
      guard();check()
      if(!visible()||active!==run||!run.feature||mode!=='Agent'||ProjectUI.blocked())
        throw Error('The active project or its permissions changed.')
    }
    let sent=false
    try{
      for(const edit of edits){
        current()
        const item=await tool('propose',{...edit,repairInputs:{...inputs}})
        if(typeof item?.id!=='string'||!item.id)throw Error('Unconfirmed change preview.')
        previews.add(item.id)
        if(item.path!==edit.path||typeof item.diff!=='string')throw Error('Unconfirmed change preview.')
        pending.push(item)
      }
      current()
      const ids=pending.map(item=>item.id)
      if(new Set(ids).size!==edits.length)throw Error('Duplicate edit identity.')
      const auto=!active.resumed&&ProjectUI.automatic('propose')
      const body='<p class="help">'+(baseline.length+1)+' passing tests in a temporary copy, including the new test. Forge will verify the saved files after applying both changes.</p>'+
        pending.map((p,i)=>'<details '+(i?'':'open')+'><summary>'+esc(p.path)+' · +'+p.added+' −'+p.removed+'</summary>'+diff(p.diff)+'</details>').join('')+
        '<p class="help">Undo task covers these two files. Files changed outside Forge are left for review.</p>'
      if(!auto&&!await reviewCard('Review task · 2 files',body,'Apply both files'))throw Error('Task declined. Neither file was changed.')
      current()
      await beginRunAction('propose')
      current()
      if(auto&&(run.resumed||!ProjectUI.automatic('propose')))throw Error('Automatic edit access expired. Review both files again.')
      sent=true
      const batch=await tool('apply',{ids},auto)
      if(!verified(batch,ids,paths,true))throw Error('Unconfirmed task. Inspect both files before continuing.')
      const rows=batch.results
      for(let i=0;i<rows.length;i++){
        const p=pending[i],row=rows[i]
        if(visible())trackEdit(p)
        owner.events.push({type:'tool',kind:'propose',automatic:auto,text:'Edited '+row.path,detail:compact(p.diff),
          verified:true,digest:row.digest,diff:true,editPath:row.path,id:p.id,taskIDs:[...ids]})
      }
      if(!visible()||active!==run)throw Error('Both files were saved. Reopen the original task to verify them.')
      if(batch.undoWarning)toast(batch.undoWarning)
      if(focusPanel==='changes')panel('changes')
      return {...inputs,...Object.fromEntries(rows.map(r=>[r.path,r.digest]))}
    }catch(e){
      if(sent){
        owner.events.push({type:'error',text:e.message||'Task application interrupted. Check the project.'})
        save()
      }
      throw e
    }finally{
      for(const id of previews)if(project===root)await tool('discard',{id}).catch(()=>{})
      if(visible()&&active===run){status='';render()}
    }
  }
  function undo(event){
    const ids=Array.isArray(event?.taskIDs)&&event.taskIDs.length===2?[...event.taskIDs]:[]
    const owner=session,root=project,grants=undoable
    const group=ids.map(key=>owner?.events.find(e=>e.id===key))
    const paths=group.map(e=>e?.editPath)
    const visible=()=>root&&project===root&&session===owner&&sameRunProject()
    const valid=()=>visible()&&!active&&!ProjectUI.readonly()&&grants===undoable&&group.includes(event)&&
      ids.length===2&&new Set(ids).size===2&&new Set(paths).size===2&&group.every((e,i)=>
        e?.verified===true&&!e.undone&&e.type==='tool'&&e.kind==='propose'&&e.id===ids[i]&&
        typeof e.id==='string'&&e.id&&grants.has(e.id)&&e.editPath&&e.editPath===paths[i]&&owner.events.includes(e)&&
        Array.isArray(e.taskIDs)&&e.taskIDs.length===ids.length&&e.taskIDs.every((id,i)=>id===ids[i]))
    if(!valid())return toast('This task can no longer be restored as a group. Review its files.')
    confirmAction('Undo this task?',group.map(e=>e.editPath).join(' · ')+'. Forge will check both files first. If either changed, Undo stops.','Undo both files',async()=>{
      if(!valid())throw Error('The task changed. Review both files.')
      const result=await tool('undo',{ids})
      if(!verified(result,ids,paths,false))throw Error('Unable to verify the whole restore.')
      for(const e of group){
        grants.delete(e.id)
        e.text='Undone · '+e.text
        e.undone=true
      }
      if(result.undoWarning)toast(result.undoWarning)
      await save(true)
      if(!visible())return
      render(false)
      if(focusPanel==='changes')panel('changes')
      if(focusPanel==='file')hideDrawer()
    })
  }
  return {commit,undo}
})()
