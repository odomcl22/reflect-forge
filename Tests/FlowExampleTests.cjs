'use strict'
// Exercise the real graph compiler, studio handoff and agent loop. The model
// replies and host results below are fixtures, never an actual game test.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const {makeGameQA,compile,restore,ordered,insert} = require('../UI/flows.js')
require('../UI/agent.js')

const example = makeGameQA()
const plan = compile(example)
assert.equal(plan.name,'Game QA')
assert.deepEqual(plan.steps.map(s=>[s.name,s.mode]),[['Inspect','Plan'],['Test','Agent'],['Report','Chat']])
assert.equal(ForgeTasks.intent(plan.task).tests,true)
assert.equal(ForgeTasks.intent(plan.task).edit,false)
assert.match(plan.steps[1].instructions,/"tool":"gameCheck"/)
const copy = makeGameQA()
assert.notEqual(example.id,copy.id)
insert(copy,ordered(copy)[2].id,'reviewer').name='Controls'
const saved = restore(JSON.parse(JSON.stringify([example,copy])))
assert.deepEqual(compile(saved[0]),plan)
assert.deepEqual(compile(saved[1]).steps.map(s=>s.name),['Inspect','Test','Controls','Report'])

async function fixture(outcome) {
  const calls=[],tools=[]
  const replies=[
    '{"tool":"read","args":{"path":"index.html"}}',
    'Inspect found arrow keys in the source.',
    '{"tool":"gameCheck","args":{"path":"index.html"}}',
    outcome==='fail' ? '{"tool":"blocked","args":{"reason":"Browser reported an error."}}' : 'Test observed rendering.',
    'Manually check the score after a point.'
  ]
  const host = {
    async rpc(op,data){assert.equal(op,'runActivity');assert.equal(typeof data.running,'boolean')},
    window:{}, ForgeActivity:require('../UI/activity.js'), ReflectAgent, modes:{Chat:true,Agent:true,Plan:true}, mode:'Chat',
    config:{kind:'cli',model:'fixture'}, project:{path:'sample',name:'sample'},
    prefs:{instructions:'',limit:8,budget:6000}, input:{value:''}, attached:[],
    sessions:[],session:null,active:null,approval:null,status:'',
    id:()=> 'fixture',resetSession(){},check(){},save(){},render(){},draft(){},
    compact:(s,n)=>s.slice(0,n),
    async chat(messages) {
      if(outcome==='update' && !calls.length)host.session.events.push({type:'guidance',label:'Clarification',text:'Cover both types of controls.'})
      calls.push({mode:host.mode,request:messages[1].content})
      assert(replies.length,'Unexpected model turn')
      return replies.shift()
    },
    async perform(name,args) {
      tools.push([host.mode,name,args.path])
      if(name==='gameCheck' && outcome==='decline'){
        host.active.declined=true
        return {rejected:true}
      }
      const result=name==='read' ? {content:'Arrow keys'} : outcome==='fail' ?
        {exitCode:1,passed:false,output:'Fixture failed'} : {exitCode:0,passed:true,output:'Fixture canvas drew a frame'}
      host.session.events.push({type:'tool',text:name,detail:result.output||result.content,exitCode:result.exitCode})
      return result
    }
  }
  vm.createContext(host)
  for(const script of ['runs','studio']){
    const file = require.resolve('../UI/'+script+'.js')
    vm.runInContext(fs.readFileSync(file,'utf8'),host,{filename:file})
  }
  await host.runFlow(plan)
  const events = Array.from(host.session.events)
  const timed=events.filter(e=>e.work)
  assert.equal(timed.length,outcome==='fail'||outcome==='decline'?2:3)
  assert.equal(timed.at(-1).work.outcome,outcome==='fail'?'paused':outcome==='decline'?'skipped':'done')
  for(const e of timed){
    const end=events.indexOf(e)
    assert.equal(events[end-e.work.span].type,'step')
    assert(e.work.durationMS>=0 && e.work.waitMS===0)
  }
  assert.equal(host.mode,'Chat')
  assert.equal(host.active,null)
  assert.equal(events.filter(e=>e.type==='user').length,1)
  assert.deepEqual(tools,[['Plan','read','index.html'],['Agent','gameCheck','index.html']])
  assert.match(calls.find(e=>e.mode==='Agent').request,/Inspect found arrow keys/)
  if(outcome==='update'){
    assert.match(calls.find(e=>e.mode==='Agent').request,/Cover both types of controls/)
    assert.match(calls.at(-1).request,/Cover both types of controls/)
  }
  if(outcome==='fail'){
    assert(!calls.some(e=>e.mode==='Chat'))
    assert.equal(events.at(-1).paused,true)
    assert.equal(events.at(-1).stats.commandFailed,true)
    assert.equal(events.at(-1).retry.node,1)
  }else if(outcome==='decline'){
    assert(!calls.some(e=>e.mode==='Chat'))
    assert.match(events.at(-1).text,/stopped at your request/)
  }else{
    assert.deepEqual(events.filter(e=>e.type==='assistant').map(e=>e.agent),['Inspect','Test','Report'])
    assert.match(calls.at(-1).request,/Test observed rendering/)
    assert.match(calls.at(-1).request,/Fixture canvas drew a frame/)
    assert.equal(events.at(-1).text,'Manually check the score after a point.')
  }
}
Promise.all(['pass','fail','decline','update'].map(fixture)).then(()=>{
  console.log('PASS  Game QA creation, editable copies, handoff, browser check, pause and declined run')
}).catch(error=>{console.error(error);process.exitCode=1})
