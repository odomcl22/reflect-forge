'use strict'
const assert=require('node:assert/strict')
require('../UI/agent.js')
const {testFile,resolve,imported,block,replacement}=globalThis.ForgeDiagnosis
const unit='math.test.js',path='src/math.js'
const entries=[{name:unit},{name:'src',directory:true}]
const source='function price(n, cost, paid) {\n  const amount = n + cost;\n  return amount + paid;\n}\n\nfunction helper(x) {\n  return x;\n}\n'
const spec="const { price: due } = require('./src/math');\nconst {decoy}=require('./src/decoy');\nassert.equal(due(3, 7, 5), 16);\nassert.equal(decoy(1), 1);"
const stack='AssertionError [ERR_ASSERTION]\n15 !== 16\n  at TestContext.<anonymous> (/demo root/math.test.js:3:14)'
const ref=testFile(stack,'/demo root',entries)
assert.deepEqual(ref,{path:unit,lines:[3]})
assert.equal(testFile('at file:///demo%20root/math.test.js:4:2','/demo root',entries).lines[0],4)
assert.equal(testFile('assertion not found','/',entries),undefined)
assert.equal(testFile('expected 32, received 21','/demo root',entries).path,unit)
assert.equal(testFile('AssertionError','/demo root',[...entries,{name:'other.test.js'}]),undefined)
assert.equal(resolve('tests/due.test.js','../src/math.js'),path)
for(const invalid of ['./.env','../../app.js','../math','node:fs','https://example.test','./dist/code','./__tests__/a','./src/math.test.js','./lib/build/test','./vendor/package','./lib/fixtures/helpers','./app.json','./lib\\other']){
  assert.equal(resolve(unit,invalid),undefined,invalid)
}
assert.deepEqual(imported(spec,ref),{path:'src/math',name:'price',alias:'due',example:'assert.equal(due(3, 7, 5), 16);'})
assert.equal(imported(spec,{...ref,lines:[3,4]}),undefined)
assert.equal(imported(spec,{...ref,lines:[]}),undefined)
assert.equal(imported("import {price as due} from './src/math.js'\nexpect(due(4, 3, 8)).toBe(4)",{...ref,lines:[]}).name,'price')
assert.equal(imported("import {price} from 'store'\nassert(price(5))",{...ref,lines:[]}),undefined)
const old='  const amount = n + cost;\n  return amount + paid;'
const partial='  const amount = n * cost;\n  return amount + paid;'
const good='  const amount = n * cost;\n  return amount - paid;'
const body=block(source,'price')
assert.equal(body.old,old)
assert.equal(block(source+source,'price'),undefined)
assert.equal(block(source,'missing'),undefined)
assert.equal(block(source.replace('  return amount','  if (paid) {\n    return amount'),'price'),undefined)
assert.equal(block(source.replace('function price','export function price'),'price').old,old)
assert.equal(block(source.replace('function price(n, cost, paid)','const price = (n, cost, paid) =>'),'price').old,old)
assert.equal(replacement(good,block(source.replaceAll('\n','\r\n'),'price')),good.replaceAll('\n','\r\n'))
assert.equal(replacement('\x60\x60\x60js\n'+good+'\n\x60\x60\x60',body),good)
assert.equal(replacement(body.header+'\n'+good+'\n}',body),good)
for(const invalid of ['return n;',good+'\nrun()',good.replace('amount','other'),good.replace('return','throw'),good.replace('-','; log(); return'),good.replace('paid','paid\u2028other'),good+'\n}','Here is my patch:\n'+good]){
  assert.equal(replacement(invalid,body),'',invalid)
}

function drive(options={}){
  const steps=[],questions=[],progress=[],answers=options.answers?.slice()||[partial,good]
  let file=source,pending=false
  const goal='/repair Correct the price after subtracting payments.'
  const job=ReflectAgent.run({mode:'Agent',folder:'Demo',base:'/demo root',goal,repair:true,
    limit:options.limit??12,history:[{role:'user',content:goal}],
    pendingUpdate:()=>pending,check(){if(options.cancel&&questions.length)throw Error('cancelled')},
    onProgress(e){progress.push(e)},
    async chat(prompt){
      questions.push(prompt)
      if(options.steer)pending=true
      return answers.shift()||'BLOCKED'
    },
    async perform(name,args){
      steps.push(name+' '+(args.path||args.command))
      if(options.stop===name)return {rejected:true}
      if(name==='list'){
        if(args.path==='.')return {entries}
        assert.equal(args.path,'src')
        return {entries:[{name:'math.js'},{name:options.ambiguous?'math.cjs':'decoy.js'}]}
      }
      if(name==='run'){
        assert.equal(args.command,'node --test')
        return file.includes(good)?{exitCode:0,output:'tests 1\npass 1'}:{exitCode:1,output:stack}
      }
      if(name==='read'){
        assert([unit,path].includes(args.path))
        const changed=options.changed===args.path&&questions.length
        return {path:args.path,content:(args.path===unit?spec:file)+(changed?'\n// external change':''),truncated:options.truncated===args.path}
      }
      assert.equal(name,'propose')
      assert.equal(args.path,path)
      assert.equal(args.expected,file)
      if(options.race)throw Error('File changed since review')
      file=file.replace(args.find,()=>args.replace)
      return {applied:true,verified:true,path}
    }
  })
  return {job,steps,questions,progress,content:()=>file}
}

async function test(){
  const retry=drive()
  assert.match(await retry.job,/passed after 2 edits/)
  assert.deepEqual(retry.steps.slice(0,7),['list .','run node --test','read math.test.js','list src','read src/math.js','propose src/math.js','run node --test'])
  assert.equal(retry.steps.length,12)
  assert.equal(retry.questions.length,2)
  assert(!JSON.stringify(retry.questions).includes('decoy'))
  assert(retry.questions[1][1].content.includes(partial))
  assert(retry.progress.some(s=>s.phase==='recover'&&s.text.includes('Revising')))
  assert.equal(retry.content(),source.replace(old,good))
  const malformed=drive({answers:['I would change the operators.',good]})
  assert.match(await malformed.job,/passed after 1 edit/)
  for(const [options,pattern] of [
    [{limit:6},/more steps/],[{ambiguous:true},/uniquely resolve/],[{cancel:true},/cancelled/],
    [{steer:true},/request changed/],[{truncated:unit},/complete current/],[{truncated:path},/complete current/],
    [{race:true},/changed since review/],[{changed:unit},/changed during repair/],[{changed:path},/changed during repair/],
    [{answers:[partial,old,partial]},/new function body/]
  ]){
    const check=drive(options)
    await assert.rejects(check.job,pattern)
    assert(check.steps.filter(x=>x.startsWith('propose')).length<=1)
    assert(check.steps.filter(x=>x.startsWith('run')).length<=2)
  }
  for(const stop of ['read','propose','run']){
    const check=drive({stop})
    assert.match(await check.job,/declined/)
    assert(check.steps.at(-1).startsWith(stop))
  }
  console.log('PASS assertion tracing, import boundaries, scoped multiline proposals, re-diagnosis, edits during review, step limits, cancellation and steering')
}
test().catch(e=>{console.error(e);process.exitCode=1})
