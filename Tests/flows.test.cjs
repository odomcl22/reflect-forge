'use strict'
const assert = require('node:assert/strict')
const {makeFlow,ordered,connect,insert,remove,move,compile,restore} = require('../UI/flows.js')

const starter = makeFlow(true)
const pipeline = compile(starter)
assert.equal(pipeline.name, 'Feature delivery')
assert.deepEqual(pipeline.steps.map(s=>s.mode), ['Plan','Agent','Plan'])
assert.deepEqual(restore([JSON.parse(JSON.stringify(starter))]), [starter])
const combined=Array.from({length:48},(_,i)=>({...starter,id:'flow-'+i}))
assert.deepEqual(restore(combined),combined)

// Geometry and the internal storage order never determine execution order.
const [task,planner,coder,reviewer,output] = ordered(starter)
starter.nodes.reverse()
planner.x = 402
coder.y = -200
assert.deepEqual(compile(starter), pipeline)
assert.match(connect(starter,reviewer.id,planner.id), /loop/)
assert.match(connect(starter,planner.id,planner.id), /loop/)
assert.match(connect(starter,output.id,planner.id), /input/)
assert.match(connect(starter,coder.id,task.id), /input/)
assert.deepEqual(compile(starter),pipeline)

assert.equal(connect(starter,planner.id,''),'')
assert.throws(()=>compile(starter), /Connect/)
assert.equal(connect(starter,planner.id,reviewer.id),'')
assert.throws(()=>compile(starter), /Connect/)
assert.equal(connect(starter,reviewer.id,coder.id),'')
assert.equal(connect(starter,coder.id,output.id),'')
assert.deepEqual(compile(starter).steps.map(s=>s.name), ['Planner','Reviewer','Coder'])
move(starter,coder,-1)
assert.deepEqual(compile(starter),pipeline)
const analyst = insert(starter,planner.id,'analyst')
assert.deepEqual(ordered(starter).map(n=>n.type), ['task','planner','analyst','coder','reviewer','output'])
remove(starter,analyst)
assert.deepEqual(compile(starter),pipeline)
const writer = insert(starter,output.id,'writer')
assert.equal(ordered(starter).at(-2),writer)
writer.name='Editor'
writer.instructions='Summarize the review.'
writer.mode='Chat'
assert.deepEqual(compile(starter).steps.at(-1), {name:'Editor',mode:'Chat',instructions:'Summarize the review.'})
while (insert(starter,task.id,'custom')) {}
assert.equal(compile(starter).steps.length,8)

const fresh = makeFlow(false)
assert.throws(()=>compile(fresh),/Describe/)
ordered(fresh)[0].instructions='Explain the repository.'
assert.equal(compile(fresh).steps.length,1)
assert.equal(remove(fresh,ordered(fresh)[1]),undefined)
const stored=JSON.parse(JSON.stringify(fresh))
stored.nodes[1].mode='invented'
stored.nodes[1].x=Infinity
assert.equal(restore([stored])[0].nodes[1].x,0)
assert.equal(compile(restore([stored])[0]).steps[0].mode,'Chat')
assert.equal(restore([starter,starter,stored]).length,2)
stored.nodes[1].id='injected" attr'
assert.equal(restore([starter,stored]).length,1)
console.log('PASS  Flow templates, execution order, cycle checks, rewiring, editing, limits and storage')

{
  const {resolveSkills}=require('../UI/flows.js')
  const {expand,parsePlugin}=require('../UI/registry.js')
  const {skills}=parsePlugin(require('../Examples/review-workflow.json'))
  const flow=makeFlow(true)
  ordered(flow)[1].skill='review-scope'
  const plan=compile(restore([JSON.parse(JSON.stringify(flow))])[0])
  assert.equal(plan.steps[0].skill,'review-scope')
  const resolver=name=>expand(name,skills,new Set(['askUser','read','list','search']))
  const bound=resolveSkills(plan,resolver)
  assert.equal(bound[0].mode,'Plan')
  assert.ok(bound[0].instructions.includes(skills.find(s=>s.name==='trace-input').text))
  assert.notEqual(plan.steps[0].instructions,bound[0].instructions)
  assert.throws(()=>resolveSkills(plan,name=>expand(name,[],new Set())),/Missing skill/)
  plan.steps[0].mode='Chat'
  assert.throws(()=>resolveSkills(plan,resolver),/needs Plan mode/)
  assert.deepEqual(resolveSkills(plan,resolver,1),plan.steps)
  console.log('PASS flow skill binding, composition, removal, resume and permission mode checks')
}
