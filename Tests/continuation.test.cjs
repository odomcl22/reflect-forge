const assert=require('node:assert/strict')
require('../UI/agent.js')
const {run}=ReflectAgent
const tool=(name,args)=>JSON.stringify({tool:name,args})
const put=(path,content='sample')=>tool('propose',{path,content})
const read=path=>tool('read',{path})
const command=tool('run',{command:'npm test'})
const done=tool('finish',{summary:'Done'})
const first=put('a.js'),second=put('b.js')
function simulate(text,replies,options={}){
  const contexts=[],actions=[],events=[]
  const promise=run({mode:'Agent',folder:'demo',history:[{role:'user',content:text}],check(){},
    chat:async ctx=>{contexts.push(ctx);const a=replies.shift();if(a instanceof Error)throw a;assert.equal(typeof a,'string');return a},
    perform:async(name,args)=>{
      actions.push({name,args})
      if(name==='run')return {exitCode:0}
      if(name==='list')return {entries:[]}
      if(name==='propose')return {path:args.path,applied:true,verified:true}
      if(name==='read')return {content:actions.find(a=>a.name==='propose')?.args.content||'x'}
      throw Error('Unexpected tool')
    },onProgress:e=>events.push(e),...options})
  return {promise,actions,events,contexts}
}
async function test(){
  assert.equal(ForgeTasks.intent('Find one improvement, propose a focused change and review the result.').edit,false)
  assert.equal(ForgeTasks.intent('Create a web page and then run a preview.').page,false)
  const promise='Okay, I am going to design the page.'
  const t=simulate('Build a.js and b.js and run the tests',[promise,first,'All done',second,done,command,done])
  assert.equal(await t.promise,'Done')
  assert.deepEqual(t.actions.map(a=>a.name),['propose','propose','run'])
  assert.equal(t.events.at(-1).calls,7)
  assert.match(t.contexts[2][0].content,/b\.js/)
  assert.match(t.contexts[4][0].content,/requested command/)
  const stalled=simulate('Create hello.txt',[done,'Done.',promise])
  await assert.rejects(stalled.promise,/stopped making progress/)
  assert.equal(stalled.contexts.length,3)
  const recovering=simulate('Find the main file',['I will search now.',read('a.js'),'It is a.js.'])
  assert.equal(await recovering.promise,'It is a.js.')
  for(const mode of ['Plan','Chat'])assert.equal(await simulate('Build a page',[promise],{mode}).promise,promise)
  for(const q of ['How can I build this?','Review the latest change.','Explain the code.','Create a plan only.','Do not change the file.'])assert.equal(await simulate(q,['Here is the answer.']).promise,'Here is the answer.')
  const malformed=simulate('Create a.js',[first+'.',first,done])
  await malformed.promise
  assert.equal(malformed.actions.length,1)
  const invalid=simulate('Create a.js',[tool('propose',{path:'a.js',content:'1',expected:'x'}),first,done])
  await invalid.promise
  assert.equal(invalid.actions.length,1)
  const rejected=simulate('Create a.js',[first],{perform:async()=>({rejected:true})})
  assert.match(await rejected.promise,/Skipped/)
  assert.equal(rejected.contexts.length,1)
  const blocked=simulate('Create a.js',[tool('blocked',{reason:'Which folder?'})])
  await assert.rejects(blocked.promise,/Which folder/)
  const stop=simulate('Create a.js',[first],{perform:async()=>({applied:true,verified:false})})
  await assert.rejects(stop.promise,/no longer matches/)
  const resume=simulate('Create a.js and b.js',[second,done],{prior:{paths:['a.js']}})
  await resume.promise
  assert.equal(resume.actions.length,1)
  assert.deepEqual(resume.events.at(-1).paths,['a.js','b.js'])
  const ceiling=simulate('Create a.js and b.js',[first,done],{limit:1})
  await assert.rejects(ceiling.promise,/step limit/)
  const broken='The model stream ended before completion. No action was taken.'
  const interrupted=simulate('Create a.js',[Error(broken),first,done])
  await interrupted.promise
  assert.equal(interrupted.actions.length,1)
  const terminal=simulate('Create a.js',[Error(broken),Error(broken)])
  await assert.rejects(terminal.promise,/stream ended/)
  assert.equal(terminal.contexts.length,2)
  const missing=tool('propose',{path:'hello.txt',find:'old',replace:'new'})
  const newText=put('hello.txt','Orchard')
  const fresh=simulate('Create hello.txt with the word Orchard',[missing,newText,'{"summary":"Created."}'],{perform:async(name,args)=>{
    if(args.find)throw Error('Read an existing file before replacing text.')
    return {path:args.path,applied:true,verified:true}
  }})
  assert.equal(await fresh.promise,'Created.')
  assert.ok(!fresh.contexts[2].some(r=>r.content===missing))
  assert.equal(fresh.events.at(-1).actions,2)
  const wrong=simulate('Create hello.txt',[missing,put('other.txt')],{perform:async()=>{throw Error('Read an existing file before replacing text.')}})
  await assert.rejects(wrong.promise,/could not supply/)
  const unrelated=simulate('Run the tests',[tool('run',{command:'echo tests'}),'done',command,done])
  await unrelated.promise
  assert.equal(unrelated.actions.length,2)
  const repeatedRead=simulate('Update a.js',[read('a.js'),read('a.js'),first,done])
  await repeatedRead.promise
  assert.deepEqual(repeatedRead.actions.map(a=>a.name),['read','propose'])
  const repeated=simulate('Run the tests',[command,command])
  await assert.rejects(repeated.promise,/repeated/)
  assert.equal(repeated.actions.length,1)
  let checks=0
  const retest=simulate('Fix a.js and run the tests',[command,'done',first,'done',command,done],{
    perform:async(name,args)=>name==='run'?{exitCode:++checks===1?1:0}:{path:args.path,applied:true,verified:true}
  })
  await retest.promise
  assert.equal(checks,2)
  const long=simulate('Create a.js and b.js',[first,read('a.js'),second,done],{budget:6000,
    perform:async(name,args)=>name==='read'?{content:'X'.repeat(32000)}:{path:args.path,applied:true,verified:true}})
  await long.promise
  assert.match(long.contexts[2][0].content,/a\.js/)
  assert.match(long.contexts[2][0].content,/b\.js/)
  const source='<!doctype html><html><body><h1>Sun</h1></body></html>'
  const bad='<html><body><script>document.getElementById("nope")</script></body></html>'
  const website=simulate('Design a web page',['I will create the page.',bad,source])
  assert.match(await website.promise,/Created/)
  assert.equal(website.contexts.length,3)
  assert.match(website.contexts[2].at(-1).content,/Missing HTML id/)
  assert.deepEqual(website.actions.map(a=>a.name),['list','propose','read'])
  assert.equal(website.actions[1].args.createOnly,true)
  const prose=simulate('Design a web page',[bad,bad,bad])
  await assert.rejects(prose.promise,/source check/)
  assert.equal(prose.actions.length,1)
  const existing=simulate('Design a web page',[promise,put('index.html',source),done],{perform:async(name)=>name==='list'?{entries:[{name:'index.html'}]}:{applied:true,path:'index.html',verified:true}})
  await existing.promise
  assert.equal(existing.contexts.length,3)
  const noCommands=simulate('Design a web page',[command,command,command])
  await assert.rejects(noCommands.promise,/source check/)
  assert.deepEqual(noCommands.actions.map(a=>a.name),['list'])
  const declinedPage=simulate('Design a web page',[source],{perform:async n=>n==='list'?{entries:[]}:{rejected:true}})
  assert.match(await declinedPage.promise,/Skipped/)
  const budget=simulate('Design a web page',[source],{limit:2})
  await budget.promise
  assert.equal(budget.actions.length,2)
  console.log('PASS multi-step continuation, evidence, limits, retries, permission stops, missing files, stale checks and guided pages')
}
test().catch(e=>{console.error(e);process.exitCode=1})
