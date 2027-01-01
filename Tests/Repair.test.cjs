'use strict'
const assert=require('node:assert/strict')
require('../UI/agent.js')
const {runner,locations,noTests}=globalThis.ForgeRepair
const choose=(...names)=>runner(names.map(name=>({name})))
assert.equal(choose('math.test.js','package.json'),'node --test')
assert.equal(choose('pytest.ini'),'python3 -m pytest')
assert.equal(choose('test_times.py'),'python3 -B -m unittest discover -v')
assert.equal(choose('Package.swift'),'swift test')
assert.equal(choose('go.mod'),'go test ./...')
assert.equal(choose('package.json'),'npm test')
assert.equal(choose('go.mod','Package.swift'),'')
assert.equal(choose('README.md'),'')
for(const raw of ['../bad.js:2','/other/place/file.js:2','a.test.js:4','node_modules/pkg/x.js:2','test_api.py:2',
  'x.js:0','fixture.spec.ts:9','tests/logic.js:3','app_test.go:12','http://bad/path.js:1','../etc/passwd:1']){
  assert.deepEqual(locations(raw,'/demo'),[],raw)
}
assert.deepEqual(locations('at f (/demo/src/app.ts:3:20)\n src/app.ts:3').map(v=>v.path),['src/app.ts'])
assert.equal(locations(' File "/demo/calc.py", line 8, in charge','/demo')[0].n,8)
for(const output of ['Ran 0 tests','no tests ran','ℹ tests 0','ℹ pass 0','no test files'])assert(noTests(output))
const goal='/repair Fix the broken calculation.'
const context={}
require('node:vm').runInNewContext(require('node:fs').readFileSync(require.resolve('../UI/runs.js'),'utf8'),context)
for(const output of ['ℹ pass 3\nℹ fail 0','# pass 8','2 passed in 0.06s','Ran 12 tests in 2s\nOK','Executed 3 tests, with 0 failures','ok example.com/demo 0.015s']){
  assert(!context.repairEvidence({exitCode:0,output}).error,output)
}
for(const output of ['success','pass 0','0 passed','2 passed, 1 failed','pass 8\nfail 2','Ran 0 tests\nOK'])
  assert(context.repairEvidence({exitCode:0,output}).error,output)
const batch={exitCode:0,output:'Compared candidates.',candidates:[]}
assert(context.repairEvidence(batch).error)
assert(context.repairEvidence({exitCode:0},{candidates:{}}).error)
assert.equal(context.repairEvidence(batch,{candidates:{}}),batch)
function drive(options={}){
  const calls=[],messages=[]
  const files={'src/a.js':'function f(x){\n  return x;\n}\n','b.js':'function g(y){\n  return y;\n}\n'}
  const replies=[...(options.replies||['return x+1;','return y-2;'])]
  const problems=[...(options.tests||['src/a.js:2 got 1, expected 2','b.js:2 got 4, expected 2',''])]
  let pending=false
  const task=ReflectAgent.run({mode:'Agent',folder:'demo',base:'/demo',repair:true,goal,history:[{role:'user',content:goal}],
    check(){if(options.cancel&&messages.length)throw Error('cancelled')},pendingUpdate:()=>pending,
    async chat(msg){
      messages.push(msg)
      if(options.steer)pending=true
      return replies.shift()||'BLOCKED'
    },
    async perform(name,args){
      calls.push([name,args])
      if(options.decline===name)return {rejected:true}
      if(name==='list')return {entries:[{name:'calc.test.js'}]}
      if(name==='run'){
        assert.equal(args.command,'node --test')
        const output=problems.shift()
        return {exitCode:output?1:0,output:output||'tests 2\npass 2',...options.result}
      }
      if(name==='read')return {path:args.path,content:files[args.path],...options.read}
      assert.equal(name,'propose')
      assert.equal(args.expected,files[args.path])
      if(options.stale)throw Error('File changed since read')
      files[args.path]=args.expected.replace(args.find,()=>args.replace)
      return {applied:true,verified:!options.mismatch,path:args.path}
    },...options.agent})
  return {task,calls,messages,files}
}
async function check(){
  const live=drive()
  assert.match(await live.task,/passed after 2 edits/)
  assert.deepEqual(live.calls.map(([n])=>n),['list','run','read','propose','run','read','propose','run'])
  assert.equal(live.messages.length,2)
  assert(!JSON.stringify(live.messages[1]).includes('src/a.js'))
  assert.match(live.files['b.js'],/return y-2;/)
  const retry=drive({tests:['src/a.js:2','src/a.js:2',''],replies:['return x;','return x-1;','return x+1;']})
  assert.match(await retry.task,/passed after 2 edits/)
  assert.equal(retry.messages.length,3)
  const unchanged=drive({tests:['']})
  assert.match(await unchanged.task,/No changes needed/)
  assert.equal(unchanged.messages.length,0)
  for(const [opts,pattern] of [
    [{agent:{mode:'Plan'}},/Agent mode/],[{agent:{prior:{}}},/new \/repair/],
    [{agent:{limit:4}},/five tool/],[{agent:{goal:'/repair do not run tests'}},/allow tests/],
    [{result:{truncated:true}},/incomplete/],[{result:{exitCode:127}},/Could not start/],
    [{result:{exitCode:0,output:'Ran 0 tests'}},/did not confirm/],
    [{tests:['tests/test.js:1']},/did not identify/],[{read:{truncated:true}},/complete current/],
    [{read:{content:'  return x;\n  return x;'}},/ambiguous/],
    [{replies:['return x;','return x;']},/single-line/],
    [{replies:['{"tool":"run"}','first\nsecond']},/single-line/],
    [{cancel:true},/cancelled/],[{steer:true},/request changed/],
    [{stale:true},/File changed/],[{mismatch:true},/no longer matches/]
  ]){
    const x=drive(opts)
    await assert.rejects(x.task,pattern)
    assert(x.calls.filter(([n])=>n==='run').length<=1)
  }
  for(const decline of ['run','propose']){
    const x=drive({decline})
    assert.match(await x.task,/declined/)
    assert.equal(x.calls.at(-1)[0],decline)
  }
  console.log('PASS repair discovery, source scope, two-file loop, retest, retry, command rejection, stale edits, missing tests, steering and cancellation')
}
check().catch(e=>{console.error(e);process.exitCode=1})
