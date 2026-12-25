// No microphone or model required. Simulate only native dictation messages.
'use strict'
const assert=require('node:assert/strict')
const vm=require('node:vm')
const fs=require('node:fs')
const path=require('node:path')

const fields=new Map()
const $=selector=>{
  if(!fields.has(selector))fields.set(selector,{dataset:{},focus(){},getContext(){return {}},clientWidth:0})
  return fields.get(selector)
}
const input=Object.assign($('#input'),{placeholder:'Prompt',value:'',selectionEnd:0,
  setSelectionRange(a,b){this.selectionEnd=b},
  setRangeText(insert,a,b){this.value=this.value.slice(0,a)+insert+this.value.slice(b)}
})
let error=null
const context=vm.createContext({$,input,performance,document:{},modal:{addEventListener(){}},
  show:(title,body)=>error={title,body},btn:()=>'',esc:value=>value,resizeInput(){},closePop(){},
  // tick() still runs at least once in the listening state.
  setInterval(){return 1},clearInterval(){}})
vm.runInContext(fs.readFileSync(path.join(__dirname,'../UI/voice.js'),'utf8'),context)
const {makeDictation,dictationText}=context
assert.equal(dictationText('Hi there',2,'again'),' again')
assert.equal(dictationText('Hi there',3,'again'),'again ')
assert.equal(dictationText('Hi.',2,'again'),' again')
assert.equal(dictationText('新增',2,'文件'),'文件')
assert.equal(dictationText('  ',2,'Try again.'),'Try again.')

async function run(){
  const calls=[]
  let transcript='  Review this file. '
  const voice=makeDictation(async op=>{
    calls.push(op)
    if(op==='dictateFinish')return transcript
  })
  await voice.start()
  voice.level(.75)
  assert.ok(voice.busy&&input.readOnly&&!$('#voiceBar').hidden&&!$('#voiceFinish').hidden)
  await voice.start() // repeated activation while recording
  await voice.limit()
  await voice.finish()
  assert.equal(input.value,'Review this file.')
  assert.ok(!voice.busy&&!input.readOnly&&$('#voiceBar').hidden)
  assert.deepEqual(calls,['dictateStart','dictateFinish'])
  input.setSelectionRange(0,6)
  transcript='and save'
  await voice.start();await voice.finish()
  assert.equal(input.value,'Review and save this file.')
  await voice.start();await voice.cancel()
  assert.equal(input.value,'Review and save this file.')
  assert.equal(calls.at(-1),'dictateCancel')

  let resolve
  transcript=new Promise(r=>{resolve=r})
  await voice.start()
  const pending=voice.finish()
  assert.equal($('#voiceState').textContent,'Transcribing on this Mac…')
  await voice.cancel()
  await voice.start()
  resolve('Late response')
  await pending
  assert.equal(input.value,'Review and save this file.')
  assert.equal($('#voiceState').textContent,'Listening')
  input.value='Pasted page'
  transcript='and context'
  await voice.finish()
  assert.equal(input.value,'Pasted page and context')

  transcript=''
  await voice.start();await voice.finish()
  assert.equal(error.title,'No speech detected')
  assert.equal(input.value,'Pasted page and context')
  for(const [reason,title,help] of [['Microphone access denied','Allow microphone access','Privacy & Security'],['Voice model missing. Run Setup Voice.command','Set up on-device dictation','Setup Voice.command']]){
    const bad=makeDictation(async()=>{throw Error(reason)})
    await bad.start()
    assert.ok(!bad.busy&&!input.readOnly)
    assert.equal(error.title,title)
    assert.ok(error.body.includes(help))
  }
  console.log('PASS  Dictation draft insertion, selection, cancellation, stale replies, auto-stop and errors')
}
run().catch(e=>{console.error(e);process.exitCode=1})
