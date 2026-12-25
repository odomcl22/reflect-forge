const assert = require('node:assert/strict')
require('../UI/agent.js')
const A=globalThis.ReflectAgent
const read='{"tool":"read","args":{"path":"README.md"}}'
const write='{"tool":"propose","args":{"path":"a","content":"Hello"}}'
const run='{"tool":"run","args":{"command":"echo hi"}}'
function harness(responses, options={}) {
  const calls=[],messages=[]
  const promise=A.run({
    mode:'Agent', folder:'Sample', check(){}, history:[{role:'user',content:'Find the entry point'}],
    async chat(m){messages.push(m);assert.ok(responses.length);return responses.shift()},
    async perform(name,args){calls.push([name,args]);return {content:'main.swift'}},
    ...options
  })
  return {calls,promise,messages}
}
async function test(){
  assert.deepEqual(A.parse(read),{name:'read',args:{path:'README.md'}})
  assert.deepEqual(A.parse('{"tool":"read","path":"./README.md"}'),{name:'read',args:{path:'./README.md'}})
  assert.deepEqual(A.parse('```json\n'+read+'\n```'),A.parse(read))
  for (const untrusted of ['<script>', 'text '+read,read+' '+read,'{"tool":"run","command":"echo hi"}','{"tool":"read","extra":"foo"}','{"tool":"read","args":null}',write+' and more'])assert.equal(A.parse(untrusted),null)
  const normal=harness([read,'main.swift'])
  assert.equal(await normal.promise,'main.swift')
  assert.deepEqual(normal.calls,[['read',{path:'README.md'}]])
  assert.match(normal.messages[1].at(-1).content,/Tool result \(read\).*main.swift/s)
  for(const attempt of [run,write,'{"tool":"apply","args":{"id":"a"}}']){
    const plan=harness([attempt],{mode:'Plan'})
    await assert.rejects(plan.promise,/unavailable/)
    assert.equal(plan.calls.length,0)
    const chat=harness([attempt],{mode:'Chat'})
    assert.equal(await chat.promise,attempt)
    assert.equal(chat.calls.length,0)
  }
  const noProject=harness([run],{folder:''})
  assert.equal(await noProject.promise,run)
  assert.equal(noProject.calls.length,0)
  const loop=harness([read,read])
  await assert.rejects(loop.promise,/repeated/)
  assert.equal(loop.calls.length,1)
  const ceiling=harness([read,run],{limit:1})
  await assert.rejects(ceiling.promise,/limit/)
  assert.equal(ceiling.calls.length,1)
  const decline=harness([write],{perform:async()=>({rejected:true})})
  assert.match(await decline.promise,/Skipped/)
  let interrupted=false
  const abort=harness([run],{chat:async()=>{interrupted=true;return run},check(){if(interrupted)throw Error('Stopped')}})
  await assert.rejects(abort.promise,/Stopped/)
  assert.equal(abort.calls.length,0)
  const recover=harness([read,'No entry point'],{perform:async()=>{throw Error('File missing')}})
  await recover.promise
  assert.match(recover.messages[1].at(-1).content,/File missing/)
  console.log('PASS agent protocol, tool policy, limits, error handling, rejection and cancellation')
}
test().catch(e=>{console.error(e);process.exitCode=1})
