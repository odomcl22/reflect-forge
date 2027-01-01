'use strict'
// Use a fresh JS realm after each durable save. Exercise the actual agent,
// grouped task reviewer, run rows and recovery controller. Native project tools
// and model calls here use deterministic replies and never touch user files.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
const {createHash}=require('node:crypto')
require('../UI/agent.js')
const ForgeActivity=require('../UI/activity.js')
const source=['interruption','recoveryUI','runs','taskReview'].map(file=>
  fs.readFileSync(require.resolve('../UI/'+file+'.js'),'utf8')).join('\n;\n')+'\nglobalThis.recovery=ForgeRecovery'
const clone=o=>JSON.parse(JSON.stringify(o))
const hash=s=>createHash('sha256').update(s).digest('base64')
const goal='/feature Add twice(count) returning twice the number of tickets.'
const root={name:'Tickets',rootID:'ticket-id',path:'/Demo/Tickets',access:'review',commands:'ask'}
const files={'AGENTS.md':'Keep ticket counts numeric.','tickets.py':'def total(tickets):\n    return sum(tickets)\n','test_tickets.py':'# original'}
function report(phase){
  const red=phase==='red',base=phase==='baseline'
  return {truncated:false,exitCode:red?1:0,output:
    'test_total (test_tickets.Tickets) ... ok\n'+
    (base?'':'test_forge_twice (test_forge_twice.FeatureTests) ... '+(red?'FAIL':'ok')+'\n')+
    '----------------------------------------------------------------------\n'+
    (red?'FAIL: test_forge_twice (test_forge_twice.FeatureTests)\n':'')+
    'Ran '+(base?1:2)+' tests in 0.01s\n\n'+(red?'FAILED (failures=1)':'OK')+'\n'}
}

function open(saved){
  const owner=saved?clone(saved.item):{path:root.path,rootID:root.rootID,id:'test',events:[{type:'user',text:goal,files:[]}]}
  const live=clone(saved?.files||files),snaps=[],actions=[],reviews=[],messages=[],toasts=[],pending={}
  const replies=['[[[2],4],[[0],0]]','count * 2']
  const host={
    TextEncoder,ReflectAgent,ForgeRepair,ForgeUnittest,ForgeActivity,
    config:{kind:'cli',model:'Fixture'},mode:'Agent',project:{...root},session:owner,sessions:[owner],
    status:'',busySetup:false,focusPanel:'',approval:null,active:null,attached:[],input:{value:''},
    prefs:{instructions:'',limit:24,budget:12000},ProjectMemory:{missing:()=>'',busy:()=>false},
    ForgeComputer:{quick:()=>false,busy:()=>false},ForgeBackground:{finish(){}},
    ProjectUI:{blocked:()=>host.project.access==='read'||host.project.commands==='block',automatic:()=>false},
    draft(text){host.input.value=text},needsModel:()=>false,check(){if(host.active?.cancelled)throw Error('Stopped.')},
    render(){},trackEdit(){},esc:String,diff:String,compact:String,icon:String,btn:(id,icon,label)=>id+' '+label,
    error(e){throw e},toast(text){toasts.push(text)},
    async save(){
      if(host.failSave&&owner.checkpoint?.inFlight)throw Error('Disk full')
      snaps.push(clone({item:owner,files:live}))
      host.saved?.()
    },
    async reviewCard(title){reviews.push(title);return host.review?host.review():true},
    async rpc(op){assert.equal(op,'runActivity')},
    async chat(turns){messages.push(turns);assert(!saved);return replies.shift()},
    async perform(name,args){
      if(name==='run')await host.beginRunAction(name)
      return host.tool(name,args,false)
    },
    async tool(name,args,automatic){
      actions.push(name)
      if(saved)assert(['verifyEdit','list','run'].includes(name),'Unexpected replay of '+name)
      const path=args.path
      if(name==='list')return {entries:Object.keys(live).map(name=>({name})),truncated:false}
      if(name==='read')return {path,content:live[path],digest:hash(live[path])}
      if(name==='verifyEdit')return {matches:!!live[path]&&hash(live[path])===args.digest}
      if(name==='run'){
        assert.equal(automatic,false)
        assert.equal(owner.checkpoint.inFlight,'run')
        assert.equal(snaps.at(-1).item.checkpoint.inFlight,'run')
        for(const [name,digest] of Object.entries(args.repairInputs))assert.equal(hash(live[name]),digest)
        if(saved){
          assert.equal(args.feature.phase,'final')
          assert.equal(args.command,'python3 -B -m unittest discover -v')
        }
        if(host.run)return host.run()
        return report(args.feature.phase)
      }
      if(name==='propose'){
        pending[path]=args
        return {id:path,path,diff:'+test',added:1,removed:0}
      }
      if(name==='apply'){
        assert.equal(owner.checkpoint.inFlight,'propose')
        return {verified:true,results:args.ids.map(path=>{
          const edit=pending[path]
          live[path]=edit.replace||edit.content
          return {path,id:path,digest:hash(live[path]),verified:true,applied:true}
        })}
      }
      if(name==='discard')return
      throw Error(name)
    }
  }
  vm.runInNewContext(source,host)
  host.recoverRuns([owner])
  const row=()=>host.runRow(owner.events.at(-1),owner.events.length-1)
  const start=()=>host.recovery.request()
  return {host,owner,live,snaps,actions,reviews,messages,toasts,row,start}
}
async function main(){
  const run=open()
  run.host.active={feature:true,cancelled:false}
  await run.host.runStep([{role:'user',content:goal}],goal)
  assert(!run.owner.checkpoint)
  assert.equal(run.messages.length,2)
  const saved=phase=>clone(run.snaps.find(s=>s.item.checkpoint?.recovery?.phase===phase))
  const interrupted=saved('applied')
  const cp=interrupted.item.checkpoint
  assert.deepEqual(Object.keys(cp.recovery.inputs).sort(),['AGENTS.md','test_forge_twice.py','tickets.py'])
  assert.equal(cp.featureRoot,root.rootID)
  const final=open(saved('final'))
  assert.equal(final.owner.events.at(-1).paused,false)
  assert(!final.row().includes('recoverFeature'))
  for(const phase of ['planned','baseline','red','green']){
    const f=open(saved(phase))
    assert.match(f.row(),/recoverFeature Review request/)
    assert.equal(f.actions.length,0)
    await f.start()
    assert.equal(f.host.input.value,goal)
    assert(!f.actions.includes('run')&&!f.reviews.length&&!f.messages.length)
    assert(!f.host.active&&!f.owner.checkpoint)
  }
  const f=open(interrupted)
  assert.match(f.row(),/recoverFeature Verify saved files/)
  assert.equal(f.actions.length,0)
  await Promise.all([f.start(),f.start()])
  await f.start()
  assert.deepEqual(f.reviews,['Verify saved files?'])
  assert.deepEqual(f.actions.filter(n=>n!=='verifyEdit'),['run'])
  assert.equal(f.messages.length,0)
  assert.deepEqual(f.live,interrupted.files)
  assert.match(f.owner.events.at(-1).text,/All 2 tests passed/)
  assert.equal(f.owner.events.at(-1).work.outcome,'done')
  assert.equal(f.owner.events.at(-2).kind,'verification')
  assert(!f.host.active&&!f.owner.checkpoint&&!f.owner.events.some(e=>e.featureRetry))
  const lost=open(f.snaps.find(s=>s.item.checkpoint?.inFlight==='run'))
  assert.match(lost.owner.events.at(-1).text,/may have run/)
  assert(!lost.row().includes('recoverFeature'))
  await lost.start()
  assert.equal(lost.actions.length,0)
  console.log('PASS real agent checkpoints, review-only recovery, one approved verification, no repeated edits or model calls')
  for(const edit of [
    s=>s.item.rootID='replacement', s=>s.item.events[0].text='Ordinary request',
    s=>s.item.events.pop(),s=>s.item.events.at(-1).digest='other',s=>s.item.events.at(-1).undone=true,
    s=>s.item.checkpoint.inFlight='propose',s=>s.item.checkpoint.checked=true,
    s=>s.item.checkpoint.partial=true,s=>s.item.checkpoint.declined=true,
    s=>s.item.checkpoint.recovery={phase:'final'},s=>delete s.item.checkpoint.recovery
  ]){
    const state=clone(interrupted)
    edit(state)
    const f=open(state)
    assert(!f.row().includes('recoverFeature'))
    await f.start()
    assert(!f.actions.length)
  }
  for(const edit of [
    f=>f.host.config.model='other', f=>f.host.project.commands='block', f=>f.host.project.access='read',
    f=>f.live['AGENTS.md']='Updated project', f=>f.live['tickets.py']='user edit',
    f=>f.host.input.value='Unsent draft', f=>f.host.attached.push('file'),
    f=>f.host.review=()=>{f.host.active.declined=true;return false},
    f=>f.host.review=()=>{f.host.active.cancelled=true;return true},
    f=>f.host.review=()=>{f.host.project.rootID='changed';return true},
    f=>f.host.review=()=>{f.live['AGENTS.md']='Different';return true},
    f=>f.host.review=()=>{f.host.active.steering='Stop';return true},
    f=>f.host.saved=()=>{f.host.project.access='read'}, f=>f.host.failSave=true
  ]){
    const f=open(interrupted)
    edit(f)
    const input=f.host.input.value
    await f.start().catch(e=>assert.match(e.message,/draft/))
    assert(!f.actions.includes('run')&&!f.host.active)
    assert.equal(f.host.input.value,input)
    assert(!f.owner.checkpoint)
  }
  const failed=open(interrupted)
  failed.host.run=()=>{throw Error('Lost result')}
  await failed.start()
  await failed.start()
  assert.equal(failed.owner.events.at(-1).work.outcome,'incomplete')
  assert.equal(failed.actions.filter(n=>n==='run').length,1)
  assert(!failed.owner.checkpoint&&!failed.owner.events.some(e=>e.featureRetry))
  console.log('PASS partial writes, expired review, stale project, model, dependency, cancellation and lost result refusals')
}
main().catch(e=>{console.error(e);process.exitCode=1})
