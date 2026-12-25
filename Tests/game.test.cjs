'use strict'
const assert=require('node:assert/strict')
require('../UI/agent.js')
const prompt="Build and test a tiny browser game called Orbit Rally. Let me play paddle tennis against the computer with the arrow keys and show the score."
const fixture='<!DOCTYPE html>\n<html><body><button>Start</button></body></html>'
async function trial(options={}){
  const events=[],calls=[],actions=[]
  let answer,reason
  try{
    answer=await ReflectAgent.run({mode:'Agent',folder:'Fresh',history:[{role:'user',content:prompt}],check(){},
      onProgress:e=>events.push(e),limit:options.limit||10,
      chat:async messages=>{
        calls.push(messages)
        if(options.problem) throw Error(options.problem)
        return options.response??fixture
      },
      async perform(name,args){
        actions.push(name)
        if(options.decline===name)return {rejected:true}
        if(name==='list')return {entries:[],truncated:false}
        assert.equal(args.path,'index.html')
        if(name==='propose'){
          assert.equal(args.content,fixture+'\n')
          assert.equal(args.createOnly,true)
          return {path:args.path,applied:true,verified:true}
        }
        if(name==='read')return {content:fixture+'\n',truncated:!!options.truncated}
        if(name==='gameCheck')return {exitCode:options.failed?1:0,passed:!options.failed,output:'fixture report'}
        throw Error('Unexpected tool '+name)
      }})
  }catch(error){reason=error.message}
  return {answer,reason,events,calls,actions}
}
async function main(){
  for(const option of ['success','denied','stale','still-broken','bad-source','same','budget','cancelled']){
    let saved='',checks=0,calls=0,edits=0
    const corrected=fixture.replace('Start','Restart')
    const run=ReflectAgent.run({mode:'Agent',folder:'Empty',history:[{role:'user',content:prompt}],repairGame:true,
      limit:option==='budget'?6:7,check(){},async chat(messages){
        if(++calls===1)return option==='bad-source'?'Truncated output':fixture
        assert.equal(calls,2)
        assert(messages.at(-1).content.endsWith(prompt))
        assert(messages.at(-1).content.includes(option==='bad-source'?'Expected a complete':'missing tile'))
        return option==='same'?fixture:corrected
      },async perform(name,args){
        if(name==='list')return {entries:[]}
        if(name==='read')return {content:saved}
        if(name==='propose'){
          if(!edits++) {assert(args.createOnly);saved=args.content}
          else{
            assert.equal(checks,1)
            assert.equal(args.find,saved);assert.equal(args.expected,saved)
            if(option==='denied')return {rejected:true}
            if(option==='stale')return {error:'File changed'}
            saved=args.replace
          }
          return {applied:true,verified:true}
        }
        assert.equal(name,'gameCheck')
        checks++
        if(option==='cancelled')return {rejected:true}
        if(saved===fixture+'\n'||option==='still-broken')return {passed:false,exitCode:1,errors:['missing tile']}
        return {passed:true,exitCode:0,output:'smoke OK'}
      }})
    if(['cancelled','denied'].includes(option))assert.match(await run,/Skipped/)
    else if(['bad-source','success'].includes(option))assert.match(await run,/smoke OK/)
    else await assert.rejects(run,/did not pass|File changed|same file/)
    assert.equal(calls,['cancelled','budget'].includes(option)?1:2)
    assert.equal(checks,['success','still-broken'].includes(option)?2:1)
  }
  const normal=await trial()
  assert(!normal.reason)
  assert.equal(normal.calls.length,1)
  assert.deepEqual(normal.calls[0].filter(m=>m.role==='user'),[{role:'user',content:prompt}])
  assert(!normal.calls[0][0].content.includes('Rally'))
  assert.deepEqual(normal.actions,['list','propose','read','gameCheck'])
  assert.match(normal.answer,/fixture report/)
  assert.equal(normal.events.at(-1).lastExit,0)
  const fence='```html\n'+fixture+'\n```'
  const wrapped=await trial({response:'Here is your game.\n\n'+fence+'\nUse arrow keys.'})
  assert.deepEqual(wrapped.actions,normal.actions)
  assert(!wrapped.reason)
  for(const bad of [fence+'\n'+fence,fixture+'\n'+fence,'<script>0</script>\n'+fence,fence+'\n~~~js\nalert(1)\n~~~',fence.slice(0,-2),fence.replace('html','js')]){
    assert.equal(ForgeTasks.pageSource(bad),null)
  }
  for(const options of [{failed:true},{truncated:true},{limit:3},{response:'I will build it.'},{response:'<html>broken'},{problem:'The model reached its token limit.'}]){
    const result=await trial(options)
    assert(result.reason,JSON.stringify(options))
    assert(result.calls.length<=1)
    assert(result.events.every(e=>e.phase!=='done'))
    if(options.truncated)assert(!result.actions.includes('gameCheck'))
    if(options.response||options.problem)assert.deepEqual(result.actions,['list'])
  }
  for(const decline of ['gameCheck','propose']){
    const result=await trial({decline})
    assert.equal(result.actions.at(-1),decline)
    assert.equal(result.events.at(-1).phase,'declined')
  }
  for(const request of ["How would you build and test a web game?", "Build a web game without tests.", "Build a browser game and test it with Playwright.","Build and test a browser game in other.html."]){
    assert.equal(ForgeTasks.intent(request).game,false,request)
  }
  assert(!ReflectAgent.toolsFor('Plan').includes('gameCheck'))
  assert(!ReflectAgent.toolsFor('Chat').includes('gameCheck'))
  assert(ReflectAgent.toolsFor('Agent').includes('gameCheck'))
  console.log('PASS  Single game prompt, evidence, partial response, failed test, disagreement, declined approval and tool restrictions')
}
main().catch(e=>{console.error(e);process.exitCode=1})
