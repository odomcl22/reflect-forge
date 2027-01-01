'use strict'
// Exercise a single contract through the same runner, with no provider
// selection, benchmark files or actual model calls.
const a=require('node:assert/strict')
require('../UI/agent.js')
const {inspect}=ForgePythonRepair
const arithmetic='    return n + .75'
for(const [answer,why] of [
  ['-3.4e-5',/numeric result/],
  ['return n / 0.75',/right operand.*\.75/],
  ['return changed * .75',/left operand.*“n”/],
  ['return n + .75',/unchanged/],
  ['return (n - .75)',/parentheses/],
  ['def other(n):\n    return n / .75',/header/],
  ['return combine(n, .75)',/call/],
  ['return n - .75\nlog()',/extra lines/],
  ['x = n - .75',/assignment/],
  ['return n - .75\u2028print(n)',/invalid characters/]
]){
  const result=inspect(arithmetic,answer,'def adjust(n):')
  a.equal(result.line,'')
  a.match(result.reason,why)
}
const call='    return Bundle(left, right, count)'
a.match(inspect(call,'return Box(right, left, count)').reason,/function call/)
a.match(inspect(call,'return Bundle(right, right, count)').reason,/argument was/)
a.match(inspect(call,call).reason,/order was unchanged/)
a.equal(inspect(call,'return Bundle(count, right, left)').line,'    return Bundle(count, right, left)')
const part=ForgeDiagnosis.block('function qty(a,b) {\n const x = a + b;\n return x;\n}','qty')
a.match(ForgeDiagnosis.inspect('return a;',part).reason,/Expected 2/)
a.match(ForgeDiagnosis.inspect('const z = a;\nreturn z;',part).reason,/Line 1/)

async function drive(first,second,opt={}){
  const files={'test_qty.py':'from stock import quantity\nself.assertEqual(quantity(12, 4), 3)',
               'stock.py':'def quantity(total, pack):\n    return total + pack\n'}
  const prompts=[],events=[],writes=[]
  let pending=false,runs=0
  const pause=message=>{throw Error(message)}
  const execute=async({name,args})=>{
    if(name==='list')return {entries:Object.keys(files).map(name=>({name}))}
    if(name==='read')return {path:args.path,content:files[args.path],digest:'original'}
    if(name==='run'){
      runs++
      a.equal(args.command,'python3 -B -m unittest discover -v')
      const prefix='test_qty (test_qty.Test) ... '
      return writes.length?{exitCode:0,output:prefix+'ok\n-----\nRan 1 test in 0.1s\n\nOK'}:
        {exitCode:1,output:prefix+'FAIL\n========\nFAIL: test_qty (test_qty.Test)\n File "/repo/test_qty.py", line 2\nAssertionError: 16 != 3\n--------\nRan 1 test in 0.1s\n\nFAILED (failures=1)'}
    }
    a.equal(name,'propose')
    a.equal(args.replace,'    return total / pack')
    a.equal(args.repairInputs['stock.py'],'original')
    a.equal(args.expected,files['stock.py'])
    if(opt.decline)return {rejected:true}
    writes.push(args)
    return {path:args.path,applied:true,verified:true,digest:'changed'}
  }
  const job=ForgeRepair.run({goal:'/repair Fix the number of packs.',base:'/repo',budget:opt.budget??8000,
    instructions:'Preserve the public interface.',execute,pause,remaining:()=>20,newInput:()=>pending,
    recover:message=>{events.push(message);if(opt.steer)pending=true},
    ask:async messages=>{prompts.push(messages);return prompts.length===1?first:second}})
  if(opt.failure)await a.rejects(job,opt.failure)
  else if(opt.decline)a.match(await job,/declined/)
  else a.match(await job,/1\/1 tests passed/)
  a.equal(writes.length,opt.decline||opt.failure?0:1)
  a.equal(runs,1+writes.length)
  return {prompts,events}
}
;(async()=>{
  const good=await drive('/')
  a.equal(good.prompts.length,1)
  a.equal(good.events.length,0)
  const number=await drive('3','/')
  const badToken=await drive('return total / hiddenValue','/')
  const injection=await drive('return total / pack\nhiddenValue()','/')
  for(const rec of [number,badToken,injection]){
    a.equal(rec.events.length,1)
    a.equal(rec.prompts.length,2)
    a.deepEqual(rec.prompts[0],good.prompts[0])
    const [system,user]=rec.prompts[1]
    a.match(system.content,/Preserve the public interface/)
    a(user.content.startsWith(good.prompts[0][1].content+'\nFeedback: '))
    a(!JSON.stringify(rec).includes('hiddenValue'))
    a(!user.content.includes('total / pack'))
  }
  a.match(number.prompts[1][1].content,/numeric result/)
  a.match(badToken.prompts[1][1].content,/right operand.*pack/)
  a.match(injection.prompts[1][1].content,/extra lines/)
  const stopped=await drive('3','return total / pack + bad()',{failure:/exactly two simple operands/})
  a.equal(stopped.prompts.length,2)
  const steer=await drive('3','/',{steer:true,failure:/Instructions changed/})
  a.equal(steer.prompts.length,1)
  const budget=good.prompts[0].reduce((n,v)=>n+v.content.length,230)
  const limited=await drive('3','/',{budget,failure:/budget/})
  a.equal(limited.prompts.length,1)
  await drive('3','/',{decline:true})
  console.log('PASS rejection reasons, preserved inputs, one retry, no rejected content replay, controls, budget and denial')
})().catch(e=>{console.error(e);process.exitCode=1})
