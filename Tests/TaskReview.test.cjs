'use strict'
const assert=require('node:assert/strict')
const vm=require('node:vm'),fs=require('node:fs'),path=require('node:path')
const filename=path.join(__dirname,path.basename(__dirname)==='draft'?'taskReview.js':'../UI/taskReview.js')
const code=new vm.Script(fs.readFileSync(filename,'utf8')+'\nthis.api=ForgeTaskReview',{filename})
const plain=value=>JSON.parse(JSON.stringify(value))
const ids=['first','second'],paths=['cost.py','test_forge_cost.py']
function fixture(options={}){
  const calls=[],cards=[],saves=[],alerts=[]
  const current={path:'/project',rootID:'one',events:[]}
  const root={path:current.path,rootID:'one',access:'review',commands:'access'}
  const args={
    plan:{source:paths[0],test:paths[1],append:'\nnew',testText:'tests'},
    edits:[{path:paths[0],expected:'start',find:'start',replace:'start\nnew'},
           {path:paths[1],createOnly:true,content:'tests'}],
    inputs:{[paths[0]]:'old'},baseline:['first','second'],guard(){if(options.stale)throw Error('Stale request')}
  }
  const state={
    active:{feature:true},project:root,session:current,mode:'Agent',focusPanel:'',status:'Preview',undoable:new Set(),
    sameRunProject:()=>state.project?.rootID===state.session.rootID,
    check(){if(!state.active||state.active.cancelled)throw Error('Stopped.')},
    ProjectUI:{
      blocked:()=>state.project.access==='read'||state.project.commands==='block',
      readonly:()=>state.project.access==='read',
      automatic:kind=>kind==='propose'&&['edit','full'].includes(state.project.access)
    },
    async tool(name,data,auto=false){
      calls.push({name,data:plain(data),auto})
      if(name==='discard')return
      if(name==='propose'){
        const i=paths.indexOf(data.path)
        assert(i>=0);assert.deepEqual(plain(data.repairInputs),args.inputs)
        const preview={path:data.path,id:ids[i],diff:'change-'+i,added:i+1,removed:0}
        options.preview?.(state,preview,i)
        return preview
      }
      assert(['apply','undo'].includes(name))
      assert.deepEqual(plain(data),{ids})
      const batch={verified:true,results:ids.map((id,i)=>({id,path:paths[i],applied:name==='apply',verified:true,
        digest:name==='apply'?'new'+i:i?'':'old'}))}
      options[name]?.(state,batch)
      return batch
    },
    async beginRunAction(kind){calls.push({name:'checkpoint'});assert.equal(kind,'propose');options.begin?.(state)},
    async reviewCard(...card){cards.push(card);options.review?.(state);return !options.decline},
    confirmAction(title,body,button,run){assert.match(body,/cost\.py/);state.confirm=run},
    compact:s=>s,diff:s=>s,esc:s=>s,trackEdit:e=>state.undoable.add(e.id),
    save:durable=>saves.push(durable),render(){},toast:text=>alerts.push(text)
  }
  code.runInNewContext(state)
  return {state,current,root,args,cards,saves,alerts,commit:()=>state.api.commit(args),
    undo:()=>state.api.undo(state.session.events[0]),count:name=>calls.filter(c=>c.name===name).length,calls}
}
async function opened(options={}){
  const f=fixture(options)
  await f.commit()
  const s=f.state
  s.active=null
  // A reloaded session restores only confirmed IDs and serializable evidence.
  s.session=plain(f.current);s.project=plain(f.root);s.undoable=new Set(ids)
  return f
}
async function main(){
  const f=fixture()
  assert.deepEqual(plain(await f.commit()),{[paths[0]]:'new0',[paths[1]]:'new1'})
  assert.equal(f.cards.length,1);assert.match(f.cards[0][1],/3 passing tests.*change-0.*change-1/)
  assert.deepEqual(f.calls.map(c=>c.name),['propose','propose','checkpoint','apply','discard','discard'])
  assert(f.current.events.every(e=>e.verified&&!e.automatic&&e.taskIDs.join()===ids.join()))
  assert.deepEqual([...f.state.undoable],ids)
  for(const change of [s=>s.mode='Plan',s=>s.active=null,s=>s.active.feature=false,
    s=>s.project.access='read',s=>s.project.commands='block',s=>s.project.rootID='other']){
    const q=fixture();change(q.state)
    await assert.rejects(q.commit());assert.equal(q.calls.length,0)
  }
  for(const access of ['edit','full']){
    const q=fixture();q.root.access=access
    await q.commit();assert.equal(q.cards.length,0);assert(q.calls.find(c=>c.name==='apply').auto)
    assert(q.current.events.every(e=>e.automatic))
  }
  const resumed=fixture({decline:true})
  resumed.root.access='full';resumed.state.active.resumed=true
  await assert.rejects(resumed.commit(),/declined/)
  assert.equal(resumed.cards.length,1);assert.equal(resumed.count('apply'),0);assert.equal(resumed.count('discard'),2)
  for(const options of [{stale:true},{review:s=>s.active.cancelled=true},{begin:s=>s.project.commands='block'},
    {review:s=>s.active={feature:true}},{review:s=>s.mode='Chat'},{review:s=>s.session=plain(s.session)},
    {begin:()=>{throw Error('No checkpoint')}},{begin:s=>s.project=plain(s.project)},
    {preview:(s,p)=>p.id='duplicate'},{preview:(s,p)=>p.path='wrong'}]){
    const q=fixture(options);await assert.rejects(q.commit());assert.equal(q.count('apply'),0)
    assert.equal(q.current.events.length,0)
  }
  const expired=fixture({begin:s=>s.project.access='review'})
  expired.root.access='edit';await assert.rejects(expired.commit());assert.equal(expired.count('apply'),0)
  const duplicate=fixture();duplicate.args.edits[1].path=paths[0]
  await assert.rejects(duplicate.commit());assert.equal(duplicate.calls.length,0)
  for(const apply of [(s,r)=>r.results.reverse(),(s,r)=>r.results[1].verified=false,
    (s,r)=>r.results[0].digest='',()=>{throw Error('Stale dependency')}]){
    const q=fixture({apply});await assert.rejects(q.commit())
    assert.equal(q.count('apply'),1);assert.equal(q.state.undoable.size,0)
    assert.equal(q.current.events.at(-1).type,'error');assert(q.saves.length)
  }
  const switched=fixture({apply:s=>{s.session=plain(s.session);s.project=plain(s.project);s.undoable=new Set()}})
  await assert.rejects(switched.commit())
  assert.equal(switched.state.session.events.length,0);assert.equal(switched.state.undoable.size,0)
  assert.equal(switched.current.events.filter(e=>e.verified).length,2)
  console.log('PASS combined review, permissions, approval expiry, stale and duplicate requests, verified history')

  const a=await opened()
  a.undo();assert.equal(a.count('undo'),0);await a.state.confirm()
  assert.equal(a.count('undo'),1);assert.equal(a.state.undoable.size,0)
  assert(a.state.session.events.every(e=>e.undone));assert.equal(a.saves.at(-1),true)
  a.undo();assert(a.alerts.length);assert.equal(a.count('undo'),1)
  for(const modify of [s=>s.active={},s=>s.project.access='read',s=>s.session.rootID='other',
    s=>s.undoable.delete(ids[0]),s=>s.session.events[0].taskIDs=null,
    s=>s.session.events[0].taskIDs=[ids[0],ids[0]],s=>s.session.events[1].taskIDs.reverse(),
    s=>s.session.events[1].verified=false,s=>s.session.events.pop()]){
    const q=await opened();modify(q.state);q.undo()
    assert.equal(q.state.confirm,undefined);assert(q.alerts.length)
  }
  for(const modify of [s=>s.project.access='read',s=>s.undoable.clear(),s=>s.session=plain(s.session)]){
    const q=await opened();q.undo();modify(q.state)
    await assert.rejects(q.state.confirm());assert.equal(q.count('undo'),0)
  }
  for(const undo of [(s,r)=>r.results.reverse(),(s,r)=>r.results[0].verified=false,
    (s,r)=>r.results[1].applied=true,()=>{throw Error('Concurrent edit')}]){
    const q=await opened({undo});q.undo();await assert.rejects(q.state.confirm())
    assert.deepEqual([...q.state.undoable],ids);assert(q.state.session.events.every(e=>!e.undone))
  }
  console.log('PASS reloaded two-file undo, confirmation, permission changes, tampered groups and stale restores')
}
main().catch(error=>{console.error(error);process.exitCode=1})
