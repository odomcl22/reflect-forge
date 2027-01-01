'use strict'
// A second, independent project exercises routing without checkout-specific syntax.
const assert=require('node:assert/strict')
require('../UI/agent.js')
const {forwarded}=globalThis.ForgeDiagnosis
const {nodeTests,testHistory}=globalThis.ForgeRepair
const router="import {warm as add} from './ops/heat.js'\nimport {cool} from './ops/cold.js'\nexport function forecast(x) {\n  const a = add(x);\n  const b = cool(x);\n  return { peak: a, low: b };\n}\n"
const call={name:'forecast',alias:'weather',example:'assert.equal(weather(2).peak, 3)'}
const follow=(src,q=call)=>forwarded(src,'lib/summary.js',q)
assert.equal(follow(router).path,'lib/ops/heat.js')
assert.equal(follow(router).name,'warm')
assert.equal(follow(router,{...call,example:'expect(weather(1).low).toBe(0)'}).name,'cool')
assert.equal(follow(router.replace('{ peak: a, low: b }','add(x)')).name,'warm')
assert.equal(follow(router.replace('peak: a','peak: add(x)')).name,'warm')
assert(!follow(router,{...call,example:'assert.equal(weather(1)[key], 0)'}))
assert(!follow(router.replace('low: b','peak: b')))
assert(!follow(router.replace('add(x)','add(x) + cool(x)')))
assert(!follow(router.replace('./ops/heat.js','../../outside.js')))
assert(!follow(router.replace('const a','let a')))
assert(!follow(router.replace('const b','const a')))
const {projectExample,focus}=globalThis.ForgeDiagnosis
assert.equal(projectExample(router,call,follow(router)),'assert.equal(add(2), 3);')
const pair=router.replace('forecast(x)','forecast(x, y)').replace('add(x)','add(y, x, -1)')
const caseExample={...call,example:'assert.strictEqual(weather(2, 8).peak, 9);'}
assert.equal(projectExample(pair,caseExample,follow(pair,caseExample)),'assert.equal(add(8, 2, -1), 9);')
for(const example of ['assert.equal(weather(2, y).peak, 7)','assert.equal(weather(2 + 1, 8).peak, 9)',
    'assert.equal(weather(2, 8).low, 9)','assert.equal(weather(2, 8).peak, value)']){
  assert.equal(projectExample(pair,{...caseExample,example},follow(pair,caseExample)),undefined)
}
const constraints='Peak wind should use the high reading. Round down. Preserve timestamps.'
assert.equal(focus(constraints,'peakWind'),constraints)
const exampleGoal='Fix weather. Peak wind must use gusts. Low wind must use calm readings. Round down. Preserve timestamps.'
assert.equal(focus(exampleGoal,'peakWind',['lowWind'],'weather'),'Peak wind must use gusts. Round down. Preserve timestamps.')
for(const extra of ['Low wind must match peak wind.','Low wind must never be negative.','Low wind must not change.','Retain previous data.']){
  assert(focus(exampleGoal+' '+extra,'peakWind',['lowWind'],'weather').endsWith(extra))
}
assert.equal(focus(constraints,'other'),constraints)
function output(names){
  const pass=names.filter(Boolean).length
  return names.map((yes,i)=>(yes?'✔':'✖')+' case '+i+' (1.2ms)').join('\n')+
    '\nℹ tests '+names.length+'\nℹ pass '+pass+'\nℹ fail '+(names.length-pass)+'\n'
}
const {operatorChange}=globalThis.ForgeRepair
const source='const t = speed / hours;\nreturn t + offset;'
assert(operatorChange(source,'const t=speed*hours;\r\n return t+offset;'))
for(const next of [source,source.replace('/','*').replace('+','-'),
    source.replace('/ hours','* 4'),source.replace('offset','weight - offset'),
    source.replace('offset','getOffset()'),source.replace('/','**'),source.replace('+','++')]){
  assert.equal(operatorChange(source,next),false)
}
const fail=output([true,false,false])
assert.equal(nodeTests(fail,1).get('case 0'),true)
assert(!nodeTests(fail,0))
assert(!nodeTests(fail.replace('case 1','case 0'),1))
assert(!nodeTests(fail.replace('ℹ pass 1','ℹ pass 2'),1))
assert.equal(nodeTests('ok 1 - one\nnot ok 2 - two\n# tests 2\n# pass 1\n# fail 1',1).size,2)
const check=testHistory(),pause=s=>{throw Error(s)}
const test=(names,exitCode=1)=>check({output:output(names),exitCode},pause)
assert.deepEqual(test([true,false,false]),[])
assert.deepEqual(test([true,true,false]),[])
assert.deepEqual(test([true,false,true]),['case 1'])
assert.throws(()=>test([true,true],0),/set of tests/)
assert.throws(()=>check({output:'No evidence',exitCode:0},pause),/incomplete/)
assert.deepEqual(test([true,true,true],0),[])
assert.match(check.summary(),/regression was corrected/)
async function run(opt={}){
  const files={'weather.test.js':"import {forecast as weather} from './lib/summary.js'\n"+call.example+"\nassert.equal(weather(2).low, 1)",
    'lib/summary.js':router,'lib/ops/heat.js':'export function warm(x) {\n  return x - 1;\n}',
    'lib/ops/cold.js':'function cool(x) {\n  return x + 1;\n}'}
  const events=[],prompts=[],systems=[]
  let writes=0
  const answer=await ReflectAgent.run({mode:'Agent',repair:true,goal:'/repair Correct the forecasts.',folder:'Weather',
    history:[],check(){},limit:opt.limit||12,base:'/weather',
    async chat(messages){
      prompts.push(messages[1].content)
      systems.push(messages[0].content)
      if(opt.retry&&prompts.length===1)return 'return x + 7;'
      return writes===0?'return x + 1;':'return x - 1;'
    },
    async perform(kind,args){
      events.push([kind,args.path])
      if(kind==='list')return {entries:({'.':['weather.test.js'],lib:['summary.js'],'lib/ops':['heat.js','cold.js']})[args.path].map(name=>({name}))}
      if(kind==='read')return {path:args.path,content:files[args.path],digest:'original:'+args.path}
      if(kind==='propose'){
        assert.equal(args.repairInputs['weather.test.js'],'original:weather.test.js')
        assert.equal(args.repairInputs['lib/summary.js'],'original:lib/summary.js')
        assert.equal(args.expected,files[args.path])
        assert.equal(args.replace.trim(),writes?'return x - 1;':'return x + 1;')
        if(writes)assert.equal(args.repairInputs['lib/ops/heat.js'],'edit')
        files[args.path]=args.expected.replace(args.find,()=>args.replace)
        writes++
        return {path:args.path,applied:true,verified:true,digest:'edit'}
      }
      assert.equal(kind,'run')
      assert.equal(args.command,'node --test')
      if(writes===2)return {exitCode:0,output:output([true,true,true])}
      const rows=writes?[!opt.breakExisting,true,false]:[true,false,false]
      return {exitCode:1,output:output(rows)+(opt.retry?(writes?'3 !== 1\n':'1 !== 3\n'):'')+'at weather.test.js:'+(writes?3:2)+':3'}
    }})
  assert.equal(events.length,12)
  if(opt.retry){
    // A first attempt changed both a variable's operand and the operator.
    // Discard it before the workspace sees a proposal, then try normal repair.
    assert.match(systems[0],/one arithmetic operator/)
    assert.doesNotMatch(systems[1],/one arithmetic operator/)
    assert.match(systems[2],/one arithmetic operator/)
    assert.match(prompts[1],/Feedback: .*preserve both operands/)
    prompts.splice(1,1)
  }
  assert.equal(prompts.length,2)
  assert(prompts[0].includes('assert.equal(warm(2), 3)'))
  assert(prompts[0].includes('warm(x)')&&!prompts[0].includes('cool(x)'))
  assert(prompts[1].includes('cool(x)')&&!prompts[1].includes('warm(x)'))
  assert.match(answer,/3\/3 tests passed/)
}
async function main(){
  await run()
  await run({retry:true})
  await assert.rejects(run({breakExisting:true}),/previously passing test failed outside/)
  await assert.rejects(run({limit:11}),/room to retest/)
  console.log('PASS import chain, alias and property resolution, ambiguous targets, 12-step budget, test identity, regression and stale-input checks')
}
main().catch(e=>{console.error(e);process.exitCode=1})
