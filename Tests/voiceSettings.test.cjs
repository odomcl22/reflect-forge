'use strict'
// Exercise the panel with an in-memory native installer contract. The live
// recognizer and microphone are deliberately outside this UI fixture.
const assert=require('node:assert/strict')
const vm=require('node:vm')
const fs=require('node:fs')
const path=require('node:path')
const values=new Map()
const node=key=>{
  if(!values.has(key))values.set(key,{classList:{toggle(){}}})
  return values.get(key)
}
const pane={isConnected:true,querySelector:node,querySelectorAll:()=>[]}
let timer,acceptInstall,back=false,defer=false
const settings={installed:false,installing:false,available:true,engine:'moonshine',progress:''}
const calls=[]
const host={
  window:{openAbilities:()=>{back=true}},
  modal:{open:true,addEventListener(){}},
  clearTimeout(){timer=null},setTimeout(fn){timer=fn;return true},
  $:()=>pane,show(){},icon:()=>'',rpc:async(op,payload)=>{
    calls.push(op)
    if(op==='speechInstall'){
      await new Promise(resolve=>{acceptInstall=resolve})
      if(!defer){settings.installed=true;settings.installing=false}
      else throw Error('Download cancelled.')
    }else if(op==='speechSelect')settings.engine=payload.engine
    else if(op==='speechInstallCancel')settings.installing=false
    else if(op!=='speechStatus')throw Error('Unexpected operation')
    return {...settings}
  }
}
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../UI/voiceSettings.js'),'utf8'),host)
async function test(){
  await host.window.openVoiceSettings()
  assert.equal(node('#speechParakeet').disabled,true)
  const request=node('#speechDownload').onclick()
  await timer() // native approval still pending
  assert(timer)
  settings.installing=true
  settings.progress='Downloading'
  await timer()
  assert.equal(node('#speechStatus').textContent,'Downloading')
  assert.equal(node('#speechCancel').hidden,false)
  acceptInstall()
  await request
  assert.equal(node('#speechParakeet').disabled,false)
  assert.equal(settings.engine,'moonshine')
  await node('#speechParakeet').onclick()
  assert.equal(settings.engine,'parakeet')
  assert.equal(node('#speechParakeet').textContent,'Selected')
  await node('#speechMoonshine').onclick()
  assert.equal(settings.engine,'moonshine')
  defer=true
  const repair=node('#speechDownload').onclick()
  settings.installing=true
  await timer()
  await node('#speechCancel').onclick()
  acceptInstall()
  await repair
  assert.match(node('#speechStatus').textContent,/cancelled/i)
  assert.equal(node('#speechCancel').hidden,true)
  node('#speechBack').onclick()
  assert(back)
  assert(!calls.includes('dictateStart'))
  console.log('PASS  Voice settings approval, progress, explicit selection, cancellation, failure and Back')
}
test().catch(error=>{console.error(error);process.exitCode=1})
