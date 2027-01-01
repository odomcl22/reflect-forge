'use strict'
// Restore the profile in a new JS context after each simulated interruption.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm')
require('../UI/agent.js')
const source=fs.readFileSync(require.resolve('../UI/runs.js'),'utf8')
const clone=value=>JSON.parse(JSON.stringify(value))
const request=(tool,args)=>JSON.stringify({tool,args})
const edit=path=>request('propose',{path,content:path})
const command=request('run',{command:'npm test'})
const goal='Create a.js and b.js'
const steps=[{tool:'read',path:'input.js'},{tool:'propose',path:'a.js'},{tool:'run'},{tool:'propose',path:'b.js'}]
const root='/one/Demo'

function harness({saved,replies=[],files={},text=goal,failSave}={}){
  const snapshots=[],tools=[],messages=[],checks=[]
  const item=saved?clone(saved):{path:root,id:'abc',events:[{type:'user',text}]}
  const host={
    ReflectAgent,config:{model:'fixture'},mode:'Agent',project:{path:root,name:'Demo',access:'review'},
    session:item,active:null,prefs:{limit:10,budget:8000},needsModel:()=>false,
    compact:(text,n)=>text.slice(0,n),
    check(){assert.ok(host.active)},
    async rpc(name){assert.equal(name,'runActivity')},
    async save(required){
      if(required&&failSave?.(item.checkpoint))throw Error('Disk full')
      snapshots.push(clone(item))
    },
    async chat(context){
      messages.push(context)
      assert.ok(replies.length,'Unexpected model call')
      return replies.shift()
    },
    async tool(name,{path,digest}){
      assert.equal(name,'verifyEdit')
      checks.push(path)
      return {matches:!!files[path]&&files[path]===digest}
    },
    async perform(name,args){
      const path=args.path
      if(['propose','run','gameCheck'].includes(name))await host.beginRunAction(name)
      tools.push(name+':'+(path||args.command))
      const event={type:'tool',kind:name,text:name}
      item.events.push(event)
      if(name==='read'){
        Object.assign(event,{readPath:path,digest:files[path]})
        return {content:files[path],digest:files[path]}
      }
      if(name==='propose'){
        files[path]=args.content
        Object.assign(event,{editPath:path,digest:files[path],verified:true})
        return {path,applied:true,verified:true,digest:files[path]}
      }
      if(name==='run'||name==='gameCheck'){
        Object.assign(event,{command:args.command,exitCode:0})
        return {exitCode:0,passed:true,output:'Passed'}
      }
      if(name==='list')return {entries:[]}
      throw Error('Unexpected tool '+name)
    },
    async send({event,user}={user:item.events[0]}){
      host.active={}
      try{
        return await host.runStep([{role:'user',content:user.text}],user.text,'',event,true)
      }catch(error){
        host.runError(error)
        throw error
      }finally{host.active=null}
    }
  }
  vm.createContext(host)
  vm.runInContext(source,host,{filename:'UI/runs.js'})
  host.recoverRuns([item])
  return {host,item,snapshots,tools,messages,checks,files}
}
async function test(){
  const old=harness({files:{'input.js':'old'},replies:[request('plan',{steps}),request('read',{path:'input.js'}),edit('a.js'),command,edit('b.js'),'Finished.']})
  await old.host.send()
  assert.equal(old.item.checkpoint,undefined)
  assert.deepEqual(old.snapshots.find(s=>s.checkpoint.stats.phase==='plan').checkpoint.stats.pending,steps)
  const completed=old.snapshots.find(s=>s.checkpoint.stats.phase==='result'&&s.checkpoint.stats.text==='run')
  assert.deepEqual(completed.checkpoint.stats.pending,[steps.at(-1)])
  assert.equal(JSON.stringify(completed.checkpoint).includes('npm test'),false)
  const reopen=(overrides={})=>harness({saved:completed,files:{'input.js':'old','a.js':'a.js'},...overrides})
  const resumed=reopen({replies:[edit('b.js'),'Finished.']})
  const event=resumed.item.events.at(-1)
  assert.equal(event.paused,true)
  assert.equal(event.retry.node,null)
  assert.equal(resumed.tools.length+resumed.messages.length,0)
  resumed.host.recoverRuns([resumed.item])
  assert.equal(resumed.item.events.at(-1),event)
  await resumed.host.continueRun()
  assert.deepEqual(resumed.checks.sort(),['a.js','input.js'])
  assert.deepEqual(resumed.tools,['propose:b.js'])
  assert.match(resumed.messages[0][0].content,/b\.js/)
  assert.equal(resumed.item.events.at(-1).paused,false)
  assert.deepEqual(clone(resumed.item.events.at(-1).stats.paths),['a.js','b.js'])
  const switched=reopen({replies:[edit('b.js'),'Finished.']})
  let approved
  switched.host.confirmAction=(title,body,yes,fn)=>{approved=fn;assert.match(body,/model or its location changed/)}
  switched.host.config={model:'fixture',endpoint:'http://localhost:9012',key:'transient-secret'}
  await switched.host.continueRun()
  assert.equal(typeof approved,'function')
  assert.equal(switched.messages.length+switched.checks.length,0)
  switched.host.config.model='different'
  await assert.rejects(approved(),/selected model changed/)
  await switched.host.continueRun()
  await approved()
  assert.equal(switched.messages.length,2)
  assert.ok(!JSON.stringify(switched.snapshots).includes('transient-secret'))
  console.log('PASS explicit changed-model continuation, stale consent and credential exclusion')
  const stale=reopen()
  stale.host.project.path='/two/Demo'
  await assert.rejects(stale.host.continueRun(),/original project/)
  stale.host.project.path=root
  stale.item.rootID='original'
  stale.host.project.rootID='replacement-at-same-path'
  await assert.rejects(stale.host.continueRun(),/original project/)
  stale.host.project.rootID='original'
  stale.host.project.access='read'
  await assert.rejects(stale.host.continueRun(),/read only/)
  assert.equal(stale.checks.length,0)
  for(const mode of ['Plan','Chat']){
    const fresh=harness({text:'Explain this project',replies:['Explanation.']})
    fresh.host.mode=mode
    await fresh.host.send()
    const restored=harness({saved:fresh.snapshots[0],replies:['Recovered answer.']})
    restored.host.project.access='read'
    await restored.host.continueRun()
    assert.equal(restored.host.mode,mode)
    assert.equal(restored.item.events.at(-1).text,'Recovered answer.')
    assert.equal(restored.tools.length,0)
  }
  for(const path of ['a.js','input.js']){
    const changed=reopen()
    changed.files[path]='external edit'
    await assert.rejects(changed.host.continueRun(),/changed/)
    assert.equal(changed.files[path],'external edit')
    assert.equal(changed.messages.length+changed.tools.length,0)
  }
  const duplicate=reopen({replies:[request('run',{command:'  npm test  '})]})
  await assert.rejects(duplicate.host.continueRun(),/already attempted/)
  assert.equal(duplicate.tools.length,0)
  const failed=harness({replies:[command],failSave:cp=>cp?.inFlight==='run'})
  await assert.rejects(failed.host.send(),/could not save/)
  assert.equal(failed.tools.length,0)
  for(const kind of ['propose','run']){
    const saved=old.snapshots.find(s=>s.checkpoint.inFlight===kind)
    const uncertain=harness({saved})
    assert.equal(uncertain.item.events.at(-1).retry,null)
    assert.match(uncertain.item.events.at(-1).text,/may have run/)
    await uncertain.host.continueRun()
    assert.equal(uncertain.messages.length+uncertain.tools.length,0)
  }
  const attachment=harness()
  const user=attachment.item.events[0]
  attachment.host.checkAttachment('notes','before',user,false)
  assert.throws(()=>attachment.host.checkAttachment('notes','after',user,true),/changed/)
  attachment.item.events.push({type:'tool',editPath:'notes',verified:true,digest:'after'})
  attachment.host.checkAttachment('notes','after',user,true)
  const html='<html><body><canvas></canvas></body></html>'
  const game=harness({text:'Build a game',replies:[html]})
  await game.host.send()
  for(const [phase,tools] of [['propose',['read:index.html','gameCheck:index.html']],['gameCheck',['read:index.html']]]){
    const saved=game.snapshots.find(s=>s.checkpoint.stats.phase==='result'&&s.checkpoint.stats.text===phase)
    const again=harness({saved,files:clone(game.files)})
    await again.host.continueRun()
    assert.deepEqual(again.tools,tools)
    assert.equal(again.item.events.at(-1).paused,false)
  }
  console.log('PASS durable checkpoints, pending milestones, changed reads, edits and attachments, project isolation, interrupted actions, failed saves, command replay and guided game continuation')
}
module.exports=test
if(require.main===module)test().catch(e=>{console.error(e);process.exitCode=1})
